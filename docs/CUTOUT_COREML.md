# 內建 Core ML 去背（U²-Netp）

## 流程（`ImageService.swift` 的 `generateCutout`）
1. **Vision 前景遮罩**：真機優先；模擬器多半不可用，會靜默略過（不報錯）。
2. **Core ML 模型 U²-Netp**：模擬器與真機皆可、離線。找不到模型檔或預測失敗時靜默略過。
3. **邊緣色彩規則**：最後後援，容易殘留紋理背景。
4. 每種方法的遮罩都經過保守後處理與安全網（面積驟降退回、涵蓋率異常或破碎即放棄）。全部失敗就顯示完整原圖。

## 模型
- 來源：U-2-Net（Xuebin Qin 等）的輕量版 U²-Netp，**Apache-2.0**，允許在 App 中散布（須保留授權與版權聲明，見下）。
  權重取自 rembg 釋出的 `u2netp.onnx`（md5 `8e83ca70e441ab06c318d82300c84806`）。
- 大小：`Threadwise/Resources/U2Netp.mlpackage` 約 2.5 MB（FP16），已放進 git，也已加入 Xcode target 的 Compile Sources。
- 輸入 `image`：320×320 RGB（整張圖拉伸；Core ML 先 ÷255，ImageNet 正規化在模型內）。
- 輸出 `mask`：1×1×320×320，0~1 前景機率。App 端做 min-max 正規化 → 雙線性放大回工作解析度（長邊 ≤ 1200px）→ 以 0.5 二值化 → 開閉運算、填洞、內縮、羽化。
- 以單一 NSLock 序列化預測；模擬器固定 `.cpuOnly`，真機 `.all`。
- 限制：模型解析度只有 320，邊緣會比 Vision 粗；細碎鏤空（蕾絲、流蘇）可能被糊掉。

## 重新產生模型
```bash
python3 -m venv .venv && . .venv/bin/activate
pip install "torch==2.7.0" "torchvision==0.22.0" "numpy<2.3" onnx onnx2torch coremltools
python3 Scripts/convert_u2netp_to_coreml.py
```

## 在 Xcode 整合（若專案檔沒有自動帶入）
1. 確認專案導覽列的 `Resources/U2Netp.mlpackage` 存在，且不是紅色（檔案遺失）。
2. 選取它 → 右側 File Inspector → **Target Membership** 勾選 Threadwise。
3. Target → Build Phases → **Compile Sources** 應包含 `U2Netp.mlpackage`（Xcode 會把它編成 `U2Netp.mlmodelc` 放進 App；程式用 `Bundle.main` 找 `U2Netp.mlmodelc`）。
4. Clean Build Folder 後重跑。若 Xcode 提示 `folder.mlpackage` 的檔案型別錯誤，把檔案從專案移除（Remove Reference）再拖進 Resources 重新加入即可。

## 授權聲明
U-2-Net — Copyright Xuebin Qin et al., Apache License 2.0
https://github.com/xuebinqin/U-2-Net/blob/master/LICENSE
建議在 App 的「關於／授權」頁列出此聲明。
