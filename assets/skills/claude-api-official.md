
name: claude-api-official
description: Anthropic Claude API 官方權威指引——SDK 用法、model ID、API drift 警告、串流與 tool use
trigger_keywords:
  - claude
  - anthropic
  - claude api
  - Claude整合
trigger_patterns:
  - "(claude|anthropic).*(api|sdk|整合|呼叫|串接)"
priority: high
version: 2
source: https://github.com/anthropics/skills/tree/main/skills/claude-api
synced: 2026-11-21

# Claude API 官方指引（蒸餾版 v2）

## ★ API Drift 警告（上游第一原則）
你的訓練資料可能已過時——**寫 code 前一律查最新官方文件**，模型 ID 與 SDK API 演進極快。

## 現行模型（上游快照 2026-10-06）
| Model | Model ID | Context | In $/1M | Out $/1M |
|---|---|---|---|---|
| Claude Fable 5.1 | `claude-fable-5-1` | 1M | $10 | $50 |
| Claude Opus 5.5 | `claude-opus-5-5` | 1M | $4 | $20 |
| Claude Sonnet 5.5 | `claude-sonnet-5-5` | 1M | $2 | $10 |
| Claude Haiku 5.5 | `claude-haiku-5-5` | 1M | $0.10 | $0.50 |
（舊代 Opus/Sonnet 4.x 仍列冊；完整表見上游）

## 核心模式（不變應萬變）
- Messages API：`system` 是頂層參數（不是 message）
- 串流：`stream: true` + SSE events
- Tool use：tools 定義 → assistant tool_use block → user tool_result
- Prompt caching：`cache_control` 節省重複 context 成本
- Token counting：`count_tokens` endpoint 預估成本
- Thinking：adaptive 模式（`budget_tokens` 舊式）
- web_search tool 版本：`20260209`

## 完整文件
本 skill 為蒸餾版。完整版（七語言 SDK 範例 + pricing + migration）：
https://github.com/anthropics/skills/tree/main/skills/claude-api
