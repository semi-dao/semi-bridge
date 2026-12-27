# Bridge App 節點執行與連線驗證深度體檢報告

**執行時間**: 2026-08-15
**檢查範圍**: 節點執行流程、連線驗證、port 型別檢查、參數編輯、大型工作流效能
**專案路徑**: `/Users/semiwasabi/Developer/bridge_app`

---

## 嚴重程度排序：功能缺陷清單

### 🔴 嚴重（P0）- 阻塞核心功能或造成混亂

#### 1. **節點執行中再點執行無防護**
- **位置**: `workflow_executor.dart` L139-L194
- **重現步驟**:
  1. 建立簡單工作流（Input → LLM → Output）
  2. 點擊執行，LLM 節點進入 active 狀態
  3. 在 LLM 執行完畢前，再次點擊執行按鈕
- **預期行為**: 提示「執行中，請稍候」或自動忽略
- **實際行為**: 無任何防護，重複執行同一節點，可能導致狀態混亂
- **影響**: 用戶無法知道節點是否正在執行，可能重複觸發 API 請求

#### 2. **連線未檢查自環（自己連自己）**
- **位置**: `canvas_controller.dart` L497-L538, `endConnectionDrag` L574-L590
- **重現步驟**:
  1. 新增一個節點（例如 LLM）
  2. 從該節點的 output port 拖曳到自己的 input port
- **預期行為**: 拒絕建立連線，顯示錯誤提示「不能連接自己」
- **實際行為**: `endConnectionDrag` 只檢查 `toNodeId != drag.fromNodeId`（L578），但允許 A→A 的連線建立
- **影響**: 可建立無效的循環連線，雖 DAG 引擎會偵測但 UI 允許是不合理的

#### 3. **ServiceRegistry 查無 service 無錯誤提示**
- **位置**: `node_widget.dart` L633, `ServiceRegistry.instance.serviceById(serviceId)`
- **重現步驟**:
  1. 新增 LLM 節點
  2. 手動刪除或修改 params 中的 serviceId 為不存在的 ID（例如 'fake_service'）
  3. 重新渲染節點或切換畫布
- **預期行為**: 顯示「服務不存在」或回退到預設
- **實際行為**: `service?.models` 返回空列表，模型下拉選單無項目但無錯誤訊息
- **影響**: 用戶選不到模型，節點無法執行但無明確原因提示

### 🟡 中等（P1）- 限制功能但可繼續使用

#### 4. **Port 型別匹配未在 UI 拖曳時驗證**
- **位置**: `canvas_controller.dart` L497-L538, `node_connection.dart` L78-L85
- **重現步驟**:
  1. 新增 ImageGen 節點（output: image）
  2. 新增 TTS 節點（input: audio）
  3. 從 ImageGen 的 output 拖曳到 TTS 的 input
- **預期行為**: 拖曳過程中目標 port 不高亮，或完成時拒絕連線並顯示「型別不匹配」
- **實際行為**: `isPortTypeMatch` 方法存在但未被 `connect()` 呼叫檢查，連線可成功建立
- **影響**: 用戶可建立型別不匹配的連線，執行時資料可能無法正確傳遞

#### 5. **循環偵測只在執行時觸發，未在建立連線時預警**
- **位置**: `dag_engine.dart` L134-L169, `canvas_controller.dart` L497-L538
- **重現步驟**:
  1. 新增三個節點 A、B、C
  2. 建立連線 A→B、B→C
  3. 建立連線 C→A
- **預期行為**: 嘗試建立 C→A 連線時，提示「會形成循環依賴」並拒絕
- **實際行為**: 連線可成功建立，只在點擊「執行」時 `dagEngine.validate()` 才回報循環錯誤
- **影響**: 用戶可能建立複雜循環後才發現無法執行，體驗差

#### 6. **單一 input port 被重複連入時只替換舊連線，無確認**
- **位置**: `canvas_controller.dart` L503-L511
- **重現步驟**:
  1. 新增 Input 節點 A、B 和 LLM 節點
  2. 建立 A→LLM 連線
  3. 建立 B→LLM 連線（同一個 input port）
- **預期行為**: 提示「該 port 已有連線，要替換嗎？」或提供 merge 選項
- **實際行為**: 靜默移除舊連線，用戶不知情
- **影響**: 意外替換連線可能導致資料來源錯誤

#### 7. **_lastImageB64 與 _lastImageUrl 優先序未定義**
- **位置**: `node_widget.dart` L522-L527, `node_detail_panel.dart` L338-L344
- **重現步驟**:
  1. 執行 ImageGen 節點
  2. params 同時包含 `_lastImageB64` 和 `_lastImageUrl`
- **預期行為**: 有明確優先級（例如優先用 URL，URL 失敗才用 base64）
- **實際行為**: 先檢查 `lastImageB64`（L544），再檢查 `lastImageUrl`（L553），但無統一規範
- **影響**: 不同節點可能採用不同優先序，顯示行為不一致

### 🟢 輕微（P2）- 不影響核心功能但有潛在風險

#### 8. **didUpdateWidget 每幀重測量尺寸**
- **位置**: `node_widget.dart` L187-L196
- **重現步驟**:
  1. 開啟工作流畫布
  2. 拖曳節點或縮放視口
  3. 觀察效能監控
- **預期行為**: 只在節點內容實際變化時測量
- **實際行為**: 每次 `didUpdateWidget` 都呼叫 `_measureAndLogSize`（L194），即使只是 visualState 變化
- **影響**: 頻繁 I/O 寫入 `~/Desktop/bridge_node_sizes.txt`，效能浪費

#### 9. **硬編碼寫入 ~/Desktop/bridge_node_sizes.txt**
- **位置**: `node_widget.dart` L178-L183
- **重現步驟**:
  1. 在非 macOS 環境或 Desktop 路徑不同的環境執行
  2. 新增節點
- **預期行為**: 使用適當的快取目錄或條件寫入
- **實際行為**: 硬編碼路徑，無 Desktop 目錄時可能失敗
- **影響**: 跨平台相容性問題

#### 10. **節點參數編輯中執行無驗證**
- **位置**: `node_detail_panel.dart` L317-L334, `_ParamRow` L633-L747
- **重現步驟**:
  1. 開啟節點詳情面板
  2. 將 prompt 欄位清空或改為無效 JSON
  3. 點擊執行按鈮（不關閉面板）
- **預期行為**: 執行前驗證必要參數，失敗時提示並阻止執行
- **實際行為**: 無前置驗證，執行失敗後才在結果區顯示錯誤
- **影響**: 用戶體驗不佳，需等執行失敗才知道參數問題

#### 11. **前置節點未執行時的行為未定義**
- **位置**: `workflow_executor.dart` L215-L237
- **重現步驟**:
  1. 建立工作流 Input → LLM → Output
  2. 只選取 LLM 節點並執行（未執行 Input）
- **預期行為**: 自動遞迴執行上游節點，或提示「請先執行上游」
- **實際行為**: `upstreamTexts` 為空，LLM 用空的 prompt 執行
- **影響**: 執行結果不符合預期

#### 12. **大型工作流（50+ 節點）重建範圍未優化**
- **位置**: `graph_canvas.dart` L91-L108, `canvas_controller.dart` L463-L492
- **重現步驟**:
  1. 建立 50+ 節點的複雜工作流
  2. 移動一個節點
  3. 觀察 rebuild 範圍
- **預期行為**: 只重建受影響的節點和連線
- **實際行為**: `notifyListeners()` 觸發全畫布 rebuild，雖 `NodeWidget` 有 `didUpdateWidget` 優化但仍重
- **影響**: 大型工作流操作卡頓

#### 13. **並發執行同節點無保護**
- **位置**: `workflow_executor.dart` L161-L172
- **重現步驟**:
  1. 建立工作流並執行
  2. 在執行過程中，再次點擊執行按鈕
- **預期行為**: 第二次執行請求被拒絕或排隊
- **實際行為**: `Future.wait` 同時啟動所有層級，可能導致同一節點並發執行
- **影響**: API 重複調用，資源浪費

---

## 執行流程分析：13 種節點類型

### 已完整實作（9種）
1. **Input** (`workflow_executor.dart` L251-L258): 直接回傳 defaultValue/content，無需驗證
2. **Output** (`workflow_executor.dart` L261-L266): 合併上游文字，無需驗證
3. **LLM** (`workflow_node_adapters.dart` L183-L231): 檢查 llmClient 是否注入，參數解碼
4. **Tool** (`workflow_node_adapters.dart` L233-L260): 檢查 toolRunner 是否注入
5. **ImageGen** (`workflow_node_adapters.dart` L262-L300): 支援 base64/URL 圖片傳遞
6. **Vision** (`workflow_node_adapters.dart` L172-L179): 註記「請使用畫布原生執行器」，未實作
7. **CharacterLock** (`workflow_node_adapters.dart` L172-L179): 註記「請使用畫布原生執行器」，未實作
8. **Condition** (`workflow_node_adapters.dart` L302-L320): 檢查 conditionEvaluator 是否注入
9. **Merge** (`workflow_executor.dart` L269-L286): 支援 concat/first/last 策略

### 部分實作（3種）
10. **VideoGen** (`workflow_node_adapters.dart` L322-L340): 佔位符，返回失敗
11. **MusicGen** (`workflow_node_adapters.dart` L342-L360): 佔位符，返回失敗
12. **TTS** (`workflow_node_adapters.dart` L362-L380): 佔位符，返回失敗

### 特殊類型（1種）
13. **Schedule** (`workflow_node_adapters.dart` L165-L171): 不執行，只傳遞排程設定

### 參數驗證現況
- ❌ **前置節點未執行**: 無檢查，直接使用空的 upstreamData
- ❌ **執行中再點執行**: 無狀態鎖定
- ❌ **參數驗證失敗**: 只在執行後回報，無預驗證
- ❌ **並發執行同節點**: 無鎖定機制

---

## 連線驗證分析

### 現有驗證機制
- ✅ **重複連線檢查**: `hasConnection()` (L499) 避免重複建立相同連線
- ✅ **單一 input 限制**: L503-L511 自動替換舊連線
- ✅ **型別匹配方法**: `NodeConnection.isPortTypeMatch()` (L78-L85) 存在但**未被使用**
- ✅ **循環偵測**: `DagEngine.analyze()` (L122-L124) 在執行時偵測

### 缺失的驗證
- ❌ **自環檢查**: `endConnectionDrag` 只檢查 `toNodeId != drag.fromNodeId` 但允許 A→A
- ❌ **型別匹配檢查**: `connect()` 未呼叫 `isPortTypeMatch()`
- ❌ **建立時循環預警**: 連線建立後才執行時偵測

### 建議修復位置
1. `canvas_controller.dart` L497: 在 `connect()` 開頭加入型別檢查
2. `canvas_controller.dart` L503: 加入自環檢查
3. `canvas_controller.dart` L578: 在 `endConnectionDrag` 觸發前呼叫 `dagEngine.validate()` 預警

---

## Port 拖曳連線型別檢查

### 現狀
- ✅ UI 層有顏色區分：`portDataTypeColor()` (`port_widget.dart` L60-L78)
- ✅ 拖曳過程中有高亮：`isConnectionTarget` 標誌
- ❌ **無型別檢查**: 拖曳到不同型別的 port 仍會高亮
- ❌ **無錯誤提示**: 建立不匹配連線無 UI 回饋

### 檢查在哪層做？
- **模型層**: `NodeConnection.isPortTypeMatch()` 已實作
- **UI 層**: 未使用，應在 `_checkPortHit()` 或 `endConnectionDrag()` 加入

### 建議修復
1. 在 `graph_canvas.dart` L328 `_checkPortHit()` 中加入型別檢查
2. 不匹配時設定 `activeConnectionTargetPort = null`，取消高亮
3. 建立連線時顯示 SnackBar 錯誤提示

---

## 節點參數編輯

### 編輯中執行
- ❌ **無互斥鎖**: 參數編輯時仍可點擊執行
- ❌ **無預驗證**: 執行前不檢查必要參數

### 執行中編輯
- ✅ **支援**: 編輯中執行會用最新參數
- ❌ **無警告**: 執行中編輯參數可能導致中途變更

### 參數驗證失敗回饋
- ✅ **執行後回報**: `_ParamRow` onSubmitted (L724) 有解析
- ❌ **無即時驗證**: JSON 參數錯誤無即時提示
- ❌ **無阻擋執行**: 必要參數為空仍可執行

### 建議修復
1. 在 `_ParamRow` 加入 `validator` 即時驗證
2. 在 `node_detail_panel.dart` L544 `onExecute` 前加入參數檢查

---

## 大型工作流效能熱點

### Rebuild 範圍
- ❌ **全量 rebuild**: `notifyListeners()` 觸發整個 GraphCanvas 重建
- ✅ **節點層優化**: `NodeWidget.didUpdateWidget` 有比較
- ❌ **連線重建**: 每次節點移動都重建所有連線

### 熱點位置
1. `graph_canvas.dart` L91-L108: `_onControllerChanged` 每次 notify 都重建
2. `node_widget.dart` L187-L196: `didUpdateWidget` 每次重測量
3. `graph_canvas.dart` L125-L159: `_visitPorts` 走訪整個 RenderObject 樹

### 建議優化
1. 使用 `ValueNotifier` 精確通知特定節點變化
2. 連線使用 `RepaintBoundary` 隔離重建
3. `_measureAndLogSize` 改為定期快取非每幀寫入

---

## 總結

### 嚴重度統計
- 🔴 P0（嚴重）: 3 項
- 🟡 P1（中等）: 5 項
- 🟢 P2（輕微）: 5 項

### 修復優先順序建議
1. **立即修復**: P0-1、P0-2（執行中防護、自環檢查）
2. **短期修復**: P1-4、P1-5（型別檢查、循環預警）
3. **中期優化**: P2-8、P2-12（效能優化）
4. **長期改進**: 其餘參數驗證、體驗優化

### 關鍵發現
1. **型別匹配機制存在但未使用**，這是架構不一致的典型問題
2. **循環偵測在執行層而非 UI 層**，導致用戶可能花時間建立無法執行的工作流
3. **執行狀態管理缺失**，無法追蹤節點是否正在執行
4. **效能優化有局部解（didUpdateWidget）但無全局解**，大型工作流會卡頓

---

**報告完畢**