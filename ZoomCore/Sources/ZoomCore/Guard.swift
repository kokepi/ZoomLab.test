import Foundation

/// 細かい検出（奥の帯のタイル）1 コマ分 = (コマ番号, [[x1, y1, x2, y2, conf]]、4K 座標)
public typealias FineDet = (frame: Int, dets: [[Double]])

/// v5: v2 の軌道に「必ず枠に入れる範囲」を足す（vcam/guard.py の移植）。
/// 2026-10-27 に承認された設定（APPROVED_2026_10_27）。試合用ゴール（goals）とピッチの多角形（pitch）は引数で受け取る。
enum Guard {
    /// 試合用ゴール = (ゴール口の足元 x, y 1080 座標, ゴールの箱 x1, y1, x2, y2 4K 座標)
    typealias Goal = (foot: (Double, Double), box: [Double])
    static let goalRadiusM = 8.0, goalMinPlayers = 3, goalHoldS = 2.0, goalBallGate = 12.0
    static let fps = 29.97
    static let yh = 254.0, hc = 4.4, f = 700.0, cx0 = 960.0
    static let fineConf = 0.3, fineLowConf = 0.2, fineMinY4K = 660.0
    static let maxBallSpeed = 35.0, interpS = 1.0, spotPx = 12.0
    static let ballBackS = 0.3, ballAheadS = 2.0
    static let lookS = 0.5, margin = 1.06, smoothS = 1.0, wMin = 1536.0
    // APPROVED_2026_10_27
    static let staticS = 10.0, staticSpotS = 120.0, flight = 3.0, flightMaxS = 3.0
    static let lost = 3.0, lostPct = 0.0, lostMaxS = 3.0

    static func ground(_ x: Double, _ y: Double) -> (Double, Double) {
        let z = f * hc / max(y - yh, 5.0)
        return ((x - cx0) * z / f, z)
    }

    static func gdist(_ a: (Double, Double), _ b: (Double, Double)) -> Double {
        let ga = ground(a.0, a.1), gb = ground(b.0, b.1)
        return hypot(ga.0 - gb.0, ga.1 - gb.1)
    }

    /// 落下点の候補がピッチの内側（線から体 0.5 人分以上内）か。画面の端に沿う辺は線ではないので距離を測らない
    static func insidePitch(_ q: (Double, Double), _ pitch: [(Double, Double)]?, _ scale: ScaleTable) -> Bool {
        guard let pitch else { return true }
        let x = q.0 * 2, y = q.1 * 2
        let m = scale.bodyH(q.1) * 2 * 0.5
        var inside = false
        var j = pitch.count - 1
        for k in pitch.indices {
            let (xi, yi) = pitch[k], (xj, yj) = pitch[j]
            if (yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi { inside.toggle() }
            j = k
        }
        if !inside { return false }
        for k in pitch.indices {
            let (x1, y1) = pitch[(k - 1 + pitch.count) % pitch.count], (x2, y2) = pitch[k]
            let t = max(0.0, min(1.0, ((x - x1) * (x2 - x1) + (y - y1) * (y2 - y1)) / max((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1), 1e-9)))
            let onEdge = (x2 == 0 || x2 == 3840) && (x1 == 0 || x1 == 3840)
            if hypot(x - (x1 + t * (x2 - x1)), y - (y1 + t * (y2 - y1))) < m && !onEdge && !(y1 == 2160 && y2 == 2160) {
                return false
            }
        }
        return true
    }

    static func apply(cx: [Double], cy: [Double], w: [Double], tracks tr: TrackFrames,
                      ballObs: [(Double, Double)?], fine: [FineDet], scale: ScaleTable,
                      goals: [Goal] = [], pitch: [(Double, Double)]? = nil, holdOnExit: Bool = false)
        -> (cx: [Double], cy: [Double], w: [Double]) {
        let n = cx.count
        let farLine = scale.farLine()

        // ---- ボールの観測（1080 座標）
        var obs: [Int: [(Double, Double)]] = [:]
        var low: [Int: [(Double, Double)]] = [:]
        for (i, q) in ballObs.enumerated() { if let q { obs[i, default: []].append(q) } }
        for (fi, dets) in fine {
            for d in dets {
                let yc = (d[1] + d[3]) / 2
                if d[4] >= fineConf && yc > fineMinY4K {
                    obs[fi, default: []].append(((d[0] + d[2]) / 4, yc / 2))
                } else if d[4] >= fineLowConf && yc > fineMinY4K {
                    low[fi, default: []].append(((d[0] + d[2]) / 4, yc / 2))
                }
            }
        }

        // 止まったままのボール: 同じ場所に staticS 秒以上、ほぼ切れ目なく見え続けたもの
        var flat: [(Double, Double, Double)] = []
        for i in obs.keys.sorted() { for q in obs[i]! { flat.append((Double(i), q.0, q.1)) } }
        if staticS > 0 && !flat.isEmpty {
            let half = staticS / 2 * fps
            let fis = flat.map(\.0)
            func lowerBound(_ v: Double) -> Int {
                var lo = 0, hi = fis.count
                while lo < hi { let m = (lo + hi) / 2; if fis[m] < v { lo = m + 1 } else { hi = m } }
                return lo
            }
            struct Key: Hashable { let i: Int; let x: Double; let y: Double }
            var stat = Set<Key>()
            for (i, x, y) in flat {
                let lo = lowerBound(i - half), hi = lowerBound(i + half)
                var mn = Double.infinity, mx = -Double.infinity
                var secs = Set<Int>()
                for k in lo..<hi {
                    let p = flat[k]
                    if hypot(p.1 - x, p.2 - y) < spotPx {
                        mn = min(mn, p.0); mx = max(mx, p.0); secs.insert(Int(p.0 / fps))
                    }
                }
                let span = (mx - mn) / fps
                if span >= staticS * 0.8 && Double(secs.count) >= 0.7 * (span + 1) {
                    stat.insert(Key(i: Int(i), x: NP.round2(x), y: NP.round2(y)))
                }
            }
            if !stat.isEmpty {
                for (i, qs) in obs {
                    let k = qs.filter { !stat.contains(Key(i: i, x: NP.round2($0.0), y: NP.round2($0.1))) }
                    obs[i] = k.isEmpty ? nil : k
                }
            }
        }

        // 試合を通して同じ場所に置かれたボール
        var spots: [(Double, Double)] = []
        if staticSpotS > 0 && !obs.isEmpty {
            var pts: [(Double, Double, Double)] = []
            for d in [obs, low] { for i in d.keys.sorted() { for q in d[i]! { pts.append((Double(i), q.0, q.1)) } } }
            struct Cell: Hashable { let x: Int; let y: Int }
            var cell: [Cell: Set<Int>] = [:]
            var cellOrder: [Cell] = []
            for (i, x, y) in pts {
                let c = Cell(x: Int((x / spotPx).rounded(.down)), y: Int((y / spotPx).rounded(.down)))
                if cell[c] == nil { cellOrder.append(c) }
                cell[c, default: []].insert(Int(i / fps))
            }
            for c in cellOrder {
                var tot = Set<Int>()
                for a in -1...1 { for b in -1...1 { tot.formUnion(cell[Cell(x: c.x + a, y: c.y + b)] ?? []) } }
                if Double(tot.count) >= staticSpotS {
                    let near = pts.filter { abs(($0.1 / spotPx).rounded(.down) - Double(c.x)) <= 1
                        && abs(($0.2 / spotPx).rounded(.down) - Double(c.y)) <= 1 }
                    spots.append((NP.median(near.map(\.1)), NP.median(near.map(\.2))))
                }
            }
            func farFromSpots(_ q: (Double, Double)) -> Bool { spots.allSatisfy { hypot(q.0 - $0.0, q.1 - $0.1) >= spotPx } }
            for (i, qs) in obs { let k = qs.filter(farFromSpots); obs[i] = k.isEmpty ? nil : k }
            for (i, qs) in low { low[i] = qs.filter(farFromSpots) }
        }

        // ---- 1 コマ 1 個に絞る（ピッチ上で 35m/秒を超える飛び方は捨てる）
        var bx = [Double](repeating: .nan, count: n), by = bx
        var last: (Int, (Double, Double))?
        for i in obs.keys.sorted() {
            if i >= n { continue }
            let cands = obs[i]!
            var q = cands[0]
            if let l = last {
                let dt = max(Double(i - l.0) / fps, 1 / fps)
                // 一番近い候補（同じ距離なら先の候補。Python の sorted は安定）
                var best = 0, bd = gdist(cands[0], l.1)
                for k in 1..<cands.count { let d = gdist(cands[k], l.1); if d < bd { bd = d; best = k } }
                q = cands[best]
                if dt < 1.0 && bd / dt > maxBallSpeed { continue }
            }
            bx[i] = q.0; by[i] = q.1
            last = (i, q)
        }
        func okIdx() -> [Int] { (0..<n).filter { !bx[$0].isNaN } }
        var ok = okIdx()

        // flight: 速いボールの直後の欠けは、また見えた位置までつなぐ
        let look = Int(lookS * fps)
        let flightMax = flightMaxS * fps
        func fastBefore(_ a: Int, _ ok: [Int]) -> Bool {
            // ok のうち [a - look, a) にある最初のもの
            guard let j = ok.first(where: { $0 >= a - look && $0 < a }) else { return false }
            let v = hypot(bx[a] - bx[j], by[a] - by[j]) / max(Double(a - j) / fps, 1 / fps)
            return v / scale.bodyH(by[a]) >= flight
        }
        func flightGap(_ a: Int, _ b: Int, _ ok: [Int]) -> Bool {
            b - a > Int(interpS * fps) && (flightMax <= 0 || Double(b - a) <= flightMax) && fastBefore(a, ok)
        }
        if flight > 0 {
            for (a, b) in zip(ok.dropLast(), ok.dropFirst()) where flightGap(a, b, ok) {
                for c in (a + 1)..<b {
                    let qs = (low[c] ?? []).filter { q in insidePitch(q, pitch, scale)
                        && spots.allSatisfy { hypot(q.0 - $0.0, q.1 - $0.1) >= spotPx } }
                    if !qs.isEmpty {
                        let q = qs.min { hypot($0.0 - bx[a], $0.1 - by[a]) < hypot($1.0 - bx[a], $1.1 - by[a]) }!
                        bx[c] = q.0; by[c] = q.1
                        break
                    }
                }
            }
            ok = okIdx()
        }
        for (a, b) in zip(ok.dropLast(), ok.dropFirst()) {
            if flightGap(a, b, ok) {
            } else if !(1 < b - a && b - a <= Int(interpS * fps)) {
                continue
            }
            if b - a > 1 {
                for c in (a + 1)..<b {
                    let t = Double(c - a) / Double(b - a)
                    bx[c] = bx[a] + (bx[b] - bx[a]) * t
                    by[c] = by[a] + (by[b] - by[a]) * t
                }
            }
        }

        // ---- 入れるべき範囲（4K、L T R B）
        var req = [[Double]](repeating: [.nan, .nan, .nan, .nan], count: n)
        func merge(_ i: Int, _ r: [Double]) {
            if req[i][0].isNaN { req[i] = r; return }
            req[i] = [min(req[i][0], r[0]), min(req[i][1], r[1]), max(req[i][2], r[2]), max(req[i][3], r[3])]
        }
        // (a) ボール: いま〜2 秒先（と 0.3 秒前）にボールが通る範囲
        let back = Int(ballBackS * fps), ahead = Int(ballAheadS * fps)
        let known = (0..<n).map { !bx[$0].isNaN }
        let pad = (0..<n).map { known[$0] ? scale.bodyH(by[$0]) * 2 : 0 }
        for i in 0..<n {
            var r = [Double.infinity, .infinity, -Double.infinity, -Double.infinity]
            var any = false
            for j in max(0, i - back)..<min(n, i + ahead + 1) where known[j] {
                any = true
                r[0] = min(r[0], bx[j] * 2 - pad[j]); r[1] = min(r[1], by[j] * 2 - pad[j] * 1.5)
                r[2] = max(r[2], bx[j] * 2 + pad[j]); r[3] = max(r[3], by[j] * 2 + pad[j] * 0.5)
            }
            if any { merge(i, r) }
        }

        // (b) ゴール前: 試合用ゴールから 8m 以内に 3 人以上いたら、ゴール口とその周りの選手。
        // ボールが見えていて（いま〜2 秒先・0.3 秒前）、そのどれもゴールから 12m より遠いときはかけない
        if !goals.isEmpty {
            var greq = [[Double]](repeating: [.nan, .nan, .nan, .nan], count: n)
            let bg = (0..<n).map { known[$0] ? ground(bx[$0], by[$0]) : (0, 0) }
            let G = goals.map { ground($0.foot.0, $0.foot.1) }
            for i in 0..<tr.count {
                var pts: [[Double]] = [], pg: [(Double, Double)] = []
                for k in tr.frame(i) where tr.box[k][3] > farLine {
                    let b = tr.box[k]
                    pts.append(b); pg.append(ground((b[0] + b[2]) / 2, b[3]))
                }
                for (gi, goal) in goals.enumerated() {
                    let g = G[gi]
                    if goalBallGate > 0 {
                        var any = false, md = Double.infinity
                        for j in max(0, i - back)..<min(n, i + ahead + 1) where known[j] {
                            any = true; md = min(md, hypot(bg[j].0 - g.0, bg[j].1 - g.1))
                        }
                        if any && md > goalBallGate { continue }
                    }
                    var near: [[Double]] = []
                    for (k, p) in pg.enumerated() where hypot(p.0 - g.0, p.1 - g.1) < goalRadiusM { near.append(pts[k]) }
                    if near.count < goalMinPlayers { continue }
                    var xs = [goal.box[0], goal.box[2]], ys = [goal.box[1], goal.box[3]]
                    for b in near { xs += [b[0] * 2, b[2] * 2]; ys += [b[1] * 2, b[3] * 2] }
                    let r = [xs.min()!, ys.min()!, xs.max()!, ys.max()!]
                    if i >= n { continue }
                    greq[i] = greq[i][0].isNaN ? r
                        : [min(greq[i][0], r[0]), min(greq[i][1], r[1]), max(greq[i][2], r[2]), max(greq[i][3], r[3])]
                }
            }
            let hold = Int(goalHoldS * fps)
            for i in 0..<n {
                var r = [Double.infinity, .infinity, -Double.infinity, -Double.infinity]
                var any = false
                for j in max(0, i - hold)..<min(n, i + hold + 1) where !greq[j][0].isNaN {
                    any = true
                    r = [min(r[0], greq[j][0]), min(r[1], greq[j][1]), max(r[2], greq[j][2]), max(r[3], greq[j][3])]
                }
                if any { merge(i, r) }
            }
        }

        // (c) 見失ったら引く
        if lost > 0 {
            let lostMax = lostMaxS * fps
            var i = 1
            while i < n {
                if known[i] || !known[i - 1] { i += 1; continue }
                let a = i
                var b = a
                while b < n && !known[b] { b += 1 }
                if let j0 = (max(0, a - 1 - look)..<max(0, a - 1)).first(where: { known[$0] }) {
                    let j1 = a - 1
                    let v = hypot(bx[j1] - bx[j0], by[j1] - by[j0]) / (Double(j1 - j0) / fps) / scale.bodyH(by[j1])
                    if v >= lost {
                        let lx = bx[j1] * 2, ly = by[j1] * 2
                        let lp = scale.bodyH(by[j1]) * 2
                        let end = min(b, tr.count, lostMax > 0 ? a + Int(lostMax) : n)
                        if a < end {
                            for f in a..<end {
                                var xs: [Double] = [], ys: [Double] = []
                                var x2s: [Double] = [], y2s: [Double] = []
                                for k in tr.frame(f) where tr.box[k][3] > farLine {
                                    let bb = tr.box[k]
                                    xs.append(bb[0] * 2); x2s.append(bb[2] * 2); ys.append(bb[1] * 2); y2s.append(bb[3] * 2)
                                }
                                xs += x2s; ys += y2s
                                var r = [lx - lp, ly - lp * 1.5, lx + lp, ly + lp * 0.5]
                                if lostPct < 0 {
                                    r = [0, farLine * 2 - lp, 3840, 2160]
                                } else if xs.count >= 4 {
                                    r = [min(r[0], NP.percentile(xs, lostPct)), min(r[1], NP.percentile(ys, lostPct)),
                                         max(r[2], NP.percentile(xs, 100 - lostPct)), max(r[3], NP.percentile(ys, 100 - lostPct))]
                                }
                                merge(f, r)
                            }
                        }
                    }
                }
                i = b
            }
        }

        // ---- v2 の軌道を、はみ出しそうなときだけ動かす
        var W = w, CX = cx, CY = cy
        for i in 0..<n where !req[i][0].isNaN {
            let L = NP.clip(req[i][0], 0, 3840), T = NP.clip(req[i][1], 0, 2160)
            let R = NP.clip(req[i][2], 0, 3840), B = NP.clip(req[i][3], 0, 2160)
            let need = max((R - L) * margin, (B - T) * margin * 16 / 9)
            W[i] = min(3840, max(W[i], need))
            let H = W[i] * 9 / 16
            CX[i] = min(max(CX[i], R - W[i] / 2 + (W[i] - (R - L)) * 0.03), L + W[i] / 2 - (W[i] - (R - L)) * 0.03)
            CY[i] = min(max(CY[i], B - H / 2), T + H / 2)
        }
        // （サーバーには無い）ボールが画面の手前・左右の端から出て見えなくなったら、また見えるまで画角を止める。
        // 端 = 端からボールの位置での体の高さ 1 人分以内（1080 座標）
        if holdOnExit {
            var i = 1
            while i < n {
                if known[i] || !known[i - 1] { i += 1; continue }
                let a = i
                var b = a
                while b < n && !known[b] { b += 1 }
                let x = bx[a - 1], y = by[a - 1], m = scale.bodyH(y)
                if x < m || x > 1920 - m || y > 1080 - m {
                    for f in a..<b { W[f] = W[a - 1]; CX[f] = CX[a - 1]; CY[f] = CY[a - 1] }
                }
                i = b
            }
        }
        W = NP.smooth(W, sigmaS: smoothS, fps: fps).map { NP.clip($0, wMin, 3840) }
        let sx = NP.smooth(CX, sigmaS: smoothS, fps: fps), sy = NP.smooth(CY, sigmaS: smoothS, fps: fps)
        for i in 0..<n {
            let H = W[i] * 9 / 16
            CX[i] = NP.clip(sx[i], W[i] / 2, 3840 - W[i] / 2)
            CY[i] = NP.clip(sy[i], H / 2, 2160 - H / 2)
        }
        return (CX, CY, W)
    }
}
