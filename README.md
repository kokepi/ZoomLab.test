# ZoomLab.test

iPhone の端末内でダイナミックズームを作れるかを試す実験アプリ **ZoomLab**。

写真のライブラリから試合の動画を選ぶと、端末の中で RF-DETR Nano（CoreML）を回し、
サーバー側の解析と同じ形式の検出結果（[`raw_detections/v1`](docs/raw-detections-v1.md)）と、
速さ・熱・電池の数字を書き出す。サーバー側とはこの形式だけでつながっている（コードの依存はない）。

## 置き場

| 物 | 置き場 |
| --- | --- |
| 目指すユーザー体験（最小の流れ・入れる/入れない・成功の基準） | [`docs/minimum-user-experience.md`](docs/minimum-user-experience.md) |
| 現行の仕様（検出 → 追跡 → 軌道 → 書き出し、UI を除く） | [`docs/on-device-zoom-spec.md`](docs/on-device-zoom-spec.md) |
| アプリのコード（SwiftUI） | `ZoomLab/` |
| 追跡とズームの軌道（サーバーの移植、Swift パッケージ） | `ZoomCore/` |
| Xcode のプロジェクトの設定（XcodeGen。`.xcodeproj` は CI が作る） | `project.yml` |
| CoreML への変換 / PyTorch との一致の確認 | `scripts/export_coreml.py` / `scripts/check_coreml.py` |
| 一致の確認に使う動画（Git LFS） | `testdata/check.mp4` |
| ビルドと TestFlight への登録 | `.github/workflows/build.yml`（GitHub の macOS 26） |

CoreML（4 つで約 220 MB）はリポジトリに入れず、ビルドのたびに公開の重み（Apache-2.0、`NOTICE`）から作る。

## TestFlight に上げるには

1. Apple Developer Program に登録する
2. App Store Connect でアプリの枠を作る（バンドル ID `app.kickreel.zoomlab`）
3. App Store Connect の API キー（Admin。App Manager だと配布用の署名で「Cloud signing permission error」になる）を作る
4. このリポジトリの Secrets に `APPLE_TEAM_ID`・`ASC_KEY_ID`・`ASC_ISSUER_ID`・`ASC_KEY_P8_BASE64`（.p8 を base64 にしたもの）を入れる

Secrets が無い間は、署名なしでビルドが通るかだけを確かめる。
