# Agent Skills 相容對審矩陣（Step 1）

> **狀態**：審計完成（2026-10-29）。純審計文檔，零程式碼異動，不對外發布。
> **目的**：Skills 開源（Step 2/3）前的相容性基準。比對對象：Anthropic Agent Skills open standard（agentskills.io，2025-12-18 開源）vs Hermes Agent skill 系統（`~/.hermes/skills/`）。
> **官方 spec 來源**：https://agentskills.io/specification（實抓全文）＋ https://agentskills.io/client-implementation/adding-skills-support.md（client 整合指南，實抓全文）。
> **我方系統實測**：抽 5 個代表性 skill 逐一跑 frontmatter 合規檢查（Python + PyYAML 腳本對照官方約束），並對全庫 ~180 個現役 skill 做結構普查。

---

## 1. 官方 Specification 要點（實抓）

### 1.1 目錄結構

```
skill-name/
├── SKILL.md        # 必備：YAML frontmatter + markdown 本體
├── scripts/        # 可選：可執行程式碼
├── references/     # 可選：文件檔（agent 按需載入）
├── assets/         # 可選：模板/圖片/資料檔
└── ...             # 任何額外檔案或目錄皆可
```

- Skill = 一個**含 `SKILL.md` 的目錄**。spec 不規定 skill 目錄要放哪（這是 client 自由）；跨 client 共享的慣例路徑是 `~/.agents/skills/` 與 `.agents/skills/`。
- `SKILL.md` 的 `name` 必須與其**父目錄名**一致。

### 1.2 Frontmatter 欄位（官方封閉集）

| 欄位 | 必備 | 約束 |
|---|---|---|
| `name` | ✅ | ≤64 字元；僅小寫英數＋連字號；不以 `-` 開頭/結尾；無連續 `--`；**必須等於父目錄名** |
| `description` | ✅ | 1–1024 字元；應描述「做什麼＋何時用」＋觸發關鍵字 |
| `license` | — | 授權名稱或指向隨附授權檔 |
| `compatibility` | — | ≤500 字元；環境需求（目標產品/系統套件/網路需求） |
| `metadata` | — | **string → string 的 map**。官方明文：*「Clients can use this to store additional properties not defined by the Agent Skills spec」* —— 這是合法的 client 擴充點 |
| `allowed-tools` | — | 空白分隔的預核准工具清單（**實驗性**，各 client 支援度不一） |

**注意**：官方 frontmatter 是封閉集——未列出的 key 不屬於 spec。額外屬性應放進 `metadata`。

### 1.3 載入語義：Progressive Disclosure 三層

| 層 | 載入內容 | 時機 | Token 成本 |
|---|---|---|---|
| 1 Catalog | `name` + `description` | session 開始 | ~50–100 tokens/skill |
| 2 Instructions | `SKILL.md` 全本體 | skill 被啟動時 | <5000 tokens（建議） |
| 3 Resources | scripts/references/assets | 本文體引用到時 | 按需 |

Client 指南另建議：寬鬆驗證（name ≠ 目錄名 → warn 但照載；YAML 全壞 → skip）；啟動工具回傳 skill 目錄路徑＋資源清單但**不急切讀取**；skill 內容豁免於 context 壓縮。

---

## 2. Hermes Skill 系統實況（實測）

- **位置**：`~/.hermes/skills/`（user-level），**多一層 category**：`<category>/<skill-name>/SKILL.md`（如 `software-development/vector-workflow/`）。少數舊 skill 無 category 層直接 `<skill-name>/SKILL.md`（spec 相容，兩者皆合法）。另有 1 個異常：`~/.hermes/skills/SKILL.md` 裸檔（flutter-build-responsive-layout，無自己的目錄）。
- **規模**：248 個 SKILL.md（含 `.archive/` 63 個＋`.curator_backups/`），現役約 180 個、41 個 category。
- **管理工具**：`skill_manage`（create/patch/edit/delete/write_file/remove_file）＋ `skill_view`（載入本體，可選 `file_path` 讀連結檔）＋ `skills_list`（可選 category 過濾）。
- **skill_view 回傳**：SKILL.md 全文＋frontmatter 解析後的 `metadata`＋`linked_files`（references/templates/scripts 清單，**不急切載入**）＋`usage_hint`＋`readiness_status`（含 required_environment_variables/commands 檢查）。
- **生命周期擴充**：Curator（`.usage.json` telemetry：use_count/view_count/patch_count/last_activity_at/state/pinned；pinned 防刪；created_by provenance；archive 不刪除）。
- **`write_file` 目錄限制**：僅 `references/ templates/ scripts/ assets/`。

### 2.1 全庫 frontmatter key 普查（~180 現役 skill）

| key 組合出現次數 | keys |
|---|---|
| 15 | name, description |
| 12 | name, description, author, license, metadata, platforms, version |
| 8 | 上組 ＋ prerequisites |
| 6 | name, description, author, dependencies, license, metadata, platforms, version |
| 2 | name, description, **trigger** |
| 其餘 | 散見 tags / triggers / model / tools / source_url / ingested |
| 1 | bridge-idea-pool-weekly（**YAML 解析失敗**，見 §4） |

---

## 3. 相容矩陣

### A. ✅ 已相容（零異動即符合 spec）

| 項目 | 證據 |
|---|---|
| SKILL.md = YAML frontmatter + markdown 本體 | 全庫一致；5 個樣本全數通過解析（1 個例外見 §4） |
| `name` 欄位約束（小寫英數連字號、≤64、= 父目錄名） | 5 樣本全數通過；全庫抽查無 charset 違規（regex `^[a-z0-9]+(-[a-z0-9]+)*$`） |
| `description` 必備、中文內容合法 | spec 無 charset 限制，只限 1024 字元；我方中文 description 合法 |
| `license` 欄位 | 與官方同名同義；llama-cpp 等 bundled skill 已在用 |
| `metadata` 欄位存在並被 Hermes 解析 | skill_view 正確回傳 `metadata.hermes.*`；官方明文允許 client 擴充 |
| `scripts/` + `references/` 目錄慣例 | 與官方同名同義；skill_view 的 linked_files 對應官方「列舉資源但不急切讀」 |
| Progressive disclosure 三層語義 | system prompt 只放 name+description（層1）→ skill_view 載全本體（層2）→ skill_view(file_path) 讀 references（層3）。與官方 client 指南逐條對得上 |
| 相對路徑引用（`references/xxx.md`、`scripts/xxx.py`） | 與官方 file-references 慣例一致 |
| SKILL.md 本體無格式限制 | 官方明文「no format restrictions」；我方中文/emoji/表格皆合法 |

### B. 🔧 需 adapter（結構/欄位差異，開源前要處理）

| # | 差異項 | 我方現況 | 官方規範 | Adapter 判定 |
|---|---|---|---|---|
| B1 | **category 層** | `<category>/<skill>/SKILL.md` 兩層 | skill 目錄即含 SKILL.md 的目錄；跨 client 慣例是平鋪在 `~/.agents/skills/` | 中等成本。name=父目錄名的約束仍滿足（父=skill 目錄本身），但外部 client 掃描預期平鋪。Step 2 匯出時建議**壓平**：`<skill-name>/` 或 category 轉為 metadata |
| B2 | **非官方 frontmatter key** | `trigger` / `version` / `author` / `dependencies` / `platforms` / `prerequisites` / `tags` / `triggers` / `model` / `tools` / `source_url` / `ingested`（約 30+ 個 skill 使用） | frontmatter 封閉集；額外屬性應放 `metadata` | **低成本、可合法收納**：官方明文 metadata 是給 client 放額外屬性的。遷移路徑＝把這些 key 挪進 `metadata:`（如 `metadata: {version: "2.1.2", trigger: "..."}`）。零功能損失 |
| B3 | **metadata 值型別** | llama-cpp 等：`metadata.hermes` 是巢狀 dict，`tags` 是 list | metadata 必須是 string → string map | 低成本。序列化為逗號分隔字串或改 key（`metadata.hermes-tags`），匯出腳本一行轉換 |
| B4 | **`templates/` 目錄** | Hermes 慣例支援 `templates/`（skill_manage write_file 白名單含之） | 官方三目錄是 scripts/references/assets；templates 屬於 assets 的內容類型 | 低成本。spec 也允許「任何額外目錄」，所以 templates/ 不違規——只是非官方慣例名。建議匯出時改名 `assets/templates/` 或保留（合法但非典型） |
| B5 | **description > 1024 字元** | 軟體開發/bridge-app 實測 1091 字元（至少 1 例） | 硬上限 1024 | 低成本。遷移時截斷或把細節移入本體/references |
| B6 | **`allowed-tools` / `compatibility` 未採用** | 我方工具授權走 toolsets+approvals 系統 | 兩者為官方可選欄位 | 非阻塞。`compatibility` 對環境依賴型 skill（如 llama-cpp 需要 llama-cpp-python）其實很有價值，建議開源時**順手補上**；`allowed-tools` 是實驗性，可不理 |

### C. 🏠 我方獨有（spec 無對應；不衝突，開源時保留或收進 metadata/sidecar）

| # | 項目 | 說明 | 開源建議 |
|---|---|---|---|
| C1 | **Curator 生命周期** | `.usage.json` telemetry、pinned、archive、created_by provenance、stale 判定 | 純 sidecar（`.usage.json`、`.curator_state`），不在 skill 目錄內——**不汙染 spec 格式**，隨 Hermes 走即可 |
| C2 | **skill_view 的 readiness metadata** | required_environment_variables / required_commands / readiness_status 檢查 | 我方 runtime 加值，讀端功能不影響檔案格式；可留在 Hermes 端 |
| C3 | **category 過濾與 related_skills** | skills_list(category)、frontmatter/回傳中的 related_skills、tags | 收進 `metadata`（B2 路徑）即變成合法擴充 |
| C4 | **Profiles 隔離** | `~/.hermes/profiles/<name>/skills/` 各 profile 獨立 skill 集 | spec 不管 skill 放哪，相容；`~/.hermes/skills/` 與 `~/.agents/skills/` 可並存（官方指南明文鼓勵 client 掃多路徑） |
| C5 | **skill_manage 寫入 API** | create/patch/edit 等管理工具（vs 官方只定義檔案格式不定義管理介面） | 不衝突——spec 只管格式不管工具 |
| C6 | **中文觸發語義寫在 description** | 我方習慣把觸發詞（中文關鍵字）寫進 description | 官方 best practice 正是「include specific keywords」——完全一致，是優勢不是負債 |

### D. ⚖️ 官方 metadata 收納判定（Blue 問題的直接回答）

**可以合法收納。** 官方 spec 對 `metadata` 的原文：「*Clients can use this to store additional properties not defined by the Agent Skills spec*」，並建議 key 命名加前綴避免衝突。因此：

- `trigger` / `version` / `author` / `platforms` / `tags` / `related_skills` 等 → 全部可進 `metadata:` 下（建議前綴：`metadata.hermes.trigger`），**官方合規**。
- 唯一限制：值必須是字串（B3）。list/dict 需序列化。
- Curator telemetry（C1）已在 sidecar，**不需要也不應**塞進 metadata（每 patch 都要改 metadata 會弄髒 diff）。

---

## 4. 5 個抽樣 skill 實測結果

檢測腳本：PyYAML 解析 frontmatter → 逐條對照官方約束（name regex/長度/目錄名一致、description 長度、封閉集外 key、metadata 值型別）＋目錄結構盤點。

| Skill | 型態 | name 合規 | description | 封閉集外 key | 目錄 | 結論 |
|---|---|---|---|---|---|---|
| `software-development/vector-workflow` | 大型＋7 個 references/ | ✅ | 132 字元 ✅ | `trigger`（→B2） | references/ only | 一個 key 挪位即合規 |
| `productivity/farm-journal-daily` | 特大＋50 references/＋13 scripts/ | ✅ | ⚠️ **靜默截斷**（見下） | 無 ✅ | references/ + scripts/（含 `__pycache__` 殘留） | frontmatter 最簡形態，但踩中 YAML 陷阱 |
| `computer-use/cad-drawing-verification` | 中型＋1 scripts/ | ✅ | 136 字元 ✅ | 無 ✅ | scripts/ only | **100% 官方合規，零異動** |
| `mlops/inference/llama-cpp` | bundled 第三方＋6 references/ | ✅ | 56 字元 ✅ | version/author/dependencies/platforms ＋ metadata.hermes 巢狀 dict（→B2/B3）；license ✅官方欄位 | references/ only | bundled 風格代表，機械轉換即可 |
| `research/current-events-verification` | 中型＋4 references/ | ✅ | 242 字元 ✅ | 無 ✅ | references/ only | **100% 官方合規，零異動** |

### 4.1 🚨 實測抓到的真 bug：farm-journal-daily description 被 YAML 靜默截斷

- 原始 description 一行約 **708 字元**（含「`Discord #天然農業研究所 頻道。…`」）。
- YAML 規則：**未加引號的純量中，` #`（空白＋井號）之後全是註解**。
- 實際解析結果只有 **54 字元**：`以利沙農場日記 cron 執行流程 — 每日 07:30 cron 產出農場巡查判讀並發送至 Discord`。
- 影響：system prompt 層1 catalog 顯示的 description 是截斷版——觸發關鍵字（references 十三份、verify_journal.py、語意稽核等）全部沒進 catalog，**skill 觸發品質實際受損**。
- 修法（一行）：description 加引號，或把 `#` 前的空格去掉。**本次零程式碼異動，僅記錄，修復留待 Step 2。**

### 4.2 其他全庫普查發現（記錄待 Step 2 處理）

| 發現 | 範圍 | 嚴重度 |
|---|---|---|
| `bridge-idea-pool-weekly` SKILL.md **YAML 解析失敗**（changelog 引號字串未閉合） | 1 個 skill；嚴格 parser 會整個 skip 該 skill | 🔴 高 |
| description > 1024 字元 | `software-development/bridge-app`（1091 字元）等少數 | 🟡 中 |
| `~/.hermes/skills/SKILL.md` 裸檔（無自己的 skill 目錄） | 1 個（flutter-build-responsive-layout） | 🟡 中（結構異常） |
| `scripts/__pycache__/` 編譯殘留混在 skill 內 | farm-journal-daily | 🟢 低（匯出時 gitignore） |
| `.archive/`（63 skills）與 `.curator_backups/` 位於 skills 根目錄 | 掃描器需跳過 dot-dirs（官方指南也有此建議） | 🟢 低 |
| 少數 skill `name` ≠ 歷史目錄名（如 dir=`audiocraft` name=`audiocraft-audio-generation`） | 抽查 40 個見 3 例（皆在 .archive/） | 🟢 低 |

---

## 5. 結論與 Step 2/3 輸入

1. **核心格式高度相容**：SKILL.md 格式、必備欄位、三層 progressive disclosure、scripts/references 慣例全數對齊官方。5 個抽樣中 2 個零異動即合規、2 個只需挪 frontmatter key、1 個（llama-cpp）需機械式 key→metadata 轉換。
2. **開源最小工作集**（Step 2 匯出腳本範圍）：
   - 壓平 category 層（B1）
   - 封閉集外 key → `metadata.hermes.*`（B2，官方明文合法）
   - metadata 值字串化（B3）
   - description 長度檢查＋加引號 lint（B5＋§4.1）
3. **我方獨有項全部無害**：Curator/telemetry 在 sidecar、skill_manage/readiness 是讀端加值——不汙染 spec 格式，可原樣保留。
4. **順手補強**：`compatibility` 欄位對環境依賴型 skill 有實際價值，開源時建議採用。
5. **立即但另行處理的 bug**：farm-journal-daily description 截斷、bridge-idea-pool-weekly YAML 壞檔——兩者與開源無關也影響現有觸發品質，建議另開修復項。

---

*審計方法備註：官方全文以 web_extract 實抓 agentskills.io/specification 與 client-implementation 指南；我方實測以 PyYAML 腳本對 5 樣本逐欄位驗證＋全庫 180 skill 結構普查（find + frontmatter key 統計 + name/dirname 一致性掃描）。全程零程式碼異動、僅新增本審計文檔。*
