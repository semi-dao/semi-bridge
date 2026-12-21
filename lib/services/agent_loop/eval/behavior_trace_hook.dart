/// [OPTIMIZE W1 刀3 2026-11-24] BehaviorTrace 錄製鉤——agent_loop 工具執行咽喉點的輕量 hook
///
/// 接線方式：agent_loop.dart 工具執行完成處（AgentLoopTurn 組裝後）
/// 呼叫 [BehaviorTraceHook.note] 一行級。預設 `enabled=false`＝
/// note() 直接 return，零行為變更、零開銷（一次 bool 判斷）。
/// 開錄時（eval harness 或手動開啟）才組裝 turn/call 結構。
///
/// fail-open：錄製器內部任何例外一律吞掉，絕不影響 agent loop。
library;

import 'behavior_trace.dart';

/// 行程級單例鉤子。
///
/// 注意：非 isolate-safe 設計（本 App agent loop 走同 isolate），
/// 並發 run 共用一條軌跡＝設計上接受（行為回歸場景是單 run 重放比對）。
class BehaviorTraceHook {
  BehaviorTraceHook._();
  static final BehaviorTraceHook instance = BehaviorTraceHook._();

  /// 總開關——預設關（零侵入）。eval harness 開。
  bool enabled = false;

  /// (turnIndex, call) 錄入序——note() 每次附加一筆
  final List<(int, TraceCall)> _entries = [];
  String _outcome = 'final_reply';
  bool _broken = false; // 內部出錯後停錄（不硬撐，fail-open 於 loop 端）

  /// [OPTIMIZE W1 刀7 2026-11-25] 跨 run handoff 緩衝區——delegate 工具在
  /// 子任務「發起」「完成回報」兩點暫存的動作事件（只記動作不記值）。
  /// 不直接進 _entries 的原因：咽喉點 agent_loop.dart 的父 call note()
  /// 發生在 tool.execute() **之後**，工具執行期間父節點還不在 flat 序列裡，
  /// 直接錄會讓 handoffParent 向前指（非法樹）。故由工具暫存、咽喉點錄完
  /// 父節點後 [flushHandoffChildren] 掛樹（向後邊，天然 DAG）。
  final List<TraceCall> _pendingHandoffChildren = [];

  /// 當前已錄 call 數（handoffParent 全域座標用）
  int get callCount => _entries.length;

  /// 工具執行完成時的一行級記錄點。
  ///
  /// [handoffParent]：委派類工具把子 run 掛到哪個既有 call 下（null=根）。
  /// [isHandoff]：此 call 是否為 handoff 節點（delegate_* 工具）。
  void note(
    String tool,
    Iterable<String> argKeyNames, {
    required int turnIndex,
    required bool errored,
    bool isHandoff = false,
    int? handoffParent,
  }) {
    if (!enabled || _broken) return;
    try {
      _entries.add((
        turnIndex,
        TraceCall(
          tool: tool,
          argKeys: argKeyNames.toList(),
          errored: errored,
          handoffParent: handoffParent,
          handoffKind: isHandoff ? tool : null,
        ),
      ));
    } catch (_) {
      _broken = true;
    }
  }

  /// run 收束時標記 outcome（'final_reply' | 'hit_turn_limit' | 'cancelled'）
  void noteRunOutcome(String outcome) {
    if (!enabled || _broken) return;
    _outcome = outcome;
  }

  /// [刀7 跨 run 錄製] 子任務「發起」事件——delegate 工具在實際呼 LLM 前呼叫。
  ///
  /// 先暫存（[flushHandoffChildren] 才掛樹進列），因父 delegate 節點的
  /// note() 在 tool.execute() 之後才發生（咽喉點設計），此刻父節點還不在
  /// flat 序列。只記動作不記值：tool 名＝「<父工具>.spawn」、argKeys＝
  /// 轉給子任務的引數「鍵名」（不含值）。
  void noteHandoffSpawn(String parentTool, Iterable<String> taskArgKeyNames) {
    if (!enabled || _broken) return;
    try {
      _pendingHandoffChildren.add(TraceCall(
        tool: '$parentTool.spawn',
        argKeys: taskArgKeyNames.toList(),
        errored: false,
      ));
    } catch (_) {
      _broken = true;
    }
  }

  /// [刀7 跨 run 錄製] 子任務「完成回報」事件——outcome 靠 errored 布爾
  /// 表達（'ok'/'fail'，不記結果文字）。[taskKey]：批次工具逐兵的鍵名
  /// （如 'task_1'），單發 delegate_subagent 留空。
  void noteHandoffReturn(String parentTool,
      {required bool errored, String? taskKey}) {
    if (!enabled || _broken) return;
    try {
      _pendingHandoffChildren.add(TraceCall(
        tool: '$parentTool.return',
        argKeys: taskKey == null ? const [] : [taskKey],
        errored: errored,
      ));
    } catch (_) {
      _broken = true;
    }
  }

  /// [刀7 跨 run 錄製] 咽喉點專用——父 delegate call 剛 note() 進列後呼叫，
  /// 把執行期間暫存的子任務事件全掛到該父節點下（handoffParent＝父的
  /// 全域 call index，向後邊、天然 DAG）。非 handoff 的 note 後誤呼叫時
  /// 照樣掛到最後一筆 call（ delegate 工具沒執行就不會有暫存，安全）。
  void flushHandoffChildren() {
    if (_pendingHandoffChildren.isEmpty) return;
    if (!enabled || _broken) {
      _pendingHandoffChildren.clear(); // 停錄狀態下的暫存不硬撐，丟棄
      return;
    }
    try {
      if (_entries.isEmpty) {
        _pendingHandoffChildren.clear(); // 無父可掛（理論上不發生）——丟棄
        return;
      }
      final parentIndex = _entries.length - 1;
      final parentTurn = _entries.last.$1; // 子事件與父同輪
      for (final c in _pendingHandoffChildren) {
        _entries.add((
          parentTurn,
          TraceCall(
            tool: c.tool,
            argKeys: c.argKeys,
            errored: c.errored,
            handoffParent: parentIndex,
          ),
        ));
      }
    } catch (_) {
      _broken = true;
    } finally {
      _pendingHandoffChildren.clear();
    }
  }

  /// 結算成不可變 trace（按 turnIndex 分組、turn 內保持錄入序、
  /// 無 call 的輪不出現——行為回歸比對的是動作序列）。
  /// 呼叫後重置內部狀態可 reuse。
  BehaviorTrace finish() {
    final trace = _build();
    reset();
    return trace;
  }

  BehaviorTrace _build() {
    final byTurn = <int, List<TraceCall>>{};
    for (final (turnIdx, call) in _entries) {
      byTurn.putIfAbsent(turnIdx, () => []).add(call);
    }
    final turns = <TraceTurn>[
      for (final t in (byTurn.keys.toList()..sort()))
        TraceTurn(turnIndex: t, calls: byTurn[t]!),
    ];
    return BehaviorTrace(turns: turns, outcome: _outcome);
  }

  void reset() {
    _entries.clear();
    _pendingHandoffChildren.clear(); // [刀7] 跨 run 暫存一併歸零
    _outcome = 'final_reply';
    _broken = false;
  }
}
