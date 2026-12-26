# M6 交付文件——「第一個有靈魂的版本」

> 2026-10-20 小葵交付。對應 Fable V3 T11（M6）規格：打包、斷網、7 天。
> 驗收線：雲端率 ≤30%；修正率三週遞減；Blue 主觀判定。

## 一、M6 四件套狀態

| 項目 | 狀態 | 證據 |
|---|---|---|
| ① localOnly 斷網全路徑 | ✅ | 10 任務 benchmark 於 localOnly 下跑：**雲端率 0%**（本地 9・雲端 0・未記錄 6）。E4B 超時時**誠實報錯不偷跑雲端**（T7④ 三處側門一票否決閘驗證有效）。9/10 通過（task 9 拒絕題＝E4B 長 prompt 過載，另案不阻斷） |
| ② 雲端率儀表 | ✅ | `CloudRateCard`（system 頁）＋ **`GET /soul_dashboard`**（8420，commit `96a3038b`）。實讀：21/21 本地、0% 雲端 |
| ③ 修正率週報 | ✅ | 同上 route＋UI（`_CorrectionWeeksRow`）。實讀：本週 116 輪 0 糾正（0.0%）、前兩週 0 輪（補記機制上線前） |
| ④ Blue 7 天實測 | ⏳ 基線已立（見下），待 Blue 開跑 | 驗收：雲端率 ≤30% 持續 7 天＋修正率三週遞減＋主觀判定 |

## 二、7 天實測基線（Day 0 = 2026-10-20）

- **雲端率**：0%（21 有記錄輪全本地；95 輪未記錄＝補記機制 10-17 上線前的歷史輪，誠實分類不計入）
- **修正率**：本週 0/116（0.0%）。⚠️ 0% 是「無糾正事件」非「零缺點」——CorrectionCatcher 攔截語意覆蓋率有限，第一週數字僅為基線，遞減趨勢從第二週起才有意義
- **K1 樣本**：causal ledger 242 筆有效 K1 記帳（need_memory_lookup 157、general_chat 85）；配對 13——自訓練觸發器（`995fc9e3`）已就位，≥200 accepted 配對自動開訓
- **靈魂血管全景**：E4B 18789（主腦）＋EG2 18890（嵌入）＋K1 頭＋M2 語氣層（15K chars 預算版）＋羅盤紅旗白天開口＋事件帳本 hash chain

## 三、給 Blue 的 7 天實測操作說明

1. **日常用就好**——不用改變使用習慣。數據自動累積（event_ledger 每輪落帳）
2. **看儀表**：App「系統」頁 → 雲端率儀表卡（7 天逐輪記錄可滾動）；或 `GET localhost:8420/soul_dashboard`
3. **localOnly 模式**（斷網血管）：8420 `POST /set_local_only {"enabled":true}` 或 UI 設定——斷網時一切照常，模型回答變慢（E4B）但不會偷跑雲端
4. **Day 7 驗收**：小葵自動拉 `/soul_dashboard` 出週報——雲端率 ≤30%＋修正率趨勢＋主觀體感由 Blue 判定

## 四、遺留（不阻斷 M6）

- task 9 拒絕題：E4B 對「工具逃逸拒絕」長 prompt 過載（183s 超時）——E4B 能力邊界，非 localOnly 缺陷。雲端模式通過（前輪驗證）
- 修正率前兩週 0 輪：補記機制 10-17 上線，歷史無法回補——趨勢從本週起算
- 95 輪未記錄：同上，誠實分類

## 五、commit 鏈（M6 相關）

- `96a3038b` — /soul_dashboard route（M6②③ 8420 通道）
- `869b78ea` — glm 400 assistant-結尾修復（斷網 fallback 安全性）
- `9844000e` — 開光 benchmark 工具（M6① 的驗證器）
- T11②③（10-17）— cloudRateStats/correctionWeeklyReport/recentTurns＋CloudRateCard UI
- T7④（10-16）— localOnly 一票否決三處側門修復
