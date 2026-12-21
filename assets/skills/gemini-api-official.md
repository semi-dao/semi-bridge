
name: gemini-api-official
description: Google Gemini API 官方權威指引——unified SDK、Live Realtime、legacy SDK 淘汰警告
trigger_keywords:
  - gemini
  - google api
  - gemini api
trigger_patterns:
  - "(gemini|google).*(api|sdk|整合|呼叫|串接)"
priority: high
version: 2
source: https://github.com/google/skills/tree/main/skills/cloud/gemini-api
synced: 2026-11-21

# Gemini API 官方指引（蒸餾版 v2）

## ★ SDK 鐵則
unified SDK = `google-genai`。舊 `google-generativeai` 全部 deprecated——新專案一律 unified SDK。

## 認證（上游 2026-11 版重點）
- ADC：`global` 為預設 region；**Live API 與 Tuning 需區域端點（如 `us-central1`）**
- Express Mode API key：與 project/location 互斥——用其一須 unset 另一
  - env：`GOOGLE_API_KEY=... GOOGLE_GENAI_USE_ENTERPRISE=true`
  - Python：`genai.Client(enterprise=True, api_key=...)`
- Zero-arg `Client()` 讀 env vars；顯式參數優先

## 核心能力
- Text / multimodal（文字+影像+音訊混合輸入）
- Function calling（tool use）
- Structured output（JSON schema 約束）
- Context caching（長 context 節費）
- Embeddings
- **Live Realtime API**：雙向 streaming（語音對話場景首選，記得區域端點）
- Batch Prediction（離線大量處理）

## 完整文件
https://github.com/google/skills/tree/main/skills/cloud/gemini-api
同系列：gemini-live-api / gemini-agents-api / gemini-interactions-api
