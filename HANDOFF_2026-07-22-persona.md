# HANDOFF — 夥伴人格機制實作

> **日期**：2026-07-22
> **寫**：小葵（CEO）
> **狀態**：Phase G 完成，Phase H（人格機制）設計定案待實作
> **新 session 讀完此檔即可開工**

---

## 一句話

Phase G（TTS + SubWorkflow + 四範本）全部完成並 build 通過。人格機制設計文件已寫好，接下來逐一實作 B1-B7，做完通知 Blue 實機驗收。

---

## 已完成

| 項目 | 檔案 | 說明 |
|---|---|---|
| TTS 節點 | `lib/services/semicanvas/canvas_tts_service.dart` | flutter_tts synthesizeToFile |
| SubWorkflow 節點 | `lib/services/semicanvas/canvas_sub_workflow_runner.dart` | 載入範本執行 |
| 四範本重寫 | `lib/services/vault/vault_templates.dart` | 11/11 節點全覆蓋，通用版，六概念融入第四範本 |
| 知識庫 seed 更新 | `lib/services/agent_loop/agent_knowledge_service.dart` | 4 條 seed 對齊新範本 |
| Build | `flutter build macos --debug` | exit 0 ✅ |

### 範本 ID 對應（知識庫依賴這些 ID，不可改）
| 知識庫腳本 ID | 範本 ID | 範本名 |
|---|---|---|
| seed_skill_ig_workflow | ig_post | 角色扮演 IG |
| seed_skill_knowledge_organize | knowledge_digest | 晨間情報站 |
| seed_skill_memory_review | memory_review | 短影音製作所 |
| seed_skill_multi_model | multi_model | 多重宇宙簡報 |

---

## 待實作 B1-B7

> **設計文件**：`/Volumes/DATA/橋樑計劃/02-架構設計/夥伴人格機制設計.md`
> **照順序做，做完一個 build 驗證一次**

### B1: FolderScannerService
- **新建**：`lib/services/onboarding/folder_scanner_service.dart`
- Phase 1：scanMetadata() — 秒出元資料（檔案數、類型分布、資料夾深度、命名風格、最近修改、是否為空）
- Phase 2：scanContent() — 背景讀前 N 個檔案標題/前幾行，推測興趣
- 輸出 FolderScanResult（含 isEmpty, totalFiles, fileTypes, topFolders, sampledTitles, inferredInterests）

### B2: PersonaInferenceService
- **新建**：`lib/services/agent_loop/persona_inference_service.dart`
- 輸入：FolderScanResult + Companion（name, mbtiCode, role, appearancePrompt）+ 召喚提示詞
- 用雲端模型推理 → 輸出 PersonaCard JSON
- PersonaCard 欄位：archetype, voiceStyle, addressUser, expertise, openingTone, firstLine, userArchetype, suggestedTemplateOrder
- 存入 agent_memories 表，key = `persona_card_{companionId}`
- 隱私：只送掃描摘要給雲端，不送完整檔案內容

### B3: 人格卡注入 system prompt
- **patch**：`lib/services/agent_loop/agent_loop_prompt_builder.dart`
- 新增 `personaCard` 參數
- 在 companionPersona 之後注入人格卡區塊

### B4: ChatController 整合
- **patch**：`lib/controllers/chat_controller.dart`
- 偵測首次對話（此 companion 的第一條訊息）
- 人格卡已就緒 → 在 system prompt 加入出場指令
- 出場指令結構：掃描報告 → 人格展現 → 驚喜反饋 → 任務提案 → 等回應

### B5: 夥伴出場觸發
- **patch**：`lib/controllers/chat_controller.dart`（或 B4 一起做）
- 首次對話時自動觸發：掃描（B1）→ 推理（B2）→ 出場
- 空資料夾：跳過掃描，只用召喚提示詞推理

### B6: OnboardingFlow 整合
- **patch**：`lib/services/onboarding/onboarding_flow.dart`
- 安裝完成後觸發 Phase 1 掃描（非阻塞）

### B7: 人格卡修改入口
- **patch**：`lib/services/companion_store.dart`
- update() 後觸發 PersonaInferenceService.reinfer(companionId)

### B8: Build + 驗證
- `flutter build macos --debug`

---

## 實機驗收流程

Blue + 小橋在 App 裡跑完整流程，小葵全程旁觀：

1. Blue 打開 App → 安裝精靈選資料夾
2. Blue 召喚夥伴（FirstSummonScreen → DesktopSummonScreen）
3. 小橋出場：掃描資料夾 → 展現人格 → 帶 Blue 走四範本
4. 範本 1 角色扮演 IG → 範本 2 晨間情報站 → 範本 3 短影音 → 範本 4 多重宇宙簡報
5. 遇問題：小葵修復 → 留紀錄 → 訓練小橋
6. 全部跑完 → 驗收通過

---

## 關鍵架構筆記

- **V2 workspace 走自己的 inline `_executeNode`**，不走 adapter 層
- **ChatController 用 `_activeCompanion?.systemPrompt` 當 companionPersona**（line ~6146）
- **AgentLoopPromptBuilder.build()** 在 line 1058 被呼叫，所有注入點都在這裡
- **Companion 模型**在 `lib/models/companion.dart`，有 MBTI 16 型 + PersonalityTag + copyWith
- **CompanionStore** 是 singleton，add/update/delete 都在這裡，第一個夥伴自動設為 active
- **OnboardingManager.isCompleted()** 判斷是否完成安裝精靈
- **Debug build 已知問題**：dylib 通常 build 自己帶了，如果啟動失敗再查

## 範本設計摘要

| # | 範本 | 節點 | 教什麼 |
|---|---|---|---|
| 1 | 角色扮演 IG | input→llm→imageGen→output | 直線流程 + 圖片 |
| 2 | 晨間情報站 | input→tool×2→merge→llm→output | 多源合併 |
| 3 | 短影音製作所 | input→llm→condition→{imageGen+tts, videoGen+musicGen}→merge→output | 分支 + 多媒體 |
| 4 | 多重宇宙簡報 | input→subWorkflow×3→merge→llm→condition→llm→output | 子工作流 + 六概念畢業典禮 |

六概念×節點：門=input, 水流=subWorkflow, 橋=merge, 鐘擺=llm+condition, 心腦=output, 記憶=知識庫

---

## 工作目錄

```
/Volumes/DATA/橋樑計劃/03-App-原始碼/bridge_app
```

設計文件：
```
/Volumes/DATA/橋樑計劃/02-架構設計/夥伴人格機制設計.md
```
