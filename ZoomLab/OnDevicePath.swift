import Foundation
import ZoomCore

/// 検出しながら、サーバーの解析と vcam と同じ手順でズームの軌道を作る（ZoomCore。サーバーと同じ結果になることは
/// ZoomCore/Tests が確かめている）。
///
/// - 全画面の検出は 720p（サーバーの preview と同じ大きさ）に縮めて追跡に渡す。追跡の結果は 1080p の座標（× 1.5）
/// - タイルのボールは原本 4K の座標で細かい検出として渡す
/// - 軌道は原本 4K の座標（src = 3840×2160）。原本が 4K でなくても書き出し側が縮める
/// - 試合の区切り（笛の音）はまだ移していないので、動画全体を 1 試合として扱う
/// - ゴールとピッチはサーバーのズームの頼み（render_request.json）から読む
/// - サーバーと違い、ボールが手前・左右の端から出たら見つかるまで画角を止める（holdOnExit）
final class OnDevicePath {
    private let toPreview: Double      // 検出の座標 → 720p
    private let to4K: Double           // 検出の座標 → 4K
    private let fps: Double
    private let tracker: Tracker
    private var fine: [FineDet] = []

    init(width: Int, fps: Double) {
        toPreview = 1280.0 / Double(width)
        to4K = 3840.0 / Double(width)
        self.fps = fps
        tracker = Tracker(videoHeight: 720, fps: fps, scale: 1.5)
    }

    /// 全画面の検出（毎コマ）
    func addFull(_ ds: [Det]) {
        let k = toPreview
        tracker.update(ds.map {
            ZoomCore.Det(x1: Double($0.x0) * k, y1: Double($0.y0) * k, x2: Double($0.x1) * k, y2: Double($0.y1) * k,
                         score: Double($0.score), isBall: $0.label != "person")
        })
    }

    /// タイルのボール（10 コマおき）
    func addTiles(frame: Int, _ ds: [Det]) {
        let k = to4K
        fine.append((frame: frame, dets: ds.filter { $0.label != "person" }.map {
            [Double($0.x0) * k, Double($0.y0) * k, Double($0.x1) * k, Double($0.y1) * k, Double($0.score)]
        }))
    }

    var frames: Int { tracker.frames.count }

    func build(_ geo: PitchGeometry) throws -> ZoomPath {
        let p = try FullPath.build(tracks: tracker.frames, ball: tracker.ball, fine: fine,
                                   goals: geo.goals.map { ($0[0], $0[1]) },
                                   pitch: geo.pitch.count >= 3 ? geo.pitch.map { ($0[0], $0[1]) } : nil,
                                   holdOnExit: true)
        return ZoomPath(fps: fps, src: [3840, 2160], cx: p.cx, cy: p.cy, w: p.w)
    }

    /// 前に書き出した検出の結果（-full384.jsonl と、同じ名前の -tiles768.jsonl があればそれも）から作り直す
    static func fromFiles(full: URL) throws -> OnDevicePath {
        let text = try String(contentsOf: full, encoding: .utf8)
        var lines = text.split(separator: "\n")
        guard let head = lines.first,
              let h = try JSONSerialization.jsonObject(with: Data(head.utf8)) as? [String: Any],
              let input = h["input"] as? [String: Any],
              let width = input["width"] as? Int, let fps = input["fps"] as? Double else {
            throw NSError(domain: "ZoomLab", code: 30, userInfo: [NSLocalizedDescriptionKey: "raw_detections/v1 の見出しがありません"])
        }
        lines.removeFirst()
        let z = OnDevicePath(width: width, fps: fps)
        for l in lines { z.addFull(try dets(l).1) }
        let tiles = full.deletingLastPathComponent().appendingPathComponent(
            full.lastPathComponent.replacingOccurrences(of: "-full384.jsonl", with: "-tiles768.jsonl"))
        if tiles != full, let t = try? String(contentsOf: tiles, encoding: .utf8) {
            for l in t.split(separator: "\n").dropFirst() {
                let (i, ds) = try dets(l)
                z.addTiles(frame: i, ds)
            }
        }
        return z
    }

    private static func dets(_ line: Substring) throws -> (Int, [Det]) {
        let row = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
        let ds = (row["detections"] as? [[String: Any]] ?? []).map { d -> Det in
            let b = (d["bbox"] as! [NSNumber]).map(\.floatValue)
            return Det(label: d["label"] as! String, score: (d["score"] as! NSNumber).floatValue,
                       x0: b[0], y0: b[1], x1: b[2], y1: b[3])
        }
        return (row["frame_index"] as? Int ?? 0, ds)
    }
}
