import AVFoundation
import CoreImage
import Foundation

/// ズームの軌道（コマごとの切り出し窓）。サーバーの vcam と同じ形の JSON
/// （{"fps", "src": [3840, 2160], "cx": [...], "cy": [...], "w": [...]}、座標は原本 4K、高さ = w * 9/16）。
struct ZoomPath: Codable {
    var fps: Double
    var src: [Double]
    var cx: [Double]
    var cy: [Double]
    var w: [Double]

    var count: Int { cx.count }

    static func load(_ url: URL) throws -> ZoomPath {
        try JSONDecoder().decode(ZoomPath.self, from: Data(contentsOf: url))
    }

    func save(_ url: URL) throws {
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

/// 軌道どおりに元の映像から切り出して、1920×1080 の動画に書き出す。
/// 1 コマずつ Core Image で切り出し・縮小し、書き出し（HEVC、音声はそのまま）は AVAssetExportSession に任せる。
/// HDR（HLG）の元映像は HDR のまま書き出す。
final class ZoomExporter {
    static let outW = 1920.0, outH = 1080.0
    private var session: AVAssetExportSession?

    func cancel() { session?.cancelExport() }

    func run(movie: URL, path: ZoomPath, out: URL, maxSeconds: Double,
             progress: @escaping (Double) -> Void) async throws {
        let asset = AVURLAsset(url: movie)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw NSError(domain: "ZoomLab", code: 20, userInfo: [NSLocalizedDescriptionKey: "映像のトラックがありません"])
        }
        let size = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration).seconds
        // 軌道の座標（src）→ この動画の画素
        let k = Double(size.width) / (path.src.first ?? 3840)
        let srcH = Double(size.height)
        let n = path.count

        let comp = try await AVMutableVideoComposition.videoComposition(with: asset) { request in
            let i = min(n - 1, max(0, Int((request.compositionTime.seconds * path.fps).rounded())))
            let w = path.w[i] * k, h = w * 9 / 16
            let x0 = path.cx[i] * k - w / 2
            let y0 = path.cy[i] * k - h / 2
            // Core Image は左下が原点
            let rect = CGRect(x: x0, y: srcH - y0 - h, width: w, height: h)
            let s = ZoomExporter.outW / w
            let img = request.sourceImage
                .cropped(to: rect)
                .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
                .transformed(by: CGAffineTransform(scaleX: s, y: s))
                .cropped(to: CGRect(x: 0, y: 0, width: ZoomExporter.outW, height: ZoomExporter.outH))
            request.finish(with: img, context: nil)
        }
        comp.renderSize = CGSize(width: Self.outW, height: Self.outH)

        guard let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHEVC1920x1080) else {
            throw NSError(domain: "ZoomLab", code: 21, userInfo: [NSLocalizedDescriptionKey: "書き出しを準備できません"])
        }
        session = ex
        ex.videoComposition = comp
        ex.outputURL = out
        ex.outputFileType = .mp4
        ex.shouldOptimizeForNetworkUse = true
        let limit = maxSeconds > 0 ? min(duration, maxSeconds) : duration
        ex.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: limit, preferredTimescale: 600))
        try? FileManager.default.removeItem(at: out)

        let timer = Task {
            while !Task.isCancelled {
                progress(Double(ex.progress))
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        defer { timer.cancel() }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            ex.exportAsynchronously { c.resume() }
        }
        switch ex.status {
        case .completed:
            progress(1)
        case .cancelled:
            throw NSError(domain: "ZoomLab", code: 22, userInfo: [NSLocalizedDescriptionKey: "止めました"])
        default:
            throw ex.error ?? NSError(domain: "ZoomLab", code: 23, userInfo: [NSLocalizedDescriptionKey: "書き出しに失敗しました"])
        }
    }
}
