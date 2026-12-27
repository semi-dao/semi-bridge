# HANDOFF — Agent 畫布原生感知系統 Phase E 接續

> 交接時間：2026-07-22
> 交接人：小葵（CEO profile）
> 接手人：下個 Session

---

## 一、目前進度總覽

| Phase | 內容 | 狀態 |
|---|---|---|
| A | CanvasSnapshotService + canvasLoaded 事件 + topology 分析 | ✅ 完成 |
| B | 自動注入 — injectCanvasSystemMessage + 全量/增量 + debounce | ✅ 完成 |
| C | 5 個 Agent 畫布快捷工具（topology/batch_connect/load_template/highlight/pan） | ✅ 完成 |
| D | Agent Loop 訂閱畫布事件 — 全鏈路打通 | ✅ 完成 |
| **E** | **Agent 本地知識庫** | **🔶 Schema 已建，Service 待建** |
| F | 控制面板整合 | ⏳ 待做 |
| G | 核心雙向工具 | ⏳ 待做 |
| H | 資產與匯出 | ⏳ 待做 |

---

## 二、Phase E 完成部分

### 已完成
1. **Schema v6** — `kBrainSchemaVersion = '6'`（brain_schema_sql.dart）
2. **4 張新表**：
   - `agent_scripts`（腳本/SOP/範本庫）
   - `agent_memories`（記憶點：教訓/偏好/模式/里程碑）
   - `agent_scripts_fts`（FTS5 全文搜尋）
   - `agent_memories_fts`（FTS5 全文搜尋）
3. **Migration `from_v5_to_v6`** — 4 段 CREATE TABLE IF NOT EXISTS
4. **索引** — agent_scripts(category)、agent_scripts(source)、agent_memories(memory_type)

### ⚠️ 未 Build 驗證
Phase E 的 schema 改動**尚未 build 確認**。接手後第一步：
```bash
cd /Volumes/DATA/橋樑計劃/03-App-原始碼/bridge_app
flutter build macos --debug
```

---

## 三、Phase E 待完成

### 1. AgentKnowledgeService（核心服務）

路徑：`lib/services/agent_loop/agent_knowledge_service.dart`（尚未建立）

需要實作：
- `searchScripts(query, {limit})` — FTS5 全文搜尋 agent_scripts
- `getScript(id)` — 取單一腳本
- `createScript(...)` — 新增腳本
- `updateScript(id, ...)` — 更新腳本
- `deleteScript(id)` — 刪除腳本（pinned 不可刪）
- `recordUsage(id)` — 使用次數 +1，更新 last_used_at
- `searchMemories(query, {limit})` — FTS5 搜尋 agent_memories
- `createMemory(...)` — 新增記憶點
- `getRelevantContext(query)` — 統一入口：先查 scripts → 再查 memories → 回傳組合 context
- `organizeKnowledge()` — 定期整理：合併相似、淘汰低使用率、標籤整理

DB 連接方式：透過 BrainDatabase.instance（與使用者 Vault 共用同一個 brain.db）

### 2. 預裝腳本

系統首次啟動時自動載入。設計文件第 10.3 節定義了 10 條預設腳本：

| 類型 | 標題 | 標籤 |
|---|---|---|
| SOP | 畫布工作流建立流程 | canvas, workflow, sop |
| SOP | Vault 條目整理流程 | vault, organize, sop |
| SOP | 使用者引導流程 | onboarding, guide, sop |
| Skill | IG 發文工作流範本 | template, ig, social |
| Skill | 知識整理工作流範本 | template, knowledge |
| Skill | 記憶回顧工作流範本 | template, memory |
| Skill | 多模型協作範本 | template, multi_model |
| Snippet | 常用 prompt 模板 | prompt, template |
| Snippet | 畫布操作快捷序列 | canvas, action, quick |
| Tool Config | 預設工具配置 | tool, config, default |

全部 `is_pinned = 1`、`source = 'system'`。

### 3. Agent 工具註冊

在 `agent_tool_registry.dart` 註冊新工具：
- `agent_search_knowledge` — 搜尋本地知識庫
- `agent_save_script` — 儲存新腳本
- `agent_save_memory` — 儲存記憶點

### 4. 整合到 AgentLoop

在 `agent_loop_prompt_builder.dart` 的 system prompt 建構中：
- 每次喚醒時呼叫 `getRelevantContext(currentQuery)` 
- 匹配到的腳本/記憶注入 system prompt
- 本地優先策略：先查本地知識庫 → 有匹配就直接用 → 沒有才走 LLM 推理

---

## 四、本次 Session 修改的檔案清單

### 本地模型修復
| 檔案 | 改動 |
|---|---|
| `lib/services/agent_loop/agent_provider_profile.dart` | local provider apiParams 加 chat_template_kwargs |
| `lib/services/api_service.dart` L247 | 非 streaming 路徑加 enable_thinking: false |
| `macos/Runner/MainFlutterWindow.swift` L1736 | testLocalModel 加 chat_template_kwargs |

### Phase A-D
| 檔案 | 改動 |
|---|---|
| `lib/services/vault/canvas_snapshot_service.dart` | 新建（430行）— 快照服務 + topology 分析 + debounce + token 預算 |
| `lib/services/vault/canvas_event_bus.dart` | 加 canvasLoaded 事件類型 |
| `lib/controllers/chat_controller.dart` | 加 injectCanvasSystemMessage() + _buildCanvasContext() 加快照 + import |
| `lib/widgets/canvas/v2/canvas_v2_workspace.dart` | 接上 SnapshotService + Phase C callbacks + _loadTemplateByName + import |
| `lib/widgets/canvas/v2/canvas_controller.dart` | 6 處 EventBus emit + panTo() 方法 |
| `lib/widgets/canvas/v2/canvas_mcp_registry.dart` | 加 loadTemplate/highlightNode/panToNode callback |
| `lib/services/agent_loop/mcp_canvas_tools.dart` | 5 個新工具 class + imports |
| `lib/services/agent_loop/agent_tool_registry.dart` | 註冊 5 個新工具 |
| `lib/widgets/canvas/canvas_chat_panel.dart` | 過濾 silent messages |

### Phase E（部分）
| 檔案 | 改動 |
|---|---|
| `lib/services/brain_container/brain_schema_sql.dart` | kBrainSchemaVersion='6' + 4 張表 + migration v5→v6 + 3 個索引 |

---

## 五、關鍵設計決策

1. **注入策略**：用 `role: 'user'` + `[畫布狀態]` 前綴（不是 `role: 'system'`），因為 AgentLoop L6006 只保留 user/assistant messages
2. **靜默機制**：`metadata.silent: true` → UI 不顯示，但 LLM 看得到
3. **token 預算**：10 秒內超過 5 次注入 → 靜默 3 秒 → 退出一筆全量快照
4. **Agent 知識庫與使用者 Vault 共用 brain.db**，用 `agent_` 前綴區分表
5. **本地優先**：Agent 收到任務先查本地知識庫 → 有匹配直接執行（0 雲端成本）→ 沒有才走 LLM

---

## 六、已知注意事項

- ⚠️ Debug build 每次需手動補 dylib（3 個 .dylib 在 build/macos/Build/Products/Debug/bridge_app.app/Contents/Frameworks/）
- ⚠️ `flutter run` 模式下 Method Channel 失效
- ⚠️ Phase E schema 改動尚未 build 驗證
- ⚠️ `CanvasGetStateTool` 仍被註解停用（GLM-5.2 hang 問題，agent_tool_registry.dart L123）
- DB 路徑：SharedPreferences key `vault_db_directory`，預設 `/Volumes/DATA/橋樑計劃/`
- 設計文件正本：`/Volumes/DATA/橋樑計劃/02-架構設計/Agent畫布原生感知系統設計.md`（767行）

---

## 七、接手第一步

1. `flutter build macos --debug` 確認 schema v6 不炸
2. 建 `agent_knowledge_service.dart`
3. 建預裝腳本 seed data
4. 註冊 Agent 工具到 registry
5. 整合到 prompt builder
6. Build + 驗證
