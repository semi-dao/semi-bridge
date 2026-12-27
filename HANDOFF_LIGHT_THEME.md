# 橋樑計劃 — 淺色主題遷移 交接文件

> 最後更新：2026-07-20
> 狀態：dart analyze 0 errors ✅ · build 成功 ✅

---

## 已完成

### 第一階段：基礎設施
- `BridgeDSColors` ThemeExtension（暗色 + 淺色 token 值）— `lib/theme/bridge_design_system.dart`
- `AppThemeColors` ThemeExtension + `AppTheme.darkTheme` — `lib/theme/app_theme.dart`
- `ThemeController` 單例 — `lib/theme/theme_controller.dart`
- `app.dart` — `ValueListenableBuilder<ThemeMode>`，桌面 light → `BridgeDS.lightTheme`，dark → `BridgeDS.darkTheme`
- 切換按鈕（桌面 + 設定頁）

### 第二階段：全專案遷移
- 全專案 40+ 檔案，約 2000+ 處 `BridgeDS.xxx` static const → `BridgeDSColors.of(context).xxx` inline
- 動態 TextStyle getter（在 BridgeDSColors 上）
- QR code 固定白底、配對碼 explicit color
- 字顏色色階調深（textTertiary `#6A6B6D`、textMuted `#8A8B8D`、textQuaternary `#A0A1A3`）

### 畫布淺色模式
- 畫布底色 `canvas` token → 淺色 `#E8E9ED`（淺灰）
- 網格線 `borderStrong`（alpha 0.20），線寬 0.7，粗線 alpha 0.7
- vignette 用 `textPrimary` alpha 0.4（不再用 `BridgeDS.canvas` static const）
- 所有硬編碼 `#1A1A2E`、`#0D0D1A`、`#2A2A3A` 等深色已遷移

### 首頁圖卡
- `BridgeCard` hover 效果：移除陰影，改用 2px `accentPurple` 邊框
- 所有圖卡邊框統一紫色（非 hover alpha 0.3）

### 畫布視窗功能修復（2026-07-20，**使用者尚未確認**）
1. **聊天框拖曳分隔條** — `canvas_v2_workspace.dart` build Row 裡，Expanded(canvas) 和 SizedBox(chat) 之間加了 `GestureDetector` + `MouseRegion(resizeColumn)`
2. **執行按鈕** — `_buildStatusBar()` 加了「存檔」+「執行」按鈕。存檔 → `CanvasStore.saveCanvasToProject`；執行 → 先存檔再 `_executeWorkflow()` + `onExecutePlan` callback
3. **右側功能按鈕** — `bridge_desktop_screen.dart` 的 `CanvasToolbar` 補上 `onAddNode`、`onConnectMode`、`onAnnotation`、`onScreenshot`、`onImport`、`onExport` callback

---

## 待使用者確認（明天）
- [ ] 畫布視窗聊天框拖曳分隔條能否調整寬度
- [ ] 執行按鈕是否出現且能觸發工作流
- [ ] 右側功能按鈕（新增節點、連線、截圖等）是否有反應

---

## 已知剩餘工作
1. **353 行裸 `Color(0x...)`** 散在 53 個檔案 — 後續需逐一遷移到 token
2. **手機版頁面** 的 `AppTheme` static const 可能需類似遷移
3. **匯入/匯出功能** 目前只顯示「開發中」提示，尚未實作
4. **`_inputDecoration`** in `canvas_v2_workspace.dart` 仍是 static `Color(0xFF0D0D1A)`（static 無 context）— 需改為動態或傳入

---

## 關鍵檔案
| 檔案 | 角色 |
|------|------|
| `lib/theme/bridge_design_system.dart` | BridgeDSColors ThemeExtension + 動態 TextStyle getter + BridgeDS.lightTheme/darkTheme |
| `lib/theme/app_theme.dart` | 手機版主題 |
| `lib/theme/theme_controller.dart` | ThemeController 單例 |
| `lib/app.dart` | App 入口，主題切換邏輯 |
| `lib/screens/bridge_desktop_screen.dart` | 桌面主畫面，含切換按鈕、CanvasToolbar callback |
| `lib/widgets/bridge_desktop_widgets.dart` | BridgeCard（hover 紫色邊框） |
| `lib/widgets/canvas/v2/canvas_v2_workspace.dart` | 畫布工作區（拖曳條、存檔、執行、截圖） |
| `lib/widgets/canvas/v2/graph_canvas.dart` | 網格繪製（backgroundColor/gridColor 參數） |
| `lib/widgets/canvas/canvas_toolbar.dart` | 工具列按鈕 |
| `lib/widgets/canvas/canvas_status_bar.dart` | 舊版狀態列（含存檔/執行按鈕參考） |

---

## Build & 驗證指令
```bash
cd /Volumes/DATA/橋樑計劃/03-App-原始碼/bridge_app
dart analyze lib/ 2>&1 | grep 'error'
flutter build macos --debug 2>&1 | tail -2
open build/macos/Build/Products/Debug/bridge_app.app
```
