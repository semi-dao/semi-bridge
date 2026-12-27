# 手機 App 開發：蜂群演習二設計草稿（v0.1）

> **日期**：2026-11-08（小葵起草，Blue 令：查專家多 agent 方法→設計→銜接手機 app 開發）
> **依據**：BRIDGE_MOBILE_SPEC.md v0.5（決策全閉合）＋網上專家多 agent 開發實踐
> **狀態**：草稿——演習設計定案後啟動

---

## 1. 專家方法調研結論（來源見 §6）

2026 年開發者社群的多 agent coding 共識，三層金字塔（AddyOsmani《Code Agent Orchestra》2026-03）：

| 層 | 工具/模式 | 適用 |
|---|---|---|
| Tier 1 | 單 session 內 subagents（orchestrator-worker）| 互動式開發 |
| Tier 2 | 本地 orchestrator＋git worktree 平行 | 多 ticket 平行衝刺 |
| Tier 3 | 雲端 VM 背景大軍 | 過夜清 backlog |

**四個实证模式**（heyuan110 整理，Anthropic Research 同款）：
1. **Pipeline**（管線）：測試→實作→review 流水線
2. **Router**（路由）：按任務型別分診
3. **Orchestrator-Worker**（指揮-工蜂）：最通用默认——1 指揮拆解、工蜂平行、指揮驗收合成
4. **Evaluator-Optimizer**（評測-優化循環）：red/green 循環提品質

**生產環境鐵律**：
- 「**Start with Two Agents, Not Ten**」——從 2 隻開始加，不開局十隻
- 工蜂**互不溝通、只報指揮**（平面溝通=context 爆炸）
- git **worktree** 隔離避免分支互踩
- skill 定義工作流（plan→test→implement→review 循環，The Code City 教學）
- 驗收品質閘（quality gates）不可省

## 2. 對位我們的武器庫

- 我（雲端 GLM-5.3）= 指揮官（拆解/驗收/合成）
- DGX Qwen3.8-FlashNext = 工蜂池（3 並發實測 44 tok/s）
- Ollama qwen3:32b = 副官（輕量任務：文檔整理/test case 草稿）
- Mac mini = 宿主（repo、測試、git）
- 首戰驗證：發包/容錯/斷點全通（1101 條 caption 0 失敗收場）

## 3. 演習二題目：SPEC → 測試的轉譯攻堅

**為什麼選這題**：SPEC v0.5 已「正式可實作」，第一顆石頭按 TDD 哲學=把拍板條款變成測試。這是純文字工作（蜂群強項）、產出直接餵手機 app 開發 session、且可機器驗收（測試跑不跑得過）。

**編制（Orchestrator-Worker + Evaluator 混合，遵「2 隻起步」鐵律）**：

| 角色 | 模型 | 任務 |
|---|---|---|
| 指揮官 | 雲端 GLM-5.3（我）| 拆解 SPEC 條款→工單、驗收、合成 |
| 工蜂 A「測試編寫」| FlashNext | 每張工單→ Dart/Flutter widget test 草稿 |
| 工蜂 B「紅隊」| FlashNext（獨立 context）| 對每份測試草稿找漏洞（SPEC 條款遺漏/矛盾）|
| 副官 | qwen3:32b | 文檔整理、測試命名規範檢查 |

**攻堅範圍**（第一波，只取 SPEC 的機制性條款——可自動驗證者）：
1. §3 首頁 22 格骨牌：sha256(YYYYMMDD‖k)%2 配比、空池降級、跨日邊界格——**純函數可直接 unit test**
2. §6.1 埠真相源=QR payload（禁 hardcode 8790）
3. §6.2 三層樓梯連線偵測（能開就引導、開不了明講）
4. 離線行為：上次快照＋時間戳標灰、訊息排隊不吞
5. APNs 輸出濾網（機密詞命中→降級文案）

**流程**（skill 化工作流）：
```
指揮官拆 SPEC → 工單卡（條款原文+期望行為+驗收式）
  → 工蜂A 寫測試草稿 → 工蜂B 紅隊審 → 指揮官裁決
  → 過關的測試寫入 ~/Developer/bridge_app/test/mobile/
  → flutter test 全綠 → commit（Blue 先過目）
```

**驗收基準**：
- 產出 ≥15 條可跑的測試（第一波範圍）
- 紅隊抓出的漏洞數（品質閘指標）
- flutter test 0 error（草稿階段允許 fail，不允許崩）

## 3.1 演習二執行復盤（2026-11-08 首戰修正）

> **實戰修正**（commit d266746a 骨牌引擎落地後回寫）：
>
> 1. **核心數學模組指揮官親寫，不發包**——22 格骨牌引擎原列工蜂 A 第一張卡，
>    實際執行發現：純函數數學核心「錯一格全盤歪」，TDD 由指揮官（雲端 GLM-5.3）
>    直接紅綠循環更快更穩（13 測試先紅 → 邊界 bug 被測試抓包：正午 720=11·sm
>    整數邊界 floor+1 判錯格 → 右閉修正 → 全綠 + 30 天批量驗證）。
> 2. **工蜂的真正價值在「量產週邊測試」**——行為性條款（離線/濾網/樓梯偵測）
>    的測試草稿量產，而非數學核心。攻堅範圍 §3 的第 1 張卡已由指揮官完成，
>    工蜂 A/B 改打第 2-5 張。
> 3. **範本對照組已就位**——`test/mobile/domino_engine_test.dart` 是工蜂的
>    品質標準（SPEC 條款原文錨定進斷言 reason、deterministic 重跑驗證、
>    邊界 case 成對測試）。工蜂產出低於此範本品質 → 紅隊退回。


> 手機 app 開發 session 啟動語（Blue 貼到手機 app 開發的 session）：
>
> 「SPEC v0.5 已閉合可實作。蜂群演習二（SPEC→測試轉譯）的設計書在 <HOME>/Developer/bridge_app/docs/MOBILE_SWARM_DRILL2.md，工單卡與測試草稿將產出到 test/mobile/。請以 SPEC §7 待決清單全數拍板為前提，從『22 格骨牌輪播引擎』開始實作（純函數、測試先行），遵守 AGENTS.md 與 flutter_analyze 零警告鐵則。」

## 5. 風險與邊界（誠實）

- 蜂群產出的是**測試草稿**，最終 code review 仍走人（我+Blue）——AI 寫測試也要被驗
- Flutter test 環境我會先驗證存在（flutter --version）再開工
- 工蜂不碰 repo 寫入——所有 commit 經指揮官（我）在 Mac mini 執行（對位「push 先拍板」鐵則）
- 演習二若紅隊抓出品質問題，回到「2 隻起步」原則不擴編

## 6. 來源

- AddyOsmani《The Code Agent Orchestra》2026-03-26（O'Reilly AI CodeCon）：三層金字塔
- heyuan110《Multi-Agent Orchestration: 4 Patterns That Actually Work》2026-02-26：四模式+生產鐵律
- Shipyard《Multi-agent orchestration for Claude Code》2026-03-18：worktree 隔離、context 窗危機
- joseparreogarcia Substack 2026-04：orchestrator-worker 是最穩默认、平面溝通之弊
- The Code City（YouTube 2026-07）：skill 定義 plan→test→implement→review 循環
