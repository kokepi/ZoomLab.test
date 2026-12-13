# 検出結果の形式 `raw_detections/v1`

ZoomLab が書き出す JSONL の形式。kickreel のサーバー（検出ランナー coco-detect と、それを読む
`RawJournalDetectionBackend`）と同じ形にしてあり、このリポジトリと kickreel をつなぐのはこの形式だけ。
kickreel 側の正本は `drafts/agpl-detector-split-design.md`「出力 JSONL スキーマ」と
`src/footflow/pipeline/journal_replay.py`。**形式を変えるときは両方のリポジトリを同時に直す。**

## 形

```jsonl
{"schema":"raw_detections/v1","input":{"path":"...","fps":29.97,"width":1920,"height":1080,"frame_count":108000},"model":"...","confidence":0.25,"classes":["person","sports ball"],"start_frame":0,"runner_version":"..."}
{"frame_index":0,"timestamp":0.0,"detections":[{"bbox":[x1,y1,x2,y2],"score":0.87,"label":"person"},{"bbox":[...],"score":0.41,"label":"sports ball"}]}
{"frame_index":1,"timestamp":0.033,"detections":[]}
```

- 1 行目はヘッダ。`schema` は必ず `raw_detections/v1`
- 2 行目からは 1 コマ 1 行。`frame_index` の昇順で、**欠番なし**（何も見つからないコマも空の `detections` で出す）
- `bbox` は元の動画の画素の座標（左上 x1, y1 と右下 x2, y2）。`input.width/height` が実際に解析するコマと違えば、読む側が拡大縮小する
- `label` は COCO の名前のまま（`person` / `sports ball`）。読む側が内部の名前に直す
- `confidence` は書き出した閾値。読む側の閾値より高いと、読む側は再現できないので止まる
- 人のフィルタやボールの推定はしない、見つかったものすべて

## ZoomLab の出力

| ファイル | 中身 | サーバーにそのまま読ませられるか |
| --- | --- | --- |
| `*-full384.jsonl` | 全画面 384、毎コマ。人とボール | できる |
| `*-tiles768.jsonl` | 奥の帯のタイル 768（と手前の帯の全画面 768）、`tileStep` コマおき。ボールだけ | できない（コマが飛ぶので「欠番なし」を満たさない）。計測用 |
| `*-stats.json` | 速さ・熱・電池 | 対象外 |
