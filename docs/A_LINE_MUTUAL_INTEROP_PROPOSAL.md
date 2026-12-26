# A 線架構提案｜agent-plugins.org schema × 插槽系統「互相效力」分析報告

> 2026-10-29 小葵分析（Blue 令：不是 2 選 1，要找出兩套互相效力的架構＋雙向互通的系統驗證計畫）。
> 本報告純分析，不改任何程式碼。
> 證據基礎：commit 87824434 實碼（plugin_manifest.dart / plugin_slot_service.dart / slot_installer.dart / slot_registry.dart）、
> docs/A_LINE_PLUGIN_SLOTS_PLAN.md、docs/specs/2026-10-04-infinite-slot-system.md、
> agent-plugins.org 官網 specification v1.0.0 全文（2026-10-29 實抓）。

---

## 0. 結論先行

**兩套不是競品，是上下兩層。**

- **agent-plugins.org spec v1.0.0 ＝ 可攜格式層**（包裹格式：manifest + skills/ + mcp.json + client extensions）。spec 自己明說：「安裝、權限、使用者體驗、client 特有能力，都留在各 client 手上」。
- **插槽系統 ＝ 宿主治理層**（registry 卡片、權限門、看門狗、紅隊掃描、分類、Tier 引擎、Reggie 認證）。

所以「互相效力」的合邏輯分工是：
**spec 當進出口的共通語言（lingua franca），插槽系統當唯一宿主。**
- 對內：任何 agent-plugins.org 相容包裹（Cursor / VS Code / Copilot / ChatGPT / Hermes 等 10 個已列名 client 的生態）都能裝進插槽。
- 對外：我們插槽裡的東西能匯出成 spec 相容包裹，讓別的 client 直接裝——這就是 SemiDAO 市集的**標準化分發格式**。

**⚠️ 但 10/22 刀1+2+3 接進來的，嚴格說是「Cursor 方言」而非 spec 規範形**——這是目前最大的互operability 縫隙（§2.3），也是本提案要補的主體。

---

## 1. 兩套結構的精確對位表

### 1.1 概念層對位

| agent-plugins.org v1.0.0 | bridge_app 插槽系統 | 對位關係 |
|---|---|---|
| Plugin（包裹單位） | SlotRecord（一張插槽卡） | **1 : 1**（10/22 拍板的卡粒度設計：一個 plugin 一張卡） |
| Client（載入/執行器） | 插槽系統整體（registry+installer+引擎） | spec 定義的正是「我們」這一側的角色 |
| Component（skill / MCP server） | SkillCatalog 條目 / （MCP：未接） | 1 plugin : N skills；MCP 未接（scope 外，另卡） |
| Manifest 元資料 | 卡片顯示資訊 | 子集映射（見 1.2） |
| 權限／安裝體驗／沙箱 | SlotRecord.permissions、DataPathGate、watchdog、紅隊、Tier 引擎 | **spec 刻意不管，全留給 client＝插槽系統的主權區** |

### 1.2 manifest 欄位逐欄對位

| spec v1.0.0 規範欄位（封閉集） | PluginManifest（現行實作） | SlotRecord | 現況 | 縫隙 |
|---|---|---|---|---|
| `$schema`（必填，版本閘門） | ❌ 不讀 | — | ❌ | 不驗 spec 版本＝無法按版本選驗證規則（spec §5.2 要求 MUST） |
| `name`（必填，1-64 字元、`a-z0-9-.`、禁 `--`/`..`） | ✅ 有收，但**不驗格式** | sourceRepo=`skill://<name>` | ⚠️ | 缺 §5.5 名稱約束驗證 |
| `version` | ✅ | version | ✅ | — |
| `description` | ✅ 有解析 | **❌ 沒接** | ⚠️ | 卡片沒顯 description（白解析了） |
| `author{name,email,url}` | ✅ 只收 name | ❌ | ⚠️ | email/url 丟掉（可接受，spec 也只要求寬容） |
| `homepage` / `repository` / `license` | ✅ | ❌ | ⚠️ | license 對市集商品化有價值，沒落卡 |
| `keywords[]` | ✅ | ❌ | ⚠️ | 天然的市集搜尋標籤，沒接 |
| `extensions`（reverse-domain client 擴充） | ❌ | ❌ | ❌ | SemiDAO 擴充（如 certified）的合法掛點，現在全靠 SlotRecord 自有欄位 |
| **Cursor 方言欄位**：`displayName`/`category`/`tags`/`logo`/`skills`/`agents` | ✅ 全收（寬容解析） | userLabel/category | ⚠️ | spec 封閉集**沒有這些欄位**——官方包裹來時 displayName/category 會是空的，卡片退化成 name＋未分類 |

### 1.3 元件發現與載入規則對位

| spec 規則 | 現行實作 | 判定 |
|---|---|---|
| manifest 位置：**plugin 根目錄 `plugin.json`**（§5.1 MUST） | 只探 `.cursor-plugin/plugin.json`（根與深度搜尋都只認這個路徑） | ❌ **規範形包裹我們現在裝不了** |
| skills 位置：固定 `skills/`，**只有直接子目錄含 `SKILL.md` 才算 skill，不遞迴**（§6.1） | `importSkills` 遞迴收**所有 `.md`**（含 references/、任意檔名），拍平成 `<plugin>__<name>.md` | ⚠️ **過度收納**：skill 的 references/附帶 .md 會被誤當獨立 skill 入庫污染目錄 |
| skill 名：SKILL.md frontmatter `name` | `_frontmatterName()`，無則檔名 | ✅ 對齊 |
| 路徑封閉：相對路徑必須 `./` 開頭且 resolve 後不出 root；SKILL.md 逃脫→只跳過該 skill（窄失敗邊界） | `_resolveUnderRoot` 擋 `..` 逃脫 | ✅ 精神對齊（未強制 `./` 前綴——比 spec 寬容，可接受） |
| 未知 manifest 欄位：回報＋忽略，續裝（非致命） | 寬容解析、未知欄位忽略 | ✅ 對齊 |
| 缺 `$schema`／不支援版本 → **拒收整個 plugin** | 缺 `$schema` 照裝 | ❌ 對 spec 包裹過寬（對我們自己無害，但不算 conformant client） |
| 缺 `skills/` 或 `mcp.json` ＝ 不是錯誤（§6.2） | skills 目錄不存在回 null 不炸 | ✅ 對齊 |
| `mcp.json`（MCP servers） | ❌ 未接（scope 外） | ⏳ 規劃內空白，非 bug |
| 元件失敗非致命、隔離回報 | importSkills 逐檔 try、刪除失敗跳過 | ✅ 對齊 |

### 1.4 插槽系統獨有、spec 刻意不管的（＝我們的主權區，不可讓渡）

`permissions`（deny-by-default 逐項授予）、`certified`（Reggie）、`status`+`watchdogReason`（看門狗斷電）、`memoryMb`、`category`+`categoryDescription`（活分類）、`origin`（出身徽章）、紅隊掃描、Tier 1-4 執行引擎、卸載資料去留問答。**spec 明文把這些留在 client**——這正是「互相效力」而非「被 spec 取代」的結構保證。

---

## 2. 互相效力架構提案

### 2.1 分層總圖

```
┌─────────────────────────────────────────────────────┐
│  外部生態：Cursor / VS Code / Copilot / ChatGPT /   │
│  Hermes / OpenClaw …（10 個相容 client）             │
└───────────────▲─────────────────────▲───────────────┘
        裝我們匯出的 │                     │ 他們的包裹裝進來
        spec 相容包裹 │                     │ (inbound)
┌───────────────┴─────────────────────┴───────────────┐
│  可攜格式層（agent-plugins.org v1.0.0）              │
│  plugin.json + skills/<n>/SKILL.md + mcp.json       │
│  + extensions（reverse-domain，SemiDAO 掛 net.semidao.*) │
└───────────────▲─────────────────────────────────────┘
                │ 唯一進出咽喉：PluginManifest 解析 + PluginExporter 匯出
┌───────────────┴─────────────────────────────────────┐
│  宿主治理層（插槽系統，主權區）                       │
│  SlotRegistry 卡片 / 權限門 / 看門狗 / 紅隊 /        │
│  SkillCatalog / Tier 引擎 / Reggie 認證 / 活分類     │
└─────────────────────────────────────────────────────┘
```

**命名建議**：inbound 走 `PluginManifest`（已有），outbound 新增對稱的 `PluginExporter`——「一進一出兩個咽喉點」，格式知識集中在這兩處，宿主層永遠不直接碰 spec 細節。上游 spec 升 1.1 時只改咽喉點。

### 2.2 Inbound（別人的東西我們能裝）——補四刀

- **刀 I1 規範形偵測**：`pluginBranch()` 偵測順序改為「root `plugin.json`（$schema 含 agent-plugins.org）→ `.cursor-plugin/plugin.json`（Cursor 方言，既有行為不變）→ 深度搜尋」。一個探測器、兩種方言、優先規範形。
- **刀 I2 版本閘門**：PluginManifest 讀 `$schema`；認得 1.0.0 → 按規範驗證（含 §5.5 名稱約束）；不認得 → 誠實拒收＋回報「spec 版本不支援」。Cursor 方言（無 $schema）走現行寬容路徑。**寬容是方言的仁慈，不是規範的漏洞。**
- **刀 I3 skills 發現對齊**：規範形包裹只收 `skills/<直接子目錄>/SKILL.md`（不遞迴、不收散 .md）；Cursor 方言維持現行遞迴（pstack 慣例已驗證）。skill 的 references/scripts 附帶檔改為**跟著 skill 目錄整包複製**（放 `skillsDir/<origin>/<plugin>__<skill>/`），SkillCatalog 只對 SKILL.md 建條目。
- **刀 I4 manifest 落卡補全**：description/license/keywords 落卡（顯示＋市集搜尋）；mcp.json 存在 → 卡上誠實標「含 MCP server（本 host 未支援，已略過）」——符合 spec「不支援≠錯誤、但要可見」的診斷要求。

### 2.3 Outbound（我們的東西別人能裝）——這是全新的半邊

- **刀 O1 PluginExporter**：SlotRecord + skillsDir 來源檔 → 產出 spec 相容包裹：
  - `plugin.json`：name（自 SlotRecord slug 化，過 §5.5 約束）、version、description、author、license、keywords、`$schema: …/1.0.0/plugin.schema.json`
  - `skills/<skill-name>/SKILL.md`：從 skillsDir 還原（`<plugin>__<skill>.md` 反查＋frontmatter name 對位）
  - SemiDAO 專有（certified、permissions、origin）→ `extensions["net.semidao.registry"]` 掛進 spec 合法的 client 擴充區——**用 spec 的機制攜帶我們的治理資料**，這是「互相效力」最漂亮的一手。
- **刀 O2 市集接點**：Reggie 認證插槽 → exporter 產包裹 → 上拋市集；市集商品格式＝業界標準，開發者用 Cursor/VS Code 就能試裝，裝了順手就被引流進橋樑（宿主層完整體驗）。**市集從此不用發明自己的格式。**

### 2.4 明確不做（邊界）

- 不動 SlotRecord schema（permissions/status 等主權欄位原樣）。
- MCP runtime（吃 mcp.json 真的把 server 跑起來）另卡——8420 MCP 基建已在，但不在本提案。
- 不反向把 SlotRecord 全部欄位塞進 manifest 核心區（違反 spec 封閉集，會被別的 client 拒收）。

---

## 3. 系統性驗證計畫（雙向互operability）

### V1. Conformance 測試組（單元層，離線、進 CI）

規範形 fixture 全谱（抄 `test/services/plugin_manifest_test.dart` 既有模式擴充）：
1. 最小規範包裹（只有 $schema+name）→ 裝得進，卡片= name
2. 完整規範包裹 → 全欄位落卡
3. 缺 `$schema` → 拒收（規範形閘門）
4. 未知頂層欄位 → 忽略續裝（非致命）
5. name 違 §5.5（大寫/連字號開頭/`--`）→ 拒收
6. manifest 路徑逃脫（`..`）→ 拒收；單一 SKILL.md 逃脫 → 只跳該 skill，siblings 照裝（窄邊界）
7. 缺 skills/ → OK 不炸；缺 mcp.json → OK；含 mcp.json → 卡標「未支援已略過」
8. **回歸鎖**：Cursor 方言（pstack 真檔）全部既有 22 測試照綠——證明補規範形沒弄壞方言

### V2. Round-trip 測試（匯出↔匯入恆等性）

建插槽 → exporter 匯出 → 官方 `plugin.schema.json` 驗證通過 → 再 import 回來 → 斷言：skills 集合恆等、version/label 恆等、certified 經 extensions 往返不丟。**round-trip 恆等 = 兩套真正互效力的數學證明。**

### V3. 跨 client 互操作矩陣（真實世界層）

| 方向 | 樣本 | 驗收 |
|---|---|---|
| in | Cursor marketplace 實抓 3 個 plugin（pstack + 2 新樣本） | App 精靈裝上、卡片正確、可停用可卸載 |
| in | 官方 spec 範例包裹（agent-plugins-spec repo 內建範例） | 同上（現狀會失敗——刀 I1 後轉綠，這就是驗收指標） |
| out | 匯出包裹 → 裝進 Cursor（真機） | Cursor 認得、skills 可用 |
| out | 匯出包裹 → 裝進 Hermes Agent | 同上（Hermes 是相容 client，狗糧法最近） |

### V4. App 級 E2E（照刀4 開光通道慣例）

貼 URL → 步驟2 識別（規範形顯示「agent-plugins.org v1.0.0 plugin」）→ 紅隊 → 裝 → 狗糧檢索 skill → 停用即撈不到 → 卸載前綴掃除乾淨 → 匯出 → 外部 client 裝回。全程截圖＋registry JSON＋catalog 條目數存證。

### 驗收北極星（對應 Blue 原話）

> 「確保如我們預期的執行」＝V1+V2 綠；「確保別人能裝我們的東西」＝V3 out 方向兩 client 實裝成功；「我們能裝別人的東西」＝V3 in 方向規範形樣本實裝成功。

---

## 4. 風險與順序建議

1. **先 V1 回歸鎖再動刀**：I1-I4 每刀都要 22 個既有測試照綠，方言行為零變動是硬約束。
2. **Outbound（O1/O2）價值大於 Inbound 收尾**：Inbound 已能吃整個 Cursor marketplace（最大生態）；Outbound 才是 SemiDAO 市集的格式主權——建議 I1+I2（規範形進得來）先行，O1 緊隨，I3/I4 可併入。
3. spec 是 TGC（Amazon/Cursor/Microsoft/OpenAI/Vercel）在推的活標準——咽喉點架構保證 1.1 版來時只改兩個檔。
4. 本報告未改任何程式碼；所有「現況❌」皆為實碼判讀＋官方 spec 條文對照，可逐條複驗。
