# ParityTests のデータ

溝の口の試合 2（4K HEVC、29.97 fps）の先頭 3 分（5,400 コマ）。LFS にはしない（合わせて 14 MB。CI の Linux のジョブで LFS を取らずに済むように）。

| ファイル | 中身 | 作り方 |
|---|---|---|
| `raw_720.jsonl` | iPhone 17 の ZoomLab が全画面 384 で出した検出（raw_detections/v1）を 720p の座標に縮めたもの（4K の座標 ÷ 3） | ZoomLab の `*-full384.jsonl` の bbox を ÷ 3 |
| `golden_tracks.jsonl` | サーバーの解析が出した人物の追跡（1 行 = 1 コマ、`[[track_id, x1, y1, x2, y2], ...]`、1080p の座標） | `raw_720.jsonl` を `FOOTFLOW_DETECT_RAW_JOURNAL` に渡し、本番の設定（`PRODUCTION_ANALYSIS_ENV`）で 720p の preview に `footflow run`。`intermediates/track.jsonl` を × 1.5 |
| `golden_ball.json` | 同じ解析のコマごとのボールの観測（`[x, y]` か `null`、1080p） | 同じ解析の `intermediates/ball.jsonl` を vcam の読み方（確からしさ 0.4 以上）で読み、× 1.5 |
| `tiles_4k.json` | iPhone のタイル 768 のボール（`[[frame, [[x1, y1, x2, y2, score], ...]], ...]`、4K） | ZoomLab の `*-tiles768.jsonl` の person 以外 |
| `golden_path.json` | 上の 3 つから vcam が作った軌道（`cx` / `cy` / `w`、4K） | `footflow.vcam.build_full_path(tracks, ball, fine, [動画全体を 1 試合], APPROVED_2026_10_27)` |
| `golden_path_geo.json` | 上と同じ入力に、ゴール 2 つとピッチの多角形（同じ日のフル 20261025_122424-1d6b97 のズームの頼み `render_request.json` の値、4K）を足して作った軌道 | `goals_from_taps` → `build_full_path(..., goals, pitch)` |

追跡も軌道も、Swift の結果はこの 3 分と全編（18,862 コマ）の両方でサーバーと完全に一致した（2026-12-17）。
全編のデータは大きいので入れていない。
