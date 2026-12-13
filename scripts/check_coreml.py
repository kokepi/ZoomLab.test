"""macOS でだけ動く確認: 変換した CoreML と、元の PyTorch の RF-DETR Nano が同じ物を見つけるか。

同じ画像（引数の 1 枚、無ければ合成の絵）を両方に通し、人とボールの確からしさ上位の箱が一致するかを見る。
一致しなければ終了コード 1（CI を止める）。

入力はリポジトリの確認用動画（testdata/check.mp4、LFS）から等間隔に取った数コマ。

usage: python scripts/check_coreml.py MODELS_DIR VIDEO
"""
from __future__ import annotations

import sys
from pathlib import Path

import coremltools as ct
import numpy as np
import rfdetr
import torch
from PIL import Image

MEAN = np.array([0.485, 0.456, 0.406], np.float32)
STD = np.array([0.229, 0.224, 0.225], np.float32)
PERSON, BALL = 1, 37


def coreml_dets(model: ct.models.MLModel, img: Image.Image, res: int, conf: float):
    # rfdetr の predict() と同じ、アンチエイリアスなしの双線形（アプリの Detector.swift も同じ縮め方）
    t = torch.from_numpy(np.asarray(img.convert("RGB"), np.float32) / 255.0).permute(2, 0, 1)[None]
    t = torch.nn.functional.interpolate(t, size=(res, res), mode="bilinear", align_corners=False, antialias=False)
    x = ((t[0].permute(1, 2, 0).numpy() - MEAN) / STD).transpose(2, 0, 1)[None].astype(np.float32)
    name = model.get_spec().description.input[0].name
    out = list(model.predict({name: x}).values())
    boxes = next(o for o in out if o.shape[-1] == 4)[0]
    logits = next(o for o in out if o.shape[-1] == 91)[0]
    sc = 1 / (1 + np.exp(-logits))
    W, H = img.size
    dets = []
    for q in range(boxes.shape[0]):
        for c in (PERSON, BALL):
            if sc[q, c] >= conf:
                cx, cy, w, h = boxes[q]
                dets.append((c, float(sc[q, c]), ((cx - w / 2) * W, (cy - h / 2) * H, (cx + w / 2) * W, (cy + h / 2) * H)))
    return dets


def frames(video: str, n: int = 6) -> list[Image.Image]:
    import cv2
    cap = cv2.VideoCapture(video)
    total = int(cap.get(cv2.CAP_PROP_FRAME_COUNT))
    out = []
    for k in range(n):
        cap.set(cv2.CAP_PROP_POS_FRAMES, int(total * (k + 0.5) / n))
        ok, f = cap.read()
        if ok:
            out.append(Image.fromarray(cv2.cvtColor(f, cv2.COLOR_BGR2RGB)))
    return out


def iou(a, b) -> float:
    ix = max(0.0, min(a[2], b[2]) - max(a[0], b[0])); iy = max(0.0, min(a[3], b[3]) - max(a[1], b[1]))
    inter = ix * iy
    return inter / ((a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - inter + 1e-9)


def main() -> int:
    models = Path(sys.argv[1])
    imgs = frames(sys.argv[2])
    assert imgs, "テスト動画からコマを取れませんでした"
    ok = True
    for res in (384, 768):
        torch_model = rfdetr.RFDETRNano(resolution=res)
        refs = []
        for img in imgs:
            r = torch_model.predict(img, threshold=0.25)
            refs.append([(int(c), tuple(map(float, b))) for c, b in zip(r.class_id, r.xyxy) if int(c) in (PERSON, BALL)])
        n_ref = sum(len(r) for r in refs)
        for suffix in ("", "ANE"):
            m = ct.models.MLModel(str(models / f"RFDETRNano{res}{suffix}.mlpackage"), compute_units=ct.ComputeUnit.CPU_ONLY)
            n_got = matched = 0
            for img, ref in zip(imgs, refs):
                got = coreml_dets(m, img, res, 0.25)
                n_got += len(got)
                matched += sum(1 for c, b in ref if any(gc == c and iou(b, gb) >= 0.7 for gc, _, gb in got))
            rate = matched / n_ref if n_ref else 0.0
            print(f"{res}{suffix}: pytorch {n_ref} / coreml {n_got} / 一致 {matched}（{rate:.0%}）", flush=True)
            if n_ref == 0 or rate < 0.9:
                ok = False
    print("OK" if ok else "MISMATCH")
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
