import Foundation

/// 撮影全体の軌道（vcam/full.py の build_full_path を、試合 1 つ = 動画全体として使う形）。
/// 試合の区切り（笛の音から探す games.py）はまだ移していないので、動画全体を 1 試合として扱う。ゴールとピッチは任意。
public enum FullPath {
    public enum Failure: Error, CustomStringConvertible {
        case tooFewPlayers
        public var description: String { "選手の写りが少なく、選手の大きさの表が作れません（短すぎる・人が少ない映像）" }
    }

    public static let fps = 30000.0 / 1001

    /// → 4K のコマごとの切り出し窓（cx, cy, w。2 桁に丸める。高さ = w * 9/16）
    /// ゴールの箱の大きさ（ゴール口の足元での体の高さに対する倍率。vcam/job.py の GOAL_BOX_W / GOAL_BOX_H）
    static let goalBoxW = 1.5, goalBoxH = 1.65

    /// holdOnExit: ボールが画面の手前・左右の端から出たら、見つかるまで画角を止める（サーバーには無い。Guard を参照）
    /// goals: 試合用ゴールの口のタップ点、pitch: ピッチの多角形（どちらも原本 4K の座標。空・nil なら使わない）
    public static func build(tracks: TrackFrames, ball: [(Double, Double)?], fine: [FineDet],
                             goals: [(Double, Double)] = [], pitch: [(Double, Double)]? = nil,
                             holdOnExit: Bool = false)
        throws -> (cx: [Double], cy: [Double], w: [Double]) {
        guard let st = ScaleTable.table(tracks) else { throw Failure.tooFewPlayers }
        // タップ点（4K）→ (ゴール口の足元 1080 座標, ゴールの箱 4K)（vcam/job.py goals_from_taps）
        let g: [Guard.Goal] = goals.map { t in
            let fx = t.0 / 2, fy = t.1 / 2
            let bh = st.bodyH(fy) * 2
            return ((fx, fy), [t.0 - bh * goalBoxW / 2, t.1 - bh * goalBoxH, t.0 + bh * goalBoxW / 2, t.1])
        }
        let v2 = PathV2.build(tracks, ball, st)
        let r2 = (v2.cx.map(NP.round2), v2.cy.map(NP.round2), v2.w.map(NP.round2))
        let v5 = Guard.apply(cx: r2.0, cy: r2.1, w: r2.2, tracks: tracks, ballObs: ball, fine: fine, scale: st,
                            goals: g, pitch: pitch, holdOnExit: holdOnExit)
        return (v5.cx.map(NP.round2), v5.cy.map(NP.round2), v5.w.map(NP.round2))
    }
}
