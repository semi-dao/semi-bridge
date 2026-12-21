/// [OPTIMIZE W1 刀3 2026-11-24] BehaviorTrace——行為回歸的純函數萃取器
///
/// 定位：雙層驗證架構（ui-validation-layers：L1 確定性斷言＋L2 視覺終審）
/// 之外的 **L3 行為層**——agent 每次跑「做了哪些動作」逐字比對。
///
/// 設計鐵則（借鑑 OpenMausBot behavior-trace 格式，藍本遺失了原樣保留語義）：
/// 1. **只記動作不記值**——tool 名、argKeys 鍵名序列、errored 布林、
///    handoff 樹、outcome 標籤。刻意不含任何引數「值」與結果文字，
///    trace 檔天生無敏感資料，可直接 committed 進 git 免掃洩漏。
/// 2. **純函數**——[BehaviorTrace.fromJson]/[toJson]/[diffFrom]/
///    [validateHandoffTree] 不碰 IO、不碰時間，可在任意測試環境跑。
/// 3. **baseline 進 git**——基准 trace 檔 committed，跑完 diffFrom 非空
///    = 行為回歸 = fail（空 delta = 行為逐字穩定）。
library;

import 'dart:convert';

/// 語義等價的 delegate 工具名（其 call 節點在 handoff 樹中是父節點）
const kHandoffToolNames = {'delegate_subagent', 'delegate_batch'};

/// 單一工具呼叫的「動作指紋」（無值）
class TraceCall {
  /// 工具名（含未註冊工具名——tool==null 時照記，這也是一種行為）
  final String tool;

  /// 引數「鍵名」序列——順序有意義（LLM 輸出鍵序穩定時是可比對訊號）
  final List<String> argKeys;

  /// 該 call 是否以失敗收場（errored，不記錯誤文字）
  final bool errored;

  /// 扁平序列中的全域 call index；null = 非 handoff 節點的根
  /// 約束：只能指回「更早」的 call（向後邊，天然 DAG 免成環）
  final int? handoffParent;

  /// handoff 型別標籤（delegate_subagent / delegate_batch），非 handoff = null
  final String? handoffKind;

  /// 結果標籤（不記內容）：'ok' | 'fail'
  String get outcome => errored ? 'fail' : 'ok';

  const TraceCall({
    required this.tool,
    required this.argKeys,
    required this.errored,
    this.handoffParent,
    this.handoffKind,
  });

  Map<String, dynamic> toJson() => {
        'tool': tool,
        'argKeys': argKeys,
        'errored': errored,
        if (handoffParent != null) 'handoffParent': handoffParent,
        if (handoffKind != null) 'handoffKind': handoffKind,
        'outcome': outcome,
      };

  factory TraceCall.fromJson(Map<String, dynamic> j) => TraceCall(
        tool: j['tool'] as String? ?? '',
        argKeys: (j['argKeys'] as List? ?? const []).map((e) => '$e').toList(),
        errored: j['errored'] as bool? ?? false,
        handoffParent: (j['handoffParent'] as num?)?.toInt(),
        handoffKind: j['handoffKind'] as String?,
      );
}

/// 一 turn = agent loop 的一輪（通常一輪一個 call；無 call = 純回覆輪）
class TraceTurn {
  final int turnIndex;
  final List<TraceCall> calls;

  const TraceTurn({required this.turnIndex, required this.calls});

  Map<String, dynamic> toJson() => {
        'turnIndex': turnIndex,
        'calls': calls.map((c) => c.toJson()).toList(),
      };

  factory TraceTurn.fromJson(Map<String, dynamic> j) => TraceTurn(
        turnIndex: (j['turnIndex'] as num?)?.toInt() ?? 0,
        calls: (j['calls'] as List? ?? const [])
            .map((e) => TraceCall.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

/// 一次 agent loop run 的完整行為軌跡
class BehaviorTrace {
  static const schemaVersion = 1;

  final List<TraceTurn> turns;

  /// 收束標籤（不記回覆文字）：'final_reply' | 'hit_turn_limit' | 'cancelled'
  final String outcome;

  const BehaviorTrace({
    required this.turns,
    this.outcome = 'final_reply',
  });

  /// 扁平 call 序列（跨 turn 依序），index = handoffParent 全域座標
  List<TraceCall> get flatCalls => [for (final t in turns) ...t.calls];

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'outcome': outcome,
        'turns': turns.map((t) => t.toJson()).toList(),
      };

  /// 穩定序列化（diff 進 git 用的正規形式：2 空格縮排、鍵序固定）
  String toJsonString() =>
      '${const JsonEncoder.withIndent('  ').convert(toJson())}\n';

  factory BehaviorTrace.fromJson(Map<String, dynamic> j) => BehaviorTrace(
        turns: (j['turns'] as List? ?? const [])
            .map((e) => TraceTurn.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        outcome: j['outcome'] as String? ?? 'final_reply',
      );

  factory BehaviorTrace.fromJsonString(String s) =>
      BehaviorTrace.fromJson(Map<String, dynamic>.from(
        const JsonDecoder().convert(s) as Map,
      ));

  /// 與另一條 trace 逐 turn/call 比對，產出可讀 delta 列表。
  ///
  /// **空列表 = 行為逐字穩定**（回歸 pass）；非空 = fail。
  /// 比對維度：turn 數、每 turn call 數、tool 名、argKeys 序列、
  /// errored、handoffParent/handoffKind、run outcome。
  /// 比對座標＝(turn index, call 序)——同位置對同位置，不做對齊演算法
  /// （行為回歸要的是「逐字」，漂移本身就是要報的事實）。
  List<String> diffFrom(BehaviorTrace other) {
    final deltas = <String>[];

    if (other.turns.length != turns.length) {
      deltas.add('turn 數不同：baseline=${other.turns.length} '
          'current=${turns.length}');
    }
    if (other.outcome != outcome) {
      deltas.add('run outcome 不同：baseline=${other.outcome} '
          'current=$outcome');
    }

    final n = turns.length > other.turns.length ? turns.length : other.turns.length;
    for (var i = 0; i < n; i++) {
      final base = i < other.turns.length ? other.turns[i] : null;
      final cur = i < turns.length ? turns[i] : null;
      if (base == null) {
        deltas.add('T$i：多出一個 turn（${cur!.calls.map((c) => c.tool).join(', ')}）');
        continue;
      }
      if (cur == null) {
        deltas.add('T$i：缺少 baseline 的 turn（${base.calls.map((c) => c.tool).join(', ')}）');
        continue;
      }
      if (base.calls.length != cur.calls.length) {
        deltas.add('T$i：call 數不同（baseline=${base.calls.length} '
            'current=${cur.calls.length}）');
      }
      final m = base.calls.length > cur.calls.length
          ? base.calls.length
          : cur.calls.length;
      for (var j = 0; j < m; j++) {
        final b = j < base.calls.length ? base.calls[j] : null;
        final c = j < cur.calls.length ? cur.calls[j] : null;
        final loc = 'T$i.C$j';
        if (b == null) {
          deltas.add('$loc：多出一個 call（tool=${c!.tool}）');
          continue;
        }
        if (c == null) {
          deltas.add('$loc：缺少 baseline 的 call（tool=${b.tool}）');
          continue;
        }
        if (b.tool != c.tool) {
          deltas.add('$loc：tool 名不同（baseline=${b.tool} current=${c.tool}）');
        }
        final bk = b.argKeys.join(',');
        final ck = c.argKeys.join(',');
        if (bk != ck) {
          deltas.add('$loc（${c.tool}）：argKeys 序列不同'
              '（baseline=[$bk] current=[$ck]）');
        }
        if (b.errored != c.errored) {
          deltas.add('$loc（${c.tool}）：errored 不同'
              '（baseline=${b.errored} current=${c.errored}）');
        }
        if (b.handoffParent != c.handoffParent) {
          deltas.add('$loc（${c.tool}）：handoffParent 不同'
              '（baseline=${b.handoffParent} current=${c.handoffParent}）');
        }
        if (b.handoffKind != c.handoffKind) {
          deltas.add('$loc（${c.tool}）：handoffKind 不同'
              '（baseline=${b.handoffKind} current=${c.handoffKind}）');
        }
      }
    }
    return deltas;
  }

  /// handoff 樹合法性：parent 只能向後指（天然 DAG）、不得自我指、
  /// 不得超出已存在的 call 數。recorder 錄入時呼叫，fail-loud 於測試。
  static List<String> validateHandoffTree(List<TraceCall> flatCalls) {
    final errors = <String>[];
    for (var i = 0; i < flatCalls.length; i++) {
      final p = flatCalls[i].handoffParent;
      if (p == null) continue;
      if (p < 0 || p >= flatCalls.length) {
        errors.add('call#$i：handoffParent=$p 超出範圍（0..${flatCalls.length - 1}）');
      } else if (p >= i) {
        errors.add('call#$i：handoffParent=$p 未向後指（會成環，非法樹）');
      }
    }
    return errors;
  }
}
