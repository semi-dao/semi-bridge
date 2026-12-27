# HANDOFF — 引擎啟動線（Quarantine Gate）驗證

> 交接日期：2026-07-21
> 前一個 session 的 context 已 compact；本檔為唯一權威交接來源。
> 任務：驗證方案 B（沙盒內 xattr 清除 + exit code 驗證）是否可行。

---

## 〇、一句話定位

llama-server binary 存在且可用，但帶 `com.apple.quarantine` xattr 被 Gatekeeper 擋下；App 嘗試用 `xattr -cr` 清除但不檢查 exit code，可能靜默失敗。要驗證沙盒內能否真正清除 quarantine。

---

## 一、背景

bridge_app 是 macOS Flutter 沙盒 App，本地 LLM 功能分兩條線：
1. **模型下載線** ✅ 已完成（Bug #12–#16 全修復，E2E 全綠，2026-07-21 17:32）
2. **引擎啟動線** ← 你在這裡

模型下載線的成果：Qwen3.5-4B Q4（2.52GB）已安裝到 `$LRT/models/`，state `phase=installed`。但點「啟動本地 server」時失敗。

---

## 二、根因與完整證據鏈

### 核心問題
llama-server binary 在沙盒容器內，帶 `com.apple.quarantine` xattr，Gatekeeper 擋執行。

### 證據（全部已驗證，非推測）

| # | 證據 | 驗證方式 |
|---|------|----------|
| 1 | llama-server 檔案存在 | `stat` 確認：Mach-O arm64, birth `Jul 21 17:22:06 2026` |
| 2 | 帶 quarantine xattr | `xattr` 確認：`com.apple.quarantine: 0086;6a5f471c;bridge_app;` + `com.apple.provenance` |
| 3 | 手動清除後可執行 | `xattr -cr` → `llama-server --version` → `version: 10069 (178a6c449)` exit 0 ✅ |
| 4 | App 重開後 quarantine 回來 | 清完重開 App，xattr 又帶 `com.apple.quarantine` |
| 5 | 不是重裝導致 | birth time `17:22:06`（原始解壓時間），非 App 重開後新建 |
| 6 | 系統運行期間重新標記 | quarantine 時間戳 `6a5f471c` → `2026-07-21 18:17:00`（App 運行期間） |
| 7 | 連 App 自己寫的檔案都帶 | `runtime-state.json`、`manifest.json` 也帶 quarantine + provenance — macOS 26 系統級自動標記 |
| 8 | App 內建清除不檢查 exit code | `removeQuarantineFromBin` 跑 `/usr/bin/xattr -cr` 但無 exit code 檢查 |
| 9 | 錯誤訊息謊報 | state 顯示「The file "llama-server" doesn't exist.」— 檔案存在，是 Gatekeeper 擋執行 |

### 關鍵路徑
```
$LRT = ~/Library/Containers/farm.semiwasabi.bridgeApp/Data/Library/Application Support/Bridge/LocalRuntime/

llama-server:  $LRT/runtime/bin/llama-server
模型:          $LRT/models/qwen3.5-4b-q4/*.gguf (2,707,513,696 bytes)
state:         $LRT/runtime-state.json
```

---

## 三、三方案與目前選擇

| 方案 | 內容 | 優點 | 缺點 | 狀態 |
|------|------|------|------|------|
| A | 關沙盒 entitlement | 最省事 | 產品級決定，失去沙盒隔離 | 備選 |
| **B** | 沙盒內 `xattr -cr` + exit code 驗證 | 保持沙盒 | 可能被硬擋 | **← 要驗證** |
| C | llama-server 隨 App 打包簽名 | 一勞永逸 | 失去 runtime 自動更新 | 備選 |

---

## 四、方案 B 驗證步驟（你的任務）

> 原則：先驗證可行性，不從改 code 開始。驗證失敗才修。

### Step 1：確認環境狀態
```bash
# 確認 llama-server 仍帶 quarantine
LRT="$HOME/Library/Containers/farm.semiwasabi.bridgeApp/Data/Library/Application Support/Bridge/LocalRuntime"
xattr "$LRT/runtime/bin/llama-server"

# 確認 App 是否在跑
pgrep -fl bridge_app
```

### Step 2：在沙盒容器內模擬 App 的 xattr 清除
```bash
# 關鍵問題：沙盒 App 的 xattr -cr 是否被系統擋？
# 方法 A：直接從終端機跑（終端機不在沙盒內，會成功——但這不能證明 App 內能成功）
xattr -cr "$LRT/runtime/bin/" && echo "exit: $?"

# 方法 B（更重要）：看 App 內 removeQuarantineFromBin 的實際行為
# 需要讀碼確認它怎麼呼叫 xattr，然後在 App 運行時加 log 或用其他方式觀察
```

### Step 3：讀 removeQuarantineFromBin 源碼
```bash
# 在 MainFlutterWindow.swift 裡找 removeQuarantineFromBin
grep -n "removeQuarantineFromBin\|xattr" macos/Runner/MainFlutterWindow.swift
```
重點看：
- 它用 `Process()` 還是 `FileManager`？
- 有沒有檢查 `terminationStatus` / exit code？
- 失敗時有沒有 fallback 或 log？

### Step 4：驗證沙盒是否硬擋 xattr 修改
這是方案 B 的核心 gate。有幾種驗證方式：
1. **在 App 內加臨時 log**：讓 `removeQuarantineFromBin` 印出 exit code 和 stderr
2. **用 sandbox-exec 模擬**：`sandbox-exec -p '(version 1)(allow default)'` 跑 xattr 看有沒有差
3. **查 Apple 文件**：沙盒 App 是否有 `com.apple.security.files.user-selected.read-write` 以外的 xattr 修改權限

### Step 5：判定
- **如果沙盒內 xattr -cr 成功**（exit 0 且 quarantine 真的消失）→ 方案 B 可行，修 `removeQuarantineFromBin` 加 exit code 檢查 + 重試
- **如果沙盒內 xattr -cr 失敗**（exit ≠ 0 或 quarantine 還在）→ 方案 B 不可行，回報 Blue 走 A 或 C

---

## 五、如果方案 B 可行，修復方向

```
removeQuarantineFromBin 需要改的點（暫定，驗證後才動）：
1. 檢查 Process.terminationStatus == 0
2. 失敗時 log stderr（不是 silently 吞掉）
3. 清完後驗證 xattr 真的消失（二次確認）
4. 如果系統重新標記（證據 #4 #6），可能需要在啟動 server 前每次清
```

---

## 六、關鍵檔案

| 檔案 | 用途 |
|------|------|
| `macos/Runner/MainFlutterWindow.swift` | 核心原生層；`removeQuarantineFromBin`、`startLocalRuntimeDownload`、引擎啟動邏輯都在這 |
| `lib/services/local_model_catalog_service.dart` | 模型目錄（Qwen3.5-4B / Gemma 4 E4B / Llama 3.2 3B） |
| `lib/widgets/local_llm_runtime_card.dart` | UI 卡；primaryAction → applyLocalRuntime → MethodChannel |
| `HANDOFF_KIMI.md` | 模型下載線交接（已完成 ✅） |
| `~/Library/Containers/farm.semiwasabi.bridgeApp/Data/.../LocalRuntime/` | 沙盒容器內的 runtime/models/state |

---

## 七、操作環境

```
工作目錄:  /Volumes/DATA/橋樑計劃/03-App-原始碼/bridge_app
MCP:       http://localhost:8420 (/get_app_state, /navigate)
build:     flutter build macos --debug
觸發按鈕:  AppleScript — tell process "bridge_app" to set frontmost to true; key code 48 (Tab)
截圖(教練): screencapture -l $WID（找 WID: CGWindowListCopyWindowInfo, owner 含 "bridge"）
截圖(小橋): 只能用 FlutterSelfCaptureExecutor（APP 自拍），禁止 screencapture
```

---

## 八、注意事項與禁忌

1. **禁止用 curl 下載模型**（Bug #12 root cause）——已改 URLSessionDownloadTask。
2. **state JSON 是真相來源**——vision 輔助模型會幻覺，按鈕文字等一律 grep / state JSON 交叉驗證。
3. **錯誤訊息會謊報**——「doesn't exist」實為 Gatekeeper 擋，檔案是真的存在。
4. **quarantine 清了會回來**——macOS 26 系統級自動標記，不是 App 重裝。
5. **先載 skill**：`bridge-native-agent-maintenance`（16 bug 修復紀錄）。
6. **GLM-5.2 是 reasoning model**——max_tokens 太小會被 reasoning 吃光導致 content 空。Hermes 端正常對話不成問題。
7. **`replace_all=true` 是雙面刃**——曾導致傳承文件 5 處匹配全被替換。
8. **破壞性操作前先備份**——刪 state 前先 cp 到 /tmp/。

---

## 九、已完成的工作（不用重做）

- ✅ 模型下載線 Bug #12–#16 全修復
- ✅ 模型下載 E2E 兩輪驗證（第二輪全綠）
- ✅ Qwen3.5-4B Q4 模型已安裝（2.52GB, phase=installed）
- ✅ 重開 App 持久性驗證通過
- ✅ 傳承文件完成：`/Volumes/DATA/橋樑計劃/09-Agent交接文件/coaching-e2e-model-download-verification-2026-07-21.md`
- ✅ skill `bridge-native-agent-maintenance` 已更新至 16 bug
- ✅ Hermes 模型已切換 GLM-5.2（zai-coding provider）
- ✅ quarantine 根因調查完成（證據鏈見上）

---

## 十、完成定義

1. 方案 B 可行性判定（可行 / 不可行），附實際 exit code 證據
2. 若可行：`removeQuarantineFromBin` 修復 + App 內啟動 llama-server 成功
3. 若不可行：回報證據，讓 Blue 拍板走 A 或 C
