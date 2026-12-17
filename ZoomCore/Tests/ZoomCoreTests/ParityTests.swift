import Foundation
import XCTest
@testable import ZoomCore

/// サーバー（Python の footflow）と同じ入力から同じ追跡・同じ軌道が出るかを確かめる。
/// Data/ は iPhone 17 で溝の口の試合 2 の先頭 3 分（5,400 コマ）を検出したもの（720p に縮めた座標）と、
/// それをサーバーの解析（本番の設定）と vcam に通した結果。作り方: Data/README.md
final class ParityTests: XCTestCase {
    static let n = 5400

    func url(_ name: String) -> URL { Bundle.module.url(forResource: "Data/\(name)", withExtension: nil)! }

    func lines(_ name: String) throws -> [Substring] {
        try String(contentsOf: url(name), encoding: .utf8).split(separator: "\n")
    }

    func json(_ name: String) throws -> Any { try JSONSerialization.jsonObject(with: Data(contentsOf: url(name))) }

    /// raw_detections/v1（1 行目はヘッダ）→ コマごとの検出
    func rawDets() throws -> [[Det]] {
        try lines("raw_720.jsonl").dropFirst().map { line in
            let row = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
            return (row["detections"] as! [[String: Any]]).map { d in
                let b = d["bbox"] as! [Double]
                return Det(x1: b[0], y1: b[1], x2: b[2], y2: b[3], score: d["score"] as! Double,
                           isBall: (d["label"] as! String) == "sports ball")
            }
        }
    }

    /// ゴールとピッチを渡したとき（サーバーのズームの頼み方と同じ）も同じ軌道
    func testPathWithGoalsAndPitchMatchesServer() throws {
        let g = try json("golden_path_geo.json") as! [String: Any]
        let pt = { (a: Any) -> [(Double, Double)] in (a as! [[String: Double]]).map { ($0["x"]!, $0["y"]!) } }
        let p = try FullPath.build(tracks: try goldenTracks(), ball: try goldenBall(), fine: try tiles(),
                                   goals: pt(g["goals"]!), pitch: pt(g["pitch"]!))
        var md = 0.0
        for k in ["cx", "cy", "w"] {
            let a = k == "cx" ? p.cx : k == "cy" ? p.cy : p.w
            let b = g[k] as! [Double]
            XCTAssertEqual(a.count, b.count)
            md = max(md, zip(a, b).map { abs($0 - $1) }.max()!)
        }
        print("path max diff (goals + pitch):", md)
        XCTAssertLessThanOrEqual(md, 0.05)
    }

    /// 人がほとんど写らない短い映像でも落ちずにエラーを返す
    func testTooFewPlayersThrows() {
        let t = Tracker(videoHeight: 720, fps: 30000.0 / 1001, scale: 1.5)
        for _ in 0..<100 { t.update([Det(x1: 300, y1: 300, x2: 320, y2: 350, score: 0.9, isBall: false)]) }
        XCTAssertThrowsError(try FullPath.build(tracks: t.frames, ball: t.ball, fine: []))
    }

    func goldenTracks() throws -> TrackFrames {
        var tf = TrackFrames()
        for line in try lines("golden_tracks.jsonl") {
            let rows = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [[Double]]
            tf.append(rows.map { (Int($0[0]), Array($0[1...4])) })
        }
        return tf
    }

    func goldenBall() throws -> [(Double, Double)?] {
        (try json("golden_ball.json") as! [Any]).map { v in
            guard let p = v as? [Double] else { return nil }
            return (p[0], p[1])
        }
    }

    func tiles() throws -> [FineDet] {
        (try json("tiles_4k.json") as! [[Any]]).map { r in
            (frame: r[0] as! Int, dets: r[1] as! [[Double]])
        }
    }

    func goldenPath() throws -> [String: [Double]] {
        let p = try json("golden_path.json") as! [String: Any]
        return ["cx": p["cx"] as! [Double], "cy": p["cy"] as! [Double], "w": p["w"] as! [Double]]
    }

    func runTracker() throws -> Tracker {
        let t = Tracker(videoHeight: 720, fps: 30000.0 / 1001, scale: 1.5)
        for d in try rawDets() { t.update(d) }
        return t
    }

    /// 追跡: 人物の番号と箱、ボールの観測がサーバーと同じ
    func testTrackerMatchesServer() throws {
        let t = try runTracker()
        let g = try goldenTracks()
        XCTAssertEqual(t.frames.count, Self.n)
        var diffFrames = 0
        for i in 0..<Self.n {
            let a = t.frames.frame(i), b = g.frame(i)
            let same = a.count == b.count && zip(a, b).allSatisfy { ka, kb in
                t.frames.tid[ka] == g.tid[kb] && zip(t.frames.box[ka], g.box[kb]).allSatisfy { abs($0 - $1) < 1e-6 }
            }
            if !same { diffFrames += 1; if diffFrames <= 3 { print("track diff at frame \(i)") } }
        }
        XCTAssertEqual(diffFrames, 0)
        let gb = try goldenBall()
        var ballDiff = 0
        for i in 0..<Self.n {
            switch (t.ball[i], gb[i]) {
            case (nil, nil): break
            case let (a?, b?) where abs(a.0 - b.0) < 1e-6 && abs(a.1 - b.1) < 1e-6: break
            default: ballDiff += 1
            }
        }
        XCTAssertEqual(ballDiff, 0)
    }

    func maxDiff(_ a: (cx: [Double], cy: [Double], w: [Double]), _ g: [String: [Double]]) -> Double {
        var m = 0.0
        for i in 0..<Self.n {
            m = max(m, abs(a.cx[i] - g["cx"]![i]), abs(a.cy[i] - g["cy"]![i]), abs(a.w[i] - g["w"]![i]))
        }
        return m
    }

    /// 軌道: サーバーの追跡を入れたとき、サーバーの vcam と同じ軌道（4K で 0.05px 以内）
    func testPathMatchesServer() throws {
        let p = try FullPath.build(tracks: try goldenTracks(), ball: try goldenBall(), fine: try tiles())
        let d = maxDiff(p, try goldenPath())
        print("path max diff (server tracks): \(d)")
        XCTAssertLessThan(d, 0.05)
    }

    /// 通し: 検出 → 追跡 → 軌道が、サーバーの軌道と同じ
    func testEndToEnd() throws {
        let t = try runTracker()
        let p = try FullPath.build(tracks: t.frames, ball: t.ball, fine: try tiles())
        let d = maxDiff(p, try goldenPath())
        print("path max diff (end to end): \(d)")
        XCTAssertLessThan(d, 0.05)
    }
}
