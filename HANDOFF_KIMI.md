# 橋樑 App 交接文件 — 2026-07-21

## 📋 本次 Session 完成項目

### 1. 模型下載修復（✅ E2E 驗收通過 2026-07-21 17:32）
| 項目 | 狀態 | 說明 |
|------|------|------|
| curl 方式失敗分析 | ✅ 完成 | 沙盒內 curl 寫入 orphan inode，檔案看不見 |
| URLSession 重寫 | ✅ 完成 | 取代 curl，解決沙盒問題 |
| Delegate 檔案移動修復 | ✅ 完成 | `didFinishDownloadingTo` 直接移到目標位置 |
| 進度條顯示修復 | ✅ 完成 | 單位錯誤（0-1 vs 0-100）+ 被 `advanceLocalRuntimeDownloadIfNeeded` 覆蓋 |
| `persistLocalRuntimeState()` 缺失 | ✅ 完成 | `downloadModel` case 加入，Flutter 能讀到最新狀態 |
| Bug #16 onComplete 殘留搬移 | ✅ 完成 | 舊碼先刪 .part 再搬 .part→.part 自踩，98.7% 翻車；已刪殘留段+小重寫職責地圖 |
| **E2E 驗收** | ✅ **通過** | 實際下載 2.52GB 成功、進度單調顯示、落 installed、重開仍 installed |

> 驗收全紀錄 + 教練傳承：`/Volumes/DATA/橋樑計劃/09-Agent交接文件/coaching-e2e-model-download-verification-2026-07-21.md`
> **下條線待修**：llama-server 被 quarantine 擋啟動（「啟動 server 失敗」紅字），解法：解壓後清 xattr。

### 2. 暫存檔清理機制
| 項目 | 狀態 | 說明 |
|------|------|------|
| 手動清理 3.6GB | ✅ 完成 | 刪除 `*.download`、`CFNetworkDownload_*.tmp` |
| App 啟動自動清理 | ✅ 完成 | `cleanupOldTemporaryFiles()`，超過 1 小時刪除 |
| 下載失敗自動清理 | ✅ 完成 | `cleanupFailedDownloadTempFiles()`，立即刪除 |

### 3. Build 狀態
- **最後 Build**：✅ 成功（`flutter build macos --debug`）
- **App 位置**：`build/macos/Build/Products/Debug/bridge_app.app`

---

## 🔴 待解決問題

### 1. 模型下載尚未驗證成功
- 已修復多個 bug，但**尚未實際完成一次成功下載**
- 需要 Blue 手動測試：點「重新下載模型」，觀察是否：
  - 進度條持續顯示（不消失）
  - 百分比即時更新
  - 完成後變成「已安裝，可以啟動」

### 2. 進度條「兩秒後消失」問題
- **已修復**：`advanceLocalRuntimeDownloadIfNeeded()` 不再覆蓋 `progress`
- **待驗證**：需要實際測試確認修復有效

---

## 📁 關鍵檔案位置

| 檔案 | 說明 |
|------|------|
| `/Volumes/DATA/橋樑計劃/03-App-原始碼/bridge_app/macos/Runner/MainFlutterWindow.swift` | 主要修改檔案 |
| `.../LocalRuntime/runtime-state.json` | 當前狀態（下載中/失敗/已安裝） |
| `.../LocalRuntime/models/qwen3.5-4b-q4/` | 模型目標目錄（目前為空） |
| `.../bridgeApp/Data/tmp/` | URLSession 暫存區（已清理） |

---

## 🔧 目前代碼狀態

### MainFlutterWindow.swift 新增功能

1. **URLSession 下載**（取代 curl）
   - `startLocalModelDownload(task:)` — 使用 `URLSessionDownloadTask`
   - `LocalModelDownloadDelegate` — 處理進度、完成、錯誤

2. **自動清理機制**
   - `cleanupOldTemporaryFiles()` — App 啟動時清理 >1 小時暫存
   - `cleanupFailedDownloadTempFiles(taskPath:)` — 下載失敗時立即清理

3. **修復的 Bug**
   - `downloadModel` case 加 `persistLocalRuntimeState()`
   - `advanceLocalRuntimeDownloadIfNeeded()` 不再覆蓋 `progress`
   - Delegate 加 `targetPath`，直接移動到最終位置

---

## 🎯 下一步建議（新 Session）

### 立即測試
```bash
# 1. 開啟 App
open /Volumes/DATA/橋樑計劃/03-App-原始碼/bridge_app/build/macos/Build/Products/Debug/bridge_app.app

# 2. 導航到模型頁面
curl -s -X POST http://localhost:8420/navigate -H "Content-Type: application/json" -d '{"target": "system", "sub": "model"}'

# 3. Blue 手動點「重新下載模型」，觀察：
#    - 進度條是否持續顯示
#    - 百分比是否更新
#    - 是否成功完成
```

### 如果下載成功
- 更新 HANDOFF_KIMI.md
- 測試「啟動」按鈕，確認模型能正常載入

### 如果下載失敗
- 檢查 `runtime-state.json` 的 `detail` 欄位
- 檢查 `tasks/qwen3.5-4b-q4.download.json` 的錯誤訊息
- 檢查 Console.app 的 `[LocalModelDownloadDelegate]` 日誌

---

## ⚠️ 已知限制

1. **Flutter UI 更新**：透過 method channel 輪詢，有 3 秒延遲
2. **程式化點擊不穩**：需要 Blue 手動操作按鈕
3. **沙盒限制**：某些檔案操作受限，需用 URLSession 取代 curl

---

## 📊 本次 Session 統計

- **修復 Bug 數**：5 個
- **新增功能**：2 個（自動清理 ×2）
- **刪除暫存**：3.6GB
- **Build 次數**：3 次（最後成功）

---

*交接完成，新 Session 可從「下一步建議」開始*
