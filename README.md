# Bridge App（橋樑計劃）

> 為全人類搭橋的開源 Flutter 桌面應用——AI 自由、Token 自由、數位資產主權。
> SemiDAO 生態的一等公民。

[English](#english) below.

## 這是什麼

Bridge App 是一個讓 Agent 真正「住進」你電腦的桌面應用：

- **Agent 系統**：內建 agent loop（工具呼叫、記憶注入、K1 決策頭、事件帳本 hash 鏈）
- **夥伴（Companion）**：可自訂人格的 AI 夥伴，帶語音、視覺、狀態輪播
- **畫布（Canvas）**：知識圖譜工作區——節點、連線、多 Agent 協作
- **大腦（Brain Container）**：本地向量庫（768 維）＋記憶抽取管線＋因果帳本
- **星系（Galaxy）**：檔案與記憶的 3D 視覺化（three.js）
- **8420 MCP**：內建 MCP server——Agent 透過標準協議操控 App 本體
- **本地優先**：斷網模式（localOnly）一鍵全離線——本地模型推理、本地嵌入、本地記憶

設計原則：品質 > 速度、寧紅字不假成功、使用者資料主權至上。

## 快速開始

```bash
# 需求：Flutter 3.x + macOS（Windows/Linux 理論可行，未官方支援）
flutter pub get
flutter run -d macos
```

首次啟動會初始化大腦容器（腦庫、羅盤、事件帳本）。要把本地模型接上，
設定 → 模型 → 本地模型（llama.cpp 相容 endpoint）。

### 開發路徑覆寫

Agent 工具（`run_terminal` 等）預設以 `~/Developer/bridge_app` 為專案根。
clone 到別的位置或跑 CI 時，設 `BRIDGE_APP_HOME` 指向你的 clone：

```bash
export BRIDGE_APP_HOME="$(pwd)"   # 加到 shell profile 或 CI env
```

## 架構地圖

| 區域 | 位置 | 說明 |
|---|---|---|
| Agent 迴圈 | `lib/services/agent_loop/` | 主迴圈、工具註冊表、K1 決策、M2 語氣層 |
| 大腦容器 | `lib/services/brain_container/` | 事件帳本（hash 鏈）、記憶抽取、注入管線 |
| 夥伴系統 | `lib/services/companion*` | 夥伴人格、聲音、素材 |
| MCP Server | `lib/services/bridge_mcp_server.dart` | 8420 埠、token 門禁、51 個工具 |
| 設計系統 | `lib/design_system/` | BridgeDS tokens——零硬編碼 |
| 畫布 | `lib/screens/canvas*` | 知識圖譜＋共視 |

完整地圖：`docs/APP_ARCHITECTURE_MAP.md`（WEAVE 主線文件）。

## 開發

```bash
flutter test          # 全測試
dart analyze lib/     # 靜態分析
```

- 測試紀律：新功能必附測試；T12 系列測試見 `test/t12_*`
- commit 前只 add 自己的檔案；大改走 feature branch

## 授權

見 `LICENSE`。

## SemiDAO

本專案是 [SemiDAO](https://semi-bridge.github.io) 生態的橋樑 App。
宣言：`docs/opensource/MANIFESTO_DRAFT.md`。

---

# English

# Bridge App

> An open-source Flutter desktop app that builds bridges for all humanity —
> AI freedom, token freedom, digital asset sovereignty.
> A first-class citizen of the SemiDAO ecosystem.

## What it is

A desktop app where Agents genuinely live on your machine:

- **Agent system**: built-in agent loop (tool calls, memory injection, K1
  decision head, event ledger with hash chain)
- **Companions**: customizable AI companions with voice, visuals, idle loops
- **Canvas**: knowledge-graph workspace — nodes, edges, multi-agent collab
- **Brain Container**: local vector store (768-dim) + memory extraction
  pipeline + causal ledger
- **Galaxy**: 3D visualization of files and memories (three.js)
- **8420 MCP**: built-in MCP server — Agents drive the app itself via a
  standard protocol
- **Local-first**: offline mode (localOnly) — local model inference, local
  embeddings, local memory, all on-device

Design principles: quality over speed, honest failure over fake success,
user data sovereignty above all.

## Quick start

```bash
# Requirements: Flutter 3.x + macOS
flutter pub get
flutter run -d macos
```

## Architecture map

See the table above (Chinese section) — file paths are language-neutral.
Full map: `docs/APP_ARCHITECTURE_MAP.md`.

## Development

```bash
flutter test
dart analyze lib/
```

## License

See `LICENSE`.

## SemiDAO

This project is the Bridge App of the [SemiDAO](https://semi-bridge.github.io)
ecosystem. Manifesto: `docs/opensource/MANIFESTO_DRAFT.md`.
