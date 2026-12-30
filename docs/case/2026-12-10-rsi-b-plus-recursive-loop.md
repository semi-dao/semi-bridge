# 案卷：RSI-B+ 遞迴全接通（教訓回灌通道＋使用者回饋通道＋慢迴路拍板閘）

> 2026-12-10｜大搬家前效果基線（Blue 12-10 批 B+）
> 設計正本：/Volumes/DATA/農場資料庫/Blue資料區/rsi-research/rsi-position-paper.md
> 三缺角對位：使用者回饋（Reflexion 外部訊號／2608.03392 §10 外部稽核論）、
> 證據量閘（R²Flow §4.3 defer 語意）、慢迴路（MetaSkill-Evolve §3.5＋DGM §5 human oversight）

## 落地表

| 切片 | 通道 | 掛點 | 產出 |
|---|---|---|---|
| 1 教訓回灌 | 做夢結論卡→證據閘→入冊→注入讀徑 | `growth_engine.dart` digest⑦（enqueue＋reflow）＋`agent_loop_prompt_builder.dart` 總量上限閘 | 回灌卡（agent_consensus/maintain）走 activeLessons 同一條讀徑，讀徑零改動 |
| 2 使用者回饋 | AnswerFeedbackBar（既有 👍/👎/先別採用三 chip 列）→`chat_memory_handler.markAnswerFeedback`→`GrowthLedger.emit(kind:'user_feedback')` | 卡片層 handler（chat_controller 凍結法禁動——本就走這條 callback，**UI 零改動、零新入口**） | 高權重外部訊號（inaccurate/muted=negative=Blue 的 👎），`_origin=real` |
| 3 慢迴路拍板閘 | digestTick 非夢窗段 `slowLoopTick`：教訓家族「生成後零引用」→規則進化提議卡 | DecisionCardStore 既有鏈（categoryKey=`rsi_slowloop:<家族>` 去重），composition root 閉包注入（`app.dart`，stallDaysReader 同款，growth 不 import compass） | 只提議，人類拍板才改——執行端 `applyRuleEvolution()` 刻意 `UnimplementedError` |

## 證據閘計分（切片1 reflowEvidenceScore 純函數）
- 引用複驗命中（lesson_cited sourceRef 含來源夢卡 id）＝+2（「用了」最硬）
- 👎 存在＝+1（外部負訊號本身）；👎 輪次 ±30 分鐘內有 tool_failure＝每對齊筆 +1（上限 2）
- 未過閘＝defer 留佇列（不直接否決，R²Flow 語意）
- 👎 的「證據來源」角色：做夢時 👎 輪次旁的失敗＝證據量+1（切片1↔2 的銜接點）

## 復用清單（反重複工：全部現成正則，零重造）
- 7 天效期＝activeLessons `days` 參數（回灌卡自然退場）
- 查重＝前 40 字 lesson key 口徑（帳本層＋讀徑層雙查）
- 降權閘＝`_familyDemoted` 新家族 `rsi:reflow`（降權後只銷帳不長卡，新素材重新授權）
- 指標快照/7 天回看＝`_snapshotMetric`／`_sweepDemotions` 照舊管到新家族
- 提議卡去重＝DecisionCardStore.tryOpenCard 原子 IMMEDIATE 交易
- 總量上限閘＝builder 端 `lessonInjectCeiling`（預設 5；升級卡權重壓過新鮮草稿，擠最弱的）

## 前後對比實跑（回灌鏈一條教訓做夢→注入）
`test/services/growth/rsi_b_plus_realrun_test.dart`（單進程全鏈日誌）：
1. 回灌前：prompt 含此教訓＝false（propose 卡不在注入讀徑）
2. 第一輪 tick：佇列 1 筆、零證據 defer→prompt 仍 false
3. 👎 入帳（user_feedback polarity=negative）
4. 第二輪 tick：過閘入冊→activeLessons=true→**prompt「昨晚的夢帶來的提醒」段真的看得見**
5. 第三輪 tick：冪等（2 張不三連發）、佇列銷帳 0 筆

## 誠實邊界
- **完整**：切片 1（回灌入冊→注入可見／效期出注入／查重冪等／總量上限閘，四斷言齊）；切片 2 入帳鏈（UI→帳本→做夢證據源）。
- **提議卡端**：純函數偵測＋記帳（slowloop_proposed）完整；真卡開啟走 app.dart 閉包注入，純單測環境未注入＝只記帳不假開卡（有測試鎖）。
- **`applyRuleEvolution()`＝刻意 UnimplementedError**（DGM human oversight 鐵律）——拍板後真正改羅盤規則的執行端另行派工，開卡即本檔。
- 回饋 UI 未加新元件：掛點=既有 AnswerFeedbackBar（三 chip），渲染鎖測在 `rsi_b_plus_test.dart` 切片2（無新截圖需要——UI 零改動）。
- 心跳軌（native_agent_loop.dart）的夢藥段仍用預設 limit=3，未同步 lessonPoolScan（聊天軌先接，心跳軌對齊留註）。
- `user_feedback` 與具體輪次失敗的精確對話內對齊（同 conversationId 串）v1 用全局時間對齊（±30min），會話級過濾留強化。

## 基線狀態（歸因）
- 本刀交付卷：`rsi_b_plus_test.dart`（12 綠）＋`rsi_b_plus_realrun_test.dart`（1 綠）。
- 相干諸卷（dream/crossroad/sop/decision/growth_engine/metabolism/lesson_seeds／rsi_full_cycle 共 129 測）全綠。
- ⚠️ `growth_ledger_test.dart` +20−4：純 HEAD worktree 同測同掛（4 敗為既有殘留，非本刀造成；時間敏感病例，待主 session 歸因另案）。

## 改動面
- `lib/services/growth/growth_ledger.dart`：+listSince／+lessonCitedTimeline
- `lib/services/growth/growth_engine.dart`：digest⑦（enqueue+reflow）、slowLoopTick、stagnantLessonFamilies、reflowEvidenceScore、applyRuleEvolution(UnimplementedError)、slowLoopCardOpener 接縫
- `lib/services/agent_loop/agent_loop_prompt_builder.dart`：lessonInjectCeiling／lessonPoolScan／sortLessonsByWeight（注入段權重設頂）
- `lib/screens/chat/handlers/chat_memory_handler.dart`：markAnswerFeedback→emit user_feedback（凍結法合規：卡片層掛點）
- `lib/app.dart`：slowLoopCardOpener 閉包注入
- 新測：`test/services/growth/rsi_b_plus_test.dart`、`rsi_b_plus_realrun_test.dart`
