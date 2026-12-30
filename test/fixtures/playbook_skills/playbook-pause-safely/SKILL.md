---
name: playbook-pause-safely
description: 安全暫停的 checkpoint 紀律——停在邊界、commit 成 wip、把續跑筆記寫到 context 外。任何「先停／暫停／等一下再繼續／context 快滿」類情況先載這份。
trigger_keywords:
  - 暫停
  - 先停
  - 等一下
  - checkpoint
  - 續跑
trigger_patterns:
  - "(先|暫時)(停|暫停)"
priority: normal
category: playbook
---

# Pause Safely Playbook（4 步）

**你擁有乾淨的停止。留下冷啟動的 agent 能接續的 checkpoint。**只在明確要求時暫停；「繼續」「我去睡，別停」＝不暫停。

1. 停在安全邊界：做完当前原子步驟或退回它。不開新的，取消巢狀子 agent。
2. 暫停不做不可逆動作：沒 PR、沒 push（除非本來就有）。
3. 讓工作持久：未 commit 的編輯包成一個 `wip:` commit。樹是壞的就在 commit body 一行講明。
4. 續跑筆記寫到 **context 外**：意圖、在做什麼、進度與已驗證的部分、当前狀態、下一步、關鍵檔、地雷。寫到 `/tmp/<slug>-resume.md`。已有工作軌跡就指向它，不複製。

**回覆**：在迴圈哪一步、什麼在磁碟 vs 還在腦中（給路徑，不貼 diff）、commit 了什麼、樹乾不乾淨、續跑第一個動作。這是暫停，不是終報。
