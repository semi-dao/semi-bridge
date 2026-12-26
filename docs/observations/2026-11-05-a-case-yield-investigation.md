# 2026-11-05 A 案良率調查——小橋第一次完整自主調查（訓練材料）

> 觀察者：小葵（教練模式）。Blue 出題「A. 查良率——那 124 筆死在哪道過濾器」。
> 小橋執行：2026-11-05 11:56–15:31（約 3.5 小時，含三次逾時三振、Blue 兩次「Ａ繼續」喚醒）。
> 記錄來源：conversations.json「主動回應 11/4」238 則；工具軌跡 149 呼叫。

## 鐵則遵守評分（對照 11/3–11/4 立的七條）

| 鐵則 | 表現 |
|---|---|
| #6 承諾同行動 | ★ 每則「我先查 X」後都接工具呼叫，零空承諾 |
| #7 先查再答 | ★ 「探針檔沒落地（先前那次寫入失敗了，如實申報）」——失敗會自招 |
| 人話收尾 | ★ 結尾給 A/B/C 具體選項＋建議標記 |
| 白名單換路 | ★ 被擋 10+ 次（python3/sqlite3/sed/echo/awk/cd）全部換路成功：dart 探針、cat+head/tail、grep -B/-A |
| 逾時恢復 | ★ 三次三振後 Blue 喚醒，正確接上斷點不重考古 |

## 三個真兇（全部程式碼鐵證，小葵逐一驗收工作樹）

### 1. 訓練管線從未啟動（k1_auto_trainer.dart:207）
- 產生端（chat_controller.dart:1999）：`使用者最新訊息：\n$sanitizedMessage`——冒號後**先換行**
- 訓練端 regex `使用者最新訊息：(.*)`（multiLine: false）——`.` 不跨行→**永遠抓空字串**
- `text.isEmpty` 全數丟棄→樣本 0→自訓練 11/3 上線以來從未觸發
- 修：`RegExp(r'使用者最新訊息：\s*(.+)', dotAll: true)`（小橋修）

### 2. 插嘴 queue 跨對話污染（agent_loop.dart:180/224/803）
- queue 是 AgentLoop 單例成員：全檔只有 add（224）與 drain（803），**無 clear**
- `resetSessionStore()` 只換 session store——切換對話三入口（798/842/1023）全部繞過 queue
- 病：殘留插嘴被下一個 run（另一個對話）drain 進錯誤 context
- 修：resetSessionStore 補 `_userMessageQueue.clear()`＋控制組/實驗組測試（小橋寫；小葵補 setMode('engineering') 繞直通道——直通道單次 completion 不 drain queue，原測試測不到）

### 3. 刪除幽靈指標（bridge_desktop_screen.dart _deleteConversation）
- 刪當前對話後 prefs `currentId` 未清→重啟掛載空殼對話
- 修：刪除時比對 currentId，同步 clearCurrentId＋清 UI 欄位（小橋修）

## 未修發現（已記待決策卡）
- `calibration_breaker.dart _revokeLinkedBeliefs`：註解宣稱「只撤關聯信念」，實際 UPDATE `WHERE layer='L4' AND created_at >= datetime('now','-7 days')` **與熔斷信心區無關**——觸發即錯殺 7 天內全部活躍 L4 信念。查了 turns/linked 但結果沒進 UPDATE（「註解剖了手術，傷口沒縫」）。
- 負樣本三重斷路：❌ 入口（corrected）從未觸發 × detect 條件未知 × trainer 明文排除 corrected——「學會判斷」需要負樣本，管線設計上不收。

## 其他統計（他挖的）
- 146 筆反應全 accepted、0 corrected；126 筆是 10/16-21 高強度測試期產物
- accepted 多為「隱式自動蓋章」（10-14 接線：未偵測為糾正就自動記 accepted）
- `belief_gate_log` 全部家當 1 筆（10/17 後死）；`correction_events`/`intentions`/`memory_intentions` 開庫零筆
- 兩顆 brain_container.db：`Bridge/` 子目錄 0-byte 空殼（10/17）＋根目錄 symlink→容器外 479MB 真身；另有尾空格檔名空檔（10/21）——路徑分裂指紋

## 收編記錄（小葵）
- 三 patch 驗收（git diff 逐行）→ 測試修綠（5/5）→ 清 10 探針殘檔 → commit `62e944b6`（76 行）→ build → 部署 health 200
- 同班車部署：泡泡斷流修復（controller 層注入）＋紅旗開口自動帶卡
- 觀察：管線修通後新樣本開始累積，湊 20 條觸發首次自訓練
