# 橋樑 App 總體檢報告 V3

> 日期：2026-10-17 ｜ 真相源：HEAD `d20fdc9e`（2,091 commits）｜ V2 基準：`62dfae1a`（2026-10-15）｜ 增量：66 commits
> 系列：V1 器官解剖（10-10）→ V2 斷鏈診斷（10-15，`docs/FABLE_ORGANISM_REPORT_V2.md`）→ V3 總體檢（本文）
> 方法：grep / read_file / git 唯讀查證，每條宣稱附 `檔案:行號`。三個唯讀子代理分攤器官複驗、測試清點、文件漂移；子代理宣稱凡進入本文者，標「親驗」或「子代理」。
> 未跑：`flutter analyze`、`flutter test`（兩者在自主模式下需人工核准）、live DB 查詢。

## 0. 一句話診斷

V2 的七條斷鏈，兩天內接通五條半：鑰匙有了（turn_id 貫穿五表）、L4 有流量、語氣層進了 App、分流只剩一個腦、向量只剩一個血型。但接通的方式製造了三個新的單點：**answer_confidence 有欄位沒有寫者**（熔斷器與羅盤開口閘都在吃空值或常數）、**EG2 變成查詢側的唯一依賴**（EG2 掛 = K1 頭、夢境、tool_seek、語意檢索同時失能）、**全域 lastTurnId 有四個寫者**（糾正鑰匙可能指錯輪）。開源那一側，問題不在代碼而在 repo 衛生：`.gitignore` 宣稱排除的 `/training/` 仍有 221 個檔案被追蹤，`python/.venv` 27,377 個檔案在 index 裡，README 還是 Flutter 模板。

## 1. 規模現況（親驗）

| 項目 | 數值 | 來源 |
|---|---|---|
| commits | 2,091 | `git rev-list --count HEAD` |
| lib/ Dart 檔 | 706 | `find lib -name "*.dart"` |
| 測試檔 | 214 | `find test -name "*_test.dart"` |
| 10 月 commits | 257（全部 author=semiwasabi） | `git log --since=2026-10-01` |
| 10 月新增測試檔 | 54 | `git log --diff-filter=A -- test` |
| 最大檔 | chat_controller 8,727 / bridge_desktop 7,954 / companion_create 6,837 / vault_screen 4,489 | `wc -l` |
| 8420 路由 | 74 | `grep -cE "router\.(get\|post\|...)\("` |
| 8420 工具 schema | 44 | `_toolSchemas` 區段 `'name':` 計數；`test/services/bridge_mcp_server_test.dart:186` 斷言同值 |
| lib 內寫死本機路徑 | 41 處 | `rg "<HOME>\|/Volumes/DATA" lib` |
| 吞錯 `catch (_)` | 466 行 | `rg "catch \(_\)" lib` |
| TODO/FIXME/HACK | 41 行 | `rg` |

行數總計 25.7 萬為 Blue 提供，本 session 未重算（`xargs`/`-exec` 被權限擋）。

---

## 科目一：斷鏈複驗

判定標準：只看 grep 得到的接線。文檔、commit 訊息、測試斷言都不算接通。

### ① 熔斷器吃錯訊號 → **部分接通（管線通、源頭乾）**

接通的部分（親驗）：
- `accepted` 來源：`chat_controller.dart:4151-4160` `_wireImplicitAccept`（隱式接受，detect 無命中才補），呼叫點 `:7214`；`corrected` 走 `:4162-4175`，呼叫點 `:7232`。
- `event_ledger` 加 `answer_confidence` 欄（`event_ledger.dart:98-100` 遷移、`:316` 參數、`:334` INSERT）；`onlineCalibration` 改吃 `answer_confidence IS NOT NULL`（`:398-408`）。
- 熔斷參數：`minSamples=20`（`calibration_breaker.dart:34`）、狀態從 `circuit_breaker_log` 還原（`:48-59`）、封存範圍收斂為「本信心區 turn_id 關聯」（`:142-153`）。

仍斷的部分（親驗）：
- **`answerConfidence:` 在 lib 內零寫者**（`rg "answerConfidence:" lib` 空；只有 `test/t2_calibration_signal_test.dart`、`test/calibration_breaker_test.dart` 傳值）。`agent_loop.dart:489-496` 的 `appendTurn` 只傳 K1 的 `confidence`。
- 後果：`onlineCalibration` 永遠回空集合 → `evaluate()` 永遠不熔斷。V2 的病是「錯殺」，V3 的病是「永遠靜默」。T2 風險欄寫的「answer_confidence 來源要定義（D2）」至今未拍板。
- 連帶：`compass_speaker.dart:44` 註解說 confidence 是「T2 的 answer_confidence 來源」，實際唯一生產呼叫端 `dream_scheduler.dart:69` 傳寫死的 `0.85`。

### ② BeliefGate 守空門 → **已接通**

- `MemoryLayerService.instance.write(` 生產呼叫者三處（親驗）：`agent_knowledge_tools.dart:256`（L4）/`:268`（L7 降級）、`dream_once_tool.dart:111`/`:120`、`memory_write_tool.dart:72` 直接 `checkL4`。工具註冊 `agent_tool_registry.dart:104`。
- `belief_gate_log` 帶 `turn_id`（`belief_gate.dart:96-99`）。L4 斷言精確令（`7ce5e121`）未逐行讀。
- 兩個保留意見：
  1. 排程夢境 `life_tree/dream_reflection.dart` 不呼叫 `write`（`rg` 零命中），L4 流量全靠 agent 自己選用 `memory_write`/`dream_once` 工具。T3① 寫的「DreamReflection 偵測到環境型記憶時走 write(L4)」是由工具路徑達成，不是排程路徑。
  2. `write()` 的 INSERT 不帶 embedding 也不帶 `embed_model_version`（`memory_layer_service.dart:115-119`）；語意檢索對 `agent_memories` 強制 `embed_model_version = eg2`（`hybrid_search_service.dart:801`）。新 L4 只能靠 `AgentMemoryBackfillService.start()`（啟動時一次，`brain_container_service.dart:209`）事後補嵌，補嵌前對語意檢索不可見。

### ③ M2 語氣層沒進身體 → **已接通（聊天路徑）／未接（派工路徑）**

- 資產：`assets/persona/persona_cloud.txt`（86,393 bytes）、`persona_e4b.txt`（12,686 bytes），`pubspec.yaml:108` 登記。
- 選版：`m2_persona_service.dart:27-31` 依 `ProviderRouter.current.target` 選 e4b/cloud。
- 注入：`chat_controller.dart:1923-1938` 把 M2 接在 `companionPersona` 後送進 `AgentLoopPromptBuilder.build`。
- 未接：`AgentLoopPromptBuilder.build` 全 lib 只有兩個呼叫點，第二個 `_buildTaskSystemPrompt`（`chat_controller.dart:7044-7060`）沒有 M2。派工任務（TaskSession）說話沒有語氣層。
- 盲測狀態（親驗 training 目錄，該目錄已 gitignore）：真路徑 v1 表 `BLIND_TEST_SHEET_REALPATH.md` 14/15 完成但全是收工報告腔（v1 Blue 評分 1/15）；刀 A/A+/B 後 v2 表 `BLIND_TEST_SHEET_V2_FULL.md` 15/15 完成、**15 個評分欄全部空白（`＿＿ 分` ×15）**。commit `d19b19fb` 宣稱的是「全完成、零報告腔」，不是「畢業」。**repo 內沒有 Blue 對 v2 的評分紀錄**，M2 畢業判定缺證據。
- 風險：cloud 版 86K 字元整段進 system prompt，V2 第 2 節的「33K 海底」教訓未見對應截斷或分段處理（prompt builder 未逐行讀，標抽樣）。

### ④ 向量空間漂移與混空間 → **部分接通（單一空間達成，代價是 EG2 單點）**

接通（親驗）：
- v20 遷移 `asset_index.embed_model_version`（`brain_schema_sql.dart:216, :270, :521`）。
- 四軌語意 SQL 血型過濾：`hybrid_search_service.dart:744`（memories）、`:801`（agent_memories）、`:853`（asset_index）、`:896`（asset_chunks）。
- `embedQuery` EG2 失敗即 throw，不再落 300M（`embedding_service.dart:202-215`）；`HybridSearch` catch 後轉全文（`:693-700`）。
- 寫入拒收 `mock-fallback`：`persistence/memory_writer.dart:47-56`、`asset_reembed_service.dart:107`、`eg2_reembed_service.dart:101/143/194/232`。`reindexFallbackMemories` 改參數化標籤（`brain_container_service.dart:692`）。
- EG2 斷線 5 分鐘重探（`embedding_service.dart:73`）；launchd plist 進 repo（`scripts/launchd/<APP_SUPPORT_DIR>.eg2.plist`）。

新結構風險（親驗）：
- 過濾值寫死 `EmbeddingService.eg2ModelVersion`，不是「query 用哪個模型就濾哪個」；配合 embedQuery 只走 EG2，等於**查詢側 100% 依賴 18890**。
- `embedQuery` 呼叫者 15 處：`k1_gatekeeper.dart:65`（catch 後退規則層 `:92-94`）、`k1_bootstrapper.dart:105`（訓練也要 EG2）、`dream_reflection.dart:85/94/114/117`、`tool_seek_tool.dart:69/127/159`、`memory_retrieval_pipeline.dart:55`、`vault_service.dart:379`、`cross_reference_service.dart:308`、`injection_preparer.dart:107`、`hybrid_search_service.dart:236/693`。EG2 掛 = 這些全退化或拋錯。
- T6⑥「K1 頭以 EG2 表徵重訓」：`k1_bootstrapper.dart`/`decision_head.dart` 無模型版本欄；10-15 後無相關 commit；頭檔在 App Support（`k1_bootstrapper.dart:36`）本 session 不可讀。**若頭仍是 300M 表徵訓的，現在吃 EG2 查詢向量 = 頭輸出無意義**。標未驗證、高風險。
- `embedding_service.dart:197` 註解稱「庫向量已 100% eg2-300m-v1」；`RELEASE_NOTES_V0.5.md` 數據是 asset_index 67,726 筆 / 嵌入就緒 6,411 / asset_chunks(EG2) 18,231。「100%」無法從 repo 驗證。

### ⑤ K1 escalate 空操作、自訓練無鑰匙 → **部分接通**

- escalate 有去處（親驗）：`k1_gatekeeper.dart:108-147` `escalateResolve` 以 E4B zero-shot 仲裁，`source=escalate_llm` 帶 turnId 落帳；接線 `injection_preparer.dart:70-74`。
- 鑰匙（親驗）：`CausalEntry.turnId`（`causal_ledger_service.dart:129, :185-196, :234-244`）；K1 `logSample` 帶 turnId（`injection_preparer.dart:64`）。
- 未接：T5② 自訓練觸發——`/k1/train` 只有 HTTP 入口（`bridge_mcp_server.dart:315`），lib 內無「k1 樣本 × 同 turn 反應 ≥200 筆 → 自動訓練」邏輯（`rg "k1/train|\.train\("` 只命中 bootstrapper 的手動訓練函式）。T5③ 300 題標註、T5④ M1.5 評測：repo 內無證據（training 目錄已 ignore）。
- 測試：`test/k1_gatekeeper_test.dart` 仍 4 項；`rg "escalateResolve|escalate_llm" test` 零命中。
- 結論與 V2 相同：K1 仍停在「規則＋100 題頭＋現在多一個 E4B 仲裁」，「越用越懂」尚未發生。

### ⑥ 五本記錄零共同鑰匙 → **已接通（鑰匙）／新風險（鑰匙的取得方式）**

- 五表 turn_id（親驗）：`event_ledger`（`:334`、索引 `:65`）、`agent_causal_ledger`（`:185-196`）、`correction_events.ref_turn_id`（`correction_catcher.dart:124-131`，寫者 `chat_controller.dart:7227`）、`belief_gate_log`（`belief_gate.dart:96-99`）、`circuit_breaker_log`（`calibration_breaker.dart:208-212`）。
- `CausalLedger.initialize()` 在 `_runInner` 內 await（`agent_loop.dart:436`）。
- `agent_perf`/`k1_gatekeeper` 心跳帳不佔 2000 筆環形（`causal_ledger_service.dart:202-209`）。
- 新風險（親驗）：糾正與隱式接受的鑰匙都是 `EventLedger.instance.lastTurnId()`（`chat_controller.dart:4153, :4164, :7227`），即「全域最後一輪」。寫 `appendTurn` 的有：聊天迴圈、畫布迴圈（第二個 AgentLoop 實例 `bridge_desktop_screen.dart`）、`compass_speaker.dart:76-83`（turn_id 前綴 `compass_`）、派工 TaskSession。羅盤剛開口、使用者接著糾正主對話 → `ref_turn_id` 指向羅盤那輪。D4「單一 turn_id」的前提是單一寫者序列，今天不成立。
- 未複驗：`compass_self_gauge`、`life_tree_store` 直接 `sqlite3.open` 同一 DB 檔的 schema 耦合（V2 第 10 節⑥）。

### ⑦ 分流器的決定沒人執行 → **已接通（D7 核心）／部分（localOnly 旁路）**

接通（親驗）：
- `ApiService._getBaseUrl` 一律先吃 `ProviderRouter.routedBaseUrl`（`api_service.dart:140-145`），provider=default 特例已刪。
- `BrandLadderRouter.advance()` 唯一通電點 `production_agent_loop_llm_client.dart:305-325`（雲端失敗回呼）。
- clutch `startServer` 只通知路由層記憶體（`local_model_runtime_service.dart:474-481, :497-500`），不再 `saveProvider('local')`。
- `localOnly` 真相源 `storage_service.dart:395-418`（prefs `local_only_mode`＋靜態快取）；讀者 10 處：`api_service.dart:118/136/179`、`provider_router.dart:304`、`chat_controller.dart:1784`、`production_agent_loop_llm_client.dart:70`、`smart_memory_extractor.dart:298`、`memory_guard_service.dart:244`、`bridge_mcp_server.dart:963`、`main.dart:147`。測試 `test/localonly_check_test.dart`、`test/provider_router_test.dart` 存在。

仍斷（親驗）：
- 階梯表仍兩份（`brand_ladder_router.dart:65-94` vs `production_agent_loop_llm_client.dart:214-234`，子代理核對行號）；`forceStepUp()` 零呼叫者（`brand_ladder_router.dart:304`）。
- fallback 預設仍三套：`'openai'`（`api_service.dart:122`）、`'llama3.1:8b'`（`native_agent_loop.dart:699`）、`'kimi'`（`capability_router.dart:43`，子代理）。
- **localOnly 旁路**：`bridge_adapters/openai_vision_adapter.dart:67`、`openai_image_adapter.dart:194/:258`、`openai_browse_adapter.dart:50`、`gemini_image_adapter.dart:32` 直接打雲端 URL，皆不在 `getLocalOnly` 讀者清單。`native_agent_loop.dart:691-699` 直接讀 storage provider。Dio 層總閘已 revert（`454ef758`）。斷網模式下 vision/image/browse 能力仍會出機器。
- `localOnly` 無 UI 寫入點，只有 `POST /set_local_only`（`bridge_mcp_server.dart:305/:961`，子代理）。M6 的「一等設定」沒有一等入口。
- `activateBridgeRuntimeAsBrain`（`local_model_runtime_service.dart:502`）現為零呼叫者的孤兒，仍會寫 storage。

### 斷鏈總表

| # | V2 診斷 | V3 判定 | 一句話 |
|---|---|---|---|
| ① | 熔斷吃錯訊號 | 部分接通 | 欄位、來源、範圍全修，但 answer_confidence 零寫者 → 永不熔斷 |
| ② | BeliefGate 守空門 | 已接通 | 三個工具路徑寫 L4；排程夢境不走；寫入無向量 |
| ③ | M2 沒進身體 | 已接通（聊天） | 派工 prompt 無 M2；Blue v2 評分未留痕 |
| ④ | 混空間 | 部分接通 | 單一血型達成；EG2 成查詢側單點；K1 頭是否重訓未驗 |
| ⑤ | escalate 空操作 | 部分接通 | E4B 仲裁有了；自訓練迴路、300 題、M1.5 無證據 |
| ⑥ | 零共同鑰匙 | 已接通 | 五表有 turn_id；lastTurnId 全域多寫者是新病 |
| ⑦ | 分流沒人執行 | 已接通（核心） | D7 落地；adapters 與 native loop 繞過 localOnly |

---

## 科目二：八器官健康（相對 V2 基準）

### 器官一 agent_loop（1,793 行）— 變好，但兩個「真結束」只做了一個

- ✅ 連續 3 次 timeout 真 `return`（`agent_loop.dart:853-867`，親驗）；整合測試 3 案例以 ScriptedLLMClient 跑（`test/agent_loop_integration_test.dart`，`grep -c "test("`=3）。
- ✅ `/tmp/agent_prompt_dump.txt` 改 `BRIDGE_DUMP_PROMPT=1` opt-in（`:270-277`，子代理）。
- ❌ 同工具 ≥10 次仍只 `messages.add`、無 return（`:1129-1137`，親驗；debugPrint 寫「強制結束」與行為不符）；A→B 交替同款（`:1160-1169`，子代理）；`hardMaxTurns=100000`（`:155`，子代理；檔頭註解 `:7` 仍寫 200）。
- ❌ 對話直通道 `await llmClient.complete(chatMessages)` 無 `.timeout`（`:694`，親驗）；T10④ 的 3 次上限只管主迴圈。
- ❌ 實例狀態不耐並行（V2 風險 5）未動；`chat_controller` 無 `_isActing` 守衛（子代理）。
- 🆕 `ProductionAgentLoopLLMClient.lastRoute` 是 static（`:36`，子代理），聊天與畫布兩個迴圈同時跑時雲端率補記（`agent_loop.dart:1064-1073`）會記錯回合。`is_local` 靠模型名含 `local/k1/gemma` 猜（`:293-302`，子代理）。
- 死碼未清：`CanvasPlaceTool`/`CanvasConnectTool` 無建構者（子代理，`canvas_place_tool.dart:74`、`canvas_connect_tool.dart:97`，註冊的是 `McpCanvasConnectTool` `agent_tool_registry.dart:264`）；`NativeAgentLoop._handleUserIdle` 不可達但 60s timer 仍跑（子代理）。

### 器官二 K1 決策頭 — 變好一格，但地基可能已換

- ✅ escalate 有去處（科目一⑤）。
- ⚠️ 表徵依賴從「EG2 優先、300M 備援」變「EG2 唯一」（`k1_gatekeeper.dart:62-65` 走 `embedQuery`）。EG2 掛 → 退規則層＋escalate（E4B）。
- ❌ 頭是否以 EG2 表徵重訓：無證據（科目一④）。這是 K1 今天最大的未知數。
- ❌ 測試 4 項未增；escalate 分支零測試。
- 健康度：規則層與 E4B 仲裁可用；線性頭的有效性取決於未驗證的重訓。

### 器官三 腦容器 — 變好

- ✅ v20 遷移、L4 寫入通道、`mock-fallback` 拒收、`correction_events` 建表補針（`e9e130f2`）。
- ⚠️ `MemoryLayerService.write` 不嵌入、不填 `embed_model_version`（科目一②）。
- ⚠️ `memory_retrieval_pipeline.dart` 已搬到 `brain_container/pipeline/`（V2 的路徑過期）；V2 風險「`roomFilter` 未使用」「`parseMemoryHit` 需 `[type]` 前綴」本輪未複驗。
- 10 月熱點：`event_ledger.dart` 10 次、`injection_preparer.dart` 7 次、`budget_controller.dart` 7 次、`slot_filter.dart`/`inject_pipeline.dart` 各 5 次 commit 觸碰——注入管線是 10 月翻動最多的內臟。

### 器官四 因果引擎 — 變好

- ✅ turn_id、await initialize、心跳帳不佔環形（科目一⑥）。
- ❌ `CausalForkService` 仍無 `try/finally` 還原，`_activeForks` 只增不減（`causal_fork_service.dart:67, :116`，親驗 grep：無 `finally`）。
- 未複驗：`recallSimilar` 末 5 關鍵詞 LIKE（V2 風險 4）。

### 器官五 檢索血液 — 結構變好、韌性變差

- ✅ 單一血型（科目一④）。
- ❌ EG2 單點：15 個 `embedQuery` 呼叫者全綁 18890。launchd plist 名稱 `farm.semiwasabi.*` 機器專屬，外部機器無此服務 = 全 App 只剩全文檢索＋規則 K1。
- ⚠️ `embedBatch` 仍會回 `mock-fallback` 零向量（`embedding_service.dart:186-191`），靠下游寫者逐一拒收；少一個寫者檢查就回到 V2。
- 測試：`hybrid_search_service`、`embedding_service` 無直接測試；`test/t6_single_space_test.dart:15-40` 是讀原始碼字串比對（親驗），不是行為測試。

### 器官六 8420 感官（3,368 行，+316） — 變好，白名單是新債

- ✅ 雙啟動守衛 `_starting`、`_router` 改可空（子代理 `:272-282, :62`）；泛用 `_proxy(method, route, args)`（`:1198-1216`）；`create_canvas` 收編；路由 74、工具 44（親驗）。
- ❌ 5 條 POST-only 路由（`galaxy_cmd`/`galaxy_oplog`/`galaxy_edit`/`brain_search_focus`/`design_thumb_reindex`）仍經 `_proxyGet` 打不通，**而三方一致測試把它們放進 `internal` 白名單豁免**（`test/bridge_mcp_server_test.dart:39-48`，親驗）。測試名叫「三方一致」，實際只比 schema↔dispatch 兩方（`:21-55`）。
- ❌ GET 副作用保留相容（`/rescan`、`/eg2_reembed?start=1`、`/galaxy_open` 執行 `open`），CORS `*`、token 走 query 未動（子代理）。
- 🆕 `POST /compass/test_fire`（`bridge_mcp_server.dart:318-336`，親驗）：任意文字以 assistant 身分注入、信心寫死 0.99 繞過開口閘（`compass_speaker.dart:101-110`）、`onSpeak ??=` 可搶先 `app.dart` 的接線。配 CORS `*` 與 query token，這是一條正式路由上的注入口。
- 🆕 T8④ 雙啟動測試斷言 `elapsedMilliseconds >= 0` 恆真（子代理 `:75`）。

### 器官七 離合器／分流 — 變好

- ✅ D7 核心落地（科目一⑦）。
- ❌ 階梯表兩份、fallback 三套、adapters 繞過 localOnly、孤兒 API。
- 🆕 `_localOnlyCache` 寫入後除 `debugClearLocalOnlyCache` 不失效（`storage_service.dart:404-418`）；外部改 prefs 不生效。
- 🆕 `ProviderRouter` 單例有多個寫者（`_resolveModel` 每呼叫 `setCurrent`，`localServerAvailable` 三處寫；子代理），`_getBaseUrl` 讀到的是最後一個寫的人。

### 器官八 羅盤軍醫 — 變好（有了嘴）、但嘴接到的是測試線

- ✅ `compass_health` 表＋每 tick 寫入（`compass_store.dart:141-162`、`compass_heartbeat.dart:121`，親驗）；`compass/compass_tools.dart` 死碼已刪（`ebf03860`）；`CompassSpeaker`＋proactive session（`chat_controller.dart:2041-2063`）＋側欄「主動回應」分組。
- ❌ 開口閘三件事（親驗）：
  1. 信心：唯一生產 `enqueue` 在 `dream_scheduler.dart:64-70`，傳常數 `0.85`，閘門 `>0.7`（`compass_speaker.dart:38, :46`）永遠過。
  2. 證據：`_hasEvidence`（`compass_speaker.dart:59`）定義了從未被呼叫。
  3. 額度：`_queue.length >= dailyLimit` 看的是佇列當下長度，不是當日累計（`:50`）。
- ❌ 投遞路徑（親驗）：夢境 02:00-05:00 入列 → 佇列只在記憶體（`:40`）→ `flushQueue` 只在 App 啟動後 45 秒呼叫一次（`app.dart:490-501`）且 12 小時限頻（`:69-72`）。App 持續運行時入列的訊息不會被沖出；重啟後佇列已空。**正式環境的夢紅旗到不了使用者，今天能走通的只有 `test_fire`。**
- ❌ `CompassSelfGauge` 紅旗未接 speaker（`rg CompassSpeaker compass_self_gauge.dart` 空）——T9② 只做了一半。
- ❌ `compass_health` 只寫不讀、無保留策略（`rg "compass_health|recordHealth"` 只命中定義與寫入）；`hb` 仍困在 `app.dart:505-515` 閉包，`stop()` 無人可呼（`rg "hb\.stop" lib/app.dart` 空）；`bootBriefing()`、`CompassRuleCache.changes` 仍無消費者（子代理）。
- 🆕 `openOrCreateProactiveSession` 直接改 `_currentConversation`（`chat_controller.dart:2057`），不檢查 `_isLoading`；建立失敗 fail-open 注入當前對話（`:2059-2061` → `:2069-2072`），與「不混入討論串」的設計相反。

### 健康度對照表

| 器官 | V2 → V3 | 主因 |
|---|---|---|
| agent_loop | ↑ | timeout 真結束、整合測試實作；強制結束仍假、直通道無 timeout |
| K1 | ↑? | escalate 有去處；頭重訓未驗（可能已失效） |
| 腦容器 | ↑ | L4 有流量、v20、拒收 fallback；L4 無向量 |
| 因果引擎 | ↑ | 鑰匙、await、環形分流；fork 無 finally |
| 檢索血液 | ↑結構 ↓韌性 | 單一血型；EG2 單點 |
| 8420 | ↑ | 守衛、_proxy、一致測試；白名單豁免 5 條死門、test_fire 注入口 |
| 離合器 | ↑ | D7；adapters 旁路、三套 fallback |
| 羅盤 | ↑有嘴 | 開口閘三項全虛、投遞路徑斷、SelfGauge 未接 |

---

## 科目三：開源暴露面

### ① 文件宣稱 vs 代碼實況

| 文件 | 宣稱 | 實況 | 驗證 |
|---|---|---|---|
| `README.md:1-17` | — | Flutter 預設模板「A new Flutter project.」 | 親驗 |
| `AGENTS.md:82` | 「68 條 route vs MCP 層 14 工具」 | 74 route / 44 工具 | 親驗 |
| `AGENTS.md:23-24` | bridge_desktop ~8151 / chat_controller ~8543 | 7,954 / 8,727 | 親驗 |
| `AGENTS.md:74` | PHASE_G「現行主線」 | `RELEASE_NOTES_V0.5.md:8` 主線是編織線 | 親驗 |
| `docs/K1_DECISION_GATEKEEPER_DESIGN.md:11` | 「第一道閘門」 | D1 改「第一個路由訊號」未落文 | 親驗 |
| `docs/WEAVE_MAP_V2.md:8` | 「M0 ← 現在開工」 | T0-T11 多數落地，文件零更新 | 親驗 |
| `docs/V040_AGENT_AS_USER_DESIGN_INPUTS.md:37/:72/:74/:99` | 43 / 28 / 32 / 43 工具並列 | 44 | 子代理 |
| `docs/APP_ARCHITECTURE_MAP.md` | 「每次修改前必讀」 | 抽 22 條，16 條過期（chat_controller 行號差 764、companion_create 差 789）；3 個指向檔已刪（`desktop_file_page.dart` 於 `7f714c78` 退役、`desktop_homepage_screen.dart`、`restore_history_page.dart`）；最後更新 2026-08-14 | 子代理（`7f714c78` 親驗） |
| `.gitignore:79` | 排除 `/training/` | `git ls-files training` = **221 個檔案仍追蹤**（ignore 不作用於已追蹤檔） | 親驗 |
| `RELEASE_NOTES_V0.5.md:69` | 「訓練資產不進開源 repo」 | 同上 | 親驗 |
| `docs/OPEN_SOURCE_READINESS_ROADMAP.md:21` | README「已存在，需審視」 | 是模板 | 親驗 |
| 同上 `:27-29` | 寫死路徑基準 24 處 | 41 處（變多） | 親驗 |
| `embedding_service.dart:197` | 「庫向量已 100% eg2」 | release notes 數字不支持 | 親驗 |
| V2 報告、M2 盲測表、T4 文件 | 引用 `training/semi_s15/...` | 目錄已 ignore，外部讀者看不到 | 親驗 |

### ② 開源後的維護新負擔

- **本機 repo 無 remote、無 `v0.5.0` tag**（`git remote -v` 空、`git tag` 最新 `v273-stable`；親驗）。GitHub 上的 semi-bridge 不是這個 repo 的 push 目標，兩邊同步是手動搬運；`scripts/` 內無 mirror/export 腳本（子代理）。每次上架都是一次人工 diff。
- **Index 衛生**（親驗 `git ls-files`）：`python/.venv` 27,377 個檔案、`compass_store.db`、`.wrangler/` 1 檔、`tmp_recon/` 6 檔、`.hermes/` 3 檔、`HANDOFF_*.md`＋`*.profraw` 13 檔。`.gitignore` 無 `*.db`（只有 `spikes/**/*.db`）、無 `brain_state/`、無 `.wrangler/`、無 `python/.venv`。若 GitHub 副本是從這個 index 搬的，這些都公開了。
- **CI 只有半套**：`.github/workflows/design_system_check.yml:32-41` 跑 `flutter analyze`＋`bridge_ds_tokens_test`＋golden；沒有全量 `flutter test`。最後一筆全量結果只在 commit 訊息（`6d31fbb8`：1604 過／27 略／7 敗「pre-existing」，7 敗未列名）。
- **貢獻者介面**：LICENSE Apache-2.0 有（子代理）；CONTRIBUTING / CHANGELOG / SECURITY / ISSUE_TEMPLATE 全缺；`Makefile` 有 `setup/run/build/test` 但 README 不提；EG2 18890、本地模型 18789、8420 三個埠無對外說明；`AGENTS.md:4-8` 要求在 `<HOME>/Developer/bridge_app` 工作並確認 launchd watchdog——外部貢獻者第一條規則就做不到。
- **機器專屬命名**：`farm.semiwasabi.*` 在 lib/macos 29 檔、launchd plist、`scripts/t10_benchmark.py:28`（子代理）。

### ③ 對外文檔與內部架構的一致性風險

1. **clone 即壞**：41 處寫死路徑中，Agent 工具的 `_projectRoot`（`read_source_file_tool.dart:11`、`patch_source_file_tool.dart:13`、`run_terminal_tool.dart:15`）、galaxy 資源（`bridge_mcp_server.dart:3003-3220`）、tray relaunch（`tray_service.dart:254`）直接依賴作者機器（子代理列舉，數量親驗）。`agent_loop_prompt_builder.dart:38-39`、`native_agent_loop.dart:59-60` 把本機路徑注入 LLM prompt。
2. **數字四處打架**：工具數 14/28/43/44、路由 68/74、行數三份文件三套。對外一引用就錯。
3. **主線指向不一致**：AGENTS 說 Phase G，release notes 說編織線，WEAVE_MAP 說 M0 開工。
4. **「必讀地圖」帶人去錯地方**：16/22 過期。
5. **隱私四域檢查通過 ≠ index 乾淨**：`training/` 的 221 檔（含 `blue_review_14.pdf`、111 張審查卡、persona prompt；子代理）、`compass_store.db`、`.wrangler` 帳號快取都在追蹤中。要真正排除需 `git rm --cached`；若已推上 GitHub，需洗歷史。

---

## 科目四：以終為始

M6（`WEAVE_MAP_V2.md:39-41`）：Mac App 打包、斷網可用（EG2＋Laya＋E4B）、Blue 連用 7 天、雲端率 ≤30%、修正率逐週下降、Blue 說「這是它」。

### T10 / T11 落地狀態

| 任務 | 證據 | 判定 |
|---|---|---|
| T10① headless 執行器 | `d66edc17`：`workflow_node_adapters.dart` +135 行，vision/characterLock 走 `CapabilityExecutor` | 已落地（未逐行讀） |
| T10② W5 toast | 同 commit `app_schedule_engine.dart` `lastRunDone` ValueNotifier | 已落地 |
| T10③ 10 任務 benchmark | `docs/T10_BENCHMARK_REPORT_20261017.md`：B1-B10 全 ✓、**全部 1 輪** | 已跑，但 10 題全是單工具讀取（看狀態／列畫布／讀健康），不是 M5 定義的「代表性任務端到端、畫布全程可見」。這是 8420 感官 smoke test |
| T10④ 真結束 | timeout 3 次 return ✓；同工具/交替仍無 return ✗ | 半 |
| T11① localOnly 全路徑 | EG2 ✓ 本地、E4B ✓、K1 頭 ✓（需 EG2）、**Laya ✗** | 見下 |
| T11② 雲端率儀表 | `event_ledger.dart:236-280` `cloudRateStats`、`cloud_rate_card.dart:120-179` | 已落地；分母＝有 provider meta 的輪（誠實），但 `lastRoute` static 跨兩迴圈會錯記 |
| T11③ 修正率週報 | `event_ledger.dart:198-231` | 已落地；分母含 compass_speaker 與 proactive 輪，分子 `correction_events` 無來源過濾 |
| T11④ Blue 連用 7 天 | 運行期資料 | 本 session 不可驗 |

### 依賴是否仍成立

- **Laya 不在產品裡**（親驗 `rg -i laya lib`：7 命中全是 overlay/play 的子字串）。Laya 只存在 `training/`（S 線 421M，`K1_DECISION_GATEKEEPER_DESIGN.md:19` 記 zero-shot 35.9%、「危險方向」）與 `PHASE_LINES_MAP.md:49-50`（S1.3 直覺槽等 S1.5 微調畢業）。M6 的「EG2＋Laya＋E4B」三件套，中間那件從未進 lib。要嘛 M6 定義改成「EG2＋E4B＋K1 頭」，要嘛 Laya 要有一條進 App 的路（目前連 adapter 都沒有）。**這是 V2 沒點名的結構性缺口。**
- T11 依賴 T4/T5/T6/T7/T9/T10：T4 ✓（聊天路徑）、T5 半、T6 ✓（含單點代價）、T7 ✓（含旁路）、T9 嘴有了但聽不到、T10 半。
- 「修正率逐週下降」可量（correction_events 有真來源）；「校準熔斷」與「羅盤開口閘」兩個以 answer_confidence 為前提的機制，前提從未存在。D2 不拍板，M3 與 M4 的驗收都是裝飾。

### V2 沒預見的新結構性缺口

1. **answer_confidence 無源**：兩個消費者（熔斷器、開口閘）一個吃空、一個吃常數。
2. **EG2 單點**：為了單一血型，查詢側放棄 300M 備援；斷網可用的前提變成「18890 一定活著」，而 launchd 服務是機器專屬。
3. **全域 lastTurnId 多寫者**：鑰匙本身對了，取鑰匙的方法在多迴圈＋羅盤＋派工下會拿錯。
4. **兩個 prompt 組裝點分叉**：聊天有 M2、派工沒有；「有個性」只在一半的嘴上。
5. **localOnly 無總閘**：Dio 層攔截 revert 後，斷網保證靠 10 個讀者各自自律，adapters 已經漏了四個。
6. **羅盤投遞只在開機 45 秒**：主動性的管線通了，排程沒通。

### 新資產如何被 M6 復用

- **M2 編譯產物已是 App 資產**（`assets/persona/`）：M6 打包直接帶；e4b 版 12.7K 字元適合 32K ctx。待補：派工路徑注入、Blue v2 評分留痕、cloud 版 86K 的預算處理。刀 B 的 few-shot 池與 LoRA（`cd1736ca`）在 `training/`，不在 App；M6 若要「蒸餾版 E4B」需另闢交付路徑。
- **proactive 頻道**：`ConversationType.proactive`＋獨立側欄分組是現成的「夥伴開口」容器。M6 的雲端率、修正率週報今天是設定頁卡片（`cloud_rate_card.dart`），可改為每週一則 proactive 訊息——這比紅旗更有「有靈魂」的感覺，而且來源真實。前提是修投遞（flushQueue 進前景時機）與開口閘（真信心、真證據）。
- **T11 儀表**：`cloudRateStats`／`correctionWeeklyReport` 可直接作 7 天驗收的資料源；要先把 `lastRoute` 改實例、分母排除 compass 與 proactive 輪。
- **T10 benchmark 框架**（`scripts/t10_benchmark.py`＋oplog 回放）：可直接擴成 M5 真任務集；今天的 10 題只驗證通道，不驗證任務。

---

## 科目五：新陳代謝

### 測試覆蓋真相（214 檔）

- **跳過與空斷言**（親驗 grep）：`test/chat_screen_test.dart` 20 個 `skip: true`、`test/companion_create_screen_test.dart` 5 個、`test/widget_test.dart` 唯一測試 skip。`test/e2e/api_connectivity_test.dart:77`、`test/screens/chat/handlers/chat_tts_handler_test.dart:46` 是 `expect(true, isTrue)`（子代理）。
- **要外部條件**：`test/e2e/agent_loop_e2e_test.dart` 要 `GEMINI_API_KEY`，無 key 記為 failed；`test/reports/agent_loop_e2e_report.json`（10-17 13:41，親驗 ls）0 過 2 敗、理由皆 key 未設——這份報告是空跑紀錄。`api_connectivity_test` 要 `GLM_API_KEY`；`compression_round_trip_test` 要 `BRIDGE_RT_REMOTE=1`；`hermes_skills_gate_run_test`、`run_agency_import_test` 是用 test 包裝的批次工具（子代理）。
- **保護傘對位**（子代理 rg import，抽驗 2 條）：

| 核心檔 | 直接測試 |
|---|---|
| `agent_loop.dart` | `agent_loop_integration_test`（3 案例，mock）、e2e（要 key） |
| `injection_preparer.dart` | **無** |
| `hybrid_search_service.dart` | **無行為測試**；`t6_single_space_test` 讀原始碼字串（親驗） |
| `embedding_service.dart` | **無**；同上字串測試 |
| `compass_speaker.dart` | **無** |
| `m2_persona_service.dart` | **無**（`m2_persona_inject_test` 走 prompt_builder） |
| `calibration_breaker.dart` | 無直接 import（經 event_ledger 間接） |
| `chat_controller.dart`（8,727 行） | `auto_title_policy_test` 4 項 |
| `k1_gatekeeper.dart` | 4 項；escalate 零 |
| `belief_gate.dart` | 8 項 |
| `event_ledger.dart` | 4 檔（含 t2、t11） |
| `bridge_mcp_server.dart` | 2 檔；一致測試有白名單 |

- **保護死碼的測試**：`test/agent_loop/canvas_place_tool_test.dart` 20 項守著無建構者的 `CanvasPlaceTool`（子代理）。
- **全量結果最後留痕**：`6d31fbb8` commit 訊息「1604 過／27 略／7 敗（pre-existing）」；7 敗未列名，本 session 未跑。

### 死碼清點

| 項目 | 狀態 | 驗證 |
|---|---|---|
| `widgets/canvas/open_canvas_workspace.dart`（2139 行） | 已刪 | 子代理 |
| `compass/compass_tools.dart` | 已刪（`ebf03860`） | 親驗 commit log |
| `CanvasPlaceTool`/`CanvasConnectTool` | 仍無建構者 | 子代理 |
| `NativeAgentLoop._handleUserIdle` | 仍不可達，timer 仍跑 | 子代理 |
| 手機版四檔 | `mobile_bridge_pairing_screen` 被 `app.dart:27` import 但未使用；其餘無 lib 入口 | 子代理 |
| `activateBridgeRuntimeAsBrain` | 10 月新孤兒 | 親驗 |
| `forceStepUp()` | 零呼叫者 | 親驗 |
| `CompassSpeaker._hasEvidence` | 10 月新孤兒 | 親驗 |
| `compass_health` 表 | 只寫不讀 | 親驗 |
| `bootBriefing()`、`CompassRuleCache.changes` | 仍無消費者 | 子代理 |
| `skill_intake_service.dart` | lib 零 importer（只有測試） | 子代理 |
| 10 月刪除 | lib 6 檔（檔案總管整頁、restore_history、master_folder_manager、compass_tools）、`morning-tea/` 34 檔、spike db 4 檔 | 子代理 |

全庫零 importer 掃描未完成（shell 迴圈被權限擋）：子代理只掃了 10 月新增 58 檔，舊 664 檔未掃。

### 技術債誠實盤點

- `catch (_)` 466 行（親驗）；前 10 檔：`asset_index_service` 16、`chat_controller` 15、`bridge_mcp_server` 14、`bridge_desktop_screen` 14、`design_file_thumbnail_service` 13、`compass_medic` 12、`agent_loop` 10（子代理）。編織線新碼的「fail-open／fail-quiet」慣例是主要來源：羅盤、儀表、proactive session 每一層都吞。
- TODO/FIXME/HACK 41 行（親驗）。
- **slot_wizard import 異常**（親驗）：`lib/screens/slot_wizard.dart:16-22` 用 `../../services/`、`../../theme/`，從 `lib/screens/` 往上兩層出了 `lib/`，repo 根無 `services/`。同目錄 `slot_management_screen.dart:16-18` 用 `../services/`。自 `82772edf`（10-06）建檔即如此；但正典 App 於 10-17 12:54 成功建置、10-06 後 40 筆 commit 宣稱「analyze 0 error」。解析器如何接受這段路徑本 session 無法解釋，`flutter analyze` 需核准後確認。
- `hardMaxTurns` 註解（`agent_loop.dart:7`）寫 200、實值 100000。
- 三套 fallback、兩份階梯表（科目一⑦）。
- 字串插入式路由註冊、2 格縮排殘留（`bridge_mcp_server.dart:339/343/344`，子代理）。

### 命名／結構漂移

- 同名不同目錄：只有 `barrel.dart` ×3（`models/brain_container/`、`services/brain_container/classification/`、`services/brain_container/connections/`）。
- 路徑搬家未更新文件：`memory_retrieval_pipeline.dart` → `brain_container/pipeline/`；`hybrid_search_service.dart` 在 `vector_db/`（V2 報告未標路徑，本次派工 prompt 寫錯）。
- 行數劇變（10-01 基準 `0acbc078` vs 今日，子代理計算、今日值親驗）：`vault_screen.dart` 3,551 → 4,489（+26%，V0.5 主戰場）；`bridge_desktop_screen.dart` 淨 +229 但翻動 1,081 行；`bridge_mcp_server.dart` 3,052 → 3,368。
- 10 月新增 lib 58 檔，前三目錄 `services/slots/` 9、`services/` 根 7、`services/skills/` 5——插槽與技能是 10 月長出的新器官，本報告八器官框架未涵蓋。
- 指紋：10 月 257 筆 commit 全部 author `semiwasabi`；subject 含「Fable」16、「小葵」2，agent 身分主要在 body。開源後外部看到的是單一作者。

---

## 6. 優先序建議（給 T12 起）

1. **D2 拍板 answer_confidence 來源**，一個寫者（LLM 自評或 K1/E4B 三路 softmax），接 `appendTurn`。沒有它，熔斷器與開口閘都是裝飾。
2. **EG2 單點處置**：K1 頭以 EG2 表徵重訓並在 head json 寫 `embed_model_version`；定義 EG2 不在時每個呼叫者的降級行為；plist 去機器名。
3. **羅盤投遞**：佇列落 `compass_store`，前景切換時 flush，SelfGauge 紅旗接 enqueue，信心改真值、`_hasEvidence` 接上、`test_fire` 加 debug 旗。
4. **lastTurnId 改為「本對話最後一輪」**：鑰匙取法帶 conversation_id。
5. **localOnly 總閘**：adapters 四檔＋native loop 接 `getLocalOnly`；補 UI 開關。
6. **agent_loop**：同工具／交替分支真 `return`；直通道加 timeout；`lastRoute` 去 static。
7. **8420**：5 條 POST-only 走 `_proxy(POST)` 而非白名單；一致測試補 route 第三方。
8. **M2**：派工 prompt 接 M2；Blue v2 評分落 repo（非 training 目錄）。
9. **開源衛生**：`git rm --cached` training/、python/.venv、compass_store.db、.wrangler、tmp_recon、.hermes；`.gitignore` 補 `*.db`、`brain_state/`；README 真寫；AGENTS 數字與主線改；地圖重掃；若 GitHub 副本已含上述檔案，洗歷史。
10. **M6 定義**：Laya 進 App 或改定義。

---

## 7. 誠實邊界

### 全文讀完
`docs/FABLE_ORGANISM_REPORT_V2.md`、`docs/WEAVE_TASK_PLAN_V3.md`、`docs/WEAVE_MAP_V2.md`、`docs/RELEASE_NOTES_V0.5.md`、`docs/T10_BENCHMARK_REPORT_20261017.md`、`lib/services/agent_loop/m2_persona_service.dart`、`test/localonly_check_test.dart`、`.gitignore`、`README.md`、`AGENTS.md`（系統提供）。

### 讀了頭段或關鍵段
`agent_loop.dart`（440-510、690-700、850-868、1125-1140）、`chat_controller.dart`（1915-1960、2041-2095、4120-4195、7035-7075）、`event_ledger.dart`（195-285＋grep）、`calibration_breaker.dart`（grep）、`api_service.dart`（105-194）、`local_model_runtime_service.dart`（465-520、640-660）、`embedding_service.dart`（95-260）、`hybrid_search_service.dart`（680-755＋grep）、`injection_preparer.dart`（52-97）、`k1_gatekeeper.dart`（58-147）、`memory_layer_service.dart`（90-140）、`correction_catcher.dart`（70-100）、`compass_speaker.dart`（30-110）、`dream_scheduler.dart`（60-72）、`app.dart`（488-516）、`bridge_mcp_server.dart`（316-337＋grep）、`causal_ledger_service.dart`（grep）、`belief_gate.dart`（grep）、`native_agent_loop.dart`（686-700）、`agent_memory_backfill_service.dart`（1-40）、`slot_wizard.dart`（1-24）、`test/t6_single_space_test.dart`（1-40）、`test/bridge_mcp_server_test.dart`（18-56）、M2 盲測表三份（頭段）、`OPEN_SOURCE_READINESS_ROADMAP.md`（1-30）、`K1_DECISION_GATEKEEPER_DESIGN.md`（9-12）、66 筆 commit 的 subject 與 4 筆 body。

### 完全沒讀（依賴子代理或未開）
`bridge_desktop_screen.dart`、`vault_screen.dart`、`production_agent_loop_llm_client.dart`、`brand_ladder_router.dart`、`compass_heartbeat.dart`、`compass_store.dart`、`compass_self_gauge.dart`、`causal_fork_service.dart`（僅 grep）、`dream_reflection.dart`（僅 grep）、`agent_loop_prompt_builder.dart`、`workflow_node_adapters.dart`、`cloud_rate_card.dart`（僅 grep）、`docs/APP_ARCHITECTURE_MAP.md`、所有設計文件、`scripts/t10_benchmark.py`、`assets/persona/*.txt` 內容、除上列外的 200 餘個測試檔。

### 未執行
`flutter analyze`、`dart analyze`、`flutter test`（皆需人工核准）；live DB（brain_container.db、causal_ledger.db、compass_store.db、k1_head.json）任何讀取；8420 任何請求；GitHub 遠端任何查詢。

### 抽樣推斷而非驗證的結論
1. 「K1 頭未以 EG2 重訓」——由無版本欄、無 commit、頭檔不可讀推斷；可能已手動重訓。
2. 「夢紅旗到不了使用者」——由 enqueue 時機、佇列型態、flush 呼叫點推斷；無運行期觀測。
3. 「Blue 未評 M2 v2」——由評分欄空白推斷；可能評在 repo 外。
4. 「庫向量非 100% eg2」——由 release notes 數字推斷，未查 DB。
5. 8420 工具數 44——以 `_toolSchemas` 行窗內 `'name':` 計數＋測試斷言；子代理另算 47，以親驗為準。
6. 地圖 16/22 過期——子代理抽樣，本人只驗 `7f714c78` 與 settings_screen。
7. 子代理獨供、本人未複驗的細節：`lastRoute` static、`is_local` 名稱推斷、T8④ 恆真斷言、`_resolveModel` reset 清掉 advance、`galaxy_swarm` SSE 掛死、`_proxy` header 空操作、手機版鏈、`CanvasPlaceTool` 無建構者、`python/.venv` 1.3 GB、LICENSE 類型、41 處寫死路徑的逐檔清單、`vault_screen` 基準 3,551 行、10 月刪除 44 檔、`catch (_)` 前 10 檔分佈。
8. slot_wizard `../../` import 為何能編譯——未解。
9. lib 總行數 25.7 萬——沿用 Blue 數字。
10. 派工路徑（`_buildTaskSystemPrompt`）與畫布迴圈是否有別的語氣注入——只確認 `AgentLoopPromptBuilder.build` 兩個呼叫點，未追 NativeAgentLoop 自組 prompt 的路徑。
