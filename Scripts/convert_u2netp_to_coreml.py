#!/usr/bin/env python3
"""把 U²-Netp（Apache-2.0）轉成 Core ML：Threadwise/Resources/U2Netp.mlpackage

用法（Mac 或 Linux 皆可轉檔；不需要 GPU）：
    python3 -m venv .venv && . .venv/bin/activate
    pip install torch onnx onnx2torch coremltools
    python3 Scripts/convert_u2netp_to_coreml.py

來源：rembg 釋出的 u2netp.onnx（原作者 Xuebin Qin，U-2-Net，Apache-2.0）
  https://github.com/danielgatis/rembg/releases/download/v0.0.0/u2netp.onnx  (md5 8e83ca70e441ab06c318d82300c84806)
輸入：image，320x320 RGB 影像（Core ML 先除以 255，ImageNet 正規化在模型內完成）
輸出：mask，1x1x320x320，0~1 的顯著性機率（已過 sigmoid）
"""
import hashlib, os, sys, urllib.request
import numpy as np
import torch, onnx, coremltools as ct
from onnx2torch import convert

URL = "https://github.com/danielgatis/rembg/releases/download/v0.0.0/u2netp.onnx"
MD5 = "8e83ca70e441ab06c318d82300c84806"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Threadwise", "Resources", "U2Netp.mlpackage")
SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "u2netp.onnx")

if not os.path.exists(SRC):
    print("下載", URL); urllib.request.urlretrieve(URL, SRC)
if hashlib.md5(open(SRC, "rb").read()).hexdigest() != MD5:
    sys.exit("u2netp.onnx 的 md5 不符，請確認來源")

net = convert(onnx.load(SRC)).eval()

class Wrap(torch.nn.Module):
    """只輸出融合後的主要遮罩 d0；輸入已由 Core ML 做 ImageNet 正規化"""
    def __init__(self, m):
        super().__init__(); self.m = m
        self.register_buffer("mean", torch.tensor([0.485, 0.456, 0.406]).view(1, 3, 1, 1))
        self.register_buffer("std", torch.tensor([0.229, 0.224, 0.225]).view(1, 3, 1, 1))
    def forward(self, x):          # x: 0~1 RGB
        out = self.m((x - self.mean) / self.std)
        d0 = out[0] if isinstance(out, (list, tuple)) else out
        return d0

wrapped = Wrap(net).eval()
example = torch.rand(1, 3, 320, 320)
traced = torch.jit.trace(wrapped, example)
with torch.no_grad():
    print("torch 輸出範圍:", float(traced(example).min()), float(traced(example).max()))

# rembg 的前處理：x/255 後做 ImageNet mean/std 正規化（正規化放在 Wrap 內，確保三個通道的 std 都精確）
mlmodel = ct.convert(
    traced,
    inputs=[ct.ImageType(name="image", shape=(1, 3, 320, 320), color_layout=ct.colorlayout.RGB,
                         scale=1 / 255.0)],
    outputs=[ct.TensorType(name="mask")],
    convert_to="mlprogram",
    compute_precision=ct.precision.FLOAT16,
    minimum_deployment_target=ct.target.iOS16,
)
mlmodel.short_description = "U^2-Net-p salient object segmentation (Apache-2.0, Xuebin Qin et al.)"
mlmodel.save(OUT)
print("已輸出", OUT)
