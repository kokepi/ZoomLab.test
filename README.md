# kickreel.app.ios

iPhone の端末内でダイナミックズームを作れるかを試す実験アプリ **ZoomLab**。
計画と計測の結果は kokepi/kickreel の `drafts/ondevice-zoom-experiment.md`（§7）。

写真のライブラリから試合の動画を選ぶと、端末の中で RF-DETR Nano（CoreML）を回し、
kickreel のサーバーと同じ形式の検出結果（[`raw_detections/v1`](docs/raw-detections-v1.md)）と、
速さ・熱・電池の数字を書き出す。kickreel とはこの形式だけでつながっている（submodule などの依存はない）。

## 置き場

| 物 | 置き場 |
| --- | --- |
| アプリのコード（SwiftUI） | `ZoomLab/` |
| Xcode のプロジェクトの設定（XcodeGen。`.xcodeproj` は CI が作る） | `project.yml` |
| CoreML への変換 / PyTorch との一致の確認 | `scripts/export_coreml.py` / `scripts/check_coreml.py` |
| 一致の確認に使う動画（Git LFS） | `testdata/check.mp4` |
| ビルドと TestFlight への登録 | `.github/workflows/build.yml`（GitHub の macOS 26） |

CoreML（4 つで約 220 MB）はリポジトリに入れず、ビルドのたびに公開の重み（Apache-2.0、`NOTICE`）から作る。

## TestFlight に上げるには

1. Apple Developer Program に登録する
2. App Store Connect でアプリの枠を作る（バンドル ID `app.kickreel.zoomlab`）
3. App Store Connect の API キー（App Manager 以上）を作る
4. このリポジトリの Secrets に `APPLE_TEAM_ID`・`ASC_KEY_ID`・`ASC_ISSUER_ID`・`ASC_KEY_P8_BASE64`（.p8 を base64 にしたもの）を入れる

Secrets が無い間は、署名なしでビルドが通るかだけを確かめる。
