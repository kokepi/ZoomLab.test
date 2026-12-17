import Foundation

/// その試合で写った選手の大きさの表 h(y)（vcam/scale.py の移植）。座標は解析の 1080p。
public struct ScaleTable: Sendable {
    static let fps = 30000.0 / 1001
    static let bottomCutY = 1075.0, binPx = 20.0, binMinPoints = 200, lag = 15
    static let staticMinS = 30.0, staticSpeed = 0.15, hMin = 12.0

    public let far: Double
    public let bx: [Double]
    public let by: [Double]
    let k0: Double, k1: Double

    init(far: Double, bx: [Double], by: [Double]) {
        self.far = far; self.bx = bx; self.by = by
        k0 = (by[1] - by[0]) / (bx[1] - bx[0])
        k1 = (by[by.count - 1] - by[by.count - 2]) / (bx[bx.count - 1] - bx[bx.count - 2])
    }

    /// 足元 y → 体の高さ px
    public func h(_ y: Double) -> Double {
        var v = NP.interp(y, bx, by)
        if y < bx[0] { v = by[0] + k0 * (y - bx[0]) }
        if y > bx[bx.count - 1] { v = by[by.count - 1] + k1 * (y - bx[bx.count - 1]) }
        return max(Self.hMin, v)
    }

    /// 奥の線 = 足元の 1 パーセンタイル − 体高 0.5 人分
    public func farLine() -> Double { far - 0.5 * h(far) }

    /// 軌道が使う体高（30px を下限にする）
    public func bodyH(_ y: Double) -> Double { max(30.0, h(y)) }

    /// 選手の写りが少なく、表の段が 2 つできないときは nil（サーバーはここで落ちる）
    public static func table(_ tr: TrackFrames, farQ: Double = 1.0) -> ScaleTable? {
        // tid → [(コマ, x, y, h)]（コマの順）
        var hist: [Int: [Int: (Double, Double, Double)]] = [:]
        var order: [Int] = []
        for i in 0..<tr.count {
            for k in tr.frame(i) {
                let b = tr.box[k]
                if b[3] >= bottomCutY { continue }
                if hist[tr.tid[k]] == nil { hist[tr.tid[k]] = [:]; order.append(tr.tid[k]) }
                hist[tr.tid[k]]![i] = ((b[0] + b[2]) / 2, b[3], b[3] - b[1])
            }
        }
        var ys: [Double] = [], hs: [Double] = []
        for t in order {
            let seq = hist[t]!
            var sp: [Double] = []
            for (i, v) in seq {
                if let p = seq[i - lag] { sp.append(hypot(v.0 - p.0, v.1 - p.1) / max(v.2, 1)) }
            }
            if Double(seq.count) > staticMinS * fps && !sp.isEmpty && NP.percentile(sp, 90) < staticSpeed { continue }
            for v in seq.values { ys.append(v.1); hs.append(v.2) }
        }
        let far0 = ys.filter { $0 > 250 }
        if far0.isEmpty { return nil }
        let far = NP.percentile(far0, farQ)
        var bx: [Double] = [], by: [Double] = []
        let nb = Int(((1080 - far) / binPx).rounded(.up))   // np.arange(far, 1080, 20)
        for kb in 0..<max(0, nb) {
            let b0 = far + Double(kb) * binPx
            var sel: [Double] = []
            for (k, y) in ys.enumerated() where y >= b0 && y < b0 + binPx { sel.append(hs[k]) }
            if sel.count >= binMinPoints {
                bx.append(b0 + binPx / 2)
                by.append(NP.percentile(sel, 75))
            }
        }
        for k in by.indices.dropFirst() { by[k] = max(by[k], by[k - 1]) }
        if bx.count < 2 { return nil }
        return ScaleTable(far: far, bx: bx, by: by)
    }
}
