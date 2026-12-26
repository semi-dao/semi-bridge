// [刀④ 群組化轉錄 2026-12-24] projector 純函數單元測試。
//
// case 覆蓋：相鄰同類≥2 收攏／單筆不動／混插斷群／類別切換斷群／
// 專屬渲染 metadata 不参与／文字協議指紋／未歸組工具名單筆。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/models/conversation.dart';
import 'package:bridge_app/screens/desktop/widgets/transcript_grouping.dart';

Message _msg(String id, {String content = 'x', Map<String, dynamic>? meta}) =>
    Message(
      id: id,
      role: 'assistant',
      content: content,
      timestamp: DateTime(2026, 12, 24),
      metadata: meta,
    );

Message _trailMsg(String id, List<String> tools) => _msg(
      id,
      meta: {
        'actionTrail': [
          for (final t in tools)
            {'tool': t, 'ok': true},
        ]
      },
    );

Message _protocolMsg(String id, String toolName) => _msg(
      id,
      content:
          '先看一下。<<<tool_call>>{"name":"$toolName","args":{}}<<<tool_call_end>>>',
    );

Message _user(String id) => Message(
      id: id,
      role: 'user',
      content: 'user says hi',
      timestamp: DateTime(2026, 12, 24),
    );

void main() {
  group('projectTranscript', () {
    test('相鄰同類 exploration ≥2 筆 → 收成一條摘要列', () {
      final rows = projectTranscript([
        _user('u1'),
        _trailMsg('a', ['read_source_file']),
        _trailMsg('b', ['grep']),
        _trailMsg('c', ['browse']),
      ]);
      expect(rows.length, 2);
      expect(rows[0], isA<SingleRow>()); // u1
      final g = rows[1] as ToolGroupRow;
      expect(g.kind, ToolGroupKind.exploration);
      expect(g.members.length, 3);
      expect(g.summaryLabel, '看了 3 個檔案');
    });

    test('單筆工具訊息不動（不構成群）', () {
      final rows = projectTranscript([
        _user('u1'),
        _trailMsg('a', ['run_terminal']),
        _user('u2'),
      ]);
      expect(rows.length, 3);
      expect(rows.every((r) => r is SingleRow), isTrue);
    });

    test('混插斷群：中夾可見 assistant 泡泡 → 前後斷群（不足門檻散放）', () {
      final rows = projectTranscript([
        _trailMsg('a', ['read_source_file']),
        _msg('chat', content: '我先說一句話'), // 可見泡泡插隊 → 斷群
        _trailMsg('b', ['read_source_file']),
        _trailMsg('c', ['grep']),
      ]);
      expect(rows.length, 3);
      expect(rows[0], isA<SingleRow>());
      expect(rows[1], isA<SingleRow>());
      expect(rows[2], isA<ToolGroupRow>());
      expect((rows[2] as ToolGroupRow).members.length, 2);
    });

    test('工具群跨 user 訊息 → 斷群散放（拍板：user 泡泡佔列即中斷）', () {
      final rows = projectTranscript([
        _trailMsg('a', ['read_source_file']),
        _user('u1'),
        _trailMsg('b', ['read_source_file']),
      ]);
      expect(rows.length, 3);
      expect(rows.every((r) => r is SingleRow), isTrue);
    });

    test('純相鄰跨類 → 各自成組（同類相鄰才收，比照 OpenCode）', () {
      final rows = projectTranscript([
        _trailMsg('a', ['read_source_file']),
        _trailMsg('b', ['grep']),
        _trailMsg('c', ['run_terminal']),
        _trailMsg('d', ['run_terminal']),
        _trailMsg('e', ['patch_source_file']),
      ]);
      expect(rows.length, 3);
      expect((rows[0] as ToolGroupRow).kind, ToolGroupKind.exploration);
      expect((rows[1] as ToolGroupRow).kind, ToolGroupKind.execute);
      expect((rows[1] as ToolGroupRow).summaryLabel, '執行了 2 條指令');
      expect(rows[2], isA<SingleRow>()); // 單筆 modify 不足門檻散放
    });

    test('代理類歸組 delegate', () {
      final rows = projectTranscript([
        _trailMsg('a', ['delegate_subagent']),
        _trailMsg('b', ['delegate_batch']),
      ]);
      expect(rows.length, 1);
      final g = rows[0] as ToolGroupRow;
      expect(g.kind, ToolGroupKind.delegate);
      expect(g.summaryLabel, '派出 2 個子代理');
    });

    test('已有專屬渲染的 metadata（思考鏈/系統條）不参与群組', () {
      final rows = projectTranscript([
        _msg('chain',
            content: 'l1\nl2\nl3',
            meta: {'kind': 'loop_observation_chain', 'entries': 3}),
        _trailMsg('a', ['read_source_file']),
        _trailMsg('b', ['read_source_file']),
        _msg('switch', meta: {'kind': 'companion_switch'}),
      ]);
      expect(rows.length, 3);
      expect(rows[0], isA<SingleRow>()); // 思考鏈原樣
      expect(rows[1], isA<ToolGroupRow>()); // 兩筆讀檔收攏
      expect(rows[2], isA<SingleRow>()); // 系統條原樣
    });

    test('文字協議 <<<tool_call>>> 指紋也能歸組', () {
      final rows = projectTranscript([
        _protocolMsg('a', 'read_source_file'),
        _protocolMsg('b', 'browse'),
      ]);
      expect(rows.length, 1);
      final g = rows[0] as ToolGroupRow;
      expect(g.kind, ToolGroupKind.exploration);
      expect(g.members.length, 2);
    });

    test('未歸組工具名單筆不動（保守邊界）', () {
      final rows = projectTranscript([
        _trailMsg('a', ['some_custom_tool']),
        _trailMsg('b', ['another_one']),
      ]);
      // 未歸組=不是工具執行指紋→是「可見泡泡」，相鄰兩筆各自單列且互斷群
      expect(rows.length, 2);
      expect(rows.every((r) => r is SingleRow), isTrue);
    });

    test('空清單 → 空輸出', () {
      expect(projectTranscript([]), isEmpty);
    });

    test('群內第一筆也是成員，展開明細含全部成員', () {
      final msgs = [
        _trailMsg('a', ['read_source_file']),
        _trailMsg('b', ['grep']),
      ];
      final rows = projectTranscript(msgs);
      final g = rows.single as ToolGroupRow;
      expect(g.members.map((m) => m.id), ['a', 'b']);
      expect(g.groupId.startsWith('tool-group:exploration:a:'), isTrue);
    });

    test('同名多步驟泡泡（actionTrail 多工具）以首個可歸組工具分類', () {
      final rows = projectTranscript([
        _trailMsg('a', ['unknown_tool', 'read_source_file']),
        _trailMsg('b', ['grep']),
      ]);
      expect(rows.length, 1);
      expect((rows[0] as ToolGroupRow).kind, ToolGroupKind.exploration);
    });
  });

  group('classifyToolName', () {
    test('長度最長關鍵字優先（readme 不誤入 read 群前的正確性）', () {
      expect(classifyToolName('patch_source_file'), ToolGroupKind.modify);
      expect(classifyToolName('delegate_subagent'), ToolGroupKind.delegate);
      expect(classifyToolName('canvas_get_state'),
          ToolGroupKind.exploration);
      expect(classifyToolName('totally_unknown'), isNull);
    });
  });
}
