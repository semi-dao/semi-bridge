# SOGO：淺色模式設計工作交接

> 交接日期：2026-07-20
> 交接人：小葵
> 接手：新 session（設計淺色模式）

---

## 目標

在 App 最左上角加一個深色/淺色模式切換按鈕，讓使用者可以切換。

## 現狀盤點

### 主題系統架構

```
app.dart L270:
  theme: _isDesktopPlatform ? BridgeDS.darkTheme : AppTheme.lightTheme
```

- **桌面版**用 `BridgeDS.darkTheme`（暗色，在 `bridge_design_system.dart` L367）
- **手機版**用 `AppTheme.lightTheme`（淺色，在 `app_theme.dart` L94）
- 兩套系統獨立，沒有切換機制

### 兩套設計系統

| | BridgeDS (桌面暗色) | AppTheme (手機淺色) |
|---|---|---|
| 檔案 | `lib/theme/bridge_design_system.dart` (471行) | `lib/theme/app_theme.dart` (196行) |
| canvas 底色 | `#07080A` (近黑藍) | `#FFFFFF` (白) |
| surface | `#101111` | `#F8F9FA` |
| textPrimary | `#F9F9F9` | `#1A1A2E` |
| accent | `#55B3FF` (藍) | `#2A9D8F` (藍綠) |
| 圓角 | roundSharp=0 ~ roundPill=50 | radiusSmall=8 ~ radiusXL=24 |
| 間距 | spaceSM=8 ~ spaceXXL=48 | spacingXS=4 ~ spacingXL=32 |
| 字體 | Geist Mono + Inter | BridgeCJK |

### 硬編碼顏色分佈

| 類型 | 引用次數 | 說明 |
|---|---|---|
| `AppTheme.xxx` | 1,527 次 | 手機版頁面大量使用 |
| `BridgeDS.xxx` | 2,015 次 | 桌面版頁面大量使用 |
| 直接寫 `Color(0x...)` | 353 行 / 53 個檔案 | 未走任何 token |

### 硬編碼顏色最多的檔案 (前 10)

1. `canvas_v2_workspace.dart` — 33 處
2. `bridge_design_system.dart` — 49 處 (token 定義本身)
3. `app_theme.dart` — 22 處 (token 定義本身)
4. `blind_box_screen.dart` — 24 處
5. `entity_graph/open_canvas_node.dart` — 23 處
6. `canvas_doodle_layer.dart` — 17 處
7. `brain_canvas.dart` — 16 處
8. `bridge_desktop_screen.dart` — 11 處
9. `file_export_panel.dart` — 11 處
10. `companion_art.dart` — 10 處

### BridgeDS token 結構（完整）

```
BridgeDS (lib/theme/bridge_design_system.dart)
├── Canvas & Surface
│   ├── canvas          #07080A
│   ├── surface         #101111
│   ├── surfaceElevated #1B1C1E
│   └── surfaceHover    #252829
├── 文字層級
│   ├── textPrimary     #F9F9F9
│   ├── textSecondary   #CECECE
│   ├── textTertiary    #9C9C9D
│   ├── textMuted       #6A6B6C
│   └── textQuaternary  #434345
├── 互動色
│   ├── accentRed       #FF6363
│   ├── accentBlue      #55B3FF
│   ├── accentGreen     #5FC992
│   ├── accentYellow    #FFBC33
│   ├── accentPurple    #533AFD
│   ├── accentNavy      #061B31
│   ├── accentMagenta   #F96BEE
│   ├── accentRuby      #EA2261
│   └── accentMiro      #5B76FE
├── 透明度疊層 (border/glass)
│   ├── borderSubtle    rgba(255,255,255,0.06)
│   ├── borderDefault   rgba(255,255,255,0.10)
│   ├── borderStrong    rgba(255,255,255,0.20)
│   ├── surfaceGlass    rgba(255,255,255,0.05)
│   └── surfaceGlassHover rgba(255,255,255,0.08)
├── 大腦粒子色
│   ├── particle1~4 + particleGlow
├── 狀態標籤底色/前景
│   ├── tagSuccess/Error/Info/Brain/Warn × Bg/Fg
├── Typography (Geist Mono + Inter)
│   ├── display ~ code (12 層級)
│   └── 字體 fallback list
├── Rounding (8 階)
├── Spacing (5 階, 8px 基準)
├── Shadows (ringShadow, level1, floating, dataElevated, glowPurple, glowBlue)
├── Motion (4 curves + 4 durations)
└── darkTheme (ThemeData, L367)
```

## 設計方向

### 方案：BridgeDS 雙模式 + 切換按鈕

**核心原則**：
- BridgeDS 是桌面版唯一 token 來源（`bridge_design_system.dart` L6 原文）
- 不要合併 AppTheme 和 BridgeDS——手機版未來再統一
- 淺色 token 值要設計得跟暗色一樣有層級感，不是簡單反轉

### 實作步驟

#### Step 1: BridgeDS 加淺色 token

在 `bridge_design_system.dart` 裡加淺色對應值。兩種做法：

**做法 A（推薦）**：把 `static const` 改成 getter，依據 `Brightness` 返回不同值
```dart
// 舊
static const Color canvas = Color(0xFF07080A);
// 新
static Color canvas(BuildContext context) =>
  Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFF07080A)  // dark
    : const Color(0xFFFAFBFC); // light
```
問題：要改 2,015 處引用從 `BridgeDS.canvas` → `BridgeDS.canvas(context)`

**做法 B（更實際）**：用 ThemeExtension
```dart
class BridgeDSLight extends ThemeExtension<BridgeDSLight> {
  final Color canvas = Color(0xFFFAFBFC);
  final Color surface = Color(0xFFFFFFFF);
  // ...
}
```
在 `darkTheme` 和新的 `lightTheme` 裡掛 extension，引用處改用 `BridgeDS.of(context).canvas`

**做法 C（最實際）**：直接加 `static const` 淺色值
```dart
// 暗色（現有）
static const Color canvas = Color(0xFF07080A);
// 淺色（新增）
static const Color canvasLight = Color(0xFFFAFBFC);
```
然後用一個 helper 或 widget 依模式選擇。改動最小但不如 A/B 優雅。

**Blue 可能有意見——建議在新 session 第一步就問他選哪個做法。**

#### Step 2: 加切換按鈕

在 `bridge_desktop_screen.dart` 最左上角加一個 IconButton（太陽/月亮 icon），點擊切換 `ThemeMode`。

需要：
- 用 `ValueNotifier<ThemeMode>` 或在 ChatController 裡加一個 `themeMode` 狀態
- 持久化到 SharedPreferences
- `app.dart` L270 改成 `theme: themeMode == ThemeMode.dark ? BridgeDS.darkTheme : BridgeDS.lightTheme`

#### Step 3: 53 個檔案 353 行硬編碼 token 化

用 `dart analyze` + grep 找出所有 `Color(0x...)` 和 `Colors.xxx`，逐一替換成 `BridgeDS.xxx`。

優先順序：先改桌面版主畫面（`bridge_desktop_screen.dart`、`canvas_v2_workspace.dart`），再改其他。

#### Step 4: 淺色 token 值設計

需要為每個暗色 token 設計對應的淺色值。參考方向：
- canvas: `#07080A` → `#FAFBFC` (近白帶微藍)
- surface: `#101111` → `#FFFFFF`
- surfaceElevated: `#1B1C1E` → `#F4F5F6`
- textPrimary: `#F9F9F9` → `#1A1B1E`
- textSecondary: `#CECECE` → `#4A4B4D`
- borderSubtle: rgba(255,255,255,0.06) → rgba(0,0,0,0.06)
- accentBlue: `#55B3FF` → `#0066CC` (淺色模式要更飽和)
- 互動色在淺色模式下要更深更飽和（暗色模式用淺色，淺色模式用深色）

**陰影**：淺色模式陰影要更輕更柔，暗色模式的雙環陰影在白底上會太重。

## 注意事項

1. **不要動 AppTheme**——手機版淺色系統獨立，未來再統一
2. **先問 Blue 選哪種做法**（A/B/C）再動手
3. **硬編碼 token 化是大工程**——353 行要逐一改，建議用 subagent 並行處理
4. **DESIGN.md 是設計正本**——`bridge_design_system.dart` L3 引用 `bridge_app/DESIGN.md`，改 token 值時要同步更新
5. **小橋的 system prompt 規則 16 有自維修鐵律**——如果讓小橋幫忙改，它會自動跑 dart analyze 驗證

## 相關檔案

- `lib/theme/bridge_design_system.dart` — BridgeDS token 定義 (471行)
- `lib/theme/app_theme.dart` — AppTheme 手機版 (196行)
- `lib/app.dart` — 主題掛載點 (L270)
- `lib/screens/bridge_desktop_screen.dart` — 桌面主畫面 (切換按鈕放這裡)
- `DESIGN.md` — 設計正本

## 今天完成的修復（15 commits）

`033d1d0 → c89bda6`：
1. 反問三層（IntentSpine vagueAesthetic + prompt 指引 + 客製化模板）
2. 渲染感應器（[AgentReply] + /get_latest_messages，AgentLoop 回覆路徑也通知）
3. 截圖範圍 = 整個 Row
4. 交替循環防護（_detectRepeatingPattern，isAlternating 過濾）
5. Retry + jittered backoff（移植 Hermes retry_utils.py）
6. 記憶自動注入（BrainContainerService.getFormattedContext）
7. 幻覺防護（system prompt 規則 17）
8. TCC 螢幕錄製權限彈窗停用
9. canvas_screenshot 追蹤（門檻 2）
10. Vision timeout 不重試 + 懲罰性計數
11. get_latest_messages 修復（AgentLoop 回覆路徑通知）

剩餘待修：fallback chain、bridgeAction 分支刪除
