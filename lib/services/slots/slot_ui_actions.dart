// [小葵 2026-10-18 Blue 拍板] 插槽管理 UI 全域後門——
// 熱鍵（Cmd+Shift+A）與未來 MCP agent 都能直接呼叫，繞過 InkWell
// 觸發問題（agent-channel-selector 09-28 滑鼠 Input Monitoring 權限牆）。
//
// 用 ChangeNotifier + 公開 static method，State initState 訂閱、
// dispose 撤銷。從主 entry（main.dart）乾淨 import，無 part-of 麻煩。

import 'package:flutter/foundation.dart';

/// 插槽管理頁的全域後門——給熱鍵 / agent 觸發展開。
/// 設計：UI State 在 initState 把自己注入本 singleton；非 UI 觸發
///（熱鍵、agent）只調這層，由這層去叫 State 的對應 method。
class SlotUiActions extends ChangeNotifier {
  SlotUiActions._();
  static final instance = SlotUiActions._();

  /// UI 端把自己註冊進來。
  void Function(String category)? _onExpandOne;
  void Function()? _onExpandAll;
  void Function()? _onCollapseAll;

  void register({
    required void Function(String) onExpandOne,
    required void Function() onExpandAll,
    required void Function() onCollapseAll,
  }) {
    _onExpandOne = onExpandOne;
    _onExpandAll = onExpandAll;
    _onCollapseAll = onCollapseAll;
  }

  void unregister() {
    _onExpandOne = null;
    _onExpandAll = null;
    _onCollapseAll = null;
  }

  /// 公開：展開單一分類（給 agent 用）。
  void expandOne(String category) {
    _onExpandOne?.call(category);
    debugPrint('[SlotUiActions] expandOne "$category" by external');
  }

  /// 公開：展開所有分類（給熱鍵用）。
  void expandAll() {
    _onExpandAll?.call();
    debugPrint('[SlotUiActions] expandAll by external');
  }

  /// 公開：收合所有分類（給熱鍵用）。
  void collapseAll() {
    _onCollapseAll?.call();
    debugPrint('[SlotUiActions] collapseAll by external');
  }

  /// 收合→展開間切換（熱鍵 toggle 模式）。
  void toggle() {
    // 簡化：toggle 用一個內部狀態（不查 UI，因 UI State 拿不到——跨檔案）
    // 真實狀態（已展開幾個）由 UI 端維護；hotkey 端只管「切換一下」。
    // 簡單策略：第一次觸發展開、第二次收合。
    _toggleState = !_toggleState;
    if (_toggleState) {
      _onExpandAll?.call();
      debugPrint('[SlotUiActions] toggle → expandAll');
    } else {
      _onCollapseAll?.call();
      debugPrint('[SlotUiActions] toggle → collapseAll');
    }
    notifyListeners();
  }

  bool _toggleState = false;
}
