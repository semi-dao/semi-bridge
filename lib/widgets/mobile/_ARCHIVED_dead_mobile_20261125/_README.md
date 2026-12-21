# 封存區：舊手機結構死代碼 widget（2026-11-25 清潔刀）

- 封存日期：2026-11-25
- 執行：OPTIMIZE 戰線清潔刀（引用鏈驗證制，搬遷非刪除）
- 原位置：lib/widgets/mobile/（同層封存）

## 清單
| 檔 | 封存前位置 | 引用鏈驗證 |
|---|---|---|
| app_bar_mobile.dart | lib/widgets/mobile/app_bar_mobile.dart | 全 lib/ 僅 mobile_design_showcase_screen.dart 引用（同批封存），零其他引用者 |
| mobile_navigation.dart | lib/widgets/mobile/mobile_navigation.dart | 同上 |

## 原因
AGENTS.md「手機版狀態」節死代碼宣判：「手機版相關檔案保留但不再被路由觸發」
（手機版 2026-08-10 正式宣告刪除，2026-10-30 起以 BRIDGE_MOBILE_SPEC.md 重新起草）。
舊結構現已被 lib/widgets/mobile/mobile_chat_three_tier.dart 三層結構取代。

## 未封存者（活體，勿動）
同目錄保留：mobile_chat_three_tier.dart（新結構本體）、domino_wall.dart、
tourbillon_dial_widget.dart、tourbillon_painter.dart（皆為現行結構引用中）。
