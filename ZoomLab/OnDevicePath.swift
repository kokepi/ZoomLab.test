import Foundation
import ZoomCore

/// 検出しながら、サーバーの解析と vcam と同じ手順でズームの軌道を作る（ZoomCore。サーバーと同じ結果になることは
/// ZoomCore/Tests が確かめている）。
///
/// - 全画面の検出は 720p（サーバーの preview と同じ大きさ）に縮めて追跡に渡す。追跡の結果は 1080p の座標（× 1.5）
/// - タイルのボールは原本 4K の座標で細かい検出として渡す
/// - 軌道は原本 4K の座標（src = 3840×2160）。原本が 4K でなくても書き出し側が縮める
/// - 試合の区切り（笛の音）はまだ移していないので、動画全体を 1 試合として扱う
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

    func build() throws -> ZoomPath {
        let p = try FullPath.build(tracks: tracker.frames, ball: tracker.ball, fine: fine)
        return ZoomPath(fps: fps, src: [3840, 2160], cx: p.cx, cy: p.cy, w: p.w)
    }
}
