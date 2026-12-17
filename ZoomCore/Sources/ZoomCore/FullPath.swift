import Foundation

/// 撮影全体の軌道（vcam/full.py の build_full_path を、試合 1 つ = 動画全体として使う形）。
/// 試合の区切り（笛の音から探す games.py）はまだ移していないので、動画全体を 1 試合として扱う。
public enum FullPath {
    public enum Failure: Error, CustomStringConvertible {
        case tooFewPlayers
        public var description: String { "選手の写りが少なく、選手の大きさの表が作れません（短すぎる・人が少ない映像）" }
    }

    public static let fps = 30000.0 / 1001

    /// → 4K のコマごとの切り出し窓（cx, cy, w。2 桁に丸める。高さ = w * 9/16）
    public static func build(tracks: TrackFrames, ball: [(Double, Double)?], fine: [FineDet])
        throws -> (cx: [Double], cy: [Double], w: [Double]) {
        guard let st = ScaleTable.table(tracks) else { throw Failure.tooFewPlayers }
        let v2 = PathV2.build(tracks, ball, st)
        let r2 = (v2.cx.map(NP.round2), v2.cy.map(NP.round2), v2.w.map(NP.round2))
        let v5 = Guard.apply(cx: r2.0, cy: r2.1, w: r2.2, tracks: tracks, ballObs: ball, fine: fine, scale: st)
        return (v5.cx.map(NP.round2), v5.cy.map(NP.round2), v5.w.map(NP.round2))
    }
}
