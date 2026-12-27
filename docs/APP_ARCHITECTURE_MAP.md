# 橋樑 App 架構地圖 (Architecture Map)

> **使用規則：每次修改或修復程式前，必須先讀此地圖。**
> **修改後必須同步更新此地圖**——行號變了要改、新增檔案要加、新陷阱要記錄。
> 未來手機版初稿完成後，手機版地圖也要加入本檔案。
> 如果地圖缺少你要改的功能，先 grep 確認位置，**改完後更新此地圖**。
> 地圖过期 = 下次改錯地方。保持更新是所有人的責任。

> 最後更新：2026-08-14 by 教練 Agent
> 專案規模：524 個 Dart 檔案，~19.5 萬行

---

## 0. 快速導航 — 「想改 X → 去哪改」

| 我想改… | 去這個檔案 | 備註 |
|---|---|---|
| 氣泡顯示保險絲（剝內部標記/空回覆佔位） | `lib/screens/desktop/widgets/chat_display_triad.dart` → `replyDisplayText` | 掛點 desktop_chat_panel.dart 主渲染字串；寫入端凍結不動（刀S1/S2 2026-12-27） |
| TCC 隱私目錄/外接碟探針 | `lib/services/agent_loop/agent_loop_tools/run_terminal_tool.dart` → `detectPrivacyDirReference` | 四目錄＋/Volumes（刀T1b 2026-12-27）；文案改動同步 test/agent_loop/run_terminal_tcc*_test.dart |
| 羅盤精靈工具管家（slot_request／注入一句話／燈號判定／帶錯學習） | `services/slots/slot_spirit.dart` | 插槽行為化 v2（2026-11-26 Blue 拍板③④）：promptHint=注入唯一一句（沒卡=null 不注入）、match=全卡掃描語意挑卡、needsCloudForAgent=燈號單一真相源、recordFeedback=experience 記憶。注入開關掛點在 `skills/skill_prompt_injector.dart` buildSkillSection 頭部（chat/派工/心跳三軌共用同一咽喉，禁區檔案零接觸）；localMode 不切精靈（4B 物理牆走舊截斷注入） |
| agent 操作網頁插槽（slot_invoke 軟通道） | `services/agent_loop/agent_loop_tools/slot_invoke_tool.dart` + `services/slots/slot_web_bridge.dart` | 插槽行為化 v2 C5：單一工具＋動態清單（非一卡一工具）。WebView attach/detach 生命週期在 `slot_runner_screen.dart`；產出照 App 規檔走 AgentKnowledgeService.createMemory→MemoryGateway 入向量庫；失敗記 feedback。AgentToolRegistry 補了 unregister()（S4 只進不出缺口）。【畫圖本能 Phase 1 2026-11-27】attach 加綁 screenshotter（takeScreenshot）→ dispatch 後快照存 temp/slot_snapshots/（渲染快取不入備份庫）經 mediaUrl 正道落對話泡泡（第一個圖自動進 imagePath＝預覽，點開=預設 App 看大圖）；畫圖本能規則注入點＝`agent_loop_prompt_builder.dart` build() 靜態區「畫圖本能」段（結構性問題≥3 實體→Mermaid→slot_invoke 畫圖表；失敗 fallback=code 區塊貼碼）。【A案 2026-11-27 Blue 令】該段已指令化（分析任務＝①查工具實據②產圖③渲染，缺件不合格）＋引擎端強制：`agent_loop.dart` 主迴圈「分析查證 nudge」塊（`_analysisIntent` 詞表或 K1=need_memory_lookup → 全 loop 零工具不收工，nudge 上限 5，用盡放行讓 evidenceGrade 誠實標籤顯示）。回歸鎖＝`test/agent_loop/analysis_verify_nudge_test.dart`。【格式雙修 刀2 2026-11-27 Blue 令】畫圖收尾令：分析任務＋turns 有工具成功＋收工時全 turns 無 slot_invoke/canvas_add_diagram 且回覆不含 mermaid → 注入收尾 nudge（上限 2 用盡放行；`analysisVerifyNudges==0` 才觸發——與查證 nudge 互斥不互踩）。回歸鎖＝`test/agent_loop/format_dual_fix_test.dart` |
| 招式回放引擎（開光真執行三刀） | `services/routines/system_routine_player.dart` | 2026-11-26 Blue 拍板①②③落地：開場 app.open 三段式開 App（Swift `SystemRoutineNative.swift` app.open case）＋每步 T1(ax.press)→T2(ax.findElement 現拍)→T3(僵座標，誠實報「借了焦點」) 通道階梯＋每步 pixel diff 驗證失敗即停＋text 欄 typeText 注入。通道地圖隨招式存（`routine_channel_map.dart`，stale 自動重探三次上限）；白黑名單 `routine_app_policy.dart`（終端機/密碼管理器硬黑）；shadow 對帳 `shadowCompare()` dry-run 產差異報告。行動抽象 `routine_executor.dart`（Native/Fake 注入）。殘項：scroll 語意化（eo_scroll_bg to_text）未接 |
| 插槽卡「本地可用/需雲端」燈號 | `screens/slot_management_screen.dart` `_cloudLamp()` | 判定邏輯不寫在 UI——調 `SlotSpirit.needsCloudForAgent`（skill://=本地可用；網頁/插件插槽需雲端） |
| 對話泡泡內容/樣式 | `screens/chat/widgets/message_bubble.dart` | 主對話視窗 |
| 對話泡泡模型名稱 | `message_bubble.dart` L542 + `canvas_chat_panel.dart` L859 + `desktop_chat_panel.dart` L765, L910 | **三個地方都要改**，用 `resolveShortModelName()` |
| 視窗最小尺寸 | `main.dart` L21 (`window_manager`) + `MainFlutterWindow.swift` L47 (`self.minSize`) | **兩端都要改**，Dart 端會覆蓋 Swift |
| 本地模型 server 啟動 | `MainFlutterWindow.swift` `startLocalRuntimeServer()` L1505 | spawn llama-server 的地方 |
| 本地模型健康檢查 | `local_model_runtime_service.dart` `_withBridgeRuntimeHealth()` L476 | Dart 端輪詢 |
| 本地模型狀態恢復 | `MainFlutterWindow.swift` `restoreLocalRuntimeState()` L2362 | APP 啟動時讀 `runtime-state.json` |
| 模型名稱精簡邏輯 | `local_model_runtime_service.dart` `resolveShortModelName()` L692 | 所有模型名解析的源頭 |
| API 呼叫（對話） | `api_service.dart` `sendMessage()` L186 | non-streaming，`stream: false` |
| API 呼叫（輕量） | `api_service.dart` `completeWithReceipt()` L709 | 定義在 L709（不是 L701 那是呼叫處） |
| API 多輪裸送（cache 工程專用） | `api_service.dart` `completeWithMessagesRaw()` L1306 | 小葵 2026-09-20：保持 messages 陣列結構直送，prefix 凍結 → prompt cache 命中率提升。不收 usage（計程車表 9/20 暫不上，待 L3 自我校準復活） |
| 品牌階梯路由 | `brand_ladder_router.dart` | 小葵 2026-09-20：default 模式從品牌最便宜起步，信號（連敗≥2）升一階、≥5 直接旗艦；user_locked 模式不動。**廣播事件 stream**：`events` StreamController + `recentEvents()`，UI 訂閱即可看到「📈 階梯起點/升一階/直衝旗艦/你鎖定了」狀態彈出 |
| 切對話思考狀態（per-conversation loading／運行燈） | `services/conversation_activity_store.dart`（真相源單例）＋ `chat_controller.dart` `_activityStart/Stage/Log/Finish` 掛鉤 | 2026-11-27 Blue 抓包：agent 思考中切對話再回來完全沒提示。根因＝DesktopChatPanel 以 ValueKey(convId) 掛載，切對話＝State 重建＋新 ChatController（isLoading 歸零），但 AgentLoop 在舊 controller 背景照跑（11-05 泡泡防斷流同款架構）。修法＝loop 生命週期按對話 id 寫 services 層真相源（start 認主/finish 認主銷帳/stage/log 直播），UI 三面直讀：panel 思考顯示（`isLoadingForCurrentConversation`）、側欄「思考中」燈（statusSuffix／BridgePulseDot）、停止鍵直擊（requestStop 打真正在跑的 controller）。測試鎖 `test/conversation_activity_store_test.dart`。【夥伴七狀態詞表 2026-12-22】stage→七態（idle/listening/thinking/working/paused/waiting/error）對映純邏輯在 `services/companion_state_lexicon.dart`（`companionStateFor/companionStateVisual`，label 走 Tier、色走 token）；listening＝語音全雙工心跳軌（store.voiceListeningBeat TTL 3s，panel ticker 打拍，無心跳不宣稱）；waiting＝confirm 倒數閘（見下一行）；兩側欄顯示點已走詞表。測試鎖 `test/companion_state_lexicon_test.dart`＋`companion_state_label_widget_test.dart` |
| confirm 倒數膠囊（危險指令沉默＝拒絕） | `services/confirm_countdown_service.dart`（單例真相源，pendingConfirm(id/summary/deadline)）＋ `widgets/confirm/confirm_countdown_capsule.dart`（膠囊 UI，嵌狀態燈同側、不彈窗不搶 focus） | 2026-12-22：既有 D002 確認會永遠等→加倒數（預設 30s 常數 `confirmCountdownDefaultTimeout`）。接縫：`agent_loop.dart` run() 記對話歸屬（noteLoopConversation 靜態接縫）＋ `_invokeToolConfirmation` Function.apply 能力探測（掛點宣告 conversationId 可選參才餵，chat_controller 凍結區零動）；UI 掛點（bridge_desktop_screen 兩處 onToolConfirmation）改 `askWithCountdown` 包裝（歸屬失敗 fallback 舊 D002 彈窗）。超時自動 deny＋ConversationStore.save 咽喉寫一筆系統記錄（metadata.kind=confirm_timeout_denied）；Agent 端 toolResult 措辭區分「明確拒絕 vs 沉默超時」。waiting 態即七狀態詞表的事件源。測試鎖 `test/confirm_countdown_service_test.dart` |
| Esc 安全機制（執行中 Esc×1=暫停、暫停中 Esc×1=繼續、<1s 連兩下=全停） | 純邏輯狀態機 `services/safety/escape_killswitch.dart`（零 Flutter，時鐘注入）＋ 接線 `services/safety/escape_safety_service.dart`（單例，prefsKey `escape_safety_enabled` 預設開）＋ 根掛載 `widgets/bridge_shortcuts.dart` 內 `widgets/safety/escape_safety_watcher.dart`（Shortcuts/Actions 層，閒置放行=回 false 續 propagate）＋ 暫停實作 `agent_loop/agent_loop.dart` static 全域閘門（`pauseAllLoops/resumeAllLoops`，輪邊界 `_waitWhilePaused`，取消權＞暫停）| 2026-12-22 Blue 拍板（借鑑 Freefall Esc 全停改三態）。暫停態走真相源 stage='paused'（比照 intent_ack 黃燈先例，運行燈 UI 自動跟上）；killAll＝逐對話 requestStop（先解閘再停）。chat_controller 零動。hotkey_manager system scope 不可用（未 init＋Esc 特殊鍵），走 app-level。 |
| 語言跟隨（回覆語言隨使用者訊息） | `services/agent_loop/language_follow.dart`（偵測＋事實渲染單一真相源）＋ `models/conversation.dart` `replyLanguage`（對話層屬性）＋ `chat_controller.dart` `resolveReplyLanguage()`（咽喉點） | 2026-11-28 Blue 令四件套：①偵測使用者訊息語言（CJK/latin 計數，≤3字元/假名/模糊＝other 不表態）②存對話屬性（Conversation.replyLanguage，非全域設定；null＝未偵測預設 zh 零回歸）③每輪注入「本對話回覆語言=X」事實——builder 動態區（雲端/本地/派工三軌）＋agent_loop 直通道/輕裝「替換式 prompt」補注入（`_languageFactLine`，run(replyLanguage:) 傳入）④內部獨白同步：MonologueGuard.extractClue(language:) 線索本地化＋攔截話術/regen nudge/過程回顧全走 `_replyLanguage` 分支。中途換語言＝下一輪 resolve 即時跟隨。ApiService 直連舊軌由最後一則訊息就地偵測（PersonaPrompt replyLanguage）。測試鎖 `test/agent_loop/language_follow_test.dart`。禁區：不碰格式解析器（另有戰線） |
| 智慧選模·工具軌道閘門 | `tool_call_capability.dart`（白名單單一真相源）＋ `provider_router.dart` `requireToolCapable` 旗標 | 修智慧選模 2026-11-27（Blue 抓包：預設直連把需要工具的對話路由到 flutter_gemma→工具呼叫格式崩潰死循環）。AgentLoop 主迴圈設旗標 true／對話直通道 false；`production_agent_loop_llm_client._resolveModel` default_local_first 分支讀旗標——工具軌道×白名單外本地模型＝跳過改走雲端。防呆刀：`agent_tool_call_parser.hasMalformedToolCallIntent()` 偵測格式崩潰意圖→重試一次附精確範例→再崩潰如實回報切模型（寧紅字不假成功）。白名單現行=空（無已驗證本地模型），測試鎖 `test/agent_loop/tool_track_model_routing_test.dart`。【格式雙修 刀1 2026-11-27】parser 加寬鬆第二通道 `_looseStartPattern`（無前導<<的 `工具名>>{` 起手＋缺 end marker 大括號平衡救援 `_matchBrace`；真截斷仍走重試），「工具名稱」佔位符字面在 loop 未註冊工具分支明確拒絕＋教學（第六輪病例：模型把 few-shot 佔位符原樣抄出）。測試鎖 `test/agent_loop/format_dual_fix_test.dart` |
| Agent Loop LLM 客戶端 | `agent_loop/production_agent_loop_llm_client.dart` `complete()` L150 | 小葵 2026-09-20 改：不再壓扁歷史為單條 user message（破壞 cache prefix），改用 `completeWithMessagesRaw` 直送多輪 array |
| 行為回歸錄製（L3 BehaviorTrace） | `agent_loop/agent_loop.dart` 咽喉點 `BehaviorTraceHook.note()`（AgentLoopTurn 組裝後）＋ `eval/behavior_trace_hook.dart` | 小葵 2026-11-25 刀7：預設關（enabled=false 零侵入）。delegate 子任務跨 run 留痕＝工具內 noteHandoffSpawn/Return 暫存 → 咽喉點 note() 父節點後 flushHandoffChildren() 掛樹（handoffParent 向後邊）。只記動作不記值。baseline 錄製：`tool/eval_record_baseline.dart` |
| API retry 邏輯 | `api_service.dart` `_streamChatCompletion()` L848 | 定義在 L848；L778/782 是呼叫處 |
| 發送訊息流程 | `chat_controller.dart` `sendMessage()` L6355（入口），L7372（呼叫 ApiService） | 組 Message、呼叫 ApiService |
| 群組「誰回」路由（W3） | `services/response_router/response_router.dart` `decideResponder()` | 小葵 2026-11-25 W3 A案第一刀：@mention 直指→fail-open lead（永不 null）；membership 真相源 `group_membership.dart`（鍵=conversation.groupId §9.5）。第九刀（11-25）接縫已落地：`chat_controller.routedResponder()` 掛 sendMessage 兩終止點 speakerId（AgentLoop 路徑＋ApiService 路徑）；`enabled=false` 預設關＋groupId null 走原路＝雙重零回歸。membership 寫入端尚未接線（現況空 store→noMembership 不表態） |
| 能力顧問（Capability Advisor） | `chat_controller.dart` L7098（kill switch）+ `services/capability_advisor_service.dart` | **2026-09-15 翻轉為後置救援**：前置攔截已關閉（`preEmptiveCapabilityGapEnabled=false`），只有真執行真失敗（needsProvider）才啟動；搜尋改本地優先三層（內建→已開通→外部標主權等級）。攔截詞表 `detectCapabilityGap` L4547 保留供考古，畫布（v214）與記憶請求（09-15）的豁免都在裡面 |
| 頂部導航列 | `bridge_desktop_screen.dart` `_buildTopBar()` | 5 tab + 大腦圖譜/羅盤/懸浮窗/深色/API 按鈕 |
| 2D 大腦圖譜 | **已退役（2026-09-07 Blue 令）** | `brain_canvas.dart`/`infinite_canvas.dart` 已刪除；羅盤 2D 規則標 retired；3D 星系不受影響 |
| 羅盤系統（人機共視） | `screens/compass_screen.dart` + `services/compass/` | 器官地圖 + 規則中心（雙層所有權 + 白名單制） |
| 規則層（顯示規則） | `services/compass/compass_store.dart` | 唯一真相源；visual 即時生效/behavioral 需人 apply |
| 精靈提權畫圖表（視覺結構性判定） | `services/compass/spirit_diagram_judge.dart` | [第二刀 2026-11-27 Blue 拍板] 畫圖決策權交精靈（本地確定性詞表：結構名詞/結構動詞獨立命中即提權，比 agent_loop `_analysisIntent` 寬——寬鬆是設計意圖）。掛縫在 `agent_loop.dart` `_runInner` system prompt 組裝尾部（對話模式宣告之後）：命中→canvas_add_diagram 完整用法＋醒目 promptHint 注入；輕裝輪命中強制回全裝（工具必須在場）。fail-open：判定掛=回未命中=照舊走詞表。回歸鎖 `test/agent_loop/spirit_diagram_empowerment_test.dart` |
| 軍醫（傷口系統） | `services/agent_loop/compass_medic.dart` | 工具失敗→【pending·傷口立案】→自癒藥方；**認知傷口（2026-10-05 開案）**：糾正訊號（`agent_loop.dart` `_maybeFileCognitiveWound`）→【pending·認知傷口】→紅燈（`compass_self_gauge.dart` cognitiveWounds）→夢境議程；痊癒=誠實邊界（她主動說看不見） |
| 模型選擇器 | `widgets/chat/agent_model_selector.dart` | top bar 裡的 provider 切換 |
| 懸浮夥伴視窗 | `MainFlutterWindow.swift` `configure(panel:state:)` + `floating_companion.dart` | NSPanel，Swift 原生視窗 |
| 懸浮窗縮放被重置 | `MainFlutterWindow.swift` `syncRuntime` handler → 用 `applyRuntimeOnly()` | 不要用 `apply()` 會重設 size |
| APP 主畫面骨架 | `bridge_desktop_screen.dart` | 所有 tab 路由、首頁、夥伴大廳。首頁 [12-07 二輪修正令]：左功能卡區＝固定磚 156×180 固定 3 欄（左區恆 484px、窄窗才退 2/1 欄）；磚內容 FittedBox 保險絲根除黃條；回歸鎖 `test/golden/responsive_home_zoom_test.dart` |
| Provider 設定（API key） | `widgets/settings/brain_api_config_card.dart` | 在系統設定頁 |
| SharedPreferences key | `storage_service.dart` | 所有持久化資料的讀寫 |
| 設計 token（顏色） | `theme/bridge_design_system.dart` + `theme/bridge_ds_tokens.dart` | 33 個 BridgeDSColors token |
| Tier 系統 | `theme/tier.dart` + `theme/tier_registry.dart` + `theme/tier_style.dart` | widget → tier → color 三層 |
| 載入畫面/首啟 | `screens/desktop_welcome_screen.dart` → `first_summon_screen.dart` | 第一次使用流程 |
| 語音輸入 | `screens/chat/handlers/voice_speech_handler.dart` + `services/voice/` | Voice AI 完整模組 |
| TTS 語音合成 | `screens/chat/handlers/chat_tts_handler.dart` + `services/tts/` | 文字轉語音 |
| 畫布（無限畫布） | `widgets/canvas/v2/canvas_v2_workspace.dart` | V2 畫布主畫面 |
| 畫布聊天面板 | `widgets/canvas/canvas_chat_panel.dart` | 畫布右側對話框 |
| 大腦容器（知識圖譜） | `services/brain_container/` + `screens/brain_container_screen.dart` | 向量記憶 +圖譜 |
| 意圖閉環持久化（乙1） | `services/brain_pipeline/intention_store.dart` | IntentionRouter↔intentions 表（宣告/確認/行動全程落表、重開恢復未閉環）；回測 `test/brain_container/third_wave_dead_table_test.dart` |
| 房間分化統計展示（乙2） | `room_growth_updater.dart getSubdivisionEventStats()` → `brain_container_screen.dart` 房間卡片「N 次分化」徽章 | subdivision_events 讀取端（寫入端保留=歷史軌跡） |
| 相連資產漫遊（乙6） | `vault_service.dart getConnectedAssets()` → `vault_screen.dart` 詳情面板「相連資產」區塊 | wiki_links 圖邊雙向一跳（out/in、排自環/封存） |
| 向量資料庫頁面 | `screens/vault_screen.dart` | Vault tab |
| **搜尋引擎（任何入口）** | `services/vault/vault_search_facade.dart` | **單一真相**——全域搜尋/vault/未來新入口都打它；禁另建搜尋路徑（羅盤規則 `search.singleEngine`）。fullText=memories(LIKE)∥assets(FTS)；hybrid 每查詢跑嵌入推理=慢，只留使用者明確切換 |
| 全域搜尋（面板+服務） | `widgets/search/receipts_search_overlay.dart` + `services/search/receipts_search_service.dart` | 常駐 Overlay（QuickAssistant 同款）；大腦域走 facade；四動作 vault/galaxy/畫布/對話 |
| 專案門系統 | `screens/desktop/project_door_page.dart` + `services/project_door_store.dart` | kanban + 專案管理 |
| SemiDAO 審查 | `services/semi_dao/` + `services/semi_dao_review_store.dart` | IPFS + 審查流程 |
| Agent Loop（自主循環） | `services/agent_loop/agent_loop.dart` | AI 自主任務循環 |
| Agent 工具註冊 | `services/agent_loop/agent_tool_registry.dart` | 所有 agent 可用工具 |
| MCP Server | `services/bridge_mcp_server.dart` | 畫布共視 MCP |
| 系統列圖示 | `services/system/tray_service.dart` | tray icon |
| macOS 原生通道 | `MainFlutterWindow.swift` | 所有 Swift↔Dart 橋接 |
| BackgroundRemover（去背） | `services/background_remover.dart` | 全域純白清除 |
| 夥伴狀態圖 | `widgets/companion_presence_layer.dart` | 懸浮窗裡的頭像顯示 |
| 夥伴清單/建立 | `screens/companion_list_screen.dart` + `companion_create_screen.dart` | 夥伴管理 |
| 夥伴設定文字快速存檔 | `companion_create_screen.dart` `_confirmCandidate()` L4797 | 編輯模式下只改文字不走生成，直接 `copyWith` 存檔 |
| 夥伴人格 → Agent 行為 | `companion.dart` `systemPrompt` getter L460 + `_personaCluesPrompt` L507 | 10 個設定欄位中 8 個非空者注入 system prompt；注入點在 `chat_controller.dart` L7248 `_activeCompanion?.systemPrompt` |
| 夥伴設定文字欄位 onChanged | `companion_create_screen.dart` L2059 | 編輯模式保留 candidate 不清空；新建模式清 candidate 強制重新生成 |
| 夥伴設定頁面入口 | `bridge_desktop_screen.dart` L2700-2710 `_buildCompanionSubPage('create')` | 載入 `CompanionCreateScreen(editingCompanionId: id)` |
| 夥伴館列表 | `bridge_desktop_screen.dart` L2800+ `_buildCompanionHall()` | 夥伴卡片列表 + 編輯/語音入口 |
| 夥伴控制中心 | `screens/companion_control_center_screen.dart` | 夥伴詳情（MBTI、能力、記憶） |
| 夥伴外觀設定 | `screens/companion_appearance_screen.dart` | 外觀設定頁 |
| 夥伴靈魂設定 | `screens/companion_soul_screen.dart` | 靈魂/性格設定 |
| 語音設定 | `screens/companion_settings/voice_settings_screen.dart` | 夥伴語音 |
| 密碼鎖畫面 | `screens/lock_screen.dart` | APP 鎖定畫面 |
| 盲盒系統 | `screens/blind_box_screen.dart` | 驚喜盲盒 |
| 成就系統 | `screens/achievement_collection_screen.dart` | 成就收集 |
| 金鑰匙系統 | `screens/golden_keys_screen.dart` | 金鑰匙 |
| 召喚精靈 | `screens/summon_screen.dart` + `desktop_summon_screen.dart` | 夥伴生成引擎 |
| 首次召喚引導 | `screens/first_summon_screen.dart` | 第一次使用的引導流程 |
| SemiDAO 審查（即將上線） | `screens/semi_dao_review_coming_soon_screen.dart` | placeholder 頁面 |
| 桌面首頁 | `screens/desktop_homepage_screen.dart` | 精選動態首頁 |
| 桌面召喚 | `screens/desktop_summon_screen.dart` | 桌面版夥伴生成（完整版，5884行） |
| 桌面歡迎 | `screens/desktop_welcome_screen.dart` | 首次歡迎 + provider 引導 |
| 檔案總管 | `screens/desktop/desktop_file_page.dart` | 桌面檔案瀏覽 |
| 專案門詳情 | `screens/desktop/project_door_detail.dart` | 專案門卡片詳情 |
| 專案門看板 | `screens/desktop/project_door_kanban.dart` | kanban 面板 |
| 專案門頁面 | `screens/desktop/project_door_page.dart` | 專案門主頁 |
| 專案關係圖 | `screens/desktop/project_relation_graph.dart` | 專案關係視覺化 |
| 還原歷史 | `screens/desktop/system_pages/restore_history_page.dart` | 系統還原歷史 |
| 主題設定 | `screens/desktop/settings/theme_settings_page.dart` | 主題包切換 |
| 記憶系統 | `services/memory_store.dart` + `services/memory_recall_service.dart` | 長期記憶 |
| Bridge Action 執行 | `services/bridge_action_executor.dart` | 動作卡片執行 |
| 預審/Vision 審查 | `services/semi_dao_visual_review_service.dart` + `openai_vision_review_adapter.dart` | 圖片安全審查 prompt 在 adapter 的 `_systemPrompt()` |
| 手機版：22 格骨牌輪播 | `services/mobile/carousel/domino_engine.dart` | 純函數。SPEC §7。22 格＝1440÷(720/11)；k=11 正午完美對齊（**1-indexed**）；配比 13:8 由 sha256(YYYYMMDD‖k) 排序取前 13；空池降級 |
| 手機版：配對 QR payload 解析 | `services/mobile/pairing/qr_payload_parser.dart` | 純函數。SPEC §6.1 **埠真相源＝QR payload，禁 hardcode 8790**。缺 port／非法 port／scheme 錯 → 一律 `QrPayloadException`（寧紅字不猜預設） |
| 手機版：出門連線三層樓梯 | `services/mobile/connection/connection_ladder.dart` | 純函數。SPEC §6.2。`LadderTier{direct,relay,offline}`＋`ConnectionLadder.evaluate()`；第 1 層同網直連**永遠優先** |
| 手機版：APNs 輸出濾網 | `services/mobile/push/apns_output_filter.dart` | 純函數。SPEC §7 推播拍板 A＋紅隊 #17。`pushNotificationText(text, confidentialTerms)` 比對機密層實體清單，命中即降級為固定文案「有新報告，請開 App 查看」；正規化含全形→半形、繁→簡、剝分隔符、千分位/頓號/連字號、大小寫、中文數字別名 |
| 手機版：APNs 推播發送器 | `services/mobile/push/apns_push_sender.dart` | **送出前必過濾網的唯一入口**（紅隊 #1）。`ApnsPushSender.send()` 內部先過濾網再交 `ApnsTransport`；繞過濾網的路徑不存在。傳輸層抽象——真機接 APNs 憑證簽章（S4） |
| 任務遷移向導（第二環方案B） | `services/hermes_task_migration.dart` | 小葵 2026-11-24（Blue 三決策拍板）：Hermes 66 job → 畫布 schedule 鏡像（`mirrored/hermesJobId/executionEngine:'hermes'`＋一律 paused＝零雙跑）。冪等錨點=hermesJobId（UPDATE 不新建）；專屬畫布「任務面板（Hermes 鏡像）」；報告 `migration_report_v2.json`。UI 掛 `desktop/settings/hermes_migration_screen.dart` 任務遷移區；漂移自癒 5min tick 由 `bridge_desktop_screen` initState 啟動（`_taskMirrorSync`）。jobs.json 唯一寫通道＝`ScheduleRegistry.setJobEnabled`（真下架進階＋回準）。⚠️ schedule 引擎（schedule_engine/daemon）現行**不讀 params.paused**——鏡像「不執行」的真保险是三節點鏈下游不完整＋執行權在 Hermes；引擎層 paused 閘是另案。測試 `test/hermes_task_migration_test.dart`（15 項，jobsPathOverride 注入暫存） |

---

## 1. 專案入口與啟動鏈

```
main.dart (36行)
  └─ window_manager 初始化（視窗大小、minSize）
  └─ TrayService.init()（系統列圖示）
  └─ runApp(BridgeApp())

app.dart (605行)
  └─ BridgeApp：路由表、全域主題、生命週期
  └─ 監聯 window_manager 事件
  └─ 初始化各 Service（ProviderRegistry、CompanionStore、BrainContainer 等）
```

**啟動順序：** `main()` → `window_manager` → `TrayService` → `BridgeApp` → 路由 → `BridgeDesktopScreen`

---

## 2. 畫面結構（screens/）

### 2.1 主畫面骨架

```
bridge_desktop_screen.dart (6102行) — APP 的一切入口
  ├─ _buildTopBar() — 頂部 6 tab 導航
  │   tab 0: 對話 → chat_screen.dart
  │   tab 1: 畫布 → canvas_v2_workspace.dart
  │   tab 2: 專案 → project_door_page.dart
  │   tab 3: 大腦 → brain_container_screen.dart
  │   tab 4: 向量資料庫 → vault_screen.dart
  │   tab 5: 系統 → 系統設定頁面群
  ├─ 首頁模式 (_isHomepage=true)
  ├─ 夥伴大廳 (_isCompanionHall=true)
  └─ 右側：深色/懸浮窗/API 儀表板
```

### 2.2 畫面清單（按行數排序）

| 檔案 | 行數 | 職責 |
|---|---|---|
| `bridge_desktop_screen.dart` | 6102 | 主畫面骨架、tab 路由、首頁、夥伴大廳 |
| `chat_screen.dart` | ~8765 | 對話主畫面（最大檔案） |
| `desktop_homepage_screen.dart` | — | 首頁（精選動態） |
| `brain_container_screen.dart` | 665 | 大腦容器知識圖譜 |
| `desktop_welcome_screen.dart` | — | 首次歡迎畫面 |
| `vault_screen.dart` | — | 向量資料庫 tab |
| `capability_center_screen.dart` | 567 | 金鑰匙系統 |
| `companion_list_screen.dart` | — | 夥伴清單 |
| `companion_create_screen.dart` | — | 夥伴建立 |
| `lock_screen.dart` | — | 密碼鎖畫面 |
| `first_summon_screen.dart` | — | 第一次召喚夥伴 |

### 2.3 系統設定子頁面

| 檔案 | 職責 |
|---|---|
| `desktop/settings/semidao_settings_page.dart` | SemiDAO 三項設定 |
| `desktop/settings/theme_settings_page.dart` | 主題設定 |
| `desktop/system_pages/restore_history_page.dart` | 還原歷史 |
| `widgets/settings/brain_api_config_card.dart` | 主腦 API 設定 |
| `widgets/settings/db_location_card.dart` | 資料庫路徑 |

### 2.4 桌面聊天面板（三個版本，改一個要全改）

| 檔案 | 用途 | 改模型名要動 |
|---|---|---|
| `screens/chat/widgets/message_bubble.dart` | 主對話視窗訊息泡泡 | ✅ L540 |
| `widgets/canvas/canvas_chat_panel.dart` | 畫布右側聊天面板 | ✅ L858 |
| `screens/desktop/desktop_chat_panel.dart` | 桌面獨立聊天面板 | ✅ L764 + L909 |
| `screens/desktop/widgets/transcript_grouping.dart` | [刀④ 群組化轉錄 2026-12-24] 桌面主 chat 純前端降噪投影器——相鄰同類工具訊息（actionTrail/tool_call 指紋）收成可展開摘要列。掛載點=desktop_chat_panel build() 訊息列表 builder（純渲染層，不動資料層、不動 chat_controller）；單元測試 test/desktop/transcript_grouping_test.dart | — |
| `screens/desktop/widgets/chat_display_triad.dart` | [刀②③⑥ 顯示三件套 2026-12-24] 桌面主 chat 渲染層純函數面（零 Flutter import）：刀② retry 倒數列（error 指紋＋視窗倒數，controller 未暴露 retry 欄位→UI 鏡像過渡，開單見 docs/PENDING-tickets-knife236.md）；刀③ thinking 單行摺疊（首句標題抽取＋「想了 N秒：」收攏＋跑動 spinner 恒占一行，掛思考鏈泡泡標題）；刀⑥ queued dock（回應中送出本地鏡像 chip＋落盤收編＋TTL 修剪，AgentLoop queue 不可讀→鏡像版）。三刀各自 bool const 獨立開關。掛載點=desktop_chat_panel（_buildMessageBubble 外殼/思考鏈標題/_buildInputBar dock/_sendWithQueuedMirror）；單元測試 test/desktop/chat_display_triad_test.dart | — |

> ⚠️ **這三個檔案是「同一個功能的三個副本」**。任何訊息顯示相關的改動都要三個全改。

---

## 3. 控制器（controllers/）

| 檔案 | 行數 | 職責 |
|---|---|---|
| `chat_controller.dart` | ~7847 | 對話核心控制器：發送訊息、管理對話、意圖分類、記憶注入、回應處理 |

**關鍵方法：**
- `sendMessage()` L6355 — 發送訊息入口
- `ApiService.sendMessage()` L7372 — 實際 API 呼叫
- `Message(model: response.model)` L7395 — 組裝回應訊息

---

## 4. 服務層（services/）

### 4.1 API 與模型

| 檔案 | 行數 | 職責 |
|---|---|---|
| `api_service.dart` | 1712 | 所有 API 呼叫的入口；sendMessage、complete、streaming |
| `api_usage_tracker.dart` | 244 | API 額度追蹤 singleton |
| `local_model_runtime_service.dart` | 720 | 本地模型管理：啟動、健康檢查、模型名稱解析 |
| `local_model_catalog_service.dart` | — | 本地模型目錄（推薦模型清單） |
| `provider_registry.dart` | — | Provider singleton，allMetas() 同步 |
| `provider_router.dart` | — | Provider 路由（Agent Loop 用） |
| `storage_service.dart` | — | SharedPreferences 封裝（所有持久化） |
| `context_compressor.dart` | — | 對話壓縮 |
| `system_auth_service.dart` | 132 | [A6] 系統層認證——local_auth LAContext 包裝（Touch ID/登入密碼）；authenticateOverride 測試接縫；validDuration=zero 每次現證 |

**[A6] 系統層認證五咽喉（2026-12-10）——想加新的敏感操作閘，照這五處形態：**
```
①金鑰庫讀寫   lib/widgets/settings/brain_api_config_card.dart
              _saveApiConfig/_finishConfig 入口 → _gateSystemAuth()
②付款訂閱     lib/screens/chat/widgets/message_bubble.dart
              付費型動作（圖/動畫/樂/影）確認卡 requireAuth=true
              （閘本體在 cards/bridge_action_card.dart _gate()）
③vault 敏感區  lib/screens/vault_screen.dart _sealPoolDialog
              → sealDraft 前 SystemAuthService.authenticate
④除痕        lib/widgets/settings/data_path_overview_card.dart
              _runManualScrub：預覽確認後、purge 前插閘（雙閘）
⑤SemiDAO 簽名  lib/services/semidao/semidao_service.dart registerAsset
              服務層簽名前 authGate（authGateOverride 接縫；
              未認證拋 StateError 誠實上拋）
```
鎖測試：`test/services/system_auth_chokepoints_test.dart`（8 條：
每咽喉一條「未認證→不執行」）。案卷：DATA碟 BRIDGE/系統層認證綁定-案卷-v1.md。

**API 呼叫鏈：**
```
ChatController.sendMessage()
  └─ ApiService.sendMessage() L186
      ├─ _defaultModelFor(provider) L1264 — 選模型
      ├─ ContextCompressor — 壓縮歷史
      ├─ Dio.post('/chat/completions', stream:false) L337
      ├─ ChatResponse.fromJson(response.data) L345
      │   └─ resolveShortModelName(json['model']) L1667 — 模型名解析
      └─ return ChatResponse(model: ..., content: ...)
  └─ Message(model: response.model) L7395
      └─ 泡泡顯示：resolveShortModelName(msg.model) — 再解析一次（保險）
```

### 4.2 本地模型（llama-server）

**啟動鏈：**
```
APP 啟動
  └─ Flutter 端呼叫 MethodChannel("bridge_desktop_shell") action:"status"
      └─ Swift: applyLocalRuntimeAction(action:"status")
          └─ restoreLocalRuntimeState() L2362
              ├─ 讀 runtime-state.json
              ├─ 如果 phase=running → isPort18789Alive() socket 檢查
              │   └─ 如果 port 死了 → 降級為 installed
              └─ 回傳狀態給 Flutter

用戶點「啟動」或 auto-start
  └─ action:"startServer"
      └─ startLocalRuntimeServer(modelId:) L1505
          ├─ removeQuarantineFromBin() — 移除 quarantine
          ├─ localRuntimePreflight() — 找 llama-server binary + model
          ├─ Process.run(llama-server, -m model --port 18789 -ngl 99 ...)
          │   ├─ stdout/stderr → log 檔案（不用 Pipe！）
          │   └─ DYLD_LIBRARY_PATH = bin dir
          └─ 更新 runtime-state.json

健康檢查（Dart 端）
  └─ LocalModelRuntimeService._withBridgeRuntimeHealth() L476
      └─ GET http://127.0.0.1:18789/v1/models
      └─ 最多重試 8 次，每次間隔 3 秒
```

**關鍵檔案：**
| 檔案 | 職責 |
|---|---|
| `MainFlutterWindow.swift` L1505 | `startLocalRuntimeServer()` — spawn |
| `MainFlutterWindow.swift` L2362 | `restoreLocalRuntimeState()` — 啟動時恢復 |
| `local_model_runtime_service.dart` | Dart 端管理 + 健康檢查 |
| `runtime-state.json` | 持久化狀態（phase, modelId, running） |

**runtime-state.json 位置：**
```
~/Library/Application Support/Bridge/LocalRuntime/runtime-state.json
```

**自動離合器（2026-10-01 新增，Blue 拍板）：**
```
雙角色槽：夥伴模型（聊天+任務）/ 辨識模型（照片嵌入）
  ├─ 設定處：模型下載頁「角色配置」（local_llm_runtime_card.dart）
  ├─ 持久化：StorageService local_companion_model / local_vision_model
  └─ 未設辨識槽 → 行為退回現狀（零強迫）

狀態機（runChat → switching → runVision，faulted 罷手）：
  ├─ 核心：lib/services/local_model_scheduler.dart（LocalModelScheduler 單例）
  ├─ App 啟動掛載：main.dart → LocalModelScheduler.instance.start()
  ├─ 聊天優先權：AgentLoop.run() 開跑 → markUserActivity()
  │   └─ 辨識模式中 → 等安全點（嵌入 item 邊界）切回夥伴
  ├─ 安全點標記：vision_embedding_pipeline.processPendingVisionAssets()
  │   進場 set visionJobActive=true / 完工 set false
  ├─ pending 計數：_fetchPendingVisionAssets() → updatePendingVisionCount()
  └─ 失敗一次罷手回手動（09-29 鐵律）——UI 故障區塊可手動重試

UI 顯示：
  ├─ 系統活動中心（system_activity_card.dart）「照片辨識」常駐區塊
  │   └─ 待辨識 N 張 + 〔現在辨識〕手動按鈕（不等閒置直接切）
  └─ 模型卡角色徽章：💬 夥伴 / 📷 辨識（角色教育）
```

進程拓撲註記：EmbeddingGemma 走 flutter_gemma 在 App 進程內（不搶
18789）；18789 只有照片描述生成（local_vision_analyze）在搶——離合器
只調度這個。

### 4.3 Agent Loop（自主循環）

| 檔案 | 職責 |
|---|---|
| `agent_loop/agent_loop.dart` | 主循環引擎 |
| `agent_loop/agent_tool_registry.dart` | 工具註冊表 |
| `agent_loop/agent_loop_prompt_builder.dart` | prompt 組裝【Harness三刀重建 2026-11-28】格式few-shot段已刪（格式責任100%歸引擎寬鬆解析 de9dc1a8）；行為目標合併為靜態區「行為憲法」六條（原工具使用鐵律/白話鐵則/回覆形式鐵則三段消重）；病例補丁（空回饋/承諾同行動/成功驗證/對話衛生）搬入 `growth/lesson_seeds.dart` 教訓卡（branch_type=lesson_seed 專用通道不搶夢的藥座位，promptSection 確定性注入 7 天效期，啟動 seedAll＋digestTick 續住）【W2 提示詞減重 2026-12-10】病例型段落（架構鐵令/App畫面感知/畫布自動修復）搬 `agent_loop_tools/prompt_case_library.dart` 案例庫——userMessage 命中 trigger 才注入（builder 新增 userMessage 參數，chat_controller 聊天+派工兩軌接線）；骨架 6523→5727 chars；回歸鎖＝`test/agent_loop/prompt_case_library_test.dart` |
| `growth/lesson_seeds.dart` | 病例教訓卡種子（刀②）——prompt 病例補丁搬家機制；回歸鎖＝`test/services/growth/lesson_seeds_pilot_test.dart` |
| `growth/growth_engine.dart` digest⑦＋slowLoopTick | [RSI-B+ 2026-12-10] 三通道接通：⑦教訓回灌（夢結論卡→證據閘 reflowEvidenceScore→activeLessons 同讀徑入冊，enqueue→reflow 順序＝證據沉澱）；慢迴路 slowLoopTick（教訓家族零引用→提議卡 rsi_slowloop: 經 app.dart 閉包走 DecisionCardStore，執行端 applyRuleEvolution 刻意 UnimplementedError＝human oversight 鐵律）；回歸鎖＝`test/services/growth/rsi_b_plus_test.dart`＋實跑日誌 `rsi_b_plus_realrun_test.dart`，案卷 `docs/case/2026-12-10-rsi-b-plus-recursive-loop.md` |
| `chat/handlers/chat_memory_handler.dart` markAnswerFeedback | [RSI-B+ 切片2 2026-12-10] 使用者回饋通道——👍/👎/先別採用（既有 AnswerFeedbackBar 零新入口）→GrowthLedger.emit(kind=user_feedback, polarity)；做夢端 reflow 證據源。⚠️ chat_controller 凍結法合規：掛點在卡片層 handler 非 controller |
| `agent_loop/agent_loop_prompt_builder.dart` lessonInjectCeiling | [RSI-B+ 切片1] 教訓注入總量上限閘（預設 5，權重排序 sortLessonsByWeight 升級卡壓草稿擠最弱）；池掃描深度 lessonPoolScan=30（舊 activeLessons() 預設 3 不動＝零回歸）；心跳軌 native_agent_loop 仍用預設 3＝已知不對齊，留案卷 |
| `agent_loop/agent_loop_tools/prompt_case_library.dart` | 病例案例庫（W2）——trigger 詞表檢索＋按需注入純函數（與 lesson_seeds 分工：seeds 管時間性教訓 7 天效期、案例庫管場景性教訓綁 trigger）；回歸鎖＝`test/agent_loop/prompt_case_library_test.dart` |
| `agent_loop/production_agent_loop_llm_client.dart` | LLM 客戶端 |
| `agent_loop/agent_profile_store.dart` | Agent 模型設定 |
| `agent_loop/llm_retry_utils.dart` | retry 工具 |
| `agent_loop/agent_tool_call_parser.dart` | 工具呼叫解析 |
| `agent_loop/monologue_guard.dart` | 獨白洩漏偵測（2026-11-28）——內部思考不出站。雙訊號定罪（過程自語×內部術語，正常中英文交付句不誤殺）。三個出站閘門共用：①`api_service.dart` reasoning fallback 品質閘（命中→剝除或回空走重生成）②`agent_loop.dart` 收工輪命中→退回重生成 nudge（上限1，actionTrail 保留）③終局出口/直通道出口剝除獨白段。回歸鎖＝`test/agent_loop/monologue_leak_guard_test.dart` |

#### 4.3.1 DGX 原生工具協議適配層（2026-12-01，17 commit A 級衝刺）

**問題本質**：spark-f043 上的 vLLM 以 `--enable-auto-tool-choice --tool-call-parser qwen3_xml --reasoning-parser qwen3` 啟動＝伺服器跑**原生工具協議**。模型的工具呼叫 XML 被 vLLM 解析進 `delta.tool_calls`（OpenAI 格式），**content 恆空**。App 原本教模型的 prompt 文字協議（`<<[tool]>>` marker）會被伺服器半路攔截——模型輸出 `<` 起手就死，content 只剩 `<<` 兩字元後 EOS。這是 DGX 一切「空回應／格式崩潰／只說不做」的物理根因。

**適配器架構**（翻譯點在 client 邊界，下游零改動）：

```
AgentTool 配備（topToolsFor）
    ↓ agent_loop.dart dgx 分支＋K1 lite 分支（兩處都要！）
OpenAI tools schema → complete(messages, tools:)
    ↓ production_agent_loop_llm_client → ApiService.completeWithMessagesRaw(tools:)
tools + tool_choice:auto 進請求 body
    ↓ vLLM qwen3_xml 全程接管
delta.tool_calls 增量 → api_service _doStreamRequest 分桶累積
    ↓ 串流結束轉回 App 內部 marker 文字格式
AgentToolCallParser / AgentLoop / nudge 照舊運作
```

| 環節 | 檔案 | 要點 |
|---|---|---|
| schema 建構 | `agent_loop.dart` | **兩個 lite 分支都要建**（dgx 強制輕裝＋K1 記憶路徑）——只建一處＝漏接（17:01 病例） |
| 傳遞 | `production_agent_loop_llm_client.dart` `_pendingTools` | complete() 傳入，_completeInner 消費 |
| 注入 | `api_service.dart` completeWithMessagesRaw | tools + tool_choice:auto |
| 解析 | `api_service.dart` _doStreamRequest | delta.tool_calls：index 分桶＋name/arguments 片段拼接 |
| 轉譯 | 同上 | 組回 `<<[tool]>>{json}<<<tool_call_end>>>` 文字——**marker 必須與 parser 的 `<<<tool_call` 嚴格一致**（byte-level，2026-12-01 自首刀：教學寫 `<<[tool]>>` 兩個 < 方括號 vs 解析器認三個 < 無括號→全天格式崩潰） |

**配套防線（同日落地）**：
- dgx 格式崩潰重試上限 2→4＋few-shot nudge 第 1 次失敗就上
- q38n temp 0.3→0.1（取樣穩定化；profile 種子 v7）
- dgx 強制輕裝 prompt（30K 全裝淹沒小模型指令遵循——30K 0/5 vs 1.5K 5/5 鐵證）
- 直通道行動詞表（刷新/重抓/看最新…）——延續語境的行動請求不走 chat 禁工具通道
- dgx 跳過截圖 image_url 嵌入（q38n 純文字模型）＋工具結果剝 base64（screenshotBase64 內嵌 396K 字元→262145 token 爆 context，presend dump 取證）

**取證工具**：`/tmp/dgx_presend.json`（_doStreamRequest 送出前落檔——失敗請求也看得到 payload）；`/tmp/dgx_req_*.json`（stream 完成後落檔，序號每 App 重啟歸零）。生產環境若嫌寫檔頻繁可加開關。

**驗收**：17:24 決勝卷——瀏覽器開 HN→截圖→讀文字→三條頭條全數命中即時查證（含 317 則評論數精準）。工具可靠度 D→A-。

**教訓**：「模型有東西不會用」先查傳輸層協議是否根本不匹配，再 prompt engineering。雲端模型這條路預設修好，本地/vLLM 需要 App 端補齊適配層——相容層哲學（小模型給小說明書、原生協議走原生通道）。


### 4.4 大腦容器（知識圖譜 + 向量記憶）

| 子目錄 | 職責 |
|---|---|
| `brain_container/` | 圖譜服務、DB、schema、分類、連結、衰變、嵌入、提取、增長、持久化、管線 |
| `brain_pipeline/` | 分析管線（Reality Transurfing）：attention gate、door flow、pendulum、heart-mind |
| `vector_db/` | 向量搜尋、資產索引、混合搜尋、視覺嵌入。【向量庫補完 §A4 2026-12-19】孤島哨兵 `void_scout_service.dart`：新檔入庫輪（incremental_ingest 一輪完成處 fire-and-forget，一天一輪 brain_meta 防刷）算最近鄰 cosine 距離 >0.55 → 記帳 `brain_state/void_scout_report_v1.json`（UI 列表可讀，v0 不彈訊）；純函數核心 `nearestNeighborReport`/`filterIslands`（單測 `test/services/vector_db/void_scout_test.dart`），blob 讀法共用 cluster_assigner `vecOfBlob`。【向量庫補完 §A6 2026-12-19】反省迴路 `reflection_collide_service.dart`：跨時碰撞引擎（純向量：最近14天入庫 × >90天前舊列，cos>0.72 逐對時距判定，topPerNew=3/maxPairs=60）＋DGX q38n 判讀層（18400 端點階梯、模型名現取、VERDICT=改寫\|補充\|無關 繁簡雙解析；q38n 不可達→候對照落盤 verdict=null 誠實降級）→ `brain_state/reflection_collide_v1.json`。⚠️ 防呆鐵則：碰撞結果只進情報池，本服務對 DB 僅一條 SELECT，零寫記憶表（記憶永不刪）。掛接 v0＝手觸發 `runReflectionCollide()`（cron 掛點屬後續刀）；單測 `test/services/vector_db/reflection_collide_test.dart`（碰撞 7 顆＋判讀 seam 3 顆＋VERDICT 解析 4 顆）。【向量庫補完 §A3 2026-12-19】軌跡推理 `topic_trajectory_service.dart`：主題（topic_cluster 欄值，id 跨重建穩定已稽核）成員按 created_at 穩定排序→方向向量=normalize(末−起)＋軌跡長度=1−cos(起,末)，長度 <0.05（`stallLengthThreshold`）→原地打轉（單成員機械性打轉以 single 標記區分）；純函數 `trajectoryOf`（單測 10 顆）＋`topicTrajectory(cluster)`/`allTrajectories()`→`brain_state/trajectory_report_v1.json`（stalled_topics 醒目標記）；真庫 288 cluster 煙霧過（巡查紀錄 1413員 length=0.199 走動／國度人才培訓 11員32天 length=0.026 打轉）。dream_reflection 餵新料＝後續刀（selectTopics 走 life_tree int-id 語意，與 asset_index String-id 纏繞，v0 先落盤供讀）。【向量庫補完 §A5 2026-12-19】意義漂移 `drift_observer_service.dart`：穩定聚類（同 §A3 cluster 讀法）按季度固定格線分桶（ts~/90天，冪等桶邊界）→每桶質心=normalize(mean)（空桶留位 null）→centroid 時間序列＋相鄰非空桶漂移速率=1−cos(質心q,質心q+1)，速率 >0.03（`driftSignificantThreshold`）標記漂移顯著；純函數 `driftSeries`（單測 10 顆）＋`topicDrift(cluster)`/`runOnce()`→`brain_state/drift_report_v1.json`（significant_topics 醒目清單，冪等覆蓋）。真庫煙霧可重跑＝`BRIDGE_DRIFT_SMOKE=1 flutter test test/services/vector_db/drift_report_run_test.dart`（唯讀直連 seam，落盤走正式產品路徑；288 叢/25 顯著）。生命樹儀表掛點＝後續刀（同 §A3 int-id 纏繞，v0 落盤供讀）；⚠️ 質心=算術平均近似（非迭代球面質心）、漂移顯著是觀測標記非因果判定 |

**[小葵 2026-09-22] 記憶衰減已接線**：`BrainContainerService._scheduleDecayCycle()`（初始化後 130s 首跑 + 每 24h 週期）喚起 `MemoryDecayService.runDecayCycle()`——此前該服務寫好但全 repo 零呼叫點。軟刪（archived=1）不物理刪；user_marked 連結免疫休眠；md 副本永久留存。

**[小葵 2026-09-22 v18] 矛盾消解 + temporal filtering**（schema 17→18，借鏡 supermemory）：`memories.superseded_by`——寫入後同主題舊事實（語意近+字面 token 重疊<0.5）被新事實取代（軟標記留審計）；`expires_at` 啟用——過期臨時事實自然退場。所有檢索入口（findSimilarMemories/HybridSearch FTS+語意/MemoryStore.search）一律過濾 `superseded_by IS NULL AND (expires_at IS NULL OR > now)`。回歸測試：`test/brain_container/contradiction_resolution_test.dart`（6 條）。

**[記憶收斂戰線・刀1-刀4 2026-11-25/26] 8 寫者→2 入口＋檢索 1＋1**（commit 鏈 `975a978e`→`1abacf6c`→`8b93302d`→刀4）：
- **寫入口唯一**＝`brain_container/memory_gateway.dart` `MemoryGateway.writeFact/writeNote`（7 步管線：validation→belief_gate→supersede→雙落庫→FTS→簽章→匯報）。`MemoryWriter` 降格為 gateway 內部鏡像實作（@Deprecated 直呼入口；內部呼叫點以 ignore_for_file 豁免）。8 寫者全收編：W1 writeMemory 薄殼／W2-W4 agent 系（刀2）／W6-W7 匯入系（刀3）／W8 prefs 寫路封存（刀4，讀端保留一個版本週期）。MCP 星系編輯 UPDATE memories 三路旁路收編進 `manageMemoryUpdate`（刀4）。
- **schema v21（刀4）**：`agent_memories` 補 `superseded_by`/`expires_at` 欄（migration from_v20_to_v21＋`_ensureAgentMemoriesSupersedeColumns` PRAGMA 雙路）；啟動鏈 `_initializeOnce` 1.5 步跑 `memory_supersede_backfill.dart` 存量補標（冪等：UPDATE 帶 IS NULL 防重；規則＝MemoryHealth.topicSupersededIndices 同款，與讀時重算雙保險）。
- **檢索 1＋1**：長期域統一入口＝`services/search/memory_search_facade.dart`（hybrid R5 主幹轉接＋layer 分層承接路＋R4 收編 searchMemories；DB 全掛才降 prefs last-resort 非召回）；工作域＝注入軌 `workingInjection()`（內部照舊 MemoryLayerService.buildInjectionSection）。R1 `MemoryLayerService.search` 已砍（殭屍入口零呼叫者）；R4 `MemoryStore.search` @Deprecated（entity_graph 兩處已改調 facade）。回歸測試：knife1/2/3/4 四套＋golden 雙路 diff。

**[小葵 2026-10-10 M0 記憶注入管線 + EventLedger]**（commit `1910c958`，測試 10/10）：
- `brain_container/embedding/embedding_service.dart` — 768 維向量化入口（flutter_gemma 載 300M EmbeddingGemma tflite，in-process 不搶 18789）
- `brain_container/inject/inject_pipeline.dart` — 注入主漏斗：`enrichWith(query, extraCandidates)` 回傳 `InjectResult(ids, content, droppedCount)`
  - `mergeCandidates(m0, extra)` 靜態方法：同 id 撞號保留 K1 版（靜態可測試）
  - 結果欄：`ids[]` / `content` / `similarities[]` / `droppedCount` / `k1KeptN`
- `brain_container/inject/slot_filter.dart` — 四槽位分類（recent/fact/habit/skill）。**K1 獨立通道**：`MemoryCandidate.source=='k1'` 不進四槽分類，依 hybrid 名次取前 `k1Quota=3` 獨立上限
- `brain_container/inject/budget_controller.dart` — 400 token 預算組裝。**K1 全列保證項排 M0 之前**；超預算淘汰序：M0 非保證→M0 保證→K1 尾端（kept[3]、kept[2]）；K1 kept[0] 由 length<=1 防護永不丟
- `brain_container/injection_preparer.dart` — 線上注入漏斗：digest→K1 守門→候選合併→四槽+預算→`InjectResult`+`InjectionOutcome`（含 `failureReason` 四態：embedding_model_unavailable/all_filtered/embedding_probe_zero_vector/no_candidates + `k1KeptN`）
- `brain_container/event_ledger.dart` — v4 schema：每輪對話 `turn_id` + `meta TEXT`（k1_hits_n/k1_kept_n/latency_ms/dropped_count/embedding_ok/failure_reason），`rebind()` 重置 `_ensuredV4` 旗標
- `services/bridge_mcp_server.dart` — 新增 `POST /inject/enrich` REST + MCP tool `inject_enrich`（線上注入條件＝評測條件，InjectPipeline 單一漏斗）
- `services/vector_db/hybrid_search_service.dart` — `search` 加 `bool expand=true` 參數，預設線上不變；K1 通道傳 `expand:false` 跳過 `_expandGraph`/`_expandContext`（Fable 🟡1 排序閘：圖譜展開命中 0.2~0.5 vs RRF 上限 0.033＝噪音壓真命中）

**[小葵 2026-10-10 M1 三道閘驗收（commit `66c66b1a`，19/19 全綠）]**
- 排序閘：K1 `_k1Candidates` 走 `expand:false` + 名次分數 1.0/0.9/0.8 + `take(3)` 硬上限 + `floorExempt=true` 免地板
- 槽位閘：`slot_filter` K1 不佔 M0 四槽、獨立上限 3 條；M0 四槽規則一字不動
- 預算閘：`budget_controller` K1 全列保證項排 M0 之前、K1 kept[0] 永不丟
- 預期效果：`k1_kept_n` 從 0~1 變 0~3；非記憶題行為完全不變
- **誠實揭露**：App 評測條件＝線上條件（單一漏斗 InjectionPreparer），過去 63% precision 是訓練集數字、M1 評測用 held-out `eval_m1_v1.jsonl`；雲端 ≤25% 不可達，採 ≤40% 暫行線（route_policy.json P1）

### 4.5 Bridge Adapters（能力介面卡）

| 檔案 | 職責 |
|---|---|
| `bridge_adapters/openai_image_adapter.dart` | OpenAI 圖片生成 |
| `bridge_adapters/minimax_image_adapter.dart` | MiniMax 圖片 |
| `bridge_adapters/minimax_video_adapter.dart` | MiniMax 影片 |
| `bridge_adapters/minimax_tts_adapter.dart` | MiniMax TTS |
| `bridge_adapters/gemini_image_adapter.dart` | Gemini 圖片 |
| `bridge_adapters/replicate_image_adapter.dart` | Replicate 圖片 |
| `bridge_adapters/openai_vision_adapter.dart` | OpenAI 視覺 |
| `bridge_adapters/openai_browse_adapter.dart` | OpenAI 瀏覽 |
| `bridge_adapters/local_desktop_files_adapter.dart` | 本地檔案操作 |
| `bridge_adapters/local_document_adapter.dart` | 本地文件 |
| `services/api_audit_log.dart` | [小葵 2026-09-14] API 調用審計日誌（`api_audit_log.jsonl`，5MB 輪替×3）——每次 adapter 調用本地記帳，數位主權基礎建設 |

**⚠️ 已知陷阱（2026-09-14 $3 事件修復）：**
- `BridgeActionExecutor` 的 adapter fallback：使用者**明確指定 provider**（`action.provider` 非空）時**禁止靜默 fallback** 到其他家（否則選 MiniMax 帳單卻給 OpenAI）。只有自動選擇情境才 fallback，且會在 result message + metadata（`fallbackOccurred`）標記。
- `openai_image_adapter._resolveImageQuality`：gpt-image-2 預設畫質 **low**（探索期省錢），定稿由 UI 明確指定 high。改動時注意 `image_provider_resolver.dart` 的 `_providerConfig` 也帶 quality，兩處同步。
- `minimax_image_adapter._buildSubjectReference`：參考圖檔案不存在時**直接拋錯**（舊行為安靜送出無參考圖請求 → 失敗 → 上游 fallback 換家背黑鍋）。

### 4.5b Computer Use — 接管電腦三件套（2026-09-05 Phase 0）

Spec：`docs/specs/2026-09-05-bridge-computer-use.md`

| 檔案 | 職責 |
|---|---|
| `macos/Runner/ComputerUseNative.swift` | 安全狀態機（TakeoverGate：idle→armed→active→suspended）+ Esc 長按 1.5s 急停事件 tap + 真人在場偵測（Agent 事件帶 sourceID 0x62726964 6765 區分）+ AX 樹序列化（限深6/限寬200，密碼欄值不上拋）+ CGEvent 注入（click/drag 曲線插值/typeText 中文 Unicode/scroll/key），全部注入必經 `canInject` 單點檢查 |
| `lib/services/computer_use/computer_use_service.dart` | Dart 端：狀態輪詢 stream、arm/activate/suspend/disarm、TCC 權限查詢/請求、AX windowTree、注入轉發（判斷不重複實作，Swift 單點強制） |

Channel：`bridge.computer_use.macos.v1`（在 MainFlutterWindow.swift awakeFromNib 註冊，比照 screenChannel 模式）

⚠️ 陷阱：
- 此 Swift 版本（Xcode 26）`as?`/`as!` 轉 CF 型別（AXUIElement/AXValue）會報錯，要嘛 `unsafeBitCast` 要嘛直接用 `var x: AXUIElement?` 接 out 參數（後者乾淨）
- `CGEvent.tapCreate` 參數順序是 `tap:place:options:eventsOfInterest:callback:userInfo:`（tap 在第一個）
- `keyboardSetUnicodeString` 需 `UnsafePointer<UniChar>`：`Array(text.utf16).withUnsafeBufferPointer` 是正解，String 直傳不行
- 事件 tap 沒有 TCC Accessibility 權限時 `tapCreate` 回 nil——這是預期行為，arm() 會擋
- pbxproj 是舊式（objectVersion 54，非 synchronized group）：新增 Swift 檔要手動註冊 4 處（PBXBuildFile/PBXFileReference/Runner group/Sources phase）

### 4.6 語音

| 檔案 | 職責 |
|---|---|
| `voice/voice_engine.dart` | 語音引擎入口 |
| `voice/voice_live_controller.dart` | 即時語音控制 |
| `voice/voice_state_machine.dart` | 語音狀態機 |
| `voice/voice_vad.dart` | 語音活動偵測 |
| `voice/voice_streaming_tts.dart` | 串流 TTS |
| `tts/kokoro_tts_service.dart` | Kokoro TTS |

---

## 5. macOS 原生層（Swift ↔ Dart 橋接）

**檔案：** `macos/Runner/MainFlutterWindow.swift` (~2741行)

### 5.1 MethodChannel

| Channel | handler | 職責 |
|---|---|---|
| `bridge_desktop_shell` | `applyLocalRuntimeAction()` | 本地模型生命週期 |
| `bridge_desktop_shell` | `applyDesktopShellState()` | 懸浮窗控制 |
| `bridge_desktop_shell` | `syncRuntime` | 懸浮窗 runtime 更新 |

### 5.2 關鍵 Swift 方法

| 方法 | 行 | 職責 |
|---|---|---|
| `setupWindow()` | ~40 | 視窗初始化、minSize |
| `startLocalRuntimeServer()` | 1401 | spawn llama-server |
| `restoreLocalRuntimeState()` | 2103 | APP 啟動時恢復狀態 + port 驗證 |
| `isPort18789Alive()` | 2128 | socket 檢查 port 18789 |
| `configure(panel:state:)` | 2321 | 懸浮窗 NSPanel 設定 |
| `applyRuntimeOnly()` | 2235 | 只更新 runtime 不碰 panel size |
| `applyLocalRuntimeAction()` | 506 | 本地模型 action dispatcher（注意：方法名是 `applyLocalRuntime` 不是 `applyLocalRuntimeAction`） |
| `localRuntimePreflight()` | 1911 | 找 llama-server + model |
| `removeQuarantineFromBin()` | 1934 | 移除 quarantine 屬性 |

### 5.3 視窗大小 — 兩端都要改
> ⚠️ [Blue 令 2026-10-05 · 以終為始] 現在有了第三層：**WindowAutoFitService**（`lib/services/window_autofit_service.dart`）
> 頂列內容（`_TopBarAutoFit` 影子量尺，`bridge_desktop_screen.dart` 檔尾）實測自然寬 → 上報 →
> **動態 minimumSize + 自動撐大視窗**。未來加按鈕視窗自動長大，不寫死尺寸。
> 寫死的 `Size(1440, 900)` / `Size(1280, 720)` 只是初始值，真正的下限由內容決定。
> log 前綴 `[WindowAutoFit]`。
>
> 🔬 [小葵 2026-10-05 影子量尺演進] 量「自然寬」的三個死巷（實測鐵證）：
> ① 直接量本體 RenderBox → 拿到約束寬（視窗寬），非需求寬
> ② OverflowBox(maxWidth: double.infinity) → `mainAxisSize.max` 在 unbounded
>    約束下 NEEDS-LAYOUT 永凍，量不到 size（run21）
> ③ IntrinsicWidth / left→right 跨距 → 頂列有 `Spacer`，在超大寬約束下
>    撐到 100000，量出 100024 假值（run24/run28）
> ✅ 正解：**連續群組法**——影子 Row 以有限超大寬（100000）layout，
> 走 RenderFlex children：非 flex children 依 offset 分群（間距 <300 同群），
> Σ 各群寬 + 群間 spaceLG + 外層 Container padding。Spacer 群組切開歸零。
> 實測：1440 視窗爆 7.1px → 量得 1447 → 視窗自動撐到 1496 → 警示條絕跡。

```
Dart 端：main.dart L21
  WindowOptions(minimumSize: Size(1280, 720))
  → window_manager 在 APP 啟動時設定

Swift 端：MainFlutterWindow.swift L47
  self.minSize = NSSize(width: 1280, height: 720)
  → NSWindow 初始化時設定

⚠️ Dart 端會覆蓋 Swift 端！兩端必須同步。
```

---

## 6. UI 元件（widgets/）

### 6.1 對話相關

| 檔案 | 職責 |
|---|---|
| `chat/agent_model_selector.dart` | Provider 切換按鈕（top bar 裡） |
| `chat/chat_input_bar.dart` | 訊息輸入框 |
| `chat/chat_sidebar.dart` | 對話列表側欄 |
| `chat/message_context_menu.dart` | 訊息右鍵選單 |

### 6.2 畫布相關

| 檔案 | 職責 |
|---|---|
| `canvas/v2/canvas_v2_workspace.dart` | V2 畫布主畫面 |
| `canvas/v2/canvas_controller.dart` | 畫布控制器 |
| `canvas/v2/canvas_state.dart` | 畫布狀態 |
| `canvas/v2/graph_canvas.dart` | 圖形畫布渲染 |
| `canvas/v2/node_widget.dart` | 節點 widget |
| `services/canvas/mermaid_parser.dart` | [畫圖本能 Phase 2 2026-11-27] Mermaid 極簡解析器（diagram 節點展開用；寧降級不假成功，unparsedLines 如實回報）。新 NodeType 註冊三步照 compass_seed app.moddingCatalog L4：NodeTypePorts.portsFor＋node_widget 渲染分支＋executor 分支（diagram 已全走）；MCP 工具 canvas_add_diagram（渲染沿用 mermview 插槽單引擎）＋canvas_auto_layout(expand_diagram:)【排版刀① 2026-11-27 晚】expand 落點改拓撲分層（mcp_canvas_tools.dart `_expandDiagramNode`：depth=最長上游路徑、同層同 x、層內 y 步距 240≥1.2×節點高 70——治左側分支疊成一直條；斷言鎖 test/agent_loop/canvas_diagram_tools_test.dart）【落地刀 2026-11-28 第九輪病例】寫入類工具（add_diagram/add_node/expand）回成功收據前必經 `verifyNodesLanded` 寫後讀（同一讀面 executor.getState 回讀節點本體，重試 3 次）——讀不回＝紅字「寫入未落地：畫布連線異常」＋rollback，絕不假成功（殭屍 controller/畫布切換斷線時收據說謊病例）；斷言鎖同檔「落地刀」group（_FakeZombie 寫面通讀面死） |
| 畫布歡迎教學框「畫布工作區」 | `canvas_v2_workspace.dart` initState（`_guideDismissed`）＋`template_tutorial_service.dart`【教學框記憶刀② 2026-11-27 晚】持久化 flag `canvas_welcome_guide_seen`（loadWelcomeGuideFlag/markWelcomeGuideSeen）——舊病：static session 級記憶重啟又彈。手動入口 startInteractiveTutorial 立 `_manualGuideRequested` 牌強制重顯不受 flag 約束；測試鎖 test/canvas_welcome_guide_flag_test.dart |
| `canvas/canvas_chat_panel.dart` | 畫布聊天面板 |

#### ♻️ 未來可回收的設計要點（2026-08-14 死代碼清理時保留）

> 來源檔案已刪，但這些設計創意值得未來在 V2 畫布上重實作：

1. **節點結果展開動畫**（原 `node_result_overlay.dart`，447 行，SemiCanvas 視覺 P3）
   - 圖片 blur→sharp 漸變、多圖 stagger 交錯出場
   - 影片進度條+預覽、音樂波形圖、文字打字機效果
   - 疊在節點下方展開結果卡片，展示 `lastOutput`
   - 回收時機：V2 節點執行結果的華麗展示

2. **畫布動態效果層**（原 `canvas_effects_layer.dart`，386 行，SemiCanvas 視覺 P2）
   - **Agent 游標**：顯示 Agent 正在畫布上的操作位置（共視場景必備）
   - 放置漣漪：節點放下時的擴散動畫
   - 連線資料流光點：資料沿連線流動的視覺化
   - 執行電流：節點執行時的電流效果
   - 疊在 CustomPaint 上方不干擾渲染；回收時機：MCP 共視 + 節點執行視覺化

### 6.3 夥伴相關

| 檔案 | 職責 |
|---|---|
| `floating_companion.dart` | Flutter 側懸浮窗（已改為 NSPanel） |
| `companion_presence_layer.dart` | 夥伴狀態圖層（StatelessWidget） |
| `companion_avatar_image.dart` | 頭像圖片 |
| `companion_art.dart` | 夥伴美術資源 |

---

## 7. 設計系統（theme/）

| 檔案 | 職責 |
|---|---|
| `bridge_design_system.dart` | 設計系統入口（顏色、字體、間距） |
| `bridge_ds_tokens.dart` | 33 個 BridgeDSColors token |
| `tier.dart` | Tier enum（33 個語意化 tier） |
| `tier_registry.dart` | Tier → Color 映射 |
| `tier_style.dart` | Tier → TextStyle 映射 |
| `app_theme.dart` | ThemeData |
| ~~`theme_controller.dart`~~ | **已刪除（2026-08-18）**——舊深淺切換，被 `state/theme_provider.dart` 主題包系統完全取代；Cmd+D 走 `ThemeProvider.instance.cycleToNext()` |
| `bridge_motion.dart` | 動畫曲線 |

**設計原則文件：**
- `docs/BRIDGE_TYPOGRAPHY_DESIGN_PRINCIPLES.md` — 排版原則
- `docs/BRIDGE_COLOR_BLOCK_DESIGN_GUIDE.md` — 色塊規範
- `docs/BRIDGE_TIER_SYSTEM.md` — Tier 系統
- `docs/BRIDGE_ATMOSPHERE_LANGUAGE.md` — 氣氛語言
- `DESIGN.md` — 原始設計規範

---

## 8. 資料模型（models/）

主要模型：

| 檔案 | 職責 |
|---|---|
| `conversation.dart` | 對話 + 訊息模型（Message class） |
| `companion.dart` | 夥伴模型 |
| `companion_runtime.dart` | 夥伴運行時狀態 |
| `bridge_action.dart` | Bridge Action 標籤解析 |
| `project_door.dart` | 專案門模型 |
| `brain_container/` | 大腦容器資料模型群 |
| `canvas/` | 畫布資料模型 |
| `theme_pack.dart` | 主題包模型 |

---

## 9. 死代碼（不要參考、不要 grep 進來）

| 檔案/方法 | 狀態 |
|---|---|
| `chat_screen.dart` `_showSkillPanel` | 死代碼，無 UI 觸發點 |
| `chat_screen.dart` `_showModeSelector` | 死代碼（舊靈魂切換殘骸） |
| `chat_screen.dart` `_showMemoryOverlay` | 死代碼 |
| `screens/mobile_bridge_pairing_screen.dart` | 手機版遺留，不再路由觸發 |
| `screens/mobile_design_showcase_screen.dart` | 手機版遺留 |
| `services/mobile_bridge_client.dart` | 手機端連線核心（Link App 活體主幹，非遺留）。狀態機：connecting→handshaking→(hello ok)→ready。⚠️ 幽靈 socket/孤兒重連計時器是「綠燈秒斷」病根（12-03 四刀根治：新週期必 cancel reconnectTimer、開新線前澈底關舊線、hello 成功滅全部計時器）——改此檔前後必跑 test/mobile/mobile_bridge_client_test.dart。**[12-26 斷線刀×4 借鑑 OpenCode 2.0]** ①`_doConnect` 直連路 WS 前先 1.5s HTTP probe（`probe_before_abort.dart`；探不通丟 errno 61/60 例外走既有 catch，不吃 8s 逾時；測試注入點/中繼路不 probe）②resume 雙閾值在 mobile_home_screen（`resume_dual_threshold.dart`：<3s 不擾動／3–20s 先 probe／≥20s 直 bootstrap）③`_scheduleReconnect` 延遲走 `classified_backoff.dart`（transport flat 1s／auth 5→15→30→60s；分類讀 `_lastError`）④UI 一律讀 `lastErrorUserMessage`（`connection_error_classifier.dart` 人話），`lastError` 留技術細節。四抽屜皆純函數有單測（test/mobile/{probe_before_abort,resume_dual_threshold,classified_backoff,connection_error_classifier}_test.dart） |
| `widgets/mobile/` | 手機版遺留 |
| `screens/settings_screen.dart` | 已刪除（導航 redirect 到 `system`） |

---

## 10. 常用 grep 起點

想找一個功能但不知道在哪？從這裡開始：

```
# 找 UI 元素
grep -rn "你想找的文字" lib/screens/ lib/widgets/

# 找服務邏輯
grep -rn "function名" lib/services/

# 找 Swift 原生
grep -rn "method名" macos/Runner/MainFlutterWindow.swift

# 找持久化 key
grep -rn "key名" lib/services/storage_service.dart

# 找 MethodChannel
grep -rn "channel名" macos/ lib/

# 找誰呼叫了某方法
grep -rn "方法名(" lib/
```

---

## 11. 已知陷阱（踩過的坑）

| 陷阱 | 原因 | 解法 |
|---|---|---|
| 改 Swift minSize 沒效果 | `window_manager` (Dart) 在啟動時覆蓋 | main.dart + Swift 兩端都改 |
| 對話泡泡改一個沒效果 | 三個檔案有副本 | message_bubble + canvas_chat_panel + desktop_chat_panel 全改 |
| APP 說 server 已啟動但 port 空 | runtime-state.json 存了假 running 狀態 | restoreLocalRuntimeState 加 port 驗證 |
| llama-server 啟動後秒死 | Pipe buffer 64KB 滿了 block write | 改用 log 檔案，不用 Pipe |
| 懸浮窗縮放被重置 | syncRuntime → configure → setContentSize | 用 applyRuntimeOnly() 跳過 size |
| SharedPreferences 寫了讀不到 | macOS sandbox 殘留 container 路徑 | 確認 APP 是 sandbox=false |
| gateway_url 不匹配 | saveProviderConfig 不清舊 url | 手動修 plist 或修 saveProviderConfig |
| 編輯夥伴改文字→形象圖消失 | onChanged 回調清 _candidate=null | 編輯模式跳過清 candidate（L2059） |
| 編輯夥伴改文字→存檔後沒更新 | Companion model 缺 inspiration/specialFunction 欄位，用 roleName getter 填入 | 新增持久化欄位（companion.dart L339-340） |
| 預審紅燈誤判成人內容 | Vision API prompt 沒有明確判定標準，太敏感 | prompt 加嚴格標準：只有明確裸露才算 true |
| 預審 typo「長寬比例過端」 | typo（應為「過度偏斜」）+ 閾值 0.42/2.4 太嚴 | 改 typo + 放寬到 0.3/3.5 |
| 地圖缺少頁面 | 初版只寫了核心模組 | 補完所有 screens/ 頁面條目 |
| vault 樹扁平化＋選資料夾右側恆空 | 多授權根合併時 `buildFileTree` 只吃相對路徑丟掉根層；樹節點 key（相對）與篩選端（絕對 `folder/path`）路徑空間不同源 | `groupByRoot:true` 第一層=根節點；節點 path 一律絕對路徑（`rootPrefix` 貫穿 `_insertIntoTree`）。改任何樹/篩選前先確認三方（樹 key/篩選/檔案系統）同一空間（vault_file_tree.dart，2026-09-09） |
| Icon\r 檔清了又回來 / migration 清不掉 | 檔名含歸位字元 `\r`，SQL `= 'Icon'` 比對不到；掃描器排除規則漏了它 | SQL 用 `LIKE 'Icon%'`；`AssetSandbox.isJunkFile` 排除 `Icon\r`＋`._*`（asset_sandbox.dart，2026-09-09） |
| 全量重嵌成果被蓋掉（identity 2680→愈跑愈少） | 7 個背景 backfill 服務把 `embed_source` 蓋回 `'content'`——多寫入者對同一欄位所有權沒定 | embed_source 單調升級鏈：NULL/filename→metadata→content→identity；backfill 守門 `NOT IN ('content','identity')`。新增任何會寫 embed_source 的服務必須遵守（2026-09-09, 42c3b995） |
| 語意搜尋 SQL 參數順序錯→掃描 0 筆 | `vector_full_scan(vec, k)` 的 k 吃到 bool 旗標變 0；SQL `?` 順序≠參數列順序 | 參數序＝SQL 文字中 ? 出現順序：vector→k→旗標→LIMIT（hybrid_search_service.dart，2026-09-09） |
| 搬家記憶語意搜尋永遠 0 筆（embedding 在但查不到） | 三斷點疊加：① `vector_init` 沒 init `agent_memories`（per-connection，與鐵三角 #3 同死法）② HybridSearchService 只掃 memories 表 ③ agent_memories.id 是 TEXT 不能 `ON m.id = v.rowid` | ① kAgentVectorInitSql 每連線必跑 ② `_searchAgentMemoriesSemantic` 接進 semantic+hybrid 兩路 ③ `ON m.rowid = v.rowid`。**新表要被 vector_full_scan 掃，三件事都要做**（hybrid_search_service.dart + brain_schema_sql.dart，2026-09-21, 1a59387a） |
| 手機版骨牌 k 值 0-indexed vs 1-indexed 差一格 | 草稿 `docs/drill2/T1_骨牌hash_test.dart` 用 0-indexed（k=11 hero、k=21 跨日），正式實作 `domino_engine.dart` 是 1-indexed（k=11 正午完美對齊、k=22 跨日） | 一律以正式實作為準（**1-indexed**）；寫測試前先讀實作確認索引基準，別照抄草稿的 k 值（2026-11-09 工蜂E） |
| DGX/vLLM 模型「只說不做」「空回應」「格式崩潰」 | vLLM 跑原生工具協議（qwen3_xml parser），prompt 文字協議的 marker 被伺服器攔截；多個巢狀病因（marker 不一致、30K prompt 淹沒、直通道誤路由、base64 爆 context） | 走 §4.3.1 原生工具協議適配層——tools schema 兩個 lite 分支都要建；先查傳輸層再 prompt engineering（2026-12-01，17 commits） |
| `DateTime(y,m,d,h,m,s,x)` 第 7 個參數是**毫秒**不是微秒 | Dart 的 `DateTime` 建構子第 7 位是 `millisecond`，第 8 位才是 `microsecond`；寫 7 位會把 727273 當毫秒 → 差 11 分 47 秒 | 寫微秒要用 8 位 `DateTime(2026,11,8,22,54,32,727,273)`；或直接比對實作回傳值別手刻（2026-11-09 工蜂E） |
| 手機版埠真相源：缺 port 別回填 8790 | SPEC §6.1 禁 hardcode；回填預設埠＝把猜測當真相（會連到錯的主機） | 一律用 `QrPayloadParser.parseQrPayload()`，缺 port／非數字／越界／scheme 錯 → `QrPayloadException`（2026-11-09 工蜂E） |

---

## 12. 變更日誌

| 日期 | 變更 | 作者 |
|---|---|---|
| 2026-12-24 | **[刀②③⑥ 顯示三件套（對話升級六刀·渲染層）]**：新檔 `screens/desktop/widgets/chat_display_triad.dart`（純函數，零 Flutter import）＋desktop_chat_panel 四掛載點，三刀獨立 bool const 開關。刀② retry 倒數列：`_buildMessageBubble` 改外殼（原體改名 `_buildMessageBubbleBody`），error 指紋泡泡（連線失敗/發生錯誤/這輪卡住了）上方掛「重試中，N 秒後再來」（Tier.statusError 語意紅＋spinner），秒針 tick 只在有倒數列時開（`_syncFromController` 管生命週期，dispose 收刀）；controller retry 欄位不可讀→UI 鏡像過渡＋metadata.retry 正式接面預留（開單 docs/PENDING-tickets-knife236.md 單1）。刀③ thinking 單行摺疊：思考鏈泡泡收合標題走 `thoughtCompletedLabel`（首句標題抽取純函數＋「想了 N秒：」），loop 跑動中最新一條恒占一行「正在思考…」＋spinner 領銜（零版面位移）。刀⑥ queued dock：送出鈕改 `_sendWithQueuedMirror`（isLoading 時本地鏡像），輸入框上方 Wrap chip 列（截斷＋X 撤回＋點擊全文 Dialog 走 Tier.dialogTitle/dialogBody 鐵則）；`_syncFromController` 落盤收編＋TTL 剪屍。測試 test/desktop/chat_display_triad_test.dart 18 綠。凍結法零觸碰（chat_controller/gateway 零改動） | 小葵（刀②③⑥ 執行） |
| 2026-12-10 | **[A8] 做夢掃描餵料——十字路口回溯補記（Blue 批 A 路）**：A7 掃描器副產物——夢裡掃最近對話時，除未兌現意圖外順帶偵測「提過選項但沒記為什麼」（方案A/B 列點式＋要嘛…要嘛…二擇式，後續有選擇動作才算走過路口），補一筆進 `life_tree_thought_branches`：thought=選項描述摘錄、whyNotTaken 留 null（補記者不知道當時為什麼——誠實留空待夢境重評）、新增 `source` 欄（冪等 ALTER 遷移）標記 `dream_scan_backfill` 與即時立案區隔、ledgerId=0 標非帳本源。上限 5 筆/場（防掃描器灌水）＋thought 前綴冪等查重（`LifeTreeStore.backfilledThoughtKeys`）＋不產結論卡（純寫入側，summary 只加一行統計；`DreamResult.backfilled` 計數）。判定走 `CrossroadBackfill` 純函數（lib/services/life_tree/crossroad_backfill.dart，寧漏報不誤報同 A7 紀律；「或者」弱式/裸代號 A或B/選擇動作在列選項之前→皆不採）。測試：test/crossroad_backfill_test.dart 17 條＋test/dream_service_test.dart A8 區 7 條（fake store 落庫驗屍：whyNotTaken=null＋來源標記＋上限閘＋冪等＋靜默回歸鎖），全綠 | 小葵（A8 執行） |
| 2026-12-10 | **[A6] 系統層認證綁定全線完工（切片1-4）**：不自建密碼體系、敏感操作委託 OS 現證（Touch ID/登入密碼，validDuration=zero 零記憶閘——案卷 DATA碟 BRIDGE/系統層認證綁定-案卷-v1.md）。切片1 `SystemAuthService`（lib/services/system_auth_service.dart，包 local_auth LAContext，authenticateOverride 測試接縫，41e24a91）；切片2 DecisionCard.requireAuth 欄位（SQLite 持久化）＋BridgeActionConfirmationCard 認證閘（c572ba16）；切片3 五咽喉接閘（e11e4ebd）——①金鑰庫 brain_api_config_card `_saveApiConfig`/`_finishConfig` 入口插閘②付款 message_bubble 付費型動作（圖/動畫/樂/影）確認卡 requireAuth=true③vault `_sealPoolDialog` sealDraft 前插閘④除痕 `_runManualScrub` purge 前插閘（雙閘）⑤SemiDAO `registerAsset` 服務層簽名前 authGate（authGateOverride 接縫，未認證拋 StateError）；鎖測試 test/services/system_auth_chokepoints_test.dart 8 條（每咽喉一條未認證→不執行）。切片4 lock_screen 退役（2e683a53）——app.dart 拆 import+`/lock` 路由（全庫零導航入口）、git mv 至 `lib/screens/_ARCHIVED_lock_screen_20261210/`（含 README；auth_service.dart 同時點零活體 caller 定讞孤兒） | 小葵（施工執行官） |
| 2026-12-17 | **首頁星系背景三刀（Blue 拍板 A 方案）**：①webview 常駐化——`bridge_desktop_screen.dart` build 根部 `HomeGalaxyBackdrop` 改**無條件掛載**（舊 `if(_isHomepage)` 每次切頁=卸載 WKWebView=回首頁秒級重載）。保活機制=同 Stack 兄弟分支不條件化保住祖先 Element（tear-off 重建、State 保留），非 Offstage；⚠️陷阱：這層「隱形保活」依賴兄弟節點存在，改動同 Stack 結構前必查此節（webview 若又變秒重=這層塌了）②白閃修源頭=`galaxy.html` head 最頂同步腳本釘深底（`<meta name="color-scheme" content="dark">`＋`documentElement.style.cssText` 在 `<style>` 之前，位置鐵律）③淺色白紙星圖=URL `&light=1`（`home_galaxy_backdrop.dart` 讀 `Theme.of(context).brightness` 傳入，didUpdateWidget 重載）→ galaxy.html `__LIGHT` 源頭旗標＋`__LIGHT_APPLY()`（renderer.setClearColor 白＋fog 白＋AdditiveBlending 全域改 Normal＋光球乘色深墨化＋星點 CustomBlending src=SRC_ALPHA/dst=ZERO＋ribbon uTint 壓暗）；animate() 每幀 fog 色保鮮。指紋升 v331-light-20261217（舊快取頁自癒重載） | 小葵（首頁秒開刀） |
| 2026-12-09 | **A4 修訂版（Blue 兩原則取代人工對帳）**：①`system_routine_store.fromRecorderOverwriting`——同 name 重錄沿用舊 id 整包覆蓋（「錄第二次就該會」；training_screen＋system_routine_overlay 兩呼叫端改調，4 條回歸鎖）②dream_service「議程 4：招式體檢」——`RoutineShadowCompare` 注入式（dream_once_tool 注真實 shadowCompare、測試注假），diverged 招式才出夢境結論卡、identical 零噪音；真機零動作（dry-run 靜態路徑比對）。原 11-26「半天人工雙跑」案撤銷 | 小葵（施工執行官） |
| 2026-12-09 | **最大屍清園（A2）**：`golden_keys_screen.dart`（1915 行）+孤兒測試 git mv → `lib/screens/_ARCHIVED_golden_keys_20261209/`（含 README 復活了路）。定讞依據：capability_center 引用实為 L4 歷史註解；`/golden-keys` 路由 builder 本來就回 CapabilityCenterScreen、bridge_desktop `case 'golden_keys'` 只導系統設定頁——production 對本檔零真引用，用戶行為零變化。app.dart 路由與 action 詞保留（幽靈兼容）。連帶 A1：舊手機召喚三件套 1534 行同封存 `_ARCHIVED_mobile_summon_20261209/`（commit a5d5c048） | 小葵（施工執行官） |
| 2026-12-09 | **舊手機召喚三件套封存（Blue 11-26 拍板③）**：`summon_screen.dart`／`first_summon_screen.dart`／`blind_box_screen.dart`（＋測試 `test_first_summon_screen_test.dart` 原在 test/）git mv 至 `lib/screens/_ARCHIVED_mobile_summon_20261209/`。手機版 2026-08-10 宣告刪除後入口鏈已斷（路由 redirect 到桌面流程、first-summon 回跳死環由 app.dart redirect 兜住）、三檔零活引用；app.dart 兩行殘留 import 已刪；compass_harvest.dart `companion.summon` 器官對映改指現行入口 `desktop_summon_screen.dart`。封存目錄含 README.md（封存原因＋出處＋test 轉存說明）。此目錄檔案不參與常規編譯與測試 | 小葵（12-09 A1 執行） |
| 2026-12-09 | **此刻牆報紙化階段完工（Kimi 盲選圖 1:1 移植全鏈）**：①七卡報紙牆 `lib/widgets/desktop/wall_paper/`（外殼 newspaper_wall＋hero/door/clock/mini/mind/soul/bridge 七卡＋wall_paper_data[_feed]＋wall_paper_theme token 檔；NewspaperWall.onSlotTap 七槽 tap 派發）②feed 七槽真實資料（日記/待辦 tasks JSON/夢境反思 now_content 同管道/晨間拾穗 asset_index SQL）＋fullTexts 全文伴行通道（不上磚面只在靜讀出現）③靜讀彈窗 `quiet_read_dialog.dart`（Dialog+Tier 殼比照 _openSectionSheet 先例，now_wall_panel._openQuietRead 七室分派，程序化槽=放大版不掛假連結）④殘骸清零雙刀：dreamHeadline 循環剝前綴（深夢想到：/【來自題材】疊加順序病）＋soul 槽改走 pickRecentRealDreams（無養分卡內部語法上牆病，內部語法永不示人鐵則）⑤ homepage 通頂結構：「歡迎→狀態→帶」縱排→「左欄(歡迎+狀態+功能網格可捲)｜右牆 Expanded 通頂」橫排，bandH 殲滅；狀態列「N 位夥伴」刪⑥預設視窗定案 1612×916（main.dart WindowOptions＋window_control restore 兩處）。測試 test/widgets/wall_paper/ 167 綠。活體驗證：window_map/window_control 官方通道＋8420 app_look＋CGEvent 真點擊彈窗開關 | 小葵（施工執行官） |
| 2026-12-07 | **首頁響應式二輪修正令（撤回一輪「欄數自算」方向錯誤）**：①左功能卡區 `bridge_desktop_screen.dart`（LayoutBuilder 內）＝固定磚 156×180＋固定 3 欄（左區恆 484px，視窗變大左區紋風不動＝右牆吃剩餘；content <804 退 2 欄、<640 退 1 欄，磚寬至死不變）②磚內容改固定視覺尺寸（icon 40/padding 20）＋`FittedBox(scaleDown)` 保險絲——黃條 overflow 結構性根除（不再用「寬×比例」掛鉤磚高）③右此刻牆＝固定尺寸磚（陀飛輪正方恆 288 不隨窗肥、BSP 細胞規則盤決定）＋每頁素材量面積密度響應式 28~110（面積變多內容變多）④`desktop_domino_wall.dart` 修掉一輪引入的 `final topH` 變數遮蔽真 bug（mainH 讀到 stale 0 → Column 溢出 288px）。回歸鎖 `test/golden/responsive_home_zoom_test.dart` 重寫為 11 tests（磚尺寸恆定/固定3欄/退欄階梯/密度單調/無窮防護），`desktop_domino_wall_test.dart` 6 tests 全綠 | 小葵（施工执行官） |
| 2026-12-01 | **DGX 原生工具協議適配層（§4.3.1 新增）**：A 級衝刺 17 commits——vLLM qwen3_xml 適配器（tools schema→delta.tool_calls→轉內部 marker）＋輕裝 prompt＋直通道行動詞＋base64 剝除；q38n 工具可靠度 D→A-（HN 頭條三題即時查證全中） | 小葵 |
| 2026-09-08 | **搜尋引擎統一（S4 Blue 統一令）**：新增 `VaultSearchFacade` 單一真相，全域搜尋與 vault 全模式改打它；羅盤新增規則 `search.singleEngine`（禁另建搜尋路徑）。全域搜尋 S1-S3：常駐面板＋狀態保留＋四動作（vault/galaxy/畫布/對話） | 小葵 |
| 2026-08-14 | 初版建立 | 教練 Agent |
| 2026-08-14 | 補完夥伴設定頁面 + 全部 screens/ 頁面到快速導航 | 教練 Agent |
| 2026-11-09 | **手機版純函數三模組入地圖**（蜂群演習二 Wave 2）：`services/mobile/carousel/domino_engine.dart`（22 格骨牌）、`services/mobile/pairing/qr_payload_parser.dart`（埠真相源＝QR）、`services/mobile/connection/connection_ladder.dart`（出門三層樓梯）。三者皆純函數、可直接 unit test；對應測試在 `test/mobile/` | 工蜂E |
| 2026-08-14 | 新增陷阱：編輯夥伴改文字→形象圖消失 | 教練 Agent |


## 系統活動中心（2026-09-30 金礦1）
- 想看背景任務狀態 → `lib/services/activity/background_task_registry.dart`（Registry 單例）
- 新任務接入：`BackgroundTaskRegistry.instance.update(BackgroundTask(...))` + 結束 `finish(id)`
- UI 卡 → `lib/widgets/system_activity_card.dart`（系統頁頂部，無任務隱形）
- 已掛牌：IdentityReembed（identity_reembed）、模型實驗室快測（model_lab_quicktest）
- 教訓源起：2026-09-29 IdentityReembed 隱形燒 200% CPU 懸案


## embed_source 狀態機（2026-09-30 第七金礦）
- **identity = 終態，DB trigger 強制不可逆**（trg_identity_guard：identity→其他一律 ABORT）
- trg_embed_watch：所有 embed_source 變化自動留痕 embed_audit 表（誰/從哪/到哪）
- 寫 asset_index 的規則：
  - UPDATE 帶 `AND COALESCE(embed_source,'') != 'identity'`（四處已示範）
  - **禁 INSERT OR REPLACE**（整 row 重建丟失嵌入成果）→ 用 ON CONFLICT(file_path) DO UPDATE 且不碰 embed_source/embedding/content_text
  - 想把檔案升級到 identity → 只走 IdentityReembedService（唯一合法入口）
- 歷史案卷：2026-09-29/30 兩次互踩慘案（content 嵌入翻掉 identity，每天重做 3000 筆）

## 大腦看門狗（2026-10-01 F5）
- 想改「引擎死了沒人救」→ `lib/services/brain_revival_service.dart`（App 級，掛在 bridge_desktop_screen initState）
- URL 真相源 = `StorageService.getLocalModelEndpoint()`（**不是** gateway_url——那是雲端主腦的）
- 生命週期真相源 = `BrainLifecycle` stream（U2 徽章只訂閱不自行判斷）
- 冷卻語意：嘗試節流（成敗都計時 10 分鐘），不是死亡鎖
- ⚠️ 陷阱：看門狗不得掛任何 UI 依賴（card initState 教訓：沒逛頁=沒保母）

## 掃描管線（2026-09-30 F1）
- 指紋快取：brain_meta `tree_fp:<FNV-1a>`（String.hashCode 每啟動隨機化，禁用於持久 key）
- _persistRecords 已批次化（禁逐筆 SELECT+debugPrint 的寫法）
- embed_source 狀態機：identity=終態（DB trigger ABORT 強制；應用層 UPDATE 必帶 !=identity；禁 INSERT OR REPLACE）

## 開光 P1（2026-10-01 隱藏門收編）
- MCP tools 34→41：app_scroll（新感官：頁面捲動）+ galaxy_view/identity_reembed/vector_sketch/import_progress/global_notice/rescan schemas
- app_scroll 鏈路：tools/call → _handleAppScrollCore → onAppScroll callback（bridge_desktop_screen 注入）→ extent 擇大法找主內容 Scrollable
- ⚠️ tools/list 的 _meta 格式：`{"io.modelcontextprotocol/clientCapabilities": {}}`（key 即能力名）
- 隱藏門剩餘：galaxy_* 系列多為 HTTP 直連（schema 用 galaxy_view 聚合）；health/mcp/state/fps_probe 內部用不收編

## 開光 v0.4.0 眼與手（2026-10-01）
- **app.look**：target=app→AppRetina.capture；target=screen→架構預留（誠實回 notSupported，Blue 拍板介面不鎖死）
- ⚠️ AppRetina.capture stale-frame 防護（夜戰 2026-11-26 眼科隊）：capture(freshOnly:true 預設) 拍前
  ensureVisualUpdate+endOfFrame 等一幀（逾時 freshFrameTimeout 降級拍現有層，勿拿舊合成幀当真幀）。
  真相：「同 scope 連拍 bytes 相同」多數是畫面真的靜止（OS 視窗截圖交錯連拍實證同變同不動）——
  指紋驗證用 test/services/app_retina_test.dart（變動的幀必不同 bytes/靜止幀相同）＋ OS screencapture -l 對照法。
- **app.tap**：onAppTap callback（bridge_desktop_screen）→ selector 全域收集 Text/SelectableText → 找最近可點祖先（GestureDetector/InkWell/Button×8 層）→ 視野內優先+文字最短=最佳候選。v1=定位回報制（不真點），x/y 座標後門同規
- ⚠️ 陷阱：visitChildElements 閉包內 return 只跳單層——全域收集後再擇優，不要 early-return
- 隱藏門收編 P1.5：_proxyGet 同進程直呼 shelf router（_router 欄位化）；tools 43；galaxy_view 聚合 galaxy_* 家族

## tools_health（開光 #7，2026-10-01）
- 工具級自檢：_dispatchedTools 活性 Set（dispatch 入口記錄）→ neverDispatched = 從未被叫過的工具
- callback 接線彙總 + get_canvas_state 活性探針（ok/nodes 數/null 異常/callback 未接線 分流）
- healthy=false 帶明確 message——設計鐵則：任何工具要嘛正常要嘛明確報錯，禁優雅回 null


## 開光 v0.4.x 完全體（2026-10-01 下午）
- app_tap confirm=true 真點：**handlePointerEvent** 完整 lifecycle（hitTest→pointer router→gesture arena）。
- app_tap button=secondary 右鍵（2026-10-31 收編）：PointerDown/UpEvent kind=mouse + buttons=kSecondaryButton → GestureDetector.onSecondaryTapUp。驗證彈出選單全走官方通道，Swift CGEvent 只留作 App 卡死時的 OS 級救生艇（cliclick 無輔助權限；app_view 截圖會干擾暫態彈窗——驗選單用系統 screencapture）。
  ⚠️ 陷阱：直接 handleEvent 給 hit path 繞過 arena——42 層收到事件但 GestureDetector.onTap 不響
- app_look target=screen：Swift captureScreen（CGWindowListCreateImage CGRect.null 全螢幕）
  → 暫存 → Dart base64 → 即刪。⚠️ sandbox 內 screencapture 子進程被 TCC 擋（app_permissions 可查）
- 實測：真點 nav「畫布」tab → page home→canvas ✓；screen 3440x1440 ✓

## app_scroll 擇靶八代史（2026-10-01 benchmark 淬鍊——重要陷阱）
- 頁面快取層用 **Offstage**：離屏頁的 scrollable pixels 會動、layout 會變、**但不渲染**
- 任何「幾何/像素」擇靶法都會被騙；v8 兩輪制（先非 Offstage→fallback 全收+實證）為當前解
- args vs params：MCP dispatch 傳參要傳 `params['arguments']`（傳錯層=direction 丟失被當 down）
- jumpTo 後需等一幀（120ms）再拍照，否則拍到捲動前畫面

## 開光最後一哩——內建 agent loop 感官（2026-10-01 傍晚）
- app_senses_tools.dart：內建 loop 工具直呼 `BridgeMcpServer.instance` 的
  onAppScroll/onAppTap callbacks + AppRetina.capture（同進程，不走 8420）
- 註冊點：AgentToolRegistry.withDefaults 一處改，chat_controller（1435）與
  bridge_desktop（1697）兩個 loop 全覆盖
- Quick Assistant system prompt §3.5：口語「你看畫面中的 X」→ look→scroll→tap 循環
- get_agent_debug 顯示 hasAgentLoop=false 屬正常——對話 tab 走 desktopController
  （工具同樣由 withDefaults 提供）

## 幽靈進度條案（2026-10-01 傍晚，Blue 通報）
- BackgroundTaskRegistry sweeper 只清 done——running 任務若異常路徑沒走到
  finish 就永生（UI 進度條永凍）。修：progressAt 戳+30min 殭屍清理
- 診斷三板斧：import_progress（後台真相）+ DB 直查（index_status 分佈）
  + app_look（UI 現場）——三邊對照即知「UI 謊報 vs 工作真掛」

## 診斷黑盒子（2026-10-31 自救三刀·刀二）
- 想改「flight recorder／診斷報告」→ `lib/services/system/diagnostic_box.dart`
  （DiagnosticBox 單例；ring buffer 200 條；App Support/diagnostic_box.jsonl
  append-only，>1MB 輪替 .1 僅一份）
- 寫入唯一入口＝`DiagnosticBox.instance.log(kind, detail)`——寫入前自動消毒
  （路徑只到根目錄層、token 遮蔽；資料主權紅線）
- kind 慣例：lifecycle / safe_mode（刀一待接線）/ crash_log_tail（啟動時自動收
  /tmp/bridge_ui_crash.log 尾端）/ auto_ingest（待主線接線）/ circuit_breaker
  （刀三待接線）/ memory
- 匯出鏈：系統頁 DiagnosticCard（watchdog_toggle_card 下方）→ exportToFile
  （file_picker 選位置，fallback ~/Desktop/bridge-diagnostic-<時間>.md）
- MCP：`diagnostic_report` 工具（schema＋dispatch case 成對，回白話 summary
  ＋技術 events）——小橋在 Safe Mode 下讀自己的黑盒子跟使用者白話解釋
- ⚠️ 陷阱：黑盒子所有 I/O 都包 try-catch——黑盒子故障不得拖垮 App、不得變成
  新的崩潰源；測試一律用 `DiagnosticBox.forTest(tmp)` 注入目錄，絕不碰真 App Support

