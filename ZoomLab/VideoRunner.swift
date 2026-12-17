import AVFoundation
import CoreML
import Foundation
import UIKit

/// 何をどう測るか。
struct RunConfig {
    enum Mode: String, CaseIterable, Identifiable {
        case full = "全画面 384（人とボール、毎コマ）"
        case tiles = "奥のタイル 768（ボール、10 コマおき）"
        case both = "両方（本番と同じ組み）"
        var id: String { rawValue }
    }
    var mode: Mode = .both
    var units: MLComputeUnits = .all
    var neuralEngineModels = true   // export_coreml.py の …ANE を使う
    var maxSeconds: Double = 60     // 0 なら最後まで
    var tileStep = 10               // 本番の細かい検出と同じ 10 コマおき
    var buildPath = true            // 検出の後にズームの軌道（-path.json）も作る
    var geometry = PitchGeometry.saved()  // ゴールとピッチ（無ければ使わない）
}

/// 1 回の実行の数字。
struct RunStats: Codable {
    var frames = 0
    var fullCalls = 0, tileCalls = 0
    var fullMs = 0.0, tileMs = 0.0, decodeMs = 0.0
    /// 軌道づくり（追跡 + vcam）にかかった時間。検出の後にまとめて計算する分だけ（追跡はコマごとで fullMs の外）
    var trackMs = 0.0, pathMs = 0.0
    var elapsed = 0.0
    var thermalStart = "", thermalEnd = ""
    var batteryStart: Float = -1, batteryEnd: Float = -1
    var videoFps = 0.0, width = 0, height = 0
    /// 最後まで終わったか（途中で止まった・落ちたときは false のまま残る）
    var finished = false
    var error: String?
    var fps: Double { elapsed > 0 ? Double(frames) / elapsed : 0 }
}

/// サーバー側と同じ奥の帯: 4K で y 600〜1240 を 1280×640 のタイル 3 枚、
/// 手前は全体を 1 枚（中心 y が帯の下端より下の検出だけ使う）。原本の幅で縮める。
enum Regions {
    static let bandY0 = 600.0, bandH = 640.0, tileW = 1280.0, srcW = 3840.0

    static func tiles(width: Int) -> [CGRect] {
        let k = Double(width) / srcW
        return (0..<3).map { CGRect(x: Double($0) * tileW * k, y: bandY0 * k, width: tileW * k, height: bandH * k) }
    }

    static func nearYMin(width: Int) -> Float { Float((bandY0 + bandH) * Double(width) / srcW) }
}

private func thermalName(_ s: ProcessInfo.ThermalState) -> String {
    switch s {
    case .nominal: return "nominal"
    case .fair: return "fair"
    case .serious: return "serious"
    case .critical: return "critical"
    @unknown default: return "unknown"
    }
}

/// 動画を頭から読み、設定どおりに検出して raw_detections/v1 の JSONL を書く（docs/raw-detections-v1.md。
/// 全画面はサーバー側の解析に、タイルはズームの細かい検出にそのまま渡せる）。
final class VideoRunner {
    private(set) var cancelled = false
    func cancel() { cancelled = true }

    func run(url: URL, cfg: RunConfig, outDir: URL, progress: @escaping (RunStats, Double) -> Void) throws -> (RunStats, [URL]) {
        let asset = AVURLAsset(url: url)
        let track = try syncLoad { try await asset.loadTracks(withMediaType: .video).first }
        guard let track else { throw NSError(domain: "ZoomLab", code: 10, userInfo: [NSLocalizedDescriptionKey: "映像のトラックがありません"]) }
        let size = try syncLoad { try await track.load(.naturalSize) }
        let fps = Double(try syncLoad { try await track.load(.nominalFrameRate) })
        let duration = try syncLoad { try await asset.load(.duration) }.seconds
        let W = Int(size.width), H = Int(size.height)
        let limit = cfg.maxSeconds > 0 ? min(duration, cfg.maxSeconds) : duration
        let total = max(1, Int(limit * fps))

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: limit, preferredTimescale: 600))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)

        let suffix = cfg.neuralEngineModels ? "ANE" : ""
        let useFull = cfg.mode != .tiles, useTiles = cfg.mode != .full
        let full = useFull ? try RFDetrDetector(name: "RFDETRNano384\(suffix)", size: 384, units: cfg.units) : nil
        let tile = useTiles ? try RFDetrDetector(name: "RFDETRNano768\(suffix)", size: 768, units: cfg.units) : nil

        let stem = url.deletingPathExtension().lastPathComponent + "-" + ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let fullURL = outDir.appendingPathComponent("\(stem)-full384.jsonl")
        let tileURL = outDir.appendingPathComponent("\(stem)-tiles768.jsonl")
        let fullOut = useFull ? try JSONLWriter(url: fullURL) : nil
        let tileOut = useTiles ? try JSONLWriter(url: tileURL) : nil
        func header(_ model: String) -> [String: Any] {
            ["schema": "raw_detections/v1", "model": model, "confidence": 0.25, "classes": ["person", "sports ball"],
             "start_frame": 0, "runner_version": "zoomlab-0.1",
             "input": ["path": url.lastPathComponent, "fps": fps, "width": W, "height": H, "frame_count": total]]
        }
        try fullOut?.write(header("rfdetr:RFDETRNano\(suffix)@384 coreml"))
        try tileOut?.write(header("rfdetr:RFDETRNano\(suffix)@768 coreml tiles"))

        var st = RunStats()
        st.videoFps = fps; st.width = W; st.height = H
        st.thermalStart = thermalName(ProcessInfo.processInfo.thermalState)
        UIDevice.current.isBatteryMonitoringEnabled = true
        st.batteryStart = UIDevice.current.batteryLevel
        let t0 = Date()
        let statsURL = outDir.appendingPathComponent("\(stem)-stats.json")
        // stats は途中でも書く（アプリが落ちる・閉じられると最後の書き込みまで届かないため）
        func writeStats() throws {
            st.thermalEnd = thermalName(ProcessInfo.processInfo.thermalState)
            st.batteryEnd = UIDevice.current.batteryLevel
            st.elapsed = Date().timeIntervalSince(t0)
            var statsObj = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(st))) as? [String: Any] ?? [:]
            statsObj["mode"] = cfg.mode.rawValue
            statsObj["compute_units"] = unitsName(cfg.units)
            statsObj["neural_engine_models"] = cfg.neuralEngineModels
            statsObj["device"] = deviceModel()
            statsObj["os"] = UIDevice.current.systemVersion
            try JSONSerialization.data(withJSONObject: statsObj, options: [.prettyPrinted, .sortedKeys]).write(to: statsURL, options: .atomic)
        }
        guard reader.startReading() else { throw reader.error ?? NSError(domain: "ZoomLab", code: 11) }
        let tiles = Regions.tiles(width: W), nearY = Regions.nearYMin(width: W)
        // 全画面の検出があれば、検出しながら追跡し、最後にズームの軌道を作る
        let zoom = useFull && cfg.buildPath ? OnDevicePath(width: W, fps: fps) : nil
        let pathURL = outDir.appendingPathComponent("\(stem)-path.json")
        var i = 0
        do {
        while !cancelled {
            let td = Date()
            guard let sb = output.copyNextSampleBuffer(), let pb = CMSampleBufferGetImageBuffer(sb) else { break }
            st.decodeMs += Date().timeIntervalSince(td) * 1000
            try autoreleasepool {
                let ts = Double(i) / fps
                if let full, let fullOut {
                    let t = Date()
                    let d = try full.detect(pb, rect: CGRect(x: 0, y: 0, width: W, height: H),
                                            labels: [RFDetrDetector.person, RFDetrDetector.ball], conf: 0.25)
                    st.fullMs += Date().timeIntervalSince(t) * 1000; st.fullCalls += 1
                    try fullOut.write(["frame_index": i, "timestamp": ts, "detections": d.map(json)])
                    if let zoom {
                        let tt = Date()
                        zoom.addFull(d)
                        st.trackMs += Date().timeIntervalSince(tt) * 1000
                    }
                }
                if let tile, let tileOut, i % cfg.tileStep == 0 {
                    var ds: [Det] = []
                    let t = Date()
                    for r in tiles {
                        ds += try tile.detect(pb, rect: r, labels: [RFDetrDetector.ball], conf: 0.25)
                    }
                    let near = try tile.detect(pb, rect: CGRect(x: 0, y: 0, width: W, height: H), labels: [RFDetrDetector.ball], conf: 0.25)
                    ds += near.filter { ($0.y0 + $0.y1) / 2 > nearY }
                    st.tileMs += Date().timeIntervalSince(t) * 1000; st.tileCalls += 4
                    try tileOut.write(["frame_index": i, "timestamp": ts, "detections": ds.map(json)])
                    zoom?.addTiles(frame: i, ds)
                }
            }
            i += 1
            st.frames = i
            st.elapsed = Date().timeIntervalSince(t0)
            if i % 15 == 0 { progress(st, Double(i) / Double(total)) }
            if i % 300 == 0 { try writeStats() }
        }
        } catch {
            reader.cancelReading()
            try? fullOut?.close(); try? tileOut?.close()
            st.error = error.localizedDescription
            try? writeStats()
            throw error
        }
        reader.cancelReading()
        try fullOut?.close(); try tileOut?.close()
        st.finished = !cancelled && i >= total - 1
        if let e = reader.error { st.error = e.localizedDescription }
        // 途中で止めたときも、そこまでの分で軌道を作る（書き出しも、そこまでの長さで試せる）
        var madePath = false
        if let zoom, zoom.frames > 0 {
            let tp = Date()
            do {
                try zoom.build(cfg.geometry).save(pathURL)
                madePath = true
            } catch {
                st.error = "軌道: \(error)"   // 検出の結果は残す
            }
            st.pathMs = Date().timeIntervalSince(tp) * 1000
        }
        try writeStats()
        progress(st, 1)
        return (st, [fullOut != nil ? fullURL : nil, tileOut != nil ? tileURL : nil, madePath ? pathURL : nil, statsURL].compactMap { $0 })
    }

    private func json(_ d: Det) -> [String: Any] {
        ["bbox": [d.x0, d.y0, d.x1, d.y1].map { Double($0) }, "score": Double(d.score), "label": d.label]
    }
}

func unitsName(_ u: MLComputeUnits) -> String {
    switch u {
    case .all: return "all"
    case .cpuOnly: return "cpuOnly"
    case .cpuAndGPU: return "cpuAndGPU"
    case .cpuAndNeuralEngine: return "cpuAndNeuralEngine"
    @unknown default: return "unknown"
    }
}

func deviceModel() -> String {
    var info = utsname()
    uname(&info)
    return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
}

/// async な AVFoundation の読み込みを、作業用のスレッドから同期で待つ。
func syncLoad<T>(_ body: @escaping () async throws -> T) throws -> T {
    let sem = DispatchSemaphore(value: 0)
    var result: Result<T, Error>!
    Task.detached {
        do { result = .success(try await body()) } catch { result = .failure(error) }
        sem.signal()
    }
    sem.wait()
    return try result.get()
}

final class JSONLWriter {
    private let h: FileHandle
    init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        h = try FileHandle(forWritingTo: url)
    }
    func write(_ obj: [String: Any]) throws {
        var d = try JSONSerialization.data(withJSONObject: obj)
        d.append(0x0A)
        try h.write(contentsOf: d)
    }
    func close() throws { try h.close() }
}
