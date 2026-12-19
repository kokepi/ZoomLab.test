import SwiftUI

/// 端末内ズームの実験用アプリ。
/// 動画を選ぶ → 端末の中で RF-DETR Nano を回す → サーバーと同じ形の検出 JSONL と速さ・熱を出す。
/// 初回起動だけオンボーディング（OnboardingView）を先に出す。
@main
struct ZoomLabApp: App {
    @AppStorage("onboardingDone") private var onboardingDone = false

    var body: some Scene {
        WindowGroup {
            ContentView()
                .fullScreenCover(isPresented: Binding(get: { !onboardingDone }, set: { onboardingDone = !$0 })) {
                    OnboardingView { onboardingDone = true }
                }
        }
    }
}
