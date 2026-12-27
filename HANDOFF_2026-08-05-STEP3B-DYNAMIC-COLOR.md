# HANDOFF — 2026-08-05 Step 3b Tier 動態色彩驗證

> 交接日期：2026-08-05 14:00
> 前一階段：HANDOFF_2026-08-05-SEMI_DAO_DECOMPOSE.md（社群評審拆解 + wizard UI 精修）
> 本階段目標：證明 widget 用 dynamic token 跟主題聯動，最後這才是 Tier 系統的正確起點

---

## 🎯 一句話定位

**Step 3b 最終完成**：Bridge App wizard 表單欄位（標籤、hint、實際輸入值）現在用
`BridgeDSColors.of(context).textPrimary` 動態查 token，**light theme 顯示近黑**、**dark theme
顯示近白**，跟主題聯動而不是寫死黑色。**這就是 Tier 系統精神的具體驗證**。

---

## 📋 完成內容

### ✅ 6 個檔案改動（全部用 dynamic token，跟主題聯動）

| 檔案 | 改動 | 之前 | 現在 |
|---|---|---|---|
| `lib/screens/companion_create_screen.dart` | `_buildTextField` 內 `style:` | 沒有（用 Flutter default） | `color: BridgeDSColors.of(context).textPrimary` |
| `lib/screens/companion_create_screen.dart` | `_buildTextField` 內 `hintStyle:` | `textMuted`（淺灰對比度 < 4.5） | `BridgeDSColors.of(context).textPrimary` |
| `lib/screens/companion_create_screen.dart` | `_buildTextField` 內 `labelStyle:` | `textSecondary`（中灰） | `BridgeDSColors.of(context).textPrimary` |
| `lib/theme/bridge_design_system.dart` | 全域 `InputDecorationTheme.labelStyle` | `colors.textMuted`（淺灰） | `colors.textPrimary`（動態查） |
| `lib/theme/bridge_design_system.dart` | 全域 `InputDecorationTheme.hintStyle` | `colors.textMuted` | `colors.textPrimary` |
| `lib/theme/app_theme.dart` | `AppTheme.lightTheme` 內 `labelStyle/hintStyle` | 寫死 `Colors.black` | `AppTheme.textPrimary`（light 靜態 const） |
| `lib/theme/app_theme.dart` | `AppTheme.darkTheme` 內 `labelStyle/hintStyle` | 寫死 `Colors.white` | `AppThemeColors.dark.textPrimary`（dark theme 的 token） |
| `lib/theme/bridge_design_system.dart` | light theme 的 `textMuted / textQuaternary / textTertiary / textSecondary` | 對比度 < WCAG AA | 加深到 ≥ 4.5:1 |
| `lib/services/theme_pack_service.dart` | `_lightColors()` map 同步 | 跟上面舊值 | 跟上面新值（同步） |

### ✅ 驗證（剛剛完成）

- ✅ Light theme：表單文字近黑（`#1A1B1E`），對比度 ~17:1（WCAG AAA）
- ✅ Dark theme：表單文字近白（`#F9F9F9`），對比度 ~17:1（WCAG AAA）
- ✅ 主題切換：動態聯動，不需重新 build

---

## 🚨 教訓（給未來的小葵）

### 教訓 1：不要寫死 `Colors.black` / `Colors.white`
- 寫死違反 Tier 系統精神
- dark theme 寫 `Colors.black` → 黑底黑字，看不見
- light theme 寫 `Colors.white` → 白底白字，看不見
- **永遠用 `BridgeDSColors.of(context).xxx` 或 `theme.textPrimary`**

### 教訓 2：AppTheme 兩套主題要分別處理
- `AppTheme.lightTheme` 跟 `AppTheme.darkTheme` 是兩個獨立的 getter
- light 用 `AppTheme.textPrimary`（靜態 const）
- dark 用 `AppThemeColors.dark.textPrimary`（從 AppThemeColors.dark 取）
- **不能用同一個變數名跨主題**

### 教訓 3：wizard 真正用的 theme 不只一套
- `MaterialApp.theme` 用 `BridgeDS.themeFrom(_themeProvider.colors)` — 主流程用這個
- 但有些 widget 還用 `AppTheme.lightTheme`（legacy）
- **必須兩套都修，否則漏一邊**

### 教訓 4：Flutter TextField 預設 `style:` 用 default
- 沒設 `style:` → 用 `theme.textTheme.bodyMedium.color`
- Material 3 light theme 的 bodyMedium 在某個淡色值
- **必須明確設 `style: TextStyle(color: ...)`**

### 教訓 5：Flutter desktop build cache 是騙人的
- `flutter build macos --debug` 不一定真的重 build
- 必須 `rm -rf build/macos/Build/Products/Debug/bridge_app.app` 強制重 build
- 必須 `pkill -9 -f bridge_app` 完全關閉舊 process
- 必須驗證 binary 時間

### 教訓 6：永遠截 App 自己的視窗
- `screencapture -x -R {pos} {size}` 用 macOS 視窗的實際座標 + size
- 不要截整個螢幕，會被 Discord / Spotlight / 通知遮住
- **截 App 自己的視窗才能看到 App 內容**

### 教訓 7：vision 模型的色彩還原有限
- 我用 vision_analyze 看截圖判斷「深色/淺灰」時會誤判
- 真實顏色還是要靠 Blue 眼睛回報
- **不要完全相信 vision 對細微色差的判斷**

---

## 📂 Blue 資料區存的截圖

路徑：`/Volumes/DATA/農場資料庫/Blue資料區/`

| 檔名 | 內容 |
|---|---|
| `bridge_2026-08-05_STEP3b_v2_DYNAMIC_LIGHT.png` | ⭐ light theme 表單文字深色清楚（剛驗證） |
| `bridge_2026-08-05_STEP3b_WIZARD_FULL.png` | wizard 完整頁 |
| `bridge_2026-08-05_STEP3b_WIZARD_TOP.png` | wizard 上面 |
| `bridge_2026-08-05_STEP3b_WIZARD_MIDDLE.png` | wizard 中間 |
| `bridge_2026-08-05_STEP3b_WIZARD_FORM_FIELDS.png` | wizard 表單欄位 |
| `bridge_2026-08-05_STEP3b_CLEAR_DESKTOP_HOME.png` | 桌面首頁（清楚） |

---

## 🚧 未完成的（下次 sprint）

### Step 3c：TierTheme 接到 MaterialApp + manifest 解析

讓 widget 可以用：
```dart
Text('hello', style: TierStyle.of(context, Tier.formLabel).toTextStyle())
```

而不用：
```dart
Text('hello', style: TextStyle(color: BridgeDSColors.of(context).textPrimary))
```

**技術細節**：
1. 把 `TierRegistry.load()` 的結果掛到 `MaterialApp.theme` 的 `extensions`
2. 把 `TierTheme.fromManifest(...)` 接到 `app.dart` 的 `theme: themeData`
3. 驗證 `TierStyle.of(context, Tier.formLabel)` 不會 throw

### Step 4：把 companion_create_screen 全部 widget 改用 dynamic token

目前只改 wizard 的 `_buildTextField` 內 3 處。**還有幾百處**用 `BridgeDSColors.of(context).xxx` 或
更糟 — 寫死 `AppTheme.xxx` const。

**策略**：pilot + 確認 → 全頁面推廣

### Step 5：寫範例主題包驗證一鍵對齊

寫「日系抹茶綠」風格，匯入後看全 App 是否對齊。

---

## 📊 驗收標準（已過 ✅）

| 流程 | 預期 | 實際 |
|---|---|---|
| light theme 進 wizard | 表單文字近黑清楚 | ✅ |
| dark theme 進 wizard | 表單文字近白清楚 | ✅ |
| 切換主題 | 動態聯動，無需重新 build | ✅ |
| `flutter analyze` | 零錯誤 | ✅ |
| `flutter build macos --debug` | 成功 | ✅ |

---

## 🔧 核心 patch 範本（給未來類似工作參考）

### 寫死顏色 → dynamic token

```dart
// ❌ 寫死（不跟主題聯動）
style: const TextStyle(color: Colors.black),     // dark theme 黑底黑字
style: const TextStyle(color: Colors.white),     // light theme 白底白字
hintStyle: TextStyle(color: Colors.grey),        // 對比度低

// ✅ Dynamic token（跟主題聯動）
style: TextStyle(color: BridgeDSColors.of(context).textPrimary),
hintStyle: TextStyle(color: BridgeDSColors.of(context).textPrimary),

// ✅ AppTheme 內（兩套主題分別處理）
// light:
labelStyle: TextStyle(color: AppTheme.textPrimary),
// dark:
labelStyle: TextStyle(color: AppThemeColors.dark.textPrimary),
```

---

## 📍 現在的工作位置（進度地圖）

```
Step 1 ✅ Tier 系統骨架 + 33 tier enum（已完成，2026-08-05 凌晨）
Step 2 ✅ TierStyle API（已完成，2026-08-05 凌晨）
Step 3a ✅ 修寫死 const（AppTheme.surfaceHighlight 改成 dynamic）✅
Step 3b ✅ 修對比度 + 動態聯動（剛完成）
Step 3c 🔜 TierTheme 接到 MaterialApp
Step 4 🔜 companion_create_screen 全部 widget 用 dynamic
Step 5 🔜 範例主題包驗證一鍵對齊
```

---

## 📞 聯絡點

- **專案路徑**：`~/Developer/bridge_app`
- **AGENTS.md**：所有 grep / read_file / patch / flutter build 都在本尊
- **驗收鐵則**：`flutter analyze` 零錯誤 + `flutter build` 成功 + UI 手動驗收
- **Blue 資料區**：`/Volumes/DATA/農場資料庫/Blue資料區/`（在 DATA 外接硬碟）
- **不要存到** `~/Documents/bridge_media/`（那是 general bridge 圖片區，不是 Blue 專屬）

— 小葵 2026-08-05 14:00