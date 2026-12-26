# Spec：主動回應 → 待決策卡閉環（Decision Card Loop）

> **狀態**：Draft v1（2026-11-03，小葵）
> **Blue 拍板**：2026-11-03「B」——主架構升級：待決策事項從「斷頭線」變成「討論完 → 拍板 → 執行 → 結案」的閉環。
> **病例**：2026-11-03 10:35–10:46。羅盤精靈開話報紅旗（K1 62%、傷口 16 筆、認知傷口）→ Blue 問「這題你建議該如何調整？」→ 小橋 22 次工具收集證據後，最後一輪 LLM 大 context 連三次 90s 逾時 → 罐頭道歉收場。且同樣三面紅旗 10/29–11/3 **每天重報**：沒有結案機制，使用者回應了紅旗也不知道。
> **附帶 bug**（本 spec 一併修）：紅旗三路觸發搶閘 → 同訊息 4 秒內開 3 個對話（10/29 五連發、11/3 三連發）。

---

## 0. 病根解剖（為什麼會卡）

| # | 病根 | 鐵證 |
|---|---|---|
| 1 | **紅旗無生命週期**——只是 compass_meta 裡的一行文字，報完就斷頭，使用者回應與紅旗之間沒有任何連結 | speak_redflags_2026-11-03 與 10/29 內容逐字相同，連報 6 天 |
| 2 | **逾時重試打同一顆石頭**——最後一輪 context 最大（22 輪工具結果堆疊）+ glm-5.3 強制思考 → 90s 必逾時；三次重試同 prompt 重打，註定失敗 | budget_ledger：promptHash `7c645c23` 三筆，間隔正好 90s |
| 3 | **去重搶閘 race**——白天紅旗路每小時檢查 + 前景 resumed 沖出 + 夢路，三條路同時報，`_reportedToday()` 讀→判→寫非原子 | 11/3 10:34:59/10:35:01/10:35:03 三個 proactive session；10/29 16:57:57–16:58:28 五連發 |
| 4 | **run_terminal 白名單缺 timeout/sqlite3**——agent 想查 DB 被機制性擋下（5 次），只能繞路 grep/find | actionTrail：`timeout 10 sqlite3 …` ✗ ×3、`timeout 10 find …` ✗ ×2 |
| 5 | **建議→拍板→執行沒有軌道**——「決策引導守則」只存在於 prompt（教模型），沒有結構化載體（教系統） | Blue 回「建議如何調整」後只能靠 LLM 自由發揮，無選項、無拍板記錄、無結案 |

## 1. 北極星

使用者收到主動回報 → 跟 agent 討論 → **拍板** → agent 執行 → **卡片結案，紅旗不再重報**。
「主動回應」頻道從「每天的廣播」變成「一條條有始有終的線」。

## 2. 資料模型：DecisionCard

新表 `decision_cards`（compass_store.db，羅盤體系的真相源）：

```sql
CREATE TABLE decision_cards (
  id TEXT PRIMARY KEY,              -- dc_<epoch_ms>
  title TEXT NOT NULL,              -- 「K1 escalate 率 62% 過高」
  body TEXT,                        -- 證據摘要（紅旗原文＋數據）
  category_key TEXT NOT NULL,       -- 紅旗類別鍵（redFlagCategoryKey，同類歸一）
  status TEXT NOT NULL DEFAULT 'open',  -- open → discussing → awaiting_decision → executing → done / dismissed
  options_json TEXT,                -- [{id, label, detail, recommended}]——agent 給的選項
  chosen_option_id TEXT,            -- 使用者拍板的選項
  conversation_id TEXT,             -- 開話的 proactive session id（回討論的入口）
  source TEXT,                      -- daytime_heartbeat / dream / manual
  opened_at TEXT NOT NULL,
  decided_at TEXT,
  closed_at TEXT,
  close_reason TEXT                 -- resolved（已解決）/ dismissed（本輪不處理）/ expired
);
```

**生命週期狀態機**：

```
        ┌──────────────────────────────────────────────┐
        │  紅旗三路（heartbeat/dream/resumed 沖出）       │
        └──────────────┬───────────────────────────────┘
                       ▼
   [同 category_key 有 open/awaiting 卡？]──有──► 靜默（紅旗已有卡，不重複開）
                       │無
                       ▼
                 開卡（open）＋開話（proactive session，綁 conversation_id）
                       ▼
        使用者回應（任何訊息）──► discussing
                       ▼
        agent 給 2-3 選項（選項寫進 options_json）──► awaiting_decision
                       ▼
        使用者拍板（選了選項／說「就照建議」）──► 拍板記錄（chosen_option_id）
                       ▼
        agent 執行（有工具呼叫、有驗證）──► done（close_reason=resolved）
        使用者說「先不處理」──► dismissed（本日不再報；同類紅旗冷卻 7 天）
```

**去重鐵則（治三連發）**：開卡前先查「同 category_key 已有未結案卡」→ 有則跳過。
DecisionCardStore 開卡用 SQLite 事務（INSERT + SELECT 同一個交易），天然原子——比修 compass_meta 搶閘更根本，因為**卡片本身就是新的去重真相源**。

## 3. 拍板偵測：兩層

**層 1（結構層，精準）**：awaiting_decision 卡在 UI 上帶選項按鈕（見 §4），點按鈕＝拍板，零歧義。
**層 2（語意層，chat_controller v1 語感詞庫接線）**：使用者在對話裡說「就照第二個做」「先不用」——沿用 `applyImplicitDreamAdjudication` 同款機制，偵測到裁決語句 → 自動記拍板。語意層不確定時，agent 主動問一句確認（誠實，不猜）。

**拍板即入帳**：`compass_rule_changes` 加一筆決策記錄（誰拍板、選了什麼、依據哪張卡）——決策有審計軌。

## 3.5 紅旗「先不處理」也要能結案

現況只會重報。新增：使用者說「先不處理／我知道了」→ dismissed 結案。**dismissed 後同類紅旗冷卻 7 天**（compass_meta 記 `redflag_cooldown_<category_key>` = 日期）——既尊重「不要」（拒絕也是授權鐵則），又不會永遠閉嘴漏掉真惡化。

## 4. UI：主動回應側欄升級

- 側欄「主動回應」區的 session 卡：未結案卡顯示**狀態 chip**（待討論/討論中/**等你拍板**（醒目琥珀）/執行中/已結案）——chip 定寬防爆條（UI 鐵則）
- awaiting_decision 狀態：對話內訊息附**選項按鈕列**（2-3 顆，Tier 樣式，非 Material 預設）；選項也以文字列在訊息內（純文字讀取器相容）
- done/dismissed：卡片打勾＋灰化，session 留存（歷史不刪）
- 狀態顯示單一真相源＝decision_cards 表（UI 只讀，不自行快取）——多處狀態同真相源鐵則

## 5. 逾時聰明重試（治卡關本體）

agent_loop.dart 逾時處（L916 附近）連續逾時時：
1. 第 1 次逾時：**先壓縮 context 再重試**——把已完成工具的結果塊截短（保留頭尾各 N 字＋「[已截斷]」標記），不是原封不動重打
2. 第 2 次逾時：再壓（更激進：工具結果全換摘要行）
3. 第 3 次仍逾時：誠實紅字結束＋**把已收集的證據落成一張 DecisionCard 草稿**（status=open，body 帶「證據已收集，待 agent 下輪整理」）——使用者的等待不白費，線不斷頭

## 6. 白名單補洞

`_allowedCommands` 補 `timeout`（macOS 有 /usr/bin/timeout）。**不補 sqlite3**——agent 可經由 timeout+受限查詢繞，但 sqlite3 直接開 DB 有寫入風險，維持現有「繞路 grep/find 讀檔」路線（本病例證明繞得通）。錯誤訊息改教材式：擋下時附「可用指令清單＋建議替代」（比照 compass_propose 案——工具報錯要當教材不只擋）。

## 7. 現場排解（本輪卡住的對話）

設計落地後，把 11/3 這張卡手動補開（status=discussing，把 22 次工具軌跡摘要進 body），小橋下輪帶著證據給選項——你這條線直接復活，不用重問。

## 8. 工程順序

| 步 | 內容 | 驗收 |
|---|---|---|
| 1 | DecisionCardStore（表＋事務開卡＋狀態轉移 API）＋單元測試 | 同類併發開卡僅 1 張（治三連發） |
| 2 | RedFlagReporter 改走開卡（同類有卡即靜默）；dismissed 冷卻 7 天 | 同紅旗連報 6 天再現 → 不可能 |
| 3 | agent 拍板流：awaiting_decision 時 prompt 注入「給 2-3 選項」＋選項寫回 options_json；chat_controller 語意拍板接線 | 狗糧：等下一輪紅旗走全程 |
| 3.5 | 逾時聰明重試＋逾時落卡（§5） | 重放 11/3 場景：大 context 案件不再三振斷頭 |
| 4 | UI：側欄狀態 chip＋選項按鈕列（Tier 樣式） | Blue 親自走一次流程 |
| 5 | 白名單補 timeout＋教材式錯誤訊息 | agent 查 DB 不再被擋 |

先實作 1–3（機制閉環，UI 最小變動），Blue 狗糧驗收通過後再上 4（完整 UI），5 獨立小刀隨時可上。
