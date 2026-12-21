// ignore_for_file: avoid_print
//
// [OPTIMIZE W1 刀4 殘項殲滅 2026-11-24] BehaviorTrace baseline 錄製 harness
//
// 用途：把「一段 agent 任務的動作序列」錄成 baseline trace JSON 存進
// eval/baseline_traces/，供後續行為回歸 diffFrom 逐字比對（空 delta＝pass）。
//
// ═══ 用法 ═══
//
//   # 錄 mock baseline（預設場景 sample_agent_run，覆蓋 handoff/失敗重試語義）
//   dart run tool/eval_record_baseline.dart
//
//   # 指定輸出檔名（自動補 .json，落點 eval/baseline_traces/）
//   dart run tool/eval_record_baseline.dart --out my_scenario
//
//   # 列出內建 mock 場景
//   dart run tool/eval_record_baseline.dart --list
//
//   # 录完立刻與既有 baseline 比對（有無回歸自證）
//   dart run tool/eval_record_baseline.dart --out tmp_check && \
//   dart run tool/eval_record_baseline.dart --diff eval/baseline_traces/tmp_check.json eval/baseline_traces/sample_agent_run.json
//
//   # traceDiff 通用比對指令（任意兩檔 trace JSON）：
//   dart run tool/eval_record_baseline.dart --diff <current.json> <baseline.json>
//   #   輸出「（空）行為逐字穩定＝PASS」或逐條 delta（行為回歸＝FAIL 清單）
//
// ═══ 錄真實 agent run（非 mock）═══
//
// 本 harness 內建場景走 mock（零 LLM 呼叫、可重複、可進 git）。要錄本機
// 真實 run：在 App 內把 BehaviorTraceHook.instance.enabled=true（預設
// false＝零侵入），跑完指定 agent 任務後把 hook.finish().toJsonString()
// 存成 eval/baseline_traces/<name>.json 即可——格式與本 harness 產物同構
// （同一個 BehaviorTrace 序列化器），diff 指令通吃。
//
// ✅ handoffParent 跨 run 錄製（[刀7 2026-11-25] 已歼滅，取代旧诚实申报）：
// delegate_subagent/delegate_batch 的子 run 走 ApiService.completeWithMessages
// 直呼 LLM，**不經巢狀 agent loop**——子 run 內部的「LLM 呼叫」本就不是
// 工具呼叫，天然無工具動作可錄。刀7 在子任務「發起」「完成回報」兩點直接
// 埋 hook（noteHandoffSpawn / noteHandoffReturn 暫存 → 咽喉點
// agent_loop.dart note() 父節點後 flushHandoffChildren() 掛樹）：真實錄製下
// handoffParent 欄有值，spawn/return 子節點以「<父工具>.spawn/.return」進
// handoff 樹（只記動作不記值：引數只記鍵名、outcome 只記 ok/fail）。
// 誠實邊界：子 run 若自己也是完整 agent loop（本 App 現況不是——直呼 LLM
// 無工具輪），其內部工具呼叫仍不經 hook；這層不存在於現行 delegate 實裝。
// mock 場景 delegate_handoff 照樣演出 handoffParent 語義（見 scenarioDelegation）。
//
// ═══ 鐵則 ═══
// 1. baseline trace 只記動作不記值（tool 名/argKeys 鍵名/errored/outcome），
//    天生無敏感資料，可直接 committed 進 git。
// 2. 產物序列化走 BehaviorTrace.toJsonString()（2 空格縮排穩定鍵序），
//    git diff 乾淨。

import 'dart:io';

import 'package:bridge_app/services/agent_loop/eval/behavior_trace.dart';
import 'package:bridge_app/services/agent_loop/eval/behavior_trace_hook.dart';

const String baselineDir = 'eval/baseline_traces';

/// 內建 mock 場景：名稱 → 一連串「輪到工具」腳本（模擬 LLM 決策序列）。
///
/// 每個 entry = (turn, tool, argKeys, errored, parent)，經與
/// agent_loop.dart 咽喉點同款呼叫形式餵給 hook.note()——harness 與
/// production 共用同一個錄製器實裝，不是平行實作。
/// [parent]＝handoffParent 全域 call index。[刀7 2026-11-25] 起真實錄製
/// 下 delegate 場景此欄有值（spawn/return 掛父節點）；mock 場景照樣演出
/// handoff 樹語義，鎖住 diff 欄位覆蓋。
typedef MockStep = ({
  int turn,
  String tool,
  List<String> argKeys,
  bool errored,
  int? parent,
});

final Map<String, List<MockStep>> mockScenarios = {
  // 與 eval/baseline_traces/sample_agent_run.json 同構的基準場景：
  // look → delegate(handoff)＋記憶檢索 → place 失敗重試 → 收束
  'sample_agent_run': [
    (turn: 0, tool: 'canvas_look', argKeys: ['include'], errored: false, parent: null),
    (turn: 1, tool: 'delegate_subagent', argKeys: ['task', 'agent'], errored: false, parent: null),
    (turn: 1, tool: 'memory_search', argKeys: ['query', 'limit'], errored: false, parent: 1),
    (turn: 2, tool: 'canvas_place', argKeys: ['node_type', 'x', 'y'], errored: true, parent: null),
    (turn: 2, tool: 'canvas_place', argKeys: ['node_type', 'x', 'y'], errored: false, parent: null),
  ],
  // 純文字回覆輪（無工具）＋單一工具——最小行為面
  'minimal_reply': [
    (turn: 1, tool: 'memory_search', argKeys: ['query'], errored: false, parent: null),
  ],
  // 連環失敗：同工具三次全錯後成功——errored 序列回歸專用
  'flaky_tool': [
    (turn: 0, tool: 'desktop_files', argKeys: ['path'], errored: true, parent: null),
    (turn: 1, tool: 'desktop_files', argKeys: ['path'], errored: true, parent: null),
    (turn: 2, tool: 'desktop_files', argKeys: ['path'], errored: false, parent: null),
  ],
  // [刀7 2026-11-25] 跨 run handoff 樹專用場景——注意：此場景不進 steps
  // 表，由 _runDelegateHandoffScenario() 走【生產同款 API 路徑】：
  // 工具執行期 noteHandoffSpawn/noteHandoffReturn 暫存 → 咽喉點 note()
  // 父節點 → flushHandoffChildren() 掛樹。演出 handoff 樹兩層：
  //   delegate_batch(#1, handoffKind) ← delegate_batch.spawn(#2)
  //                                     ← delegate_batch.return(#3, ok)
  //                                     ← delegate_batch.return(#4, fail)
  'delegate_handoff': [],
};

/// [刀7] delegate_handoff 場景專用執行器——與 agent_loop.dart 咽喉點同款
/// API 序列（spawn/return 暫存 → note 父 → flush 掛樹），不是平行實作。
void _runDelegateHandoffScenario(BehaviorTraceHook hook) {
  // turn 0：普通工具（handoff 樹外的根節點）
  hook.note('canvas_look', ['include'], turnIndex: 0, errored: false);
  // turn 1：delegate_batch 執行——先暫存子任務事件（工具執行期發生）
  hook.noteHandoffSpawn('delegate_batch', ['tasks']);
  hook.noteHandoffReturn('delegate_batch', errored: false, taskKey: 'task_1');
  hook.noteHandoffReturn('delegate_batch', errored: true, taskKey: 'task_2');
  // 咽喉點：父節點進列 + flush 掛樹（與 agent_loop.dart 同款兩行）
  hook.note('delegate_batch', ['tasks'],
      turnIndex: 1, errored: false, isHandoff: true);
  hook.flushHandoffChildren();
  // turn 2：收束輪（無工具，不出現在 trace turns——行為比對的是動作序列）
}

void main(List<String> args) {
  if (args.contains('--list')) {
    print('內建 mock 場景：');
    for (final k in mockScenarios.keys) {
      print('  - $k');
    }
    return;
  }

  // ── --diff 模式：對任意兩檔 trace JSON 跑 diffFrom ──
  final diffAt = args.indexOf('--diff');
  if (diffAt >= 0) {
    final rest = args.sublist(diffAt + 1).where((a) => !a.startsWith('--')).toList();
    if (rest.length != 2) {
      print('用法：--diff <current.json> <baseline.json>');
      exit(2);
    }
    _runDiff(File(rest[0]), File(rest[1]));
    return;
  }

  // ── 錄製模式 ──
  final scenario = _argValue(args, '--scenario') ?? 'sample_agent_run';
  final outName = _argValue(args, '--out') ?? scenario;
  final steps = mockScenarios[scenario];
  if (steps == null) {
    print('❌ 未知場景「$scenario」。--list 看清單。');
    exit(2);
  }

  final hook = BehaviorTraceHook.instance;
  hook.reset();
  hook.enabled = true; // ← 錄製模式開啟（production 預設 false）
  try {
    if (scenario == 'delegate_handoff') {
      // [刀7] 走生產同款 API 路徑（暫存→note 父→flush 掛樹），非 steps 表
      _runDelegateHandoffScenario(hook);
    } else {
      for (final s in steps) {
        // 與 agent_loop.dart L1381 咽喉點同款呼叫形式（同一實裝，非平行實作）
        hook.note(
          s.tool,
          s.argKeys,
          turnIndex: s.turn,
          errored: s.errored,
          isHandoff: kHandoffToolNames.contains(s.tool),
          handoffParent: s.parent,
        );
      }
    }
    // handoff 樹合法性照樣驗證（向後邊、不成環、不越界）。
    final tree = hook.finish(); // finish 內含 reset（enabled 保留，手動關）
    final treeErrors = BehaviorTrace.validateHandoffTree(tree.flatCalls);
    if (treeErrors.isNotEmpty) {
      print('❌ handoff 樹非法：\n  ${treeErrors.join('\n  ')}');
      exit(1);
    }

    final outDir = Directory(baselineDir);
    if (!outDir.existsSync()) outDir.createSync(recursive: true);
    final outFile = File('$baselineDir/${outName.endsWith('.json') ? outName : '$outName.json'}');
    outFile.writeAsStringSync(tree.toJsonString());
    print('✅ baseline 已錄：${outFile.path}'
        '（${tree.turns.length} turns / ${tree.flatCalls.length} calls / outcome=${tree.outcome}）');
    print('   比對指令：dart run tool/eval_record_baseline.dart --diff '
        '<current.json> ${outFile.path}');
  } finally {
    hook.enabled = false; // 錄完關回（harness 程序即結束，雙保險）
  }
}

void _runDiff(File current, File baseline) {
  for (final f in [current, baseline]) {
    if (!f.existsSync()) {
      print('❌ 找不到 trace 檔：${f.path}');
      exit(2);
    }
  }
  final cur = BehaviorTrace.fromJsonString(current.readAsStringSync());
  final base = BehaviorTrace.fromJsonString(baseline.readAsStringSync());
  final deltas = cur.diffFrom(base);
  if (deltas.isEmpty) {
    print('（空）行為逐字穩定＝PASS');
    print('  current=${current.path}\n  baseline=${baseline.path}');
    return;
  }
  print('❌ 行為回歸——${deltas.length} 條 delta：');
  for (final d in deltas) {
    print('  - $d');
  }
  exit(1);
}

String? _argValue(List<String> args, String flag) {
  final i = args.indexOf(flag);
  if (i >= 0 && i + 1 < args.length) return args[i + 1];
  return null;
}
