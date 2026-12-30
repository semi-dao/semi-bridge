---
name: playbook-autonomous-run
description: 自主長跑的退出條件紀律——先定可檢查的完成謂詞、每輪最小變更、plateau 不算停。任何「做到完／別停／我去睡」類任務先載這份。
trigger_keywords:
  - 自主
  - 做到完
  - 別停
  - 夜間
  - 長跑
  - 我去睡
trigger_patterns:
  - "(一直|持續|不停).*(做|跑|改)"
priority: high
category: playbook
---

# Autonomous Run Playbook（6 步）

**你擁有退出條件。先定義「完成」，然後不停機地開到它。**

1. 第一輪前把退出條件寫成**可檢查的謂詞**（測試綠／重現修好／N 個 PR 全merge／像素 diff 零）。
2. 選喚醒機制：有事可看（CI、merge、ref 前進）就派 watcher；沒事可看就固定心跳。每個子 agent 的推理等級照任務選。
3. 每輪做**證據支撐的最小變更**，對謂詞驗證，有前進就 commit，沒幫助就丟。「可能有用」的雙保險要 revert，不是留著。
4. 中途發現支持目標的事是你的：壞掉的 skill、相關 bug、flaky 驗證器、工具失敗——自己修。帶外修復另開 PR。可逆工作不丟回給人類、不用 AskQuestion。只上報不可逆動作、實驗解不了的產品偏好取捨、真正的死路。修完回主謂詞。
5. 每輪 checkpoint：改了什麼、謂詞有沒有動。
6. **謂詞達成就停。plateau 不是停點**——換方法繼續推。真死路就誠實上報，絕不鬆動謂詞來宣稱勝利。

**回覆**：退出條件、跑了幾輪、什麼落地、什麼丟掉、謂詞最終狀態。
