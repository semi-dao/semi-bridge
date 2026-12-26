# Bridge App 設計改善計畫
## 小葵校閱版 — 2026-07-18

---

## 一、審計範圍

| 頁面 | 程式碼行數 | 審計結果 |
|------|-----------|---------|
| TopBar（頂部導航列） | L1538-1642 | B+ |
| Home Page（首頁 dashboard） | L1648-1852 | B |
| Companion Hall（夥伴館） | L1858-2022 | B+ |
| Welcome Screen（歡迎設定頁） | 799 行 | A- |
| Summon Screen（召喚頁） | 3778 行 | B- |

**總計發現問題：35 項**（4 Critical / 12 Major / 19 Minor）

---

## 二、問題分類與優先級

### 🔴 P0 — Critical（影響一致性，必須修）

| # | 問題 | 位置 | 現狀 | 改善方案 |
|---|------|------|------|---------|
| 1 | 字體階層被破壞 | 全 App 多處 | headingM(24) 被覆寫為 22、18；caption(14) 被覆寫為 13、12、11 | 新增 `BridgeDS.headingXS = 18px w500` + `BridgeDS.badge = 11px`；移除所有 fontSize 覆寫 |
| 2 | 8pt 網格違規 | 全 App | SizedBox(4), (6), (10), (12), (13) 散佈各處 | 統一改用 BridgeDS.spaceSM(8) / spaceMD(16) / spaceLG(24) |
| 3 | 召喚頁響應式寬度計算脆弱 | summon L1081, L1763, L1837 | `width: (MediaQuery * 0.4 - 80) / 2` 魔術數字 | 改用 LayoutBuilder + 語意化計算 |
| 4 | 召喚頁 hardcoded Colors | summon L622-660, L570-575, L816, L861-864, L1181-1254 | `Colors.white` / `Colors.black` / `Colors.orange` 直接寫死，繞過 BridgeDS | 全部改用 BridgeDS token（textPrimary / canvas / accentOrange） |

### 🟡 P1 — Major（影響美感與可用性）

| # | 問題 | 位置 | 現狀 | 改善方案 |
|---|------|------|------|---------|
| 4 | Icon 容器尺寸不一致 | summon L1629/1792/1877 | 36px, 38px, 48px 混用 | 新增 `BridgeDS.iconContainerSM=32 / MD=40 / LG=48` token |
| 5 | Icon 尺寸非標準 | summon L1637, topbar L1570 | size: 19, 22 等非標準值 | 統一 16/20/24 三階 |
| 6 | 按鈕高度不一致 | welcome vs summon | welcome 無指定高度，summon 48px | 全 App 統一 `minimumSize: Size.fromHeight(48)` |
| 7 | 召喚頁表單間距過鬆 | summon L456-503 | spaceXL(32) 在 section 之間太散 | section 間改 spaceLG(24)，欄位間 spaceMD(16) |
| 8 | 進度條非 8pt + 語意錯誤 | summon L1059, L2042 | minHeight: 6, bg 用 borderSubtle | 改 minHeight: 8, bg 用 surfaceElevated |
| 9 | Home Tile 標題過大 | homepage L1832 | headingS(20px) 用在格網 tile | 改用新 headingXS(18px) |
| 10 | Companion Card 文字階層亂 | hall L1962/1967/1978 | 18/13/11 三種非標準尺寸 | headingXS / caption(14) / badge(11) |
| 11 | 區段標題 accent bar 非標準 | summon L522-528 | 自訂 4×20px accent bar | 統一為 BridgeDS section header pattern |
| 12 | Tile 高寬比非 8pt | homepage L1700 | `tileH = tileW * 0.95` 產生非 8pt 值 | 改用 `tileH = (tileW ~/ 8) * 8` |
| 13 | Companion Grid 高寬比非 8pt | hall L1921 | `childAspectRatio: 0.85` → 272px | 改 0.875 → 280px (35×8) |
| 14 | Logo 字體覆寫 | topbar L1572 | headingS 覆寫 fontSize: 18 | 用新 headingXS token |
| 15 | Welcome 間距邏輯混亂 | welcome L328-348 | 24→8→16 無層級邏輯 | 改 24→16→24 統一節奏 |

### 🟢 P2 — Minor（打磨細節）

- TopBar Logo icon size 22 → 24
- 多處 hardcoded spacing 改用 token
- Companion Card SizedBox(12) → spaceMD(16)
- Home Tile subtitle fontSize: 12 → BridgeDS.small
- 多處 SizedBox(4) → spaceSM(8)
- Icon container 48 改用 token `iconContainerLG`
- Avatar 120px 改用 token `avatarLarge`
- Grid maxCrossAxisExtent 320 改用 token

---

## 三、執行策略

### Phase A：擴充 BridgeDS Token（基礎建設）
先在 `bridge_design_system.dart` 新增缺失的 token：
- `headingXS = 18px w500`
- `badge = 11px w600`
- `iconContainerSM = 32 / MD = 40 / LG = 48`
- `iconSizeSM = 16 / MD = 20 / LG = 24`
- `avatarSmall = 36 / Medium = 64 / Large = 120`
- `buttonHeight = 48`
- `cardWidthMedium = 320`

### Phase B：修 P0 Critical（4 項）
- 全 App 字體覆寫 → 改用新 token
- 全 App 8pt 違規 → 改用 space token
- 召喚頁響應式計算 → LayoutBuilder
- 召喚頁 hardcoded Colors → BridgeDS token

### Phase C：修 P1 Major（12 項）
- Icon 容器/尺寸統一
- 按鈕高度統一
- 表單間距調整
- 進度條修正
- Tile/Card 高寬比修正

### Phase D：修 P2 Minor（19 項）
- 逐一打磨

---

## 四、不動的東西
- 原本桌面 App 程式碼邏輯不動
- 只動 UI 樣式（間距、字體、尺寸、token）
- 不改功能、不改路由、不改資料流

---

## 五、驗證標準
- [ ] dart analyze 0 errors
- [ ] App 正常啟動
- [ ] 每個頁面視覺一致
- [ ] 8pt 網格合規
- [ ] 字體階層清晰
- [ ] 無 hardcoded magic numbers
