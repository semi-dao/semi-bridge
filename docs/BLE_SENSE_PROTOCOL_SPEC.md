# Bridge Sense BLE — 輕量感知協議規格 v0.1

> **狀態**：規格凍結候選（spec-first, no implementation）——Blue 2026-10-29 令 1「先寫 Task3」
> **起源**：BRIDGE-CODEX-BRIEF.md v0.2（2026-06-28）Task 3——brief 本體已除役，本檔為唯一正本
> **等級**：設計文件。實作前需 Blue 拍板；本檔不定任何排程。

---

## 0. 為什麼現在寫（2026-10 的三個新事實）

1. **監管事實**：EDPB 10/13 正式通過智慧眼鏡聲明（27 國個資機關聯合）——「感知資料怎麼被對待」已從產品問題升級為法律問題。協議層若不把「被感知者知情權」寫進封包結構，之後補救要翻整層。
2. **市場事實**：Omdia 2026H1——穿戴裝置 96% 出貨量無顯示器；第二名 Even Realities（無相機無顯示器）102,000 副。**「感官工具」形態已被市場驗證**，橋樑 6/22 的定義不用再辯護。
3. **工程事實**：Phase G 手機 companion（借鑑 1 ⭐⭐⭐）已列高優先——手機是穿戴裝置的唯一閘道，BLE 協議是這條線的地基。地基不定，companion 做 L4 觀看時就要重寫。

**原則**：這份規格回答一個問題——**「穿戴裝置 = 感知節點」在協議層到底是什麼。**

---

## 1. 設計鐵則（不可妥協的四條）

### T1 感官工具，不是終端
穿戴裝置**沒有**、也不該有自己的「智能」。它是麥克風陣列＋按鈕＋（可選）狀態燈。所有推理在桌面 Agent。**封包裡永遠不裝決策，只裝感知。**

### T2 感知資料的生命週期在封包層就定義
每筆感知資料帶 `sensitivity` 標記（見 §4），傳輸完即依標記處置。**「拍了什麼」的道德問題在協議層就要能回答，不是靠 App 層的隱私權頁。**

### T3 手機是閘道，不是伺服器
連線拓撲（2026-07-07 架構檢查點既有定義）：
```
穿戴載具 →(BLE GATT)→ 手機(閘道) →(WebSocket)→ 桌面(Agent 本體)
```
手機斷網時可持續本地緩衝（bounded queue），恢復後補傳。**桌面關機 = 感知暫停，不是感知丟失。**

### T4 無中繼、零雲端
SemiDAO 架構鐵則適用：不架設任何會碰感知資料的伺服器。BLE 是點對點；手機→桌面走既有 WebSocket 通道（Cloudflare Tunnel 僅管線）。

---

## 2. 協議分層

```
┌─────────────────────────────────────────┐
│ L3 意圖層 Intent      （按鈕/語音觸發的命令語義）│
│ L2 感知層 Sense       （音訊流/環境感測/事件）  │
│ L1 承載層 Transport   （BLE GATT profile 定義）│
└─────────────────────────────────────────┘
```

### L1 承載層：BLE GATT Profile（`bridge-sense-001`）

**Service UUID**：`A8000001-BRIDGE-SENSE-0001-000000000001`（正式值實作時向 Blue 拍板）

| Characteristic | UUID 尾碼 | 方向 | 屬性 |
|---|---|---|---|
| `sense.event` | ...0002 | 裝置→手機 | notify, read |
| `sense.stream` | ...0003 | 裝置→手機 | notify（音訊/高頻資料分片） |
| `intent.command` | ...0004 | 手機→裝置 | write |
| `device.status` | ...0005 | 裝置→手機 | notify, read |
| `privacy.state` | ...0006 | 裝置→手機 | read（硬體隱私開關狀態） |
| `device.info` | ...0007 | 裝置→手機 | read（型號/韌體/序號） |

**MTU 策略**：協商至 247 bytes；`sense.stream` 採 200-byte payload + 4-byte header（序號+flags），收端重組、斷序即丟幀（音訊容忍丟幀，不重傳）。

### L2 感知層：事件封包格式

```json
{
  "v": 1,
  "id": "evt_8f3a…",          // ULID，裝置端生成
  "ts": 1790500000000,          // 裝置端毫秒時間戳
  "kind": "button.press | voice.begin | voice.end | env.motion | env.proximity",
  "sensitivity": "private | shared | public",   // 見 §4
  "payload": { … per-kind … },
  "ctx": { "batteryPct": 87, "hwPrivacySwitch": false }
}
```

**kind 註冊表**（v0.1 凍結五種，擴充需改版號）：

| kind | payload | 觸發語義 |
|---|---|---|
| `button.press` | `{"button":"main","pattern":"short|long|double"}` | 短按=開口說話／長按=緊急標記／雙擊=模式切換 |
| `voice.begin` | `{"vad":true}` | 語音活動開始，桌面端啟動 STT 視窗 |
| `voice.end` | `{"durationMs":4200}` | 語音結束 |
| `env.motion` | `{"gesture":"nod|shake|tap"}` | 可選的頭部手勢（加分題，v0.2） |
| `env.proximity` | `{"nearbyBleCount":3}` | 環境擁擠度→自動提高 sensitivity（見 §4.2） |

### L3 意圖層：命令語義

穿戴裝置**不解釋**意圖——`button.press` 只是物理事實。意圖由桌面 Agent 判讀：

```
button.press(pattern=long) + 當前 Agent 狀態=閒置
  → Agent 解讀為「標記當下為重要時刻」→ 寫入時間感 L2 事件軸
```

**理由**：同一顆按鈕在不同上下文有不同意義（context-dependent intent），把解釋權留在 Agent = 未來換穿戴裝置零成本。

---

## 3. 配對與信任

**配對模型**：桌面 Agent 顯示 QR（含公鑰指紋）→ 手機掃碼 → 穿戴裝置以**按鈕確認**加入（BLED 等級的 user-presence 證明）。

- 金鑰：Curve25519，裝置端金鑰存安全元件（若無 → 藍牙 LE Secure Connections 兜底）
- `device.info` 回傳的序號**不**作為身份——身份 = 配對時生成的 device key，序號僅供人類辨識
- 解除配對 = 手機端刪除 device key + 裝置端恢復廣播模式；**不影響桌面任何歷史資料**（資料主權分離：感知史屬桌面，連線信任屬配對）

---

## 4. 感知倫理層（本協議的差異化核心）

### 4.1 sensitivity 三級

| 級別 | 定義 | 預設處置 |
|---|---|---|
| `public` | 環境數值（電量/手勢/擁擠度） | 直傳，無限制 |
| `shared` | 語音（**內容屬說話者本人**） | 傳輸加密、桌面處理完（STT 轉文字）即棄原始音訊；文字才入庫 |
| `private` | 任何影像/高敏感音場 | **v0.1 不存在此級**——橋樑穿戴裝置無相機；若未來硬體有相機，此級封包**預設不離開裝置**，需桌面明確拉取 + 用戶端確認 |

### 4.2 環境自適應（privacy by design 的協議化）

`env.proximity` 回報擁擠度 → **裝置端自動行為**：
- `nearbyBleCount > 8` → 狀態燈轉「感知中·周圍有人」色 + 語音 `voice.begin` 加 `ctx.crowded=true`
- 桌面 Agent 收到 `crowded=true` → 回覆改走「事後摘要」而非即時朗讀（尊重被感知者）

**這是對 EDPB 聲明的協議層回應**：geofencing（空間限制）很難在 BLE 做，但「擁擠度感知」可以——用市場術語說：**把 compliance 做進封包，不是做進法務文件。**

### 4.3 被感知者可見性

狀態燈語義（硬體要求，寫進相容性規範）：
- 呼吸綠 = 待命（未感知）
- 常亮琥珀 = 感知中（收音中）
- 琥珀快閃 = 感知中 + 周圍擁擠
- **禁止「無燈感知」**——相容裝置必須有實體狀態燈，這是 bridge-sense 相容認證的硬條件

---

## 5. 離線與緩衝

- 裝置端 ring buffer：`shared` 級事件最多緩衝 **60 秒**（語音），滿即棄（最舊先出）
- `public` 級不緩衝（丟了無所謂）
- 手機斷線時：穿戴裝置**不**自行降級——直接進「暫停感知、狀態燈灰」，用戶按鈕觸發時以震動回覆「未連線」。**寧可斷服務，不可斷透明。**

---

## 6. 與既有系統的接點

| 接點 | 關係 |
|---|---|
| 手機 companion（Phase G 借鑑 1） | 本協議的 L1/L2 跑在手機 companion 的背景服務裡；companion 的「看見 Agent」功能與本協議共享同一 WebSocket 通道 |
| 時間感 L2 事件軸 | `button.press(long)` 標記 = L2 事件的穿戴端輸入源 |
| AgentStatusStore（借鑑 3） | `device.status` 映射進 `live / unverifiable / exited` 三態——穿戴裝置也是一種「被監工的節點」 |
| 因果引擎 | `voice.begin/end` + Agent 決策 = 感知→決策因果鏈的原始入口 |
| 語音五層回應（Voice AI） | 穿戴端 `voice.*` 事件最終接的就是這條管線——但 v0.1 只到「桌面收到事件」為止，不碰 TTS 回傳（那是 v0.2 的 wearables-audio-out 議題） |

---

## 7. 驗收基準（規格品質，非實作）

- [ ] 一份獨立的 GATT 表可以交給任何硬體廠照做（L1 完整性）
- [ ] sensitivity 三級 × 五種 kind 的矩陣無歧義（每格都能回答「這資料離開裝置了嗎？加密嗎？何時刪？」）
- [ ] EDPB 聲明的五個高風險場域（醫療/學校/更衣室/泳池/職場）逐一走過 §4.2 模擬——協議行為可描述、可審計
- [ ] 與 Phase G 借鑑 1/3 的接點無「誰是真相」衝突（device.status 只有一個權威來源）
- [ ] 本檔不含任何「排程/實作時間」——規格與計畫分離

---

## 8. 開放問題決議（Blue 2026-10-29 拍板，全部收案）

1. ~~**v0.1 範圍**~~ → **✅ 只做「感知上行」**（按鈕/語音 → 桌面）。下行回饋（震動模式表）為 v0.2 議題，v0.1 characteristic 清單以 §2 L1 表為準凍結。
2. ~~**正式 UUID 配置**~~ → **✅ 先隨機 UUID base**（零成本）。正式值即 §2 L1 表所列，註記：未申請 Bluetooth SIG vendor ID；未來生態打開再議升級。
3. ~~**相容認證**~~ → **✅ 認證方向確認，候選硬體第一名＝Rokid**（2026-10-29 查證：AOSP 開放可 sideload APK、Micro-LED HUD 可當狀態燈、官方 Android/iOS SDK 齊全、社群已自建 BLE/Wi-Fi Direct 安裝器）。限制：Rokid 有相機——bridge-sense 認證下其相機必須鎖死或走 private 級（見第 4 點）。
4. ~~**private 級未來**~~ → **✅ spike 綁「相機硬體觸發」**：第一次有帶相機的候選硬體認真敲門（如 Rokid 合作案）才做「資料不離裝置＋桌面拉取需用戶確認」互動模型 spike。工程量已評估：約 4 個工作天（協議補章半天＋companion 確認卡 1 天＋桌面拉取狀態機 1 天＋裝置 stub 1 天＋E2E 半天）——中等規模，不預做。

*v0.1 起草：小葵 2026-10-29（Blue 令 1「先寫 Task3」）。本檔取代已除役的 BRIDGE-CODEX-BRIEF.md Task 3 條目，為 BLE 協議唯一正本。決議：2026-10-29 Blue 拍板四問全收案，v0.1 進入凍結候選。*
