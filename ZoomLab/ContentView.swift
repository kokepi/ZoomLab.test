import CoreML
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// 写真のライブラリから選んだ動画を、アプリの書類フォルダに写して受け取る。
struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
            let dst = FileManager.default.temporaryDirectory.appendingPathComponent(received.file.lastPathComponent)
            try? FileManager.default.removeItem(at: dst)
            // 4K の試合は 2GB 前後あるので、写さずに動かす
            do { try FileManager.default.moveItem(at: received.file, to: dst) }
            catch { try FileManager.default.copyItem(at: received.file, to: dst) }
            return PickedMovie(url: dst)
        }
    }
}

@MainActor
final class LabModel: ObservableObject {
    @Published var cfg = RunConfig()
    @Published var movie: URL?
    @Published var loading = false
    @Published var running = false
    @Published var progress = 0.0
    @Published var stats = RunStats()
    @Published var outputs: [URL] = []
    @Published var log: [String] = []
    private var runner: VideoRunner?
    private var bg: BackgroundRun?
    private var scoped: URL?
    @Published var zoomPath: ZoomPath?
    @Published var zoomPathName = ""
    @Published var exporting = false
    @Published var exportProgress = 0.0
    @Published var exportSeconds: Double = 60   // 0 なら最後まで
    private var exporter: ZoomExporter?
    @Published var geometry = PitchGeometry.saved()
    @Published var buildingPath = false
    /// 作成中に「通知をOKすると…」の案内を出すか（通知の許可がまだ決まっていないときだけ）
    @Published var askNotice = false

    var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    func say(_ s: String) { log.insert(s, at: 0) }

    /// 「ファイル」から選んだ動画は、写さずにその場所のまま読む（端末に落としてあればすぐ使える）
    func useFile(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            scoped?.stopAccessingSecurityScopedResource(); scoped = nil
            if url.startAccessingSecurityScopedResource() { scoped = url }
            movie = url
            say("ファイル: \(url.lastPathComponent)")
        case .failure(let error):
            say("ファイルを開けません: \(error.localizedDescription)")
        }
    }

    /// 軌道の JSON（サーバーの vcam と同じ形）を読む
    func usePath(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            let p = try ZoomPath.load(url)
            zoomPath = p; zoomPathName = url.lastPathComponent
            say("軌道: \(url.lastPathComponent)（\(p.count) コマ）")
        } catch {
            say("軌道を読めません: \(error.localizedDescription)")
        }
    }

    /// 軌道どおりに切り出して 1080p の動画を書き出す
    func exportZoom() {
        guard let movie, let zoomPath, !exporting, !running else { return }
        exporting = true; exportProgress = 0
        UIApplication.shared.isIdleTimerDisabled = true
        let ex = ZoomExporter(); exporter = ex
        let out = docs.appendingPathComponent(movie.deletingPathExtension().lastPathComponent + "-zoom-"
            + ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "") + ".mp4")
        let secs = exportSeconds
        let t0 = Date()
        say("書き出し開始（画面はこのまま。閉じると止まります）")
        Task {
            do {
                try await ex.run(movie: movie, path: zoomPath, out: out, maxSeconds: secs) { p in
                    Task { @MainActor in self.exportProgress = p }
                }
                say(String(format: "書き出し完了: %.0f 秒", Date().timeIntervalSince(t0)))
                outputs = [out]
            } catch {
                say("書き出し失敗: \(error.localizedDescription)")
            }
            exporting = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    func cancelExport() { exporter?.cancel() }

    /// ゴールとピッチをサーバーのズームの頼みから読む
    func useGeometry(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            let g = try PitchGeometry.load(url)
            geometry = g; g.save()
            say("ゴールとピッチ: \(g.summary)")
        } catch {
            say("ゴールとピッチを読めません: \(error.localizedDescription)")
        }
    }

    /// 前に書き出した検出の結果（-full384.jsonl）から、いまのゴールとピッチで軌道を作り直す（検出し直さない）
    func pathFromDetections(_ result: Result<URL, Error>) {
        guard let url = try? result.get(), !buildingPath else { return }
        buildingPath = true
        let geo = geometry, docs = docs
        say("軌道を作り直し中: \(url.lastPathComponent)（\(geo.summary)）")
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            let t0 = Date()
            do {
                let z = try OnDevicePath.fromFiles(full: url)
                let p = try z.build(geo)
                let name = url.lastPathComponent.replacingOccurrences(of: "-full384.jsonl", with: "")
                    + (geo.isEmpty ? "" : "-geo") + "-path.json"
                let out = docs.appendingPathComponent(name)
                try p.save(out)
                let secs = Date().timeIntervalSince(t0)
                DispatchQueue.main.async {
                    self.zoomPath = p; self.zoomPathName = name; self.outputs = [out]
                    self.say(String(format: "軌道: %d コマ / %.1f 秒", p.count, secs))
                    self.buildingPath = false
                }
            } catch {
                DispatchQueue.main.async { self.say("軌道を作れません: \(error)"); self.buildingPath = false }
            }
        }
    }

    func load(_ item: PhotosPickerItem?) {
        guard let item else { return }
        loading = true
        Task {
            defer { loading = false }
            do {
                movie = try await item.loadTransferable(type: PickedMovie.self)?.url
                if let movie { say("読み込み: \(movie.lastPathComponent)") }
            } catch { say("読み込み失敗: \(error.localizedDescription)") }
        }
    }

    func start() {
        guard let movie, !running else { return }
        running = true; progress = 0; outputs = []
        UIApplication.shared.isIdleTimerDisabled = true
        let r = VideoRunner(); runner = r
        cfg.geometry = geometry
        let cfg = self.cfg, docs = self.docs
        let b = BackgroundRun(); bg = b
        Task { askNotice = await DoneNotice.undecided() }
        if let note = b.begin(units: cfg.units, onExpire: { [weak self] in
            self?.say("システムが裏での実行を止めました（ここまでの結果は残っています）")
            r.cancel()
        }) { say(note) }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let (st, files) = try r.run(url: movie, cfg: cfg, outDir: docs) { st, p in
                    DispatchQueue.main.async { self.stats = st; self.progress = p; b.update(p, frames: st.frames) }
                }
                DispatchQueue.main.async {
                    self.stats = st; self.outputs = files
                    if let pu = files.first(where: { $0.lastPathComponent.hasSuffix("-path.json") }),
                       let p = try? ZoomPath.load(pu) {
                        self.zoomPath = p; self.zoomPathName = pu.lastPathComponent
                        self.say(String(format: "軌道: %d コマ / 追跡 %.1f 秒 + 軌道 %.1f 秒", p.count, st.trackMs / 1000, st.pathMs / 1000))
                    }
                    self.say(String(format: "完了: %d コマ / %.0f 秒 / %.1f fps / 熱 %@→%@", st.frames, st.elapsed, st.fps, st.thermalStart, st.thermalEnd))
                    b.end(success: true)
                    DoneNotice.post(st.finished ? "作成が完了しました（\(movie.lastPathComponent)）"
                                                : "作成が途中で止まりました。ここまでの結果は残っています")
                    self.finish()
                }
            } catch {
                DispatchQueue.main.async { self.say("失敗: \(error.localizedDescription)"); b.end(success: false)
                    DoneNotice.post("作成に失敗しました。アプリを開いて記録を確かめてください"); self.finish() }
            }
        }
    }

    func cancel() { runner?.cancel() }

    func allowNotice() {
        askNotice = false
        Task { await DoneNotice.ask() }
    }

    private func finish() {
        running = false; askNotice = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// モデルだけを空の入力で回し、1 回あたりの時間を測る（動画が無くても測れる）。
    func benchmark() {
        guard !running else { return }
        running = true
        let docs = self.docs
        DispatchQueue.global(qos: .userInitiated).async {
            var rows: [[String: Any]] = []
            let units: [MLComputeUnits] = [.all, .cpuAndNeuralEngine, .cpuAndGPU, .cpuOnly]
            for (name, size) in [("RFDETRNano384", 384), ("RFDETRNano384ANE", 384), ("RFDETRNano768", 768), ("RFDETRNano768ANE", 768)] {
                for u in units {
                    do {
                        let t0 = Date()
                        let d = try RFDetrDetector(name: name, size: size, units: u)
                        let loadMs = Date().timeIntervalSince(t0) * 1000
                        try d.predictOnly()  // 1 回目は準備が入るので数えない
                        let n = 20
                        let t = Date()
                        for _ in 0..<n { try d.predictOnly() }
                        let ms = Date().timeIntervalSince(t) * 1000 / Double(n)
                        rows.append(["model": name, "units": unitsName(u), "load_ms": loadMs, "ms": ms])
                        DispatchQueue.main.async { self.say(String(format: "%@ / %@: %.1f ms（読み込み %.0f ms）", name, unitsName(u), ms, loadMs)) }
                    } catch {
                        DispatchQueue.main.async { self.say("\(name) / \(unitsName(u)): \(error.localizedDescription)") }
                    }
                }
            }
            let url = docs.appendingPathComponent("benchmark-\(Int(Date().timeIntervalSince1970)).json")
            let obj: [String: Any] = ["device": deviceModel(), "os": UIDevice.current.systemVersion,
                                      "thermal": ProcessInfo.processInfo.thermalState.rawValue, "rows": rows]
            try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]).write(to: url)
            DispatchQueue.main.async { self.outputs = [url]; self.running = false }
        }
    }
}

struct ContentView: View {
    @StateObject private var m = LabModel()
    @State private var pick: PhotosPickerItem?
    enum Importing {
        case movie, path, detections, geometry
        var types: [UTType] {
            switch self {
            case .movie: return [.movie]
            case .path, .geometry: return [.json]
            case .detections: return [UTType(filenameExtension: "jsonl") ?? .data, .data, .plainText]
            }
        }
    }
    @AppStorage("onboardingDone") private var onboardingDone = false
    @State private var importKind = Importing.movie
    @State private var showImporter = false
    private func open(_ k: Importing) { importKind = k; showImporter = true }

    var body: some View {
        NavigationStack {
            Form {
                Section("動画") {
                    // .current: 元の形式（HEVC・HDR）のまま受け取る。既定の .automatic だと H.264 などへ変換し直すので非常に遅い
                    PhotosPicker("写真から動画を選ぶ", selection: $pick, matching: .videos, preferredItemEncoding: .current)
                    Button("ファイルから動画を選ぶ") { open(.movie) }
                    if m.loading { ProgressView("読み込み中") }
                    if let u = m.movie { Text(u.lastPathComponent).font(.footnote) }
                }
                Section("設定") {
                    Picker("検出", selection: $m.cfg.mode) {
                        ForEach(RunConfig.Mode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("計算する所", selection: $m.cfg.units) {
                        Text("自動").tag(MLComputeUnits.all)
                        Text("Neural Engine").tag(MLComputeUnits.cpuAndNeuralEngine)
                        Text("GPU").tag(MLComputeUnits.cpuAndGPU)
                        Text("CPU").tag(MLComputeUnits.cpuOnly)
                    }
                    Toggle("Neural Engine 向けのモデル", isOn: $m.cfg.neuralEngineModels)
                    Toggle("ズームの軌道も作る", isOn: $m.cfg.buildPath)
                    Picker("長さ", selection: $m.cfg.maxSeconds) {
                        Text("先頭 10 秒").tag(10.0)
                        Text("先頭 60 秒").tag(60.0)
                        Text("最後まで").tag(0.0)
                    }
                }
                Section {
                    if m.running {
                        ProgressView(value: m.progress)
                        if m.askNotice {
                            Text("通知をOKすると、作成が完了したらお知らせします。").font(.footnote)
                            Button("通知をOKする") { m.allowNotice() }
                        }
                        Button("止める", role: .destructive) { m.cancel() }
                    } else {
                        Button("検出をはじめる") { m.start() }.disabled(m.movie == nil)
                        Button("モデルの速さだけ測る") { m.benchmark() }
                    }
                }
                Section {
                    Button("サーバーのズームの頼み（render_request.json）を読む") { open(.geometry) }
                    Text(m.geometry.summary).font(.footnote).foregroundStyle(.secondary)
                    if m.buildingPath { ProgressView("軌道を作り直し中") } else {
                        Button("検出の結果（-full384.jsonl）から軌道を作り直す") { open(.detections) }
                            .disabled(m.running)
                    }
                } header: { Text("ゴールとピッチ") } footer: {
                    Text("読んだゴールとピッチは覚えておき、検出の後の軌道にも使います。前の検出の結果からも作り直せます（同じ名前の -tiles768.jsonl も読みます）。")
                }
                Section("ズームの書き出し") {
                    Button("軌道ファイル（.json）を選ぶ") { open(.path) }
                    if m.zoomPath != nil { Text(m.zoomPathName).font(.footnote) }
                    Picker("長さ", selection: $m.exportSeconds) {
                        Text("先頭 60 秒").tag(60.0)
                        Text("最後まで").tag(0.0)
                    }
                    if m.exporting {
                        ProgressView(value: m.exportProgress)
                        Button("書き出しを止める", role: .destructive) { m.cancelExport() }
                    } else {
                        Button("ズームの動画を書き出す") { m.exportZoom() }
                            .disabled(m.movie == nil || m.zoomPath == nil || m.running)
                    }
                }
                Section("数字") {
                    LabeledContent("コマ", value: "\(m.stats.frames)")
                    LabeledContent("速さ", value: String(format: "%.1f コマ/秒", m.stats.fps))
                    LabeledContent("全画面 1 回", value: String(format: "%.1f ms", m.stats.fullCalls > 0 ? m.stats.fullMs / Double(m.stats.fullCalls) : 0))
                    LabeledContent("タイル 1 枚", value: String(format: "%.1f ms", m.stats.tileCalls > 0 ? m.stats.tileMs / Double(m.stats.tileCalls) : 0))
                    LabeledContent("読み出し 1 コマ", value: String(format: "%.1f ms", m.stats.frames > 0 ? m.stats.decodeMs / Double(m.stats.frames) : 0))
                    LabeledContent("熱", value: "\(m.stats.thermalStart) → \(m.stats.thermalEnd)")
                }
                if !m.outputs.isEmpty {
                    Section("結果のファイル（ファイル App の ZoomLab にもあります）") {
                        ForEach(m.outputs, id: \.self) { u in
                            ShareLink(item: u) { Label(u.lastPathComponent, systemImage: "square.and.arrow.up") }
                        }
                    }
                }
                Section("記録") {
                    ForEach(Array(m.log.enumerated()), id: \.offset) { Text($0.element).font(.caption) }
                }
            }
            .navigationTitle("ZoomLab")
            .toolbar { Button("使い方") { onboardingDone = false } }
            .onChange(of: pick) { _, new in m.load(new) }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: importKind.types) { r in
                switch importKind {
                case .movie: m.useFile(r)
                case .path: m.usePath(r)
                case .detections: m.pathFromDetections(r)
                case .geometry: m.useGeometry(r)
                }
            }

        }
    }
}
