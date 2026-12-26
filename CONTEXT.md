# Bridge App 共享語言 (CONTEXT.md)

> 這份文件定義橋樑計畫的專屬術語，讓 AI Agent 和使用者溝通時用一致的語言。

## 核心概念

### 專案 (ProjectDoor / 專案門)
一個工作流的容器。包含多個步驟（FlowSteps），有狀態（active / completed / paused）。
- 使用者說「專案」時 = ProjectDoor
- 使用者說「工作流」時 = 專案裡的步驟序列

### 畫布 (Canvas / CanvasMetadata)
可視化的工作區域，使用者在上面的畫布建立和連接節點。
- 每個畫布綁定一個專案和一個對話
- 使用者說「畫布」時 = CanvasMetadata

### 節點 (Node / Entity)
畫布上的一個方塊，代表工作流的一個步驟。
- 有狀態：待機(idle) / 進行中(active) / 完成(done) / 卡住(blocked)
- 使用者說「節點」或「步驟」時 = Entity

### 對話 (Conversation)
使用者和 Agent 的聊天記錄。
- **一般對話**：不綁定畫布，純聊天
- **專案畫布對話**：綁定特定畫布，Agent 看得到畫布狀態
- 使用者說「對話」或「聊天」時 = Conversation

### Agent (小橋)
App 內的 AI 助手。根據角色卡（Companion）有不同人格。
- 使用者說「小橋」時 = App 內 Agent
- 使用者說「小葵」時 = Hermes Agent（我）

## 資料關係

```
專案 (ProjectDoor)
├── 畫布 (CanvasMetadata) — 一對一
│   ├── 節點 (Entity) — 一對多，存在 EntityGraph
│   └── 對話 (Conversation) — 一對一
└── 步驟 (FlowStep) — 一對多
```

## 存檔 (Save)
「存檔」= 把畫布上的節點轉成 FlowSteps，存到 ProjectDoor + CanvasMetadata + Conversation。
存完後 sidebar 的專案列表會更新。

## 執行 (Execute)
「執行」= 按 DAG 順序跑畫布上的節點，每個節點可能呼叫 Agent 或外部工具。

## 塗鴉 (Doodle)
畫布上的手繪標注。目前只在記憶體中，切換畫布會清除（未持久化）。

## 側邊欄 (Sidebar)
App 左側的導航列。包含：一般對話列表、專案畫布列表、範本選單。

## 大腦房間 (Brain Room)
App 的第三個 tab，顯示知識圖譜和記憶網路。

## 資產庫 (Vault)
畫布左側的範本和素材面板。包含內建工作流範本。
