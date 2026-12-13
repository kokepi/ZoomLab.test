"""RF-DETR Nano（COCO の公開の重み、Apache-2.0）を iPhone 用の CoreML に変換する。

アプリ（ZoomLab）が読む 4 つの .mlpackage を OUT_DIR に置く:

  RFDETRNano384.mlpackage      全画面の検出（人とボール）。384×384
  RFDETRNano768.mlpackage      奥の帯のタイル（ボール）。768×768
  RFDETRNano384ANE / 768ANE    同じ重みを Neural Engine 向けに書き換えたもの（rfdetr の coreml_neural_engine）

重みは rfdetr が repo.roboflow.com から取る（md5 照合つき）。大きいのでリポジトリには入れず、
CI（.github/workflows/build.yml）がビルドの前に毎回作る。

入出力（rfdetr 1.13.2 の CoreML の書き出しのまま）:
  入力  tensors [1, 3, N, N] float32。RGB を 0〜1 にして ImageNet の平均・標準偏差で正規化したもの
  出力  位置で区別する。[1, 300, 4] は箱（cx, cy, w, h、0〜1）、[1, 300, 91] は COCO の id ごとの logit
        （人 = 1、ボール = 37。シグモイドで確からしさにする）

usage: python scripts/export_coreml.py OUT_DIR
"""
from __future__ import annotations

import json
import shutil
import sys
from pathlib import Path

import rfdetr

VARIANTS = [  # (出力名, 解像度, Neural Engine 向け)
    ("RFDETRNano384", 384, False),
    ("RFDETRNano768", 768, False),
    ("RFDETRNano384ANE", 384, True),
    ("RFDETRNano768ANE", 768, True),
]


def main() -> int:
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    for name, res, ane in VARIANTS:
        work = out / f"_work_{name}"
        m = rfdetr.RFDETRNano(resolution=res)
        p = Path(m.export(output_dir=str(work), format="coreml", coreml_precision="float16",
                          coreml_neural_engine=ane, shape=(res, res)))
        dst = out / f"{name}.mlpackage"
        if dst.exists():
            shutil.rmtree(dst)
        shutil.move(str(p), dst)
        meta = json.loads(Path(f"{p}.rfdetr.json").read_text())["metadata"]
        assert meta["input_shape"] == [1, 3, res, res], meta["input_shape"]
        assert meta["box_format"] == "cxcywh_normalized", meta["box_format"]
        assert meta["class_id_to_name"]["1"] == "person" and meta["class_id_to_name"]["37"] == "sports ball"
        shutil.rmtree(work)
        print(f"exported {dst}", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
