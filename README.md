# Threadwise

> A smarter way to understand and care for your wardrobe.

以衣物照護為主、智慧衣櫃管理為輔的 iOS App。解決衣物沒有洗標、看不懂洗標、不確定材質，以及照護紀錄分散的問題。

## 主要功能
- Email/Password 註冊、登入、登出、狀態恢復
- 衣櫃新增、查看、編輯、刪除、搜尋、分類
- 布料照片 AI 材質推測、人工確認、照護指南
- 照護紀錄
- 穿搭推薦：依當天氣溫、天氣與衣櫃衣物，由 AI 推薦一套搭配，可換一套或一鍵存成 OOTD

## 技術
SwiftUI、SwiftData、Firebase Authentication、Firebase AI Logic（Gemini `gemini-4-hydrogen`）、App Check

## 環境需求
Xcode 26.2 以上、iOS 17 以上

## 安裝與設定

### 1. Firebase 專案
1. 到 [Firebase Console](https://console.firebase.google.com) 建立專案。
2. 新增 iOS App。Bundle ID 預設為 `com.example.Threadwise`，建議改成自己的，並同步修改 Xcode 的 Signing & Capabilities。
3. 下載 `GoogleService-Info.plist`，放進 `StylaDay/` 資料夾（與 `App/` 同層）。
4. Authentication → Sign-in method → 啟用 **Email/Password**。

### 2. Gemini（Firebase AI Logic）
1. Firebase Console → AI Logic → 依引導啟用 **Gemini Developer API**。
2. App 內不需要另外填 Gemini API Key，請勿把 Gemini Key 寫進程式。

### 3. App Check
1. 在 Xcode 執行 App，從 Console 找到 App Check debug token。
2. Firebase Console → App Check → Apps → Manage debug tokens，新增該 token。
3. 未登記時 AI 分析會失敗。

正式上架版本使用 DeviceCheck，需另外在 Firebase Console 註冊。

### 4. 執行
開啟 `StylaDay.xcodeproj`，等 Swift Package 下載完成，選模擬器後按 Run。
模擬器的相簿沒有布料照片時，直接把照片拖進模擬器即可。

## 分階段驗收
- [ ] 1. 可編譯，四個 Tab 可切換
- [ ] 2. 註冊、錯誤密碼提示、登出、重開 App 仍登入
- [ ] 3. 衣物新增、編輯、刪除、重開後保留；兩個帳號資料不混合
- [ ] 4. 可選照片並預覽
- [ ] 5. Analyze Fabric 回傳材質、信心、依據、限制
- [ ] 6. 正確／修改／無法確認三種選擇
- [ ] 7. 照護指南分區顯示，可存入衣櫃並再次查看
- [ ] 8. 新增照護紀錄，於詳細頁與 Profile 查看
- [ ] 9. 關閉網路測試錯誤與重試

## 已知限制
- 照片無法確認真實纖維成分，結果僅為推測。
- 資料只存在本機，沒有雲端同步。
- 首頁主視覺是程式繪製的織紋，可換成自己拍的布料照片。

## 穿搭月曆（OOTD）
- 底部有 **OOTD** Tab：月曆每格顯示當天穿搭縮圖與最高溫，點空白日期新增，點有照片的日期看詳情。
- 選全身照後，Gemini 會辨識衣物並自動收進衣櫃（同類型且同顏色視為已存在，只建立關聯）。
- 氣溫由 Open-Meteo 取得（免金鑰、需網路）；位置用定位，拒絕授權或模擬器無位置時改用台北，可手動修改。
- 資料模型多了 `OutfitEntry`；若啟動閃退，刪除模擬器上的 App 重裝。

## TipKit 與多國語言
- **TipKit：** `Components/AppTips.swift` 定義 4 個提示（Scan、OOTD 月曆、衣櫃、衣物詳細頁），按 × 關閉後不再出現；想重看請刪除 App 重裝。
- **多國語言：** `Resources/Localizable.xcstrings`（介面）與 `InfoPlist.xcstrings`（相機、定位權限說明），支援繁體中文與英文，跟隨系統語言。
  - 模擬器切換：Settings → General → Language & Region；或 Xcode → Product → Scheme → Edit Scheme → Run → Options → App Language。
  - 存進資料庫的固定值（類型、季節、洗滌方式）維持中文，只在顯示時翻譯，所以切換語言不會影響既有資料。
  - 英文模式下，Gemini 會改用英文回覆；回覆內容本身不會事後翻譯。
