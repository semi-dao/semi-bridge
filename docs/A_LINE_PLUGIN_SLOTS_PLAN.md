# A 線工程規劃卡 v0.2｜agent-plugins.org 插槽接入

> 2026-10-22 小葵規劃，Blue 拍板開線。v0.2 = Fable 審查後修訂（GO-with-changes 三處改）。
> 老鏈：Fable 審規劃 ✅ → GLM 寫碼 → Fable 驗收。
> 起源：cursor/plugins pstack 對齊（B 線已完成，本卡 = A 線）。

## 目標（一句話）

橋樑 App 插槽系統直接吃 **agent-plugins.org schema 1.0.0**（`.cursor-plugin/plugin.json`）——裝了它 = 一夜接入整個 Cursor plugin marketplace，並確立我們是此 schema 的**第三個 harness**（開源貢獻點 + SemiDAO 市集地基）。

## 已驗貨的既成事實（不重做）

1. **SkillCatalog 100% 吃 pstack 56 個 SKILL.md**（`SkillCatalog.test()` 離線驗證，2026-10-20）。
2. **插槽系統骨架已在**：`lib/services/slots/`（registry/installer/紅隊掃描/權限門/watchdog）＋插槽管理 UI。
3. **pstack plugin.json 實際 schema**（2026-10-22 實抓）：name/displayName/version/description/author{name}/homepage/repository/license/logo/keywords/category/tags/skills/agents——全為 SlotRecord 概念子集。

## ★Fable 審查關鍵修正（v0.2）

- **SkillCatalog 是單一根目錄**：`setSkillsDir()` 覆蓋不附加、`reload()` 先 clear——**絕不能把 catalog 根指到 plugin skills/**（會清空既有目錄）。
- **正解＝複用 `skill_intake_service.dart` 模式**：遞迴掃 plugin skills → 複製進 `skillsDir/<category>/<origin>__<name>.md`（origin 前綴防撞名）→ `catalog.reload()` → `enableWithPermissions(id, [])`（不啟用會被 disabledSkillNames 排除）。
- **installer 分支必須在 HTML 入口偵測之前短路**（L149-152 無 .html 即硬失敗；plugin repo 沒 index.html）。`installFromBytes()`（測試路徑）同步加分支。
- **卸載清掃**：uninstall 只刪 `slots/<id>/`，不碰 skillsDir——必須補「按 `pstack__` origin 前綴掃除 skills + catalog reload」，否則幽靈 skills。

## 刀具表（4 刀）

### 刀1：PluginManifest model + 解析器（純資料層）
- 新檔 `lib/services/plugins/plugin_manifest.dart`
- 解析 `.cursor-plugin/plugin.json` → PluginManifest（name/displayName/version/description/author/homepage/repository/license/logo/keywords/category/tags/skillsDir/agentsDir）
- 寬容解析：未知欄位忽略；缺 name 或 version → 回 null（寧拒不誤裝）
- `PluginManifest.test()` 建構子模式＋真 pstack JSON 餵測試
- 相對路徑（skills/agents）以 plugin root resolve，測試鎖死

### 刀2：安裝器接線（三段，照 Fable 修正）
1. **短路分支**：`install()` 解壓落地後、HTML 入口偵測前，探 `slotDir/.cursor-plugin/plugin.json`→存在走 plugin 流程（紅隊掃描照跑、entryRel=null）；`installFromBytes()` 同款
2. **skills 進庫**：複用 SkillIntakeService 模式——複製 skills 進 skillsDir（`<category>/<origin>__<name>.md`）→ catalog.reload()。**★卡粒度設計（小葵 10-22）：一個 plugin＝一張插槽卡**（manifest 建卡：userLabel=displayName||name、version、origin='agent-plugins.org'），**不是每 skill 一張卡**（56 張卡會塞爆插槽頁）——故不能直接呼叫 intakeFromDir（它逐檔建卡），抄它的複製邏輯＋跳過逐檔建卡，plugin 建一張卡後 `enableWithPermissions(id, [])`。plugin category 映射插槽分類，映射不到歸 defaultCategory
3. **卸載掃除**：uninstall 按 origin 前綴（`<name>__`）刪 skillsDir 檔案＋catalog reload

### 刀3：插槽卡 UI 顯示 plugin 資訊（小改）
- slot_management_screen：plugin 插槽卡顯示 version、author；origin 徽章（L553-563）既有機制直接用
- 照 Tier/BridgeDSColors 規範，不新增頁面

### 刀4：App UI 實裝驗證（Blue 拍板）
**驗收＝「從 App 設計的 UI 路徑智能裝上、裝對、可執行」**：
1. 刀1–3 完成 → build → 重啟
2. 走插槽精靈：貼 pstack repo URL → 步驟2 認識專案 → 權限燈號 → 安裝
3. 全程開光通道（app_look/app_tap），不搶滑鼠
4. 驗證點：
   - (a) 智能正確：裝完插槽卡顯示 pstack 名稱/version/出身徽章
   - (b) 準確安裝：56 skills 進 SkillCatalog、插槽卡 running
   - (c) 可執行：App 內 agent 對話實際檢索到 pstack skill（狗糧法）
   - (d) **停用開關**：停用插槽 → skill 撈不到（Fable 補：接線正確性試金石）
   - (e) 卸載：雙向通——uninstall 後 `pstack__*.md` 消失、catalog reload 後搜不到
5. 證據：每步截圖＋slot registry JSON＋catalog 條目數

## 測試策略（Fable 補強）

1. 刀1：PluginManifest.test＋真 pstack JSON＋相對路徑 resolve
2. installer 分支測試：`installFromBytes` 餵合成 plugin tarball（含 plugin.json+skills/）——抄 `test/services/slot_installer_test.dart` 既有 5 個同型
3. intake 複製測試：SkillCatalog.test() 驗 reload 後 entries
4. 冪等重裝：重裝不重複建卡/複製
5. 卸載掃除：uninstall → 前綴檔消失 → 搜不到

## 邊界與風險

- **不碰**：SkillCatalog 解析器、SlotRecord schema、執行引擎/watchdog
- **Scope 外（另卡）**：`agents: "./agents/"` 目錄不接；agent-plugins.org adapter 對外貢獻
- 版本以 repo 內 plugin.json 為準（marketplace 頁面可能不同步）
- 紅隊掃描 56 .md 只計量不深掃，無效能風險

## 與 SemiDAO 商業模式的接點

插槽＝市集商品架。schema 接入後：整個 Cursor plugin marketplace＝潛在商品；第三 harness adapter＝開源地位＋開發者引流；Reggie 認證（certified 欄位已在）＝品質章。


---

## 刀4 實測結論（2026-10-22 收工）

**驗收通過**——走 App 插槽精靈四步真裝 pstack v0.15.30：
- 步驟2 智能識別：「🧩 偵測到 plugin：pstack v0.15.30」（輕量 raw plugin.json 偵測）
- 步驟4 紅隊掃描：184 檔全查、零外部引用、建議 🟢
- 最終：registry 單張 skill://pstack 卡（v0.15.30 / agent-plugins.org / 開發技能 / running）
- skills 進庫：112 個 pstack__*.md（origin 前綴防撞名）

**驗收過程補上的通用機制**（Blue：未來類似 plugin 都要能裝）：
1. 子路徑指名安裝（ → subPath 優先，深度搜尋退後）
2. wizard 輕量 plugin 偵測（raw plugin.json，步驟2 即識別）
3. plugin 走 installer 建卡、精靈不預建（消除重複雙卡）
4. SlotInstallResult 帶 pluginName/pluginSkillsCount 供 UI 顯示

**順帶抓出的兩個 App 級 bug（開光通道相關）**：
1. MCP 生命週期錯位——bridge_desktop dispose 停掉 App 層 MCP server，
   離開首頁導航 /slots 瞬間 8420 connection refused（Agent 失聯）
2. app_tap 語意掃描跨路由/跨 modal 會拋 stale element exception，
   導致插槽精靈關閉後語意定位全面失效（只剩座標後門）——修為
   rootElement 掃描＋逐層 try/catch＋視窗尺寸取自 root render object

**教訓沉澱**：`pbcopy` 是搶使用者資源（剪貼簿是共用工作區，Agent 不得占用），
已新增 `app_type` MCP 工具（合成文字注入，零剪貼簿）作為正解。
