# 舊手機召喚三件套封存（2026-12-09）

> 📦 封存日期：2026-12-09
> 📜 出處：Blue 11-26 拍板③（作戰室/OPTIMIZE/總檢2拍板-2026-11-26.md）
> 🔧 執行：12-09 A1

## 這裡是什麼

舊手機版「召喚」流程的三個畫面，已從 `lib/screens/` 遷入本目錄封存：

| 檔案 | 原路徑 | 說明 |
|---|---|---|
| `summon_screen.dart` | `lib/screens/summon_screen.dart` | 召喚主畫面（手機版） |
| `first_summon_screen.dart` | `lib/screens/first_summon_screen.dart` | 初次召喚精靈（手機版） |
| `blind_box_screen.dart` | `lib/screens/blind_box_screen.dart` | 盲盒抽夥伴畫面（手機版，被 summon_screen 引用） |

## 為什麼封存（不直接刪）

1. **手機版已於 2026-08-10 正式宣告刪除**（AGENTS.md「手機版狀態」節），不再干擾桌面 App 開發。
2. **入口鏈已斷**：路由自 2026-08-10 起 redirect 到桌面流程（`/summon`、first-summon 回跳死環由 `app.dart` 的 redirect 兜住，`DesktopSummonScreen` 才是現行入口）。
3. **三檔零活引用**：封存前掃描確認 `lib/`、`test/` 內除 `app.dart` 兩行殘留 import（本封存已移除）與 compass_harvest.dart 的器官對映字串（已改指 `desktop_summon_screen.dart`）外，無任何程式碼引用。
4. 封存（而非刪除）＝保留考古可能：git 歷史可 `git log --follow` 追溯，檔案本體留在 repo 內可隨時查閱。

## ⚠️ 這些檔案不參與編譯與測試

- 本目錄內檔案**沒有**被任何活躍程式碼 import（`flutter analyze` 對其僅做語法解析，不影響 error 計數的前提是 import 皆可解析）。
- 檔內相對 import 已改為 `'../../...'` 對應新目錄深度（blind_box 的 widgets 引用為兩層 `../../widgets/`，2026-12-09 修正 sed 誤加的第三層）。

## test 檔轉存說明

| 檔案 | 原路徑 |
|---|---|
| `test_first_summon_screen_test.dart` | `test/first_summon_screen_test.dart` |

- 原測試檔隨主檔一併遷入（改名加 `test_` 前綴）。
- `import 'package:bridge_app/screens/first_summon_screen.dart'` 已改為同目錄相對引用 `import 'first_summon_screen.dart'`。
- **不在 `flutter test` 常規套件內執行**（已移出 `test/` 目錄）——僅為歷史保存。若未來重啟手機召喚流程，把本檔搬回 `test/` 並還原 import 即可。
