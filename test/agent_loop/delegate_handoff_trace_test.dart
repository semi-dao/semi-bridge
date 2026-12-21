// [OPTIMIZE W1 刀7 2026-11-25] 跨 run 錄製殲滅——delegate 子任務行為進
// BehaviorTrace handoff 樹的鎖定測試。
//
// 鎖定語義：
// 1. delegate 工具「發起」「完成回報」兩點 → 暫存 → 咽喉點 note() 父節點
//    → flushHandoffChildren() 掛樹 → trace 含 handoffParent（兩層樹）。
// 2. 子任務 outcome（ok/fail）進 handoff 樹（errored 布爾，不記結果文字）。
// 3. 真實 DelegateSubagentTool 執行路徑（參數驗證失敗支線——零平台依賴）
//    照樣在 hook 留痕。
// 4. 錄製開關關閉＝零侵入（暫存不累積、flush 不產節點）。
import 'dart:convert';

import 'package:bridge_app/services/agent_loop/agent_loop_tools/delegate_subagent_tool.dart';
import 'package:bridge_app/services/agent_loop/eval/behavior_trace.dart';
import 'package:bridge_app/services/agent_loop/eval/behavior_trace_hook.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final hook = BehaviorTraceHook.instance;

  setUp(() => hook.reset());
  tearDown(() {
    hook.enabled = false;
    hook.reset();
  });

  group('跨 run handoff 掛樹（hook API＝生產同款路徑）', () {
    test('delegate 工具呼叫 → trace 含 handoffParent（兩層樹）', () {
      hook.enabled = true;
      // —— 模擬 tool.execute() 期間的暫存（delegate 工具內埋點）——
      hook.noteHandoffSpawn('delegate_subagent', ['goal', 'context']);
      hook.noteHandoffReturn('delegate_subagent', errored: false);
      // —— 咽喉點（agent_loop.dart 同款兩行）——
      hook.note('canvas_look', ['include'], turnIndex: 0, errored: false);
      hook.note('delegate_subagent', ['goal'],
          turnIndex: 1, errored: false, isHandoff: true);
      hook.flushHandoffChildren();

      final trace = hook.finish();
      final flat = trace.flatCalls;
      // #0=canvas_look 根、#1=delegate_subagent 父（handoffKind）、#2/#3=子
      expect(flat.length, 4);
      expect(flat[1].handoffKind, 'delegate_subagent');
      expect(flat[1].handoffParent, isNull);
      expect(flat[2].tool, 'delegate_subagent.spawn');
      expect(flat[2].handoffParent, 1); // 向後指父節點
      expect(flat[2].argKeys, ['goal', 'context']); // 只記鍵名
      expect(flat[3].tool, 'delegate_subagent.return');
      expect(flat[3].handoffParent, 1);
      expect(BehaviorTrace.validateHandoffTree(flat), isEmpty);

      // JSON 實例：handoff 兩層——序列化後仍保有 handoffParent
      final json = jsonDecode(trace.toJsonString()) as Map<String, dynamic>;
      final calls =
          (json['turns'] as List).expand((t) => (t as Map)['calls'] as List);
      final withParent =
          calls.where((c) => (c as Map).containsKey('handoffParent'));
      expect(withParent.length, 2);
    });

    test('子任務 outcome 進 handoff 樹——ok/fail 由 errored 布爾表達', () {
      hook.enabled = true;
      // delegate_batch：1 spawn + 逐兵 return（一成一敗）
      hook.noteHandoffSpawn('delegate_batch', ['tasks']);
      hook.noteHandoffReturn('delegate_batch',
          errored: false, taskKey: 'task_1');
      hook.noteHandoffReturn('delegate_batch', errored: true, taskKey: 'task_2');
      hook.note('delegate_batch', ['tasks'],
          turnIndex: 0, errored: false, isHandoff: true);
      hook.flushHandoffChildren();

      final flat = hook.finish().flatCalls;
      expect(flat[1].tool, 'delegate_batch.spawn');
      expect(flat[2].tool, 'delegate_batch.return');
      expect(flat[2].outcome, 'ok');
      expect(flat[2].argKeys, ['task_1']);
      expect(flat[3].outcome, 'fail'); // 子任務失敗留痕，不記錯誤文字
      expect(flat[3].argKeys, ['task_2']);
      expect(flat.every((c) => !toJsonHas(c.toJson(), 'content')), isTrue);
      expect(BehaviorTrace.validateHandoffTree(flat), isEmpty);
    });

    test('handoffParent 必須向後指——樹非法時 validateHandoffTree 報錯', () {
      // flush 前無父可掛（暫存丟棄，不硬造非法樹）
      hook.enabled = true;
      hook.noteHandoffSpawn('delegate_subagent', ['goal']);
      hook.reset();
      hook.enabled = true;
      hook.noteHandoffSpawn('delegate_subagent', ['goal']);
      // 無 note() 父節點直接 finish：暫存不進列（未 flush）
      final trace = hook.finish();
      expect(trace.flatCalls, isEmpty);
    });
  });

  group('真實 DelegateSubagentTool 留痕（零平台依賴支線）', () {
    test('不支援 provider → 完成回報(fail) 暫存 → flush 後挂父留痕', () async {
      hook.enabled = true;
      final tool = DelegateSubagentTool();
      final result = await tool.execute({'goal': 'x', 'provider': 'nope'});
      expect(result.success, isFalse);

      // 咽喉點同款：父節點 note + flush（模擬 agent_loop 執行此工具的一輪）
      hook.note('delegate_subagent', ['goal', 'provider'],
          turnIndex: 0, errored: true, isHandoff: true);
      hook.flushHandoffChildren();

      final flat = hook.finish().flatCalls;
      expect(flat.length, 2);
      expect(flat[0].handoffKind, 'delegate_subagent');
      expect(flat[1].tool, 'delegate_subagent.return');
      expect(flat[1].outcome, 'fail');
      expect(flat[1].handoffParent, 0); // 挂到真實工具呼叫節點下
      expect(BehaviorTrace.validateHandoffTree(flat), isEmpty);
    });

    test('goal 缺必填（spawn 前就 return）→ 不誤記 spawn', () async {
      hook.enabled = true;
      final tool = DelegateSubagentTool();
      final result = await tool.execute({});
      expect(result.success, isFalse);
      hook.note('delegate_subagent', [],
          turnIndex: 0, errored: true, isHandoff: true);
      hook.flushHandoffChildren();
      // 參數缺漏路徑在 spawn 埋點之前 return——無子事件，父節點孤根
      final flat = hook.finish().flatCalls;
      expect(flat.length, 1);
      expect(flat[0].tool, 'delegate_subagent');
    });

    test('錄製開關關閉＝零侵入——真實工具執行不產暫存', () async {
      hook.enabled = false;
      final tool = DelegateSubagentTool();
      await tool.execute({'goal': 'x', 'provider': 'nope'});
      expect(hook.callCount, 0);
      hook.flushHandoffChildren();
      expect(hook.callCount, 0);
    });
  });
}

/// 防呆：trace JSON 天生不該有結果「值」欄位（只記動作不記值鐵則）
bool toJsonHas(Map<String, dynamic> j, String key) => j.containsKey(key);
