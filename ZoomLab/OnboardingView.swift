import SwiftUI

/// 初回起動のオンボーディング。文言と枚数の正本は docs/mockup/project/Main.dc.html（isOb1〜3）。
/// 元は kickreel のダイナミックズームの LP（kickreel.app/lp/zoom）を 3 枚に絞ったもの。
/// 撮る前の要件（高さ・4K・0.5× など）は撮る前のチェックリストの領分なので、ここには書かない
/// （docs/minimum-user-experience.md §3.2）。チェックリストができたら「はじめる」の次をそこにする。
struct OnboardingView: View {
    let onDone: () -> Void
    @State private var page = 0
    private let last = 2

    var body: some View {
        VStack(spacing: 0) {
            header
            TabView(selection: $page) {
                zoomPage.tag(0)
                stepsPage.tag(1)
                fitPage.tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            Button {
                if page < last { withAnimation { page += 1 } } else { onDone() }
            } label: {
                Text(page < last ? "次へ" : "はじめる")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .tint(Self.pitch)
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
        }
    }

    /// ブラウザ版と同じ、クリームの地に左上のロゴ（モックアップの全画面のヘッダー）
    private var header: some View {
        HStack {
            Image("KickreelLogo")   // kickreel の brand-kit/wordmark-light.svg
                .resizable()
                .scaledToFit()
                .frame(height: 26)
                .accessibilityLabel("kickreel")
            Spacer()
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background(Self.cream.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color(red: 16 / 255, green: 18 / 255, blue: 21 / 255).opacity(0.12)).frame(height: 1)
        }
    }

    /// kickreel の Cream（brand-kit/tokens.css の --kr-bg）
    static let cream = Color(red: 242 / 255, green: 241 / 255, blue: 234 / 255)

    /// kickreel の Pitch Green（brand-kit/tokens.css の --kr-accent）
    static let pitch = Color(red: 11 / 255, green: 61 / 255, blue: 46 / 255)

    // MARK: 1 枚目: 何ができるか

    private var zoomPage: some View {
        screen(title: "置いて撮るだけで、\n中継のような\nカメラワークになります",
             lead: "置いたスマホ 1 台の映像から、ボールや選手の動きにあわせて寄る映像を作ります。") {
            VStack(alignment: .leading, spacing: 6) {
                Image("OnboardingZoom")
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Text("上: できる映像　下: 撮った映像（白い枠を切り抜きます）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 2 枚目: どう使うか

    private var stepsPage: some View {
        screen(title: "全員、試合に\n集中できます",
             lead: "録画を押したら終了まで放置で OK だから、撮影担当がつきっきりになる必要はありません。") {
            VStack(alignment: .leading, spacing: 18) {
                Text("必要なのは以下の 3 ステップ")
                    .font(.system(size: 15, weight: .bold))
                    .padding(.bottom, -10)   // リストとの間を 8pt にする（18 − 10）
                step(1, "コートの角の、高いところに置く")
                step(2, "いつものカメラで録画")
                step(3, "終わったら、動画を選んで「作る」を押すだけ")
                Label("動画は iPhone の外に送りません。この iPhone の中だけで作ります。", systemImage: "iphone")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(spacing: 14) {
            Text("\(n)")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Self.pitch))
            Text(text).font(.body)
        }
    }

    // MARK: 3 枚目: 向き・不向き

    private var fitPage: some View {
        screen(title: "小さいコート専用\nだからスマホ 1 台で撮れます",
             lead: "角に置いた広い画角のスマホに、コート全体が入ります。カメラを動かす仕事は、撮ったあとにアプリが引き受けます。") {
            VStack(alignment: .leading, spacing: 16) {
                fitList("向いています", icon: "checkmark.circle.fill", color: Self.pitch,
                        items: ["8 人制・ソサイチ・フットサル", "ライブ配信は不要", "コートの角の高いところに置ける"])
                fitList("向いていません", icon: "xmark.circle", color: .secondary,
                        items: ["11 人制の広いピッチ", "ライブ配信", "スタッツ・戦術の分析"])
            }
        }
    }

    private func fitList(_ title: String, icon: String, color: Color, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            ForEach(items, id: \.self) { item in
                Label(item, systemImage: icon)
                    .foregroundStyle(color)
                    .labelStyle(.titleAndIcon)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
    }

    // MARK: 共通

    private func screen<C: View>(title: String, lead: String, @ViewBuilder content: () -> C) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(title)
                    .font(.title.bold())
                    .fixedSize(horizontal: false, vertical: true)
                Text(lead)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                content()
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 48)   // ページの点と重ならない
        }
    }
}
