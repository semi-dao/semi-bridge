// [OPTIMIZE W1 刀3 2026-11-24] L3 行為回歸基建單元測試
//
// 兩件驗收：
//   G1 traceDiff：同 trace→空 delta / 改一個 tool 名→一條 delta /
//      多 turn 多 call 對齊 / handoff 樹合法性
//   G2 judge manifest：hash 對→載入成功 / 改內容不 bump version→拒絕
//      ＋對 repo 實際 eval/judge_prompts/ 實檔做端到端驗收

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/eval/behavior_trace.dart';
import 'package:bridge_app/services/agent_loop/eval/behavior_trace_hook.dart';
import 'package:bridge_app/services/agent_loop/eval/judge_prompt_manifest.dart';

TraceCall call(String tool, List<String> keys,
        {bool errored = false, int? parent, String? kind}) =>
    TraceCall(
        tool: tool,
        argKeys: keys,
        errored: errored,
        handoffParent: parent,
        handoffKind: kind);

BehaviorTrace sampleTrace({
  String tool0 = 'canvas_look',
  String outcome = 'final_reply',
}) =>
    BehaviorTrace(
      outcome: outcome,
      turns: [
        TraceTurn(turnIndex: 0, calls: [call(tool0, ['include'])]),
        TraceTurn(turnIndex: 1, calls: [
          call('delegate_subagent', ['task', 'agent'],
              kind: 'delegate_subagent'),
          call('memory_search', ['query', 'limit'], parent: 1),
        ]),
        TraceTurn(turnIndex: 2, calls: [
          call('canvas_place', ['node_type', 'x', 'y'], errored: true),
          call('canvas_place', ['node_type', 'x', 'y']),
        ]),
      ],
    );

void main() {
  group('G1 traceDiff', () {
    test('同一條 trace 自己比對 → 空 delta（行為逐字穩定）', () {
      final a = sampleTrace();
      expect(a.diffFrom(a), isEmpty);
    });

    test('JSON round-trip 後比對仍為空 delta（序列化不丟語義）', () {
      final a = sampleTrace();
      final b = BehaviorTrace.fromJsonString(a.toJsonString());
      expect(b.diffFrom(a), isEmpty);
    });

    test('改一個 tool 名 → 恰好一條 delta', () {
      final base = sampleTrace();
      final cur = sampleTrace(tool0: 'canvas_look_v2');
      final deltas = cur.diffFrom(base);
      expect(deltas.length, 1);
      expect(deltas.single, contains('T0.C0'));
      expect(deltas.single, contains('canvas_look'));
      expect(deltas.single, contains('canvas_look_v2'));
    });

    test('多 turn 多 call 對齊：位置錨定逐維度報 delta', () {
      final base = sampleTrace();
      // 同位置：argKeys 加鍵、errored 翻轉、handoffParent 挪掉——各一條
      final cur = BehaviorTrace(turns: [
        TraceTurn(turnIndex: 0, calls: [call('canvas_look', ['include'])]),
        TraceTurn(turnIndex: 1, calls: [
          call('delegate_subagent', ['task'],
              kind: 'delegate_subagent'),
          call('memory_search', ['query', 'limit'], errored: true),
        ]),
        TraceTurn(turnIndex: 2, calls: [
          call('canvas_place', ['node_type', 'x', 'y'], errored: true),
          call('canvas_place', ['node_type', 'x', 'y']),
        ]),
      ]);
      final deltas = cur.diffFrom(base);
      expect(deltas.length, 3); // argKeys(C0) 1 + errored(C1) 1 + handoffParent(C1) 1
      expect(deltas.any((d) => d.startsWith('T1.C0') && d.contains('argKeys')),
          isTrue);
      expect(deltas.any((d) => d.contains('errored')), isTrue);
      expect(deltas.any((d) => d.contains('handoffParent')), isTrue);
    });

    test('turn 數不同 + call 增減 + outcome 漂移各自可報', () {
      final base = sampleTrace();
      final cur = BehaviorTrace(outcome: 'hit_turn_limit', turns: [
        TraceTurn(turnIndex: 0, calls: [call('canvas_look', ['include'])]),
        TraceTurn(turnIndex: 1,
            calls: [call('delegate_subagent', ['task', 'agent'])]),
        TraceTurn(turnIndex: 2, calls: [
          call('canvas_place', ['node_type', 'x', 'y'], errored: true),
          call('canvas_place', ['node_type', 'x', 'y']),
          call('extra_tool', []),
        ]),
        TraceTurn(turnIndex: 3, calls: [call('tail_tool', ['a'])]),
      ]);
      final deltas = cur.diffFrom(base);
      expect(deltas.any((d) => d.contains('turn 數不同')), isTrue);
      expect(deltas.any((d) => d.contains('run outcome')), isTrue);
      expect(deltas.any((d) => d.contains('handoffKind')), isTrue);
      expect(deltas.any((d) => d.contains('T2.C2') && d.contains('extra_tool')),
          isTrue);
      expect(deltas.any((d) => d.contains('T3') && d.contains('多出一個 turn')),
          isTrue);
    });

    test('handoff 樹驗證：向後指合法、自指/向前指/越界非法', () {
      expect(
          BehaviorTrace.validateHandoffTree([
            call('delegate_subagent', ['task'], kind: 'delegate_subagent'),
            call('memory_search', ['q'], parent: 0),
            call('canvas_look', ['i'], parent: 1),
          ]),
          isEmpty);
      final bad = BehaviorTrace.validateHandoffTree([
        call('a', []),
        call('b', [], parent: 1), // 自指
        call('c', [], parent: 2), // 向前指（成環）
      ]);
      expect(bad.length, 2);
      expect(
          BehaviorTrace.validateHandoffTree(
              [call('a', [], parent: 9)]).length,
          1);
    });

    test('BehaviorTraceHook：note 錄入→finish 產 trace→關閉開關零侵入', () {
      final hook = BehaviorTraceHook.instance;
      hook.reset();
      // 開關關著 note 無效（零侵入路徑）
      hook.enabled = false;
      hook.note('canvas_look', ['include'], turnIndex: 0, errored: false);
      expect(hook.callCount, 0);
      // 開錄：多 turn 多 call + outcome
      hook.enabled = true;
      hook.note('canvas_look', ['include'], turnIndex: 0, errored: false);
      hook.note('delegate_subagent', ['task'],
          turnIndex: 1, errored: false, isHandoff: true);
      hook.note('memory_search', ['query'], turnIndex: 1, errored: true);
      hook.noteRunOutcome('hit_turn_limit');
      final trace = hook.finish();
      expect(trace.turns.length, 2);
      expect(trace.turns[1].calls.length, 2);
      expect(trace.turns[1].calls[0].handoffKind, 'delegate_subagent');
      expect(trace.turns[1].calls[1].outcome, 'fail');
      expect(trace.outcome, 'hit_turn_limit');
      // finish 後狀態重置（可 reuse）
      expect(hook.callCount, 0);
      hook.enabled = false;
    });

    test('repo 內 baseline trace 檔可解析且自我比對空 delta', () {
      final f = File('eval/baseline_traces/sample_agent_run.json');
      expect(f.existsSync(), isTrue, reason: 'baseline trace 檔必須存在（進 git）');
      final t = BehaviorTrace.fromJsonString(f.readAsStringSync());
      expect(t.diffFrom(t), isEmpty);
      expect(t.flatCalls.length, 5);
    });
  });

  group('G2 judge prompt manifest', () {
    const md = '# rubric\n1.0 / 0.5 / 0.0\n';
    final entry = JudgePromptManifest.sealEntry(
        path: 'prompts/x.md', id: 'x', version: '1.0.0', content: md);

    test('hash 相符 → 載入成功並取回本文', () {
      final m = JudgePromptManifest(entries: [entry]);
      final loaded = JudgePromptManifest.check(m, {'prompts/x.md': md});
      expect(loaded['x'], md);
    });

    test('改內容但 version 未 bump → 拒絕載入（漂移攔截）', () {
      final m = JudgePromptManifest(entries: [entry]);
      expect(
          () => JudgePromptManifest.check(
              m, {'prompts/x.md': '# rubric\n改了一個字\n'}),
          throwsA(isA<JudgeManifestException>()
              .having((e) => e.message, 'message', contains('version'))));
    });

    test('改內容且 bump version 但 hash 欄未同步重算 → 仍拒絕（hash 才是真相）',
        () {
      final staleHash = JudgePromptEntry(
          path: 'prompts/x.md',
          id: 'x',
          version: '1.1.0',
          sha256: entry.sha256); // version bump 了但 hash 沒跟著重算
      final m = JudgePromptManifest(entries: [staleHash]);
      expect(
          () => JudgePromptManifest.check(
              m, {'prompts/x.md': '# rubric\n大改\n'}),
          throwsA(isA<JudgeManifestException>()));
    });

    test('manifest JSON round-trip', () {
      final m = JudgePromptManifest(entries: [entry]);
      final m2 = JudgePromptManifest.fromJson(m.toJsonString());
      expect(m2.entries.single.sha256, entry.sha256);
      expect(m2.entries.single.version, '1.0.0');
    });

    test('檔案缺失 → 拒絕', () {
      final m = JudgePromptManifest(entries: [entry]);
      expect(() => JudgePromptManifest.check(m, {}),
          throwsA(isA<JudgeManifestException>()));
    });

    test('repo 實檔端到端：eval/judge_prompts/manifest.json ↔ md 一致', () {
      final dir = Directory('eval/judge_prompts');
      expect(dir.existsSync(), isTrue);
      final manifestFile = File('eval/judge_prompts/manifest.json');
      final m = JudgePromptManifest.fromJson(manifestFile.readAsStringSync());
      final contents = <String, String>{};
      for (final e in m.entries) {
        final f = File('${dir.path}/${e.path}');
        if (f.existsSync()) contents[e.path] = f.readAsStringSync();
      }
      final loaded = JudgePromptManifest.check(m, contents);
      expect(loaded['task_completeness'], contains('1.0'));
      expect(loaded['task_completeness'], contains('0.5'));
      expect(loaded['task_completeness'], contains('0.0'));
    });
  });
}
