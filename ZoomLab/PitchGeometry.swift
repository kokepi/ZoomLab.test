import AVFoundation
import SwiftUI

/// 試合用ゴールの口（2 つまで）とピッチの多角形。座標は原本 4K（サーバーのズームの頼み方と同じ）。
/// 同じ場所から撮るなら使い回せるので、最後に決めたものを覚えておく。
struct PitchGeometry: Codable, Equatable {
    var goals: [[Double]] = []
    var pitch: [[Double]] = []

    var isEmpty: Bool { goals.isEmpty && pitch.count < 3 }
    var summary: String { "ゴール \(goals.count) / ピッチの角 \(pitch.count)" }

    private static let key = "pitchGeometry"
    static func saved() -> PitchGeometry {
        guard let d = UserDefaults.standard.data(forKey: key), let g = try? JSONDecoder().decode(PitchGeometry.self, from: d) else { return PitchGeometry() }
        return g
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}

/// 動画の 1 コマの上で、ゴールの口とピッチの角をタップして決める。
struct GeometryEditor: View {
    let movie: URL
    @Binding var geometry: PitchGeometry
    @Environment(\.dismiss) private var dismiss
    enum Mode: String, CaseIterable, Identifiable {
        case goal = "ゴールの口", pitch = "ピッチの角"
        var id: String { rawValue }
    }
    @State private var mode = Mode.goal
    @State private var image: UIImage?
    @State private var at = 30.0
    @State private var duration = 60.0
    @State private var draft = PitchGeometry()

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("指定するもの", selection: $mode) { ForEach(Mode.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                Text(mode == .goal
                     ? "ゴールの口（ゴールラインの真ん中の地面）を 2 つまでタップ"
                     : "ピッチの線の角を順にタップ（画面の端にかかる所は端をタップ）")
                    .font(.footnote).foregroundStyle(.secondary)
                if let image {
                    ZStack {
                        Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                            .overlay { GeometryReader { g in marks(size: g.size).frame(width: g.size.width, height: g.size.height).contentShape(Rectangle())
                                .onTapGesture(coordinateSpace: .local) { tap($0, in: g.size) } } }
                    }
                } else {
                    ProgressView("コマを読み込み中").frame(height: 220)
                }
                Slider(value: $at, in: 0...max(1, duration), step: 1) { Text("時刻") } onEditingChanged: { if !$0 { load() } }
                Text(String(format: "%.0f 秒のコマ", at)).font(.caption)
                HStack {
                    Button("ひとつ戻す") {
                        if mode == .goal { _ = draft.goals.popLast() } else { _ = draft.pitch.popLast() }
                    }
                    Spacer()
                    Button("全部消す", role: .destructive) { draft = PitchGeometry() }
                }
                Spacer()
            }
            .padding()
            .navigationTitle("ゴールとピッチ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("やめる") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("決める") { geometry = draft; draft.save(); dismiss() }
                }
            }
            .task {
                draft = geometry
                let asset = AVURLAsset(url: movie)
                if let d = try? await asset.load(.duration) { duration = d.seconds; at = min(at, d.seconds / 2) }
                load()
            }
        }
    }

    /// 4K の座標 ↔ 表示の座標
    private func k(_ size: CGSize) -> Double { 3840 / Double(size.width) }

    private func tap(_ p: CGPoint, in size: CGSize) {
        var x = Double(p.x) * k(size), y = Double(p.y) * k(size)
        if mode == .goal {
            if draft.goals.count >= 2 { draft.goals.removeFirst() }
            draft.goals.append([x.rounded(), y.rounded()])
        } else {
            // 画面の端の近く（2% 以内）は端そのものにする（端に沿う辺は線として扱わない）
            if x < 77 { x = 0 } else if x > 3840 - 77 { x = 3840 }
            if y < 43 { y = 0 } else if y > 2160 - 43 { y = 2160 }
            draft.pitch.append([x.rounded(), y.rounded()])
        }
    }

    private func marks(size: CGSize) -> some View {
        let s = 1 / k(size)
        return ZStack {
            Path { path in
                let pts = draft.pitch.map { CGPoint(x: $0[0] * s, y: $0[1] * s) }
                guard let f = pts.first else { return }
                path.move(to: f)
                pts.dropFirst().forEach { path.addLine(to: $0) }
                if pts.count >= 3 { path.closeSubpath() }
            }
            .stroke(.yellow, lineWidth: 2)
            ForEach(Array(draft.pitch.enumerated()), id: \.offset) { _, p in
                Circle().fill(.yellow).frame(width: 8, height: 8).position(x: p[0] * s, y: p[1] * s)
            }
            ForEach(Array(draft.goals.enumerated()), id: \.offset) { _, p in
                Circle().stroke(.red, lineWidth: 3).frame(width: 18, height: 18).position(x: p[0] * s, y: p[1] * s)
            }
        }
    }

    private func load() {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1920, height: 1080)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        let t = CMTime(seconds: at, preferredTimescale: 600)
        Task {
            if let cg = try? await gen.image(at: t).image { image = UIImage(cgImage: cg) }
        }
    }
}
