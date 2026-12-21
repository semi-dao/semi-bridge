# 封存區：舊手機結構死代碼（2026-11-25 清潔刀）

- 封存日期：2026-11-25
- 執行：OPTIMIZE 戰線清潔刀（引用鏈驗證制，搬遷非刪除）
- 原位置：lib/screens/（同層封存）

## 清單
| 檔 | 封存前位置 | 引用鏈驗證 |
|---|---|---|
| mobile_design_showcase_screen.dart | lib/screens/mobile_design_showcase_screen.dart | lib/ 零活引用（僅 self-reference）；test/golden/responsive_layout_test.dart 的 golden 已於同日「測試清雷隊」skip，殘留 import 已改指本封存區 |

## 原因
AGENTS.md「手機版狀態」節死代碼宣判：「手機版相關檔案保留但不再被路由觸發」
（手機版 2026-08-10 正式宣告刪除，2026-10-30 起以 BRIDGE_MOBILE_SPEC.md 重新起草）。
舊結構現已被 lib/widgets/mobile/mobile_chat_three_tier.dart 三層結構取代。

## 連動
- 其獨用 widget 同批封存：lib/widgets/mobile/_ARCHIVED_dead_mobile_20261125/
- 檔案內容零邏輯改動：僅加頂部封存註解 + 相對 import 深度修正。
