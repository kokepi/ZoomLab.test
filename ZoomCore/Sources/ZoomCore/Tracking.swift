import Foundation

/// 1 コマの検出（座標は呼び出し側が決める。サーバーと揃えるには 1280×720 で渡す）。
public struct Det: Sendable {
    public var x1, y1, x2, y2: Double
    public var score: Double
    public var isBall: Bool
    public init(x1: Double, y1: Double, x2: Double, y2: Double, score: Double, isBall: Bool) {
        self.x1 = x1; self.y1 = y1; self.x2 = x2; self.y2 = y2; self.score = score; self.isBall = isBall
    }
    var cx: Double { (x1 + x2) / 2 }
    var cy: Double { (y1 + y2) / 2 }
}

/// 見失い中でない人物（missing_frames == 0）だけを、コマごとに詰めて持つ（vcam の TrackFrames）。
/// 座標は解析の 1080p。
public struct TrackFrames: Sendable {
    public var offsets: [Int] = [0]
    public var tid: [Int] = []
    public var box: [[Double]] = []   // [x1, y1, x2, y2]
    public init() {}
    public var count: Int { offsets.count - 1 }
    public mutating func append(_ people: [(Int, [Double])]) {
        for (t, b) in people { tid.append(t); box.append(b) }
        offsets.append(tid.count)
    }
    public func frame(_ i: Int) -> Range<Int> { offsets[i]..<offsets[i + 1] }
}

/// サーバーの解析（FOOTFLOW_TRACKER=simple、本番の設定）の人物の追跡とボールの選び方の移植。
/// pipeline/detect_person.py（filter_person_detections）・track.py（SimpleTracker.update）・ball.py・
/// cli.py（A2 conf 緩和）と同じ規則。見た目の特徴・背番号は追跡の結果に効かないので持たない。
public final class Tracker {
    // 本番の値（config/default.yaml + PRODUCTION_ANALYSIS_ENV の FOOTFLOW_DETECT_LOWCONF_ENABLED=true）
    let threshold = 0.5          // detection_threshold
    let floor = 0.25             // FOOTFLOW_DETECT_LOWCONF_FLOOR
    let maxHeight: Double        // FOOTFLOW_DETECT_LOWCONF_MAX_HEIGHT_FRAC 0.10 × 動画の高さ
    let minArea = 300.0, minAspect = 0.2, maxAspect = 1.2
    let iouThreshold = 0.3
    let maxDistance: Double      // 80（30fps 換算の px/コマ）
    let maxMissing: Int          // 300 コマ（30fps 換算）
    let minTrackLength: Int      // 5 コマ（30fps 換算）
    /// 出力（vcam の入力）の座標 = 検出の座標 × scale（720 → 1080 なら 1.5）
    let scale: Double

    struct T { var id: Int; var box: [Double]; var missing: Int; var seen: Int }
    private var tracks: [T] = []   // 生成順（= Python の dict の順）
    private var nextId = 1

    public private(set) var frames = TrackFrames()
    /// コマごとのボールの観測（vcam の ball.jsonl の読み方: 候補ありで確からしさ 0.4 以上）。座標は × scale
    public private(set) var ball: [(Double, Double)?] = []

    public init(videoHeight: Double, fps: Double, scale: Double) {
        let ratio = fps / 30.0
        maxHeight = 0.10 * videoHeight
        maxDistance = 80.0 / ratio
        maxMissing = max(1, Int((300 * ratio + 0.5).rounded(.down)))
        minTrackLength = max(1, Int((5 * ratio + 0.5).rounded(.down)))
        self.scale = scale
    }

    static func iou(_ a: [Double], _ b: [Double]) -> Double {
        let x1 = max(a[0], b[0]), y1 = max(a[1], b[1]), x2 = min(a[2], b[2]), y2 = min(a[3], b[3])
        let inter = max(0, x2 - x1) * max(0, y2 - y1)
        let ua = max(0, a[2] - a[0]) * max(0, a[3] - a[1]) + max(0, b[2] - b[0]) * max(0, b[3] - b[1]) - inter
        return ua > 0 ? inter / ua : 0
    }

    /// dets を未マッチの track に割り当て、残った det を返す（_associate）
    private func associate(_ dets: [Det], _ matches: inout [Int: Det], _ matched: inout Set<Int>) -> [Det] {
        var cands: [(Int, Int, Double, Double)] = []   // (track の位置, det, iou, 距離)
        for (ti, t) in tracks.enumerated() where !matched.contains(t.id) {
            let tc = ((t.box[0] + t.box[2]) / 2, (t.box[1] + t.box[3]) / 2)
            for (di, d) in dets.enumerated() {
                let io = Self.iou(t.box, [d.x1, d.y1, d.x2, d.y2])
                cands.append((ti, di, io, hypot(tc.0 - d.cx, tc.1 - d.cy)))
            }
        }
        // IoU が大きい順、同じなら近い順（Python の sort は安定）
        let order = cands.indices.sorted { a, b in
            let ca = cands[a], cb = cands[b]
            if ca.2 != cb.2 { return ca.2 > cb.2 }
            if ca.3 != cb.3 { return ca.3 < cb.3 }
            return a < b
        }
        var used = Set<Int>()
        for k in order {
            let (ti, di, io, dist) = cands[k]
            let id = tracks[ti].id
            if matched.contains(id) || used.contains(di) { continue }
            if io >= iouThreshold || dist <= maxDistance {
                matches[id] = dets[di]; matched.insert(id); used.insert(di)
            }
        }
        return dets.enumerated().filter { !used.contains($0.offset) }.map(\.element)
    }

    /// 1 コマ分の検出を入れる（コマの順に呼ぶ）
    public func update(_ dets: [Det]) {
        // filter_person_detections（A2: floor 以上、threshold 未満は高さ maxHeight 以下だけ）
        let people = dets.filter { d in
            guard !d.isBall, d.score >= floor else { return false }
            if d.score < threshold && d.y2 - d.y1 > maxHeight { return false }
            let w = max(0, d.x2 - d.x1), h = max(0, d.y2 - d.y1)
            if w * h < minArea { return false }
            let asp = w / max(1e-6, d.y2 - d.y1)
            return minAspect <= asp && asp <= maxAspect
        }
        let full = people.filter { $0.score >= threshold }
        let provisional = people.filter { $0.score < threshold }
        var matches: [Int: Det] = [:]
        var matched = Set<Int>()
        let unassigned = associate(full, &matches, &matched)
        if !provisional.isEmpty { _ = associate(provisional, &matches, &matched) }

        var kept: [T] = []
        for var t in tracks {
            if let m = matches[t.id] {
                t.box = [m.x1, m.y1, m.x2, m.y2]; t.missing = 0; t.seen += 1
                kept.append(t)
            } else {
                t.missing += 1
                if t.missing <= maxMissing { kept.append(t) }
            }
        }
        for d in unassigned {
            kept.append(T(id: nextId, box: [d.x1, d.y1, d.x2, d.y2], missing: 0, seen: 1))
            nextId += 1
        }
        tracks = kept
        frames.append(tracks.filter { $0.seen >= minTrackLength && $0.missing == 0 }
            .map { ($0.id, $0.box.map { $0 * scale }) })

        // ボール（estimate_ball_state + _ball_input_detections: threshold 以上のボールのうち一番確かなもの）
        let balls = dets.filter { $0.isBall && $0.score >= threshold }
        if let b = balls.max(by: { $0.score < $1.score }), b.score >= 0.4 {
            ball.append((b.cx * scale, b.cy * scale))
        } else {
            ball.append(nil)
        }
    }
}
