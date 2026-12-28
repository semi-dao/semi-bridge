# 橋樑計畫 Agent 交接總覽

> 交接日期：2026-06-24
> 專案根目錄：`/data/橋樑計劃`（外接碟，已封存）
> Flutter App 根目錄：`~/Developer/bridge_app`（系統碟本尊，2026-08-04 搬移完成）

> **⚠️ 重要路徑更新（2026-08-10）**：
> - 所有開發工作請在系統碟本尊 `~/Developer/bridge_app` 進行
> - 外接碟舊路徑 `/data/橋樑計劃/03-App-原始碼/bridge_app` 已封存，**不得修改**

## 交接檔案

1. `完整檔案清單_機器生成.txt`
   - 目前專案扣除 `.git`、`build`、`.dart_tool` 後的完整檔案列表。
   - 這份用來保證「不漏檔」。

2. `橋樑計畫_檔案地圖與模組導覽.md`
   - 人工整理的檔案地圖。
   - 說明每個資料夾、核心文件、Flutter 模組、測試與工具各自負責什麼。

3. `橋樑計畫_對話補遺與未寫入文件概念.md`
   - 目前文件裡不一定完整覆蓋，但在長期對話中已經形成共識的重要產品概念。
   - 下一個 Agent 必讀，否則會只看見程式，漏掉產品靈魂。

## 下一個 Agent 的最短接手路徑

請依序閱讀：

1. `/data/橋樑計劃/09-Agent交接文件/橋樑計畫_檔案地圖與模組導覽.md`
2. `/data/橋樑計劃/09-Agent交接文件/橋樑計畫_對話補遺與未寫入文件概念.md`
3. `/data/橋樑計劃/02-架構設計/bridge-core-functions-and-architecture.md`
4. `/data/橋樑計劃/02-架構設計/core-structure-transurfing-engine.md`
5. `/data/橋樑計劃/02-架構設計/open-bridge-oasis-manifesto-and-dao-roadmap.md`
6. `/data/橋樑計劃/03-App-原始碼/bridge_app/CONTEXT.md`
7. `/data/橋樑計劃/03-App-原始碼/bridge_app/lib/app.dart`
8. `/data/橋樑計劃/03-App-原始碼/bridge_app/lib/screens/chat_screen.dart`

## 目前開發重點

目前主線是：

- 門：正式橋能力 v0
- 水流：任務收尾歸檔 + 資產標籤調用閉環
- 核心目標：讓 Agent 不只是聊天，而是真的理解意圖、調用已有資產、組裝工具、產出成果、標記歸檔，下一次任務能重用既有成果。

近期剛處理：

- 內建語音輸入 v0。
- 語音轉文字填入輸入框。
- 支援使用者手動刪字、選字、插入後續講，不再重複貼回前面整段辨識文字。

## 2026-06-24 本日修正摘要

### P0 已修正（以利沙執行）
- Vision Bridge：空 prompt 不自動分析，改為詢問使用者意圖
- 意圖判斷：_suggestedBridgeTypes() 加語境過濾（conversationalFileTopic / analysisFirst）
- 意圖判斷：chat_screen.dart 的能力缺口卡觸發統一走 Spine，移除平行路徑
- 意圖判斷：「只有圖片無文字」在 _sendMessage() 加 early-exit
- 搜尋橋：模型名稱從 gpt-5.5 修正為 gpt-4o

### 第二波補充（同日）
- chat_screen.dart Sprint 1：Card Data Models 移入 lib/models/chat_card_data.dart（18 個 class/常數）
- chat_screen.dart Sprint 2：Intent 函數移入 lib/services/chat_intent_router.dart（8 個函數）
- 搜尋橋：來源卡 UI 渲染補完（粗體標題 + 藍色 URL，上限 3 筆）
- 文件產出橋：workflowActions 完成狀態持久化補完

### 第三波補充（同日）
- chat_screen.dart Sprint 5：BridgeEvidenceCard + SearchEvidenceCard 拆出 → lib/widgets/bridge_cards/
- chat_screen.dart Sprint 6：DocumentExportCard 拆出 → lib/widgets/bridge_cards/document_export_card.dart
- chat_screen.dart 目前約 10,000 行（從 12,562 行持續瘦身中）
- 下一步：Sprint 7 CompanionPresenceLayer（前置準備中）

### 第四波補充（同日）
- Sprint 7 前置：companion_status_helper.dart 建立（迦勒 GLM5.2）
- Sprint 7：CompanionPresenceLayer widget 抽出（以利沙 GLM5.2）
- chat_screen.dart 目前 9,998 行（目標 ~1,500 行）
- 下一步：Sprint 8 ChatController（最終整理，約瑟規劃中）

### 第五波補充（2026-06-24 收尾）
- Sprint 8 Step 1-6 全部完成（以利沙 GLM5.2 執行）
  - Step 1-2：ChatController skeleton + conversation management
  - Step 3：ProjectDoor 整合
  - Step 4：ManagedFolderGuard → ChatController
  - Step 4-5：Brain/Companion 狀態管理 → ChatController
  - Step 6：sendMessage + executeBridgeAction 收斂完成（最後一塊業務邏輯抽出）
- chat_controller.dart 建立於 `lib/controllers/chat_controller.dart`，共 4,225 行
  - 承接 `_sendMessage`、`_executeBridgeAction` 等所有業務邏輯
  - chat_screen.dart 與 controller 之間已建立乾淨呼叫邊界
- chat_screen.dart：12,562 → 8,510 行（-32%，共減 4,052 行）
  - 業務邏輯與 UI 元件已分離
  - chat_screen.dart 現為純 View 層，狀態與流程由 controller 接管
- 累計共 11 個模組從 chat_screen.dart 抽出（Sprint 1-8 合計）
  - Sprint 1：Card Data Models → lib/models/chat_card_data.dart
  - Sprint 2：Intent 函數 → lib/services/chat_intent_router.dart
  - Sprint 5：BridgeEvidenceCard + SearchEvidenceCard → lib/widgets/bridge_cards/
  - Sprint 6：DocumentExportCard → lib/widgets/bridge_cards/document_export_card.dart
  - Sprint 7：CompanionPresenceLayer + companion_status_helper → lib/widgets/bridge_cards/
  - Sprint 8：ChatController（含 ManagedFolderGuard、Brain/Companion、sendMessage、executeBridgeAction）
- 下一步：明日繼續，優先讓 APP build 起來驗證功能正確性
  - 預期需執行 `flutter build`、smoke test、`flutter analyze` 全綠
  - 確認 11 個模組的 import 路徑與呼叫契約都接得起來
  - 回歸測試：發送訊息、觸發搜尋橋、文件產出橋、桌面整理橋、替身狀態切換

### 下一條水流（待執行）
- 搜尋橋：來源時間戳萃取
- 文件產出橋：mediaUrl 改為三格式陣列
- 桌面整理橋：計畫可讀化、掃描上限告知、執行階段用已儲存計畫
- 「任務初期沿用資產」真正接成任務前查詢、任務後歸檔的閉環
- 桌面捷徑 / build 權限 / cache 驗證後再進下一輪 Sprint

## 注意事項

- 工作樹目前有許多未提交修改，包含多個水流累積內容。接手前請先看 `git status`。
- Flutter 全域 cache 可能需要非沙盒權限才能 build。
- 桌面捷徑 `/Users/semiwasabi/Desktop/橋樑APP.app` 是 symlink，指向 `build/macos/Build/Products/Debug/bridge_app.app`。
- 使用者未來不打算保留 Web 作正式產品；Web 目前主要是開發預覽。正式目標是桌面 App + 手機 App + 智慧眼鏡 App。
