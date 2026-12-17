import Foundation

/// numpy と同じ答えを返す小さな道具（軌道の計算を Python と揃えるため）。
enum NP {
    /// np.percentile（線形補間、既定の method="linear"）
    static func percentile(_ a: [Double], _ q: Double) -> Double {
        precondition(!a.isEmpty)
        let s = a.sorted()
        let pos = (q / 100) * Double(s.count - 1)
        let lo = Int(pos.rounded(.down)), hi = min(lo + 1, s.count - 1)
        let f = pos - Double(lo)
        return s[lo] + (s[hi] - s[lo]) * f
    }

    static func median(_ a: [Double]) -> Double { percentile(a, 50) }

    /// np.interp（範囲の外は端の値）
    static func interp(_ x: Double, _ xp: [Double], _ fp: [Double]) -> Double {
        if x <= xp[0] { return fp[0] }
        if x >= xp[xp.count - 1] { return fp[fp.count - 1] }
        var lo = 0, hi = xp.count - 1
        while hi - lo > 1 {
            let m = (lo + hi) / 2
            if xp[m] <= x { lo = m } else { hi = m }
        }
        let t = (x - xp[lo]) / (xp[hi] - xp[lo])
        return fp[lo] + (fp[hi] - fp[lo]) * t
    }

    /// np.round(a, 2)（偶数への丸め）
    static func round2(_ v: Double) -> Double { (v * 100).rounded(.toNearestOrEven) / 100 }

    static func clip(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(max(v, lo), hi) }

    /// 端の値で延ばしたガウスの平滑化（np.convolve(np.pad(a, r, "edge"), k, "valid")）
    static func smooth(_ a: [Double], sigmaS: Double, fps: Double) -> [Double] {
        let s = sigmaS * fps
        let r = Int(3 * s)
        var k = (-r...r).map { exp(-0.5 * pow(Double($0) / s, 2)) }
        let sum = k.reduce(0, +)
        k = k.map { $0 / sum }
        let n = a.count
        var out = [Double](repeating: 0, count: n)
        for i in 0..<n {
            var acc = 0.0
            for j in 0..<(2 * r + 1) {
                let idx = min(max(i + j - r, 0), n - 1)
                acc += a[idx] * k[2 * r - j]
            }
            out[i] = acc
        }
        return out
    }

    /// 端の値で延ばした移動中央値（win は奇数）
    static func medianFilter(_ a: [Double], win: Int) -> [Double] {
        let r = win / 2, n = a.count
        var out = [Double](repeating: 0, count: n)
        var buf = [Double](repeating: 0, count: win)
        for i in 0..<n {
            for j in 0..<win { buf[j] = a[min(max(i + j - r, 0), n - 1)] }
            buf.sort()
            out[i] = buf[r]
        }
        return out
    }

    /// NaN のところを前後の値で直線補間する（範囲の外は端の値）
    static func fillNaN(_ a: inout [Double]) {
        var xp: [Double] = [], fp: [Double] = []
        for (i, v) in a.enumerated() where !v.isNaN { xp.append(Double(i)); fp.append(v) }
        guard !xp.isEmpty else { return }
        for i in a.indices where a[i].isNaN { a[i] = interp(Double(i), xp, fp) }
    }

    static func average(_ v: [Double], _ w: [Double]) -> Double {
        var s = 0.0, ws = 0.0
        for i in v.indices { s += v[i] * w[i]; ws += w[i] }
        return s / ws
    }
}
