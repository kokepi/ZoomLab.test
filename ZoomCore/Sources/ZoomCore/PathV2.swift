import Foundation

/// v2: 選手（とボール）に付く仮想カメラの軌道（vcam/path_v2.py の移植）。
/// 入力は解析 1080p の人物とボール、出力は 4K のコマごとの切り出し窓（丸めない）。
enum PathV2 {
    static let fps = 29.97
    static let k4 = 2.0, lag = 15
    static let depthH = (63.6, 116.8)
    static let spreadK = 2.4, radiusK = 10.0, floorK = 13.0, ballW = 4.0

    static func depthY(_ s: ScaleTable) -> (Double, Double) {
        var best0 = (Double.infinity, 0.0), best1 = (Double.infinity, 0.0)
        for yi in 200..<1080 {
            let y = Double(yi), hy = s.h(y)
            if abs(hy - depthH.0) < best0.0 { best0 = (abs(hy - depthH.0), y) }
            if abs(hy - depthH.1) < best1.0 { best1 = (abs(hy - depthH.1), y) }
        }
        return (best0.1, best1.1)
    }

    struct Pt { let tid: Int; let x: Double; let y: Double; let h: Double }

    static func build(_ tr: TrackFrames, _ ballObs: [(Double, Double)?], _ scale: ScaleTable)
        -> (cx: [Double], cy: [Double], w: [Double]) {
        let depth = depthY(scale)
        let farLine = scale.farLine()
        let n = tr.count
        var frames: [[Pt]] = []
        frames.reserveCapacity(n)
        for i in 0..<n {
            var pts: [Pt] = []
            for k in tr.frame(i) {
                let b = tr.box[k]
                if b[3] < farLine { continue }
                pts.append(Pt(tid: tr.tid[k], x: (b[0] + b[2]) / 2, y: b[3], h: b[3] - b[1]))
            }
            frames.append(pts)
        }
        // track ごと・コマごとの足元の速さ（体高/0.5 秒）。ほぼ動かない長寿命 track はベンチ・観客
        var hist: [Int: [Int: (Double, Double, Double)]] = [:]
        for (i, pts) in frames.enumerated() { for p in pts { hist[p.tid, default: [:]][i] = (p.x, p.y, p.h) } }
        var speed: [Int: [Int: Double]] = [:]
        var staticTracks = Set<Int>()
        for (tid, seq) in hist {
            var vals: [Double] = []
            for (i, v) in seq {
                if let p = seq[i - lag] {
                    let s = hypot(v.0 - p.0, v.1 - p.1) / max(v.2, 1)
                    speed[tid, default: [:]][i] = s
                    vals.append(s)
                }
            }
            if Double(seq.count) > 30 * fps && !vals.isEmpty && NP.percentile(vals, 90) < 0.15 { staticTracks.insert(tid) }
        }

        var tx = [Double](repeating: .nan, count: n), ty = tx, tw = tx
        for (i, pts) in frames.enumerated() {
            var x: [Double] = [], y: [Double] = [], h: [Double] = [], w: [Double] = []
            for p in pts where !staticTracks.contains(p.tid) {
                x.append(p.x); y.append(p.y); h.append(p.h)
                w.append(0.3 + min(speed[p.tid]?[i] ?? 0.0, 1.5))
            }
            if x.isEmpty { continue }
            if ballW > 0, i < ballObs.count, let b = ballObs[i] {
                x.append(b.0); y.append(b.1); h.append(scale.bodyH(b.1)); w.append(ballW)
            }
            // 加重中央値のまわり（奥行きに応じた半径）だけで平均
            let o = x.indices.sorted { x[$0] < x[$1] }
            let wsum = w.reduce(0, +)
            var cum = 0.0, mx = x[o[o.count - 1]]
            for j in o { cum += w[j]; if cum / wsum >= 0.5 { mx = x[j]; break } }
            let my = NP.average(y, w)
            let bh = scale.bodyH(my)
            let m = x.indices.filter { abs(x[$0] - mx) < bh * radiusK }
            let xm = m.map { x[$0] }, wm = m.map { w[$0] }
            let cx = NP.average(xm, wm)
            let sx = sqrt(NP.average(xm.map { ($0 - cx) * ($0 - cx) }, wm))
            tx[i] = cx
            ty[i] = NP.average(m.map { y[$0] - h[$0] * 0.5 }, wm)
            tw[i] = max(spreadK * sx + bh * 4, bh * floorK)
        }
        NP.fillNaN(&tx); NP.fillNaN(&ty); NP.fillNaN(&tw)
        tx = NP.smooth(NP.medianFilter(tx, win: 31), sigmaS: 0.8, fps: fps)
        ty = NP.smooth(NP.medianFilter(ty, win: 31), sigmaS: 1.2, fps: fps)
        tw = NP.smooth(NP.medianFilter(tw, win: 61), sigmaS: 2.0, fps: fps)

        var CX = [Double](repeating: 0, count: n), CY = CX, W = CX
        for i in 0..<n {
            let dep = NP.clip((ty[i] - depth.0) / (depth.1 - depth.0), 0, 1)
            W[i] = NP.clip(tw[i] * k4, 1536 + (1920 - 1536) * dep, 3840)
            let H = W[i] * 9 / 16
            CX[i] = NP.clip(tx[i] * k4, W[i] / 2, 3840 - W[i] / 2)
            CY[i] = NP.clip(ty[i] * k4, H / 2, 2160 - H / 2)
        }
        return (CX, CY, W)
    }
}
