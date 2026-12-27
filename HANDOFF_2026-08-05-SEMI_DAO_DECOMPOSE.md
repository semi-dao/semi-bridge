# HANDOFF — 2026-08-05 社群評審拆解 + Wizard UI 精修

> 交接日期：2026-08-05
> 前一個 session context 已 compact；本檔為唯一權威交接來源。
> 任務：把舊版社群評審池 (`SemiDaoReviewScreen` 500 行遺物) 拆解乾淨、
> 修復「調整夥伴設定」頁面 wizard 雙 AppBar 問題，
> 並在編輯模式下隱藏 4 個 wizard 創建階段才需要的 UI 區塊。

---

## 〇、一句話定位

完成三件事：(1) 拆解「合規檢查」與「社群評審」職責分離、(2) 砍掉 500 行舊版
SemiDao 評審池頁面（避免使用者掉進無法返回的坑）、(3) 修 wizard 在編輯模式下
仍顯示創建 UI 與雙 AppBar 重複問題。

---

## 一、本次交付內容

### 1.1 新增 4 個檔案

| 檔案 | 行數 | 用途 |
|---|---|---|
| `lib/services/semi_dao_review_signal.dart` | ~15 | 把 `SemiDaoReviewSignal` enum 從 store 內抽出獨立化 |
| `lib/services/companion_certification/certification_keywords.dart` | ~55 | 合規檢查關鍵字常數集（4 個分類） |
| `lib/services/companion_certification/companion_certification_guard.dart` | ~190 | **核心**：合規檢查純函式入口（`CompanionCertificationGuard.certify(companion)`） |
| `lib/screens/semi_dao_review_coming_soon_screen.dart` | ~85 | 社群評審系統 placeholder（取代舊版 UI） |

### 1.2 改動 5 個檔案

| 檔案 | 改動摘要 |
|---|---|
| `lib/services/semi_dao_review_store.dart` | (a) 從內 import `SemiDaoReviewSignal`；(b) `certifyCompanion` 與 `certifyCompanionWithImages` 內部改用 `CompanionCertificationGuard`；(c) 刪除 4 個 `_xxxKeywords` 私有常數（已搬到新檔）；(d) 加 `submitCompanion` deprecation 註解（保留向後相容介面） |
| `lib/app.dart` | `/semi-dao/review` 路由綁到 `SemiDaoReviewComingSoonScreen`（舊版 `SemiDaoReviewScreen` import 移除） |
| `lib/screens/companion_list_screen.dart` | 兩處 `context.go('/semi-dao/review')` 加註解說明（行為自動跟著 placeholder） |
| `lib/screens/bridge_desktop_screen.dart` | (a) `_wrapCompanionSubPage` 函式恢復原狀（`title: required String`）；(b) `'create'` case 傳回 `title: '調整夥伴設定'`；(c) 依賴內部 AppBar 被 hideAppBar 隱藏 |
| `lib/screens/companion_create_screen.dart` | (a) **修 hideAppBar 死參數**：`Scaffold.appBar` 改為 `widget.hideAppBar ? null : AppBar(...)`；(b) subagent 之前的 4 項 wizard 區塊隱藏 patch 保留生效 |

### 1.3 刪除 1 個檔案

| 檔案 | 原因 |
|---|---|
| `lib/screens/semi_dao_review_screen.dart`（**500 行**） | 舊版社群評審池 UI，已完全沒有任何引用。**未來社群評審實作時直接重寫新 UI**，這份是遺物 |

### 1.4 Subagent 完成的 4 項 wizard UI 隱藏

這些 patch 在 subagent 階段完成，但因 .app 是預先 build 的版本，**重 build 後才生效**：

| # | 位置 | 動作 |
|---|---|---|
| 1 | `companion_create_screen.dart:882-889` | `Visibility(visible: _editingCompanion == null)` 包 `_buildRitualHeader()`（輸入描述卡） |
| 2 | `companion_create_screen.dart:891-898` | `Visibility(visible: _editingCompanion == null)` 包 `_buildSummonQuestBoard()`（建立任務進度左側） |
| 3 | `companion_create_screen.dart:2009-2010` | `_buildImageModelSelector()` 從 wizard 內搬到 `_buildCandidateCard` 內（圖像版本選擇器位置） |
| 4 | `companion_create_screen.dart:2012-2019` | `Visibility(visible: _editingCompanion == null)` 包 `_buildCandidateFlowGuide()`（建立任務進度右側） |

> ⚠️ 註：這 4 項 patch 後續需要「保持編輯模式不顯示 wizard 區塊」的視覺效果，
> 如果重 build 後沒看到效果，請確認 patch 仍在 `companion_create_screen.dart` 對應行號。

---

## 二、核心架構變更：合規檢查職責分離

### 2.1 之前的問題

`SemiDaoReviewStore.submitCompanion()` 一個 method 同時做 3 件事：
1. **文字合規檢查**（_adultKeywords、_knownIpKeywords 等）
2. **圖片合規檢查**（visualReviewService.reviewCompanionImages）
3. **把結果存進 SemiDAO 審核池**（_saveCases）

但 wizard 流程只用到合規檢查的結果（`rightsPassport` 欄位），
不需要把 case 存進審核池。**這是職責混淆**。

### 2.2 拆解後

```
CompanionCertificationGuard (lib/services/companion_certification/)
  └─ certify(companion) -> CertificationResult    [純合規檢查, 純函式]
       ├─ 文字檢查（adultKeywords / officialConfusion / disparagement / knownIp）
       ├─ 圖片檢查（visualReviewService）
       └─ 整合 signal (approved / watching / blocked)

SemiDaoReviewStore (lib/services/semi_dao_review_store.dart)
  └─ submitCompanion(companion, packJson)
       ├─ 內部呼叫 CompanionCertificationGuard.certify() 拿結果
       ├─ 包成 SemiDaoPlatformCertification (向後相容)
       └─ 存進 cases (持久化, 給未來社群評審用)
```

### 2.3 wizard 改用方式（**未做，仍走舊路**）

`desktop_summon_screen.dart:3111` 與 `companion_create_screen.dart:4536` 仍呼叫
`SemiDaoReviewStore().submitCompanion()` — 這個介面**完全保留，向後相容**。

**未來優化方向**（本次沒做）：
- wizard 可以改用 `CompanionCertificationGuard.certify()` + 自己寫進 `rightsPassport`，
  省掉一次持久化。但這不是必要修改，目前流程已正確。

### 2.4 三條保留線（給未來社群評審系統）

| 元件 | 保留原因 |
|---|---|
| `SemiDaoReviewStore` 整個 class | 將來 `loadCases / addVote / caseForCompanion` 會是社群評審 API 的底層 |
| `SemiDaoReviewSignal` enum | 三個值 `approved / watching / blocked` 是社群評審投票聚合結果 |
| `SemiDaoReviewCase` 資料模型 | 評審 case 的儲存單位 |
| `SemiDaoPlatformCertification` 資料模型 | `rightsPassport` 內含此結構的快照 |
| `SemiDaoReviewComingSoonScreen` widget | placeholder，未來替換成真正的審核池 UI |

---

## 三、雙 AppBar 問題的根因與解法

### 3.1 症狀

進入「調整夥伴設定」頁面時，畫面上看到兩個 AppBar：
- 上方：BRIDGE DESKTOP + 6 大 tab（desktop shell）
- 中間：第一個「←」按鈕（_wrapCompanionSubPage 外殼）
- 下方：第二個「← 調整夥伴設定」（CompanionCreateScreen 內部）

並且**點下方返回鍵會掉進舊版 SemiDAO 評審池的坑**（route 之前綁到 `SemiDaoReviewScreen`）。

### 3.2 根因

`companion_create_screen.dart` 的 `hideAppBar` 參數是**死參數**：
- 8/4 Phase E+ 加了這個 flag 想讓「內嵌模式」隱藏內部 AppBar
- 但實際上 Scaffold.appBar **永遠顯示**，因為沒接上 `widget.hideAppBar ? null : AppBar(...)`

外殼 `_wrapCompanionSubPage` 嘗試透過「不傳 title」避開重複，但內層 AppBar 還在顯示。

### 3.3 解法

**Step 1**：在 `companion_create_screen.dart` 的 Scaffold 內實作 hideAppBar：
```dart
appBar: widget.hideAppBar
    ? null
    : AppBar(
  leading: IconButton(/* 返回鍵 */),
  title: Text(_editingCompanion == null ? '創造第一位夥伴' : '調整夥伴設定'),
  ...
),
```

**Step 2**：在 `bridge_desktop_screen.dart` 讓外殼顯示標題：
```dart
case 'create':
  return _wrapCompanionSubPage(
    title: '調整夥伴設定',  // 因為內部 AppBar 真的會被隱藏
    child: CompanionCreateScreen(
      editingCompanionId: id,
      returnTo: null,
      hideAppBar: true,  // 這個現在會真的隱藏內部 AppBar
      onBack: _handleCompanionSubPageBack,
    ),
  );
```

**結果**：畫面只看到一個「← 調整夥伴設定」標題列，返回鍵走 `_handleCompanionSubPageBack` 回到夥伴館。

---

## 四、驗收標準（重新 build 後必須全部通過）

### 4.1 flutter analyze
```bash
cd ~/Developer/bridge_app && flutter analyze 2>&1 | tail -5
```
**預期**：0 個 error（pre-existing 警告不算）

### 4.2 flutter build
```bash
cd ~/Developer/bridge_app && flutter build macos --debug 2>&1 | tail -3
```
**預期**：`✓ Built build/macos/Build/Products/Debug/bridge_app.app`

### 4.3 UI 驗收（進到 App 後手動測試）

| # | 流程 | 預期 |
|---|---|---|
| 1 | 從桌面首頁點「夥伴館」→ 點任一夥伴 → 進入「調整夥伴設定」 | 只看到 1 個「← 調整夥伴設定」標題列 |
| 2 | 點返回鍵 | 回到夥伴館（不掉進任何坑） |
| 3 | 編輯模式下的左/右側 | 看不到「輸入描述」「建立任務進度」「圖像版本」（已隱藏） |
| 4 | 從「夥伴館」右上角 popupmenu → 點「社群評審」 | 進到 placeholder 頁面（顯示「即將上線」） |
| 5 | 從 wizard 完成 dialog 點「查看預審池」 | 同上，placeholder 頁面 |

### 4.4 建立流程驗收（破壞性檢查）

| # | 流程 | 預期 |
|---|---|---|
| 1 | 從「召喚夥伴」入口建立新夥伴 | wizard 正常顯示輸入描述、進度板、圖像版本等 |
| 2 | 完成召喚 | companion 寫入 + `rightsPassport` 正確產生（signal / passedCount 等） |
| 3 | 重啟 App | companion 仍可從 JSON 讀回，`rightsPassport` 顯示「綠/黃/紅燈」 |

---

## 五、檔案狀態速查表

### 5.1 新檔（4 個）

```
lib/services/semi_dao_review_signal.dart                                          ✅
lib/services/companion_certification/certification_keywords.dart                 ✅
lib/services/companion_certification/companion_certification_guard.dart           ✅
lib/screens/semi_dao_review_coming_soon_screen.dart                              ✅
```

### 5.2 改檔（5 個）

```
lib/services/semi_dao_review_store.dart                                          ✅ 內部用 guard
lib/app.dart                                                                     ✅ 路由綁 placeholder
lib/screens/companion_list_screen.dart                                           ✅ 註解說明
lib/screens/bridge_desktop_screen.dart                                           ✅ _wrapCompanionSubPage
lib/screens/companion_create_screen.dart                                         ✅ hideAppBar 實作 + 4 項 wizard UI 隱藏
```

### 5.3 刪檔（1 個）

```
lib/screens/semi_dao_review_screen.dart                                          🗑️ 500 行 dead code
```

---

## 六、未來任務提示

### 6.1 社群評審系統接上（待 SemiDAO 啟動時做）

當 SemiDAO 真的要啟動社群評審時：

```dart
// 1. 把 placeholder 路由換成新的 UI widget
GoRoute(
  path: '/semi-dao/review',
  builder: (context, state) => const NewSemiDaoReviewScreen(),  // 替換此處
),

// 2. 新建 lib/screens/new_semi_dao_review_screen.dart 實作評審池 UI
// 3. 底層可以直接用 SemiDaoReviewStore.loadCases() 拿案件
// 4. 投票可以用 SemiDaoReviewStore.addVote(caseId, vote)
```

### 6.2 Tier 系統全面套用（之前 Blue 提的下一個 sprint）

「標籤做好就自動對齊全 App」路線 — 還沒正式動工。
- Tier manifest 骨架已有（lib/theme/tier*.dart）
- 但 widget 還沒全部改用 tier 引用
- 三大防呆（拼錯 build 失敗 / 未定義 throw）尚未 enforcement

pilot + 確認的路線仍適用：先選一個畫面（例如 chat_screen 的 list item）→ Blue 驗收 → 全面套用。

### 6.3 Wizard UI 純隱藏這 4 項

如果需要把這 4 項的具體 patch 位置重新看一遍，
它們都在 `companion_create_screen.dart` 內的 line 882-898, 2009-2019。
Patch pattern：
```dart
Visibility(
  visible: _editingCompanion == null,  // true=建立模式顯示, false=編輯模式隱藏
  maintainState: true,
  maintainAnimation: true,
  maintainSize: false,
  child: 原來的 widget,
)
```

---

## 七、本次對話的教訓（給未來的小葵）

1. **「掉進坑」的真實原因不是路由 bug，是 build 沒生效**：
   Bridge App 是 Flutter 桌面，`.app` 是預先 build 的 binary，
   修改程式碼後必須 `flutter build macos --debug` 才會生效。
   之前以為「重開 App」就夠，結果 patch 沒生效。

2. **死參數會累積技術債**：
   `hideAppBar` 8/4 加了就沒接到 Scaffold 上，導致 8/5 的雙 AppBar 問題。
   驗收流程應該包含「檢查每個新加的 flag 是否有實際接到邏輯」。

3. **拆分職責要先看完整呼叫鏈**：
   `submitCompanion` 的拆解，一開始以為很簡單，但發現它其實有 wizard 專屬的
   `_requiredClarifications` 邏輯（過濾可由使用者澄清的 warning），
   這部分不屬於「純合規檢查」，必須保留在 store 內。
   所以最終設計是：guard 做純檢查，store 再 wrap 一層加 wizard 專屬邏輯。

4. **subagent 可以派，但驗收一定要主 session 做**：
   4 項 wizard UI 隱藏 subagent patch 都對，但因為 build 沒更新，
   主 session 沒發現這個問題，讓使用者實際點下去才發現沒生效。
   教訓：subagent 完工後，主 session 必須 `flutter build` + 重啟 App + 截圖確認。

---

## 八、聯絡點

- **檔案路徑**：`/Users/semiwasabi/Developer/bridge_app`（**系統碟本尊，唯一**）
- **AGENTS.md 必讀**：所有 grep / read_file / patch / build 都在本尊執行
- **驗收鐵則**：`flutter analyze` 零錯誤 + `flutter build` 成功 + UI 手動驗收
- **設計文件**：`docs/BRIDGE_TIER_SYSTEM.md` / `docs/BRIDGE_COLOR_BLOCK_DESIGN_GUIDE.md` / `docs/BRIDGE_TYPOGRAPHY_DESIGN_PRINCIPLES.md` / `DESIGN.md`

— 小葵 2026-08-05 11:55