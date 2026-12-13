import SwiftUI

/// 端末内ズームの実験用アプリ。
/// 動画を選ぶ → 端末の中で RF-DETR Nano を回す → サーバーと同じ形の検出 JSONL と速さ・熱を出す。
@main
struct ZoomLabApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
