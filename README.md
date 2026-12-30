# Threadwise

> A smarter way to understand and care for your wardrobe.

以衣物照護為主、智慧衣櫃管理為輔的 iOS App。解決衣物沒有洗標、看不懂洗標、不確定材質，以及照護紀錄分散的問題。

## 主要功能
> 以下依 `main`（含 PR #20 重複衣物提醒）的程式碼逐項核對。**專案從未在 Xcode 實際編譯或在模擬器／真機驗證**，各功能的實測狀態請見「分階段驗收」。

**帳號**
- Email／密碼註冊、登入、登出、重開 App 恢復登入狀態（Firebase Authentication）

**衣櫃（Wardrobe）**
- 新增、查看、編輯、刪除衣物；搜尋；可依類型或依季節瀏覽
- 批次匯入：一次選多張照片，逐件確認後存入
- 批次刪除：進入選取模式後一次刪除多件
- 新增衣物時可直接拍照，或從相簿選取
- 重複衣物提醒：新增時先以本機規則（相同照片指紋、名稱／類別／顏色相近）比對；有候選、有照片且有網路時，再請 Gemini 做視覺確認。僅提醒，由使用者決定是否仍要存入，不會自動合併或阻擋。Scan、手動新增、批次匯入共用同一套判斷
- 去背：衣物照片自動去背。優先用 Vision 前景遮罩，備援為內建 Core ML U²-Netp 模型，最後是邊緣色彩規則；全部失敗則顯示完整原圖（細節見 [docs/CUTOUT_COREML.md](docs/CUTOUT_COREML.md)）

**Scan 與照護**
- 拍照或選取衣物照片，由 AI 推測材質、信心、依據與限制，再由使用者選擇「正確／修改／無法確認」
- AI 分析後自動帶入名稱、類別、顏色、季節
- 洗標：可同時提供衣物與洗標照片，洗標會綁定在衣物詳情頁；也可只拍洗標做一次性判斷（不儲存）
- 照護指南分區顯示，可存入衣櫃並再次查看
- 照護紀錄：於衣物詳細頁與 Profile 查看

**穿搭（OOTD）**
- 月曆每格顯示當天穿搭縮圖與最高溫，點空白日期新增，點有照片的日期看詳情
- 紀錄地點與氣溫（Open-Meteo，需網路）；定位被拒或模擬器無位置時改用台北，可手動修改
- 選全身照後，AI 辨識衣物並與衣櫃比對；找到的對應衣物需使用者確認後才會連結，衣櫃變動後可重新比對
- 更換 OOTD 照片時，可選擇保留已確認的連結或全部清除
- 照片自動調整：以 Vision 在裝置端偵測人物，產生 9:16 調整版（不修改原圖），可在詳情頁關閉
- 穿搭推薦：依當天氣溫、天氣與衣櫃衣物由 AI 推薦一套搭配，可換一套或存成 OOTD

**旅行打包清單**
- 在 Profile 進入；輸入目的地、日期與旅行性質，產生打包清單（`Services/TravelService.swift`、`Views/Travel/`）

**其他**
- TipKit 操作提示、繁體中文／英文介面

## 技術與相依
- UI／資料：SwiftUI、SwiftData、TipKit
- Firebase（Swift Package，`firebase-ios-sdk` 13.3.0 以上）：Authentication、AI Logic（Gemini `gemini-3.5-flash-lite`，定義於 `Utilities/Constants.swift`）、App Check
- 系統框架：CoreLocation、Vision、Core ML
- 外部服務：Open-Meteo（天氣與地點搜尋，免金鑰）
- 去背模型：U²-Netp（Apache-2.0）

## 環境需求
Xcode 26.2 以上、iOS 17 以上（專案 Deployment Target 為 17.0）。

## 安裝與設定

### 1. Firebase 專案
1. 到 [Firebase Console](https://console.firebase.google.com) 建立專案。
2. 新增 iOS App。專案預設 Bundle ID 為 `com.mirloss956.Threadwise`，建議改成自己的，並同步修改 Xcode 的 Signing & Capabilities。
3. 下載 `GoogleService-Info.plist`，放進 `Threadwise/` 資料夾（與 `App/` 同層）並確認已加入 Target。**此檔含專案金鑰，已列入 `.gitignore`、不在 repo 內，需自行放入**；缺少時 App 會顯示設定提示而不是登入畫面。
4. Authentication → Sign-in method → 啟用 **Email/Password**。

### 2. Gemini（Firebase AI Logic）
1. Firebase Console → AI Logic → 依引導啟用 **Gemini Developer API**。
2. App 內不需要另外填 Gemini API Key，請勿把 Gemini Key 寫進程式。

### 3. App Check
1. Debug 版使用 App Check debug provider：在 Xcode 執行 App，從 Console 找到 debug token。
2. Firebase Console → App Check → Apps → Manage debug tokens，新增該 token。
3. 未登記時 AI 分析會失敗。
4. Release 版使用 DeviceCheck，需另外在 Firebase Console 註冊。

### 4. Core ML 去背模型
- 模型檔位於 `Threadwise/Resources/U2Netp.mlpackage`（約 2.5 MB，已在 git 內），不需另外下載。
- 若 Xcode 找不到或檔案顯示紅色，請依 [docs/CUTOUT_COREML.md](docs/CUTOUT_COREML.md) 檢查 Target Membership 與 Compile Sources；該文件也說明如何用 `Scripts/convert_u2netp_to_coreml.py` 重新產生模型與授權聲明。

### 5. 執行
開啟 `Threadwise.xcodeproj`，等 Swift Package 下載完成，選模擬器後按 Run。
模擬器的相簿沒有照片時，直接把照片拖進模擬器即可。

## 分階段驗收
以下皆**尚未實測**，請在 Xcode 編譯後逐項勾選。

- [ ] 1. 可編譯，四個 Tab（今日穿搭、Scan、Wardrobe、Profile）可切換
- [ ] 2. 註冊、錯誤密碼提示、登出、重開 App 仍登入
- [ ] 3. 衣物新增、編輯、刪除、搜尋、分類篩選，重開後保留；兩個帳號資料不混合
- [ ] 4. 批次匯入與批次刪除
- [ ] 5. Scan：選照片並預覽；材質分析回傳材質、信心、依據、限制；正確／修改／無法確認；自動帶入名稱、類別、顏色、季節
- [ ] 6. 洗標綁定衣物；照護指南分區顯示、可存入衣櫃並再次查看
- [ ] 7. 新增照護紀錄，於詳細頁與 Profile 查看
- [ ] 8. 新增已有類似衣物時出現重複提醒，並可選擇仍要存入
- [ ] 9. OOTD：月曆新增、地點與氣溫、AI 辨識並比對衣櫃、確認／重新比對連結
- [ ] 10. 更換 OOTD 照片（保留／清除連結）與自動調整
- [ ] 11. 穿搭推薦、換一套、存成 OOTD
- [ ] 12. 旅行打包清單建立與查看
- [ ] 13. 去背：模擬器（Core ML）與真機（Vision 優先）效果；失敗時顯示原圖
- [ ] 14. TipKit 提示顯示並可關閉；切換繁中／英文介面
- [ ] 15. 關閉網路測試錯誤與重試

## 與設計說明書的差異
- 已實作設計說明書未涵蓋或後來新增的功能：App 內相機拍照、穿搭推薦、OOTD、旅行打包清單、批次匯入／刪除、重複衣物提醒、Core ML 去背。
- 照護紀錄為手動新增，沒有排程或推播提醒（未實作）。
- 資料只存在本機，沒有雲端同步。

## 已知限制
- 照片無法確認真實纖維成分，結果僅為推測。
- 資料只存在本機（SwiftData），沒有雲端同步。
- 沒有推播或本機通知提醒（未實作）。
- 模擬器上 Vision 前景遮罩多半不可用，會改走 Core ML；Core ML 輸入為 320×320，邊緣較粗，蕾絲、流蘇等細碎鏤空可能被糊掉。
- AI 功能需要網路與 App Check 設定；Open-Meteo 同樣需要網路。
- 重複衣物提醒僅為提示，AI 視覺確認失敗或離線時只用本機規則。
- 資料模型有調整時（例如 `OutfitEntry`），若啟動閃退，刪除模擬器上的 App 重裝。
- 尚未在 Xcode 編譯與實機驗證。

## TipKit 與多國語言
- **TipKit：** `Components/AppTips.swift` 定義 4 個提示（Scan、OOTD 月曆、衣櫃、衣物詳細頁），按 × 關閉後不再出現；想重看請刪除 App 重裝。
- **多國語言：** `Resources/Localizable.xcstrings`（介面）與 `InfoPlist.xcstrings`（相機、定位權限說明），支援繁體中文與英文，跟隨系統語言。
  - 模擬器切換：Settings → General → Language & Region；或 Xcode → Product → Scheme → Edit Scheme → Run → Options → App Language。
  - 存進資料庫的固定值（類型、季節、洗滌方式）維持中文，只在顯示時翻譯，所以切換語言不會影響既有資料。
  - 英文模式下，Gemini 會改用英文回覆；回覆內容本身不會事後翻譯。

## 專案結構
```
Threadwise/
├── App/          App 入口、狀態、Firebase／App Check 設定
├── Models/       SwiftData 模型（Garment、OutfitEntry、CareRecord、TravelPackingList…）
├── ViewModels/   各畫面的狀態與邏輯
├── Views/        Authentication、Scan、Wardrobe、Outfit、Travel、Profile
├── Components/   共用元件（相機、洗標掃描、TipKit、重複提醒視圖…）
├── Services/     Auth、Gemini、Weather、ImageService（去背）、DuplicateDetector、PhotoAutoFit、TravelService
├── Utilities/    常數、字型、顏色、在地化
└── Resources/    Assets、Localizable／InfoPlist、U2Netp.mlpackage
Scripts/          Core ML 轉換與去背檢查腳本
docs/             CUTOUT_COREML.md
```
