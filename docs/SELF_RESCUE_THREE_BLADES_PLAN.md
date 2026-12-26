# 自救三刀——Safe Mode／黑盒子／熔斷器（Blue 2026-10-31 開案）

> 起源：10-30 暴衝案（備份搬入監看根目錄 → 素材索引器吃 62,726 筆 → Dart heap 83GB → jetsam 連環殺 App）。
> Blue 問：「使用者沒有終端機，App 如何自救？」→ 定案：自救必須產品化。
> 治本前兩刀（排除 04-備份＋清索引）已落地：commit `ff38072e`（回歸鎖 5 測試全綠）、DB 71k→8,266 筆、04-備份 0 殘留。
> 本案範圍＝三件**新增自救能力**：Safe Mode、診斷黑盒子、索引熔斷器。

## 設計鐵則（全案通用）

- App 內自救，零終端機依賴——使用者永遠不該需要知道 jetsam 這個詞
- 誠實 UI：寧紅字不假成功；Safe Mode 進入時必須明顯可見、可解釋、可退出
- 記憶體鐵律（10-30 案教訓）：任何索引/嵌入循環必須有天花板與熔斷
- 每刀附測試；本案收尾全部通過才算落地（反重複工鐵律：跑兩次才修的不算修）

---

## 刀一：Safe Mode（崩潰迴圈偵測＋降級啟動）

**一句話**：連續崩潰後，下次啟動自動降級——先活著，再談修。

### 機制
1. `CrashGuard` 服務（新檔 `lib/services/system/crash_guard.dart`）：
   - App 每次啟動寫 heartbeat 檔（App Support/`crash_guard.json`：啟動時間戳陣列）
   - 啟動時檢查：**10 分鐘內第 3 次啟動** → 進 Safe Mode（可持續觀察調整）
   - 優雅退出（lifecycle detached）會清 heartbeat——正常關閉不算崩潰
2. Safe Mode 下停用：
   - `IncrementalIngestService.start()`（素材索引＝10-30 案暴衝源）
   - VectorSketch / embedding 補嵌鏈
   - 本地模型自動排程（LocalModelScheduler 降為手動）
3. Safe Mode UI：
   - 頂部黃色橫幅（非彈窗——「確認類走全域對話」鐵則）：「安全模式：系統偵測到 App 最近異常重啟，已暫停背景索引。你的資料完好無損。」
   - 兩顆按鈕：〔重試背景服務〕（退出 Safe Mode 並重掃）／〔匯出診斷報告〕（→ 刀二）
4. 接線點：`main.dart` 啟動序列 + `brain_container_service.dart:221`（AutoIngest start 前擋）

### 測試
- `test/system/crash_guard_test.dart`：3 次/10 分鐘觸發、優雅退出清零、持久化 round-trip

---

## 刀二：診斷黑盒子（系統頁「診斷報告」卡）

**一句話**：崩潰不留死無對證——App 自己的 flight recorder，一鍵匯出給人看或給 agent 讀。

### 機制
1. `DiagnosticBox` 服務（新檔 `lib/services/system/diagnostic_box.dart`）：
   - 持續收集 ring buffer（上限 200 條）：啟動/關閉、Safe Mode 事件、崩潰（`/tmp/bridge_ui_crash.log` 尾端）、AutoIngest 狀態變化、熔斷器觸發（刀三）、jetsam 線索（系統記憶體壓力事件）
   - 存 App Support/`diagnostic_box.jsonl`（append-only，檔案超過 1MB 自動輪替）
2. 系統頁新卡 `lib/widgets/settings/diagnostic_card.dart`（位置：WatchdogToggleCard 下方）：
   - 最近事件摘要（3 條）＋〔匯出診斷報告〕按鈕
   - 匯出 = 整理成 markdown 報告寫到使用者指定處（預設 ~/Desktop/bridge-diagnostic-<date>.md；用 file_picker 讓使用者選）
   - 報告含白話摘要段（給人）＋技術附錄（給 agent/工程師）
3. MCP 工具 `diagnostic_report`（bridge_mcp_server 新 case）：agent 可讀黑盒子讀——**會講人話的免疫系統**，小橋在 Safe Mode 下能讀自己的黑盒子跟使用者白話解釋
4. 報告零敏感外洩：路徑只到根目錄層、無 token、無對話內容（資料主權紅線）

### 測試
- `test/system/diagnostic_box_test.dart`：ring buffer 上限、輪替、markdown 匯出含白話段

---

## 刀三：索引熔斷器（防暴衝的保險絲）

**一句話**：寧可暫停，不可暴衝——單輪掃描量異常就停機待人工確認。

### 機制（兩道閘）
1. **閘 A：單輪檔案數熔斷**（`asset_index_service.dart` `_scanDirectory` 內）：
   - 單輪 fullScan 累積 records 數 **> 10,000** → 停止掃描，回拋 `ScanAbortedException(root, count)`
   - IncrementalIngestService 攔截 → 寫狀態 `circuit_open: <root> 單輪 <N> 筆超過上限` → **該 root 暫停後續自動重掃**（從 watcher 移除／加入冷卻黑名單），直到使用者或 agent 透過 MCP/UI 明確重試
   - 觸發時同步寫 DiagnosticBox（刀二）＋活動中心告警（BackgroundTaskRegistry）
2. **閘 B：嵌入佇列熔斷**（`generateEmbeddings` 進場）：
   - pending 檔案數 **> 5,000** → 拒跑本輪，狀態 `circuit_open: pending <N> 超過上限`，同樣暫停該循環待確認
   - 防的是「索引已進去、嵌入循環慢慢燒」的第二階段暴衝（10-30 案 embed_audit 爆 4,976 筆/日）
3. UI 白話呈現：活動中心「自動檔案巡邏」卡顯示熔斷狀態＋〔重試〕按鈕；`rescan` MCP 工具回應帶熔斷狀態
4. 閾值可調：`brain_meta` 鍵 `ingest_circuit_limits`（JSON，預設 10000/5000），未來設定頁可調

### 測試
- `test/vector_db/ingest_circuit_breaker_test.dart`：
  - 閘 A：種大量檔案觸發熔斷（tmp 目錄），驗證 DB 筆數 < 上限、狀態寫入、root 進冷卻
  - 閘 B：pending 超限拒跑、明確重試後恢復
- 回歸：既有 `04-備份` 排除測試（`ff38072e`）必須仍綠

---

## 執行順序與驗收

1. 刀三（熔斷器）→ 刀一（Safe Mode）→ 刀二（黑盒子＋UI 卡＋MCP 工具）
   - 理由：熔斷器是行為改變核心；Safe Mode 依賴 CrashGuard 但 UI 動面小；黑盒子要收三者的訊號所以最後接線
2. 每刀：實作 → `flutter analyze` → `flutter test`（新測試＋回歸）→ commit（分刀 commit）
3. 最終驗收（Blue 親測項）：
   - 模擬暴衝（tmp 目錄種 12k 檔案）→ 熔斷跳脫＋活動中心告警＋無記憶體暴衝
   - 連殺 App 3 次 → 第 3 次啟動進 Safe Mode、橫幅在、背景服務停
   - 系統頁匯出診斷報告 → 檔案落地、白話段可讀
   - **開 App 實測前會先向 Blue 報佔用**

## 邊界（明確不做）

- 不做遙測上傳（L4 留給未來開源版＋使用者同意制）
- 不做隨 App 出貨的背景 daemon（L5——架構可行但本案不擴）
- 不動 launchd watchdog（它已證明有效——10-30 案就是它拉起 App 的）
- 不改既有排除清單（04-備份已在前案落地）
