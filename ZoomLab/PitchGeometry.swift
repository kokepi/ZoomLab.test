import Foundation

/// 試合用ゴールの口（2 つまで）とピッチの多角形。座標は原本 4K。
/// サーバーのズームの頼み（analyses/vcam/vcam/render_request.json の goals / pitch）をそのまま読む。
/// 同じ場所から撮るなら使い回せるので、最後に読んだものを覚えておく。
struct PitchGeometry: Codable, Equatable {
    var goals: [[Double]] = []
    var pitch: [[Double]] = []

    var isEmpty: Bool { goals.isEmpty && pitch.count < 3 }
    var summary: String { isEmpty ? "なし" : "ゴール \(goals.count) / ピッチの角 \(pitch.count)" }

    /// render_request.json（{"goals": [{"x", "y"}], "pitch": [{"x", "y"}], ...}）
    static func load(_ url: URL) throws -> PitchGeometry {
        let o = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
        func pts(_ k: String) -> [[Double]] {
            (o[k] as? [[String: Any]] ?? []).compactMap { p in
                guard let x = (p["x"] as? NSNumber)?.doubleValue, let y = (p["y"] as? NSNumber)?.doubleValue else { return nil }
                return [x, y]
            }
        }
        let g = PitchGeometry(goals: pts("goals"), pitch: pts("pitch"))
        if g.isEmpty {
            throw NSError(domain: "ZoomLab", code: 31, userInfo: [NSLocalizedDescriptionKey: "goals / pitch がありません"])
        }
        return g
    }

    private static let key = "pitchGeometry"
    static func saved() -> PitchGeometry {
        guard let d = UserDefaults.standard.data(forKey: key), let g = try? JSONDecoder().decode(PitchGeometry.self, from: d) else { return PitchGeometry() }
        return g
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key) }
}
