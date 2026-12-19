import SwiftUI

/// 初回起動のオンボーディング。kickreel のダイナミックズームの LP（kickreel.app/lp/zoom）の訴求を 3 枚に絞ったもの。
/// 撮る前の要件（高さ・4K・0.5× など）は撮る前のチェックリストの領分なので、ここには書かない
/// （docs/minimum-user-experience.md §3.2）。チェックリストができたら「はじめる」の次をそこにする。
struct OnboardingView: View {
    let onDone: () -> Void
    @State private var page = 0
    private let last = 2

    var body: some View {
        VStack(spacing: 0) {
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
        .overlay(alignment: .topTrailing) {
            if page < last {
                Button("スキップ", action: onDone)
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
    }

    /// kickreel の Pitch Green（brand-kit/tokens.css の --kr-accent）
    static let pitch = Color(red: 11 / 255, green: 61 / 255, blue: 46 / 255)

    // MARK: 1 枚目: 何ができるか

    private var zoomPage: some View {
        screen(title: "固定撮影の映像を、\nサッカー中継のような\nカメラワークに",
             lead: "置いたスマホ 1 台で、ボールや選手の動きにあわせてズームします。") {
            VStack(alignment: .leading, spacing: 6) {
                Image("OnboardingZoom")
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Text("上: できあがり　下: 撮った映像（白枠を自動で切り抜きます）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 2 枚目: どう使うか

    private var stepsPage: some View {
        screen(title: "全員、試合に\n集中できる。",
             lead: "録画を押したら、試合が終わるまで置きっぱなしで OK。") {
            VStack(alignment: .leading, spacing: 18) {
                step(1, "スマホをコートの角の、高い所に置く")
                step(2, "いつものカメラで録画する")
                step(3, "終わったら動画を選んで「作る」")
                Label("アップロードはしません。iPhone の中だけでできあがります。", systemImage: "iphone")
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
        screen(title: "小さいコートに絞ったから、\nスマホ 1 台で撮れる。",
             lead: "この広さなら、角に置いた iPhone にコート全体が入ります。カメラを動かす仕事は、撮ったあとにアプリが引き受けます。") {
            VStack(alignment: .leading, spacing: 16) {
                fitList("向いている", icon: "checkmark.circle.fill", color: Self.pitch,
                        items: ["8人制・ソサイチ・フットサル", "あとで見返せれば十分", "コートの角の高い所に置ける"])
                fitList("向いていない", icon: "xmark.circle", color: .secondary,
                        items: ["11人制のフルピッチ", "ライブ配信", "スタッツ・戦術分析"])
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
            .padding(.top, 56)
            .padding(.bottom, 48)   // ページの点と重ならない
        }
    }
}
