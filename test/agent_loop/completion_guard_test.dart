import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/completion_guard.dart';

/// [封頂刀 V1/H1 2026-12-28] 用昨晚兩個真實病例當斷言。
typedef T = GuardTurn;

T _t(String tool, {bool ok = true, String? cmd}) =>
    (tool: tool, success: ok, cmd: cmd);

void main() {
  group('ToolIntent 分類', () {
    test('run_terminal 看指令不看工具名（昨晚 20 刀病例）', () {
      expect(ToolIntent.of('run_terminal', cmd: 'find ~/Library -name "*.json"'),
          ToolIntent.explore);
      expect(ToolIntent.of('run_terminal', cmd: 'ls -la ~/Desktop'),
          ToolIntent.explore);
      expect(ToolIntent.of('run_terminal', cmd: 'cat foo.txt | grep bar'),
          ToolIntent.explore);
      expect(ToolIntent.of('run_terminal', cmd: 'flutter test test/agent_loop/'),
          ToolIntent.advance);
      expect(ToolIntent.of('run_terminal', cmd: 'echo x > out.txt'),
          ToolIntent.advance);
      expect(ToolIntent.of('run_terminal', cmd: 'git commit -m fix'),
          ToolIntent.advance);
      expect(ToolIntent.of('run_terminal', cmd: 'grep foo bar | tee baz.txt'),
          ToolIntent.advance);
      expect(ToolIntent.of('run_terminal', cmd: 'ls 2>/dev/null'),
          ToolIntent.explore, reason: '2> 是 stderr 重導向不是寫入');
    });
    test('驗證型優先於探索型（get_node_params 是 verify）', () {
      expect(ToolIntent.of('get_node_params'), ToolIntent.verify);
      expect(ToolIntent.of('canvas_get_node'), ToolIntent.verify);
      expect(ToolIntent.of('read_app_log'), ToolIntent.verify);
    });
    test('推進型', () {
      for (final n in ['canvas_add_node', 'write_file', 'patch_source_file',
          'run_terminal', 'set_node_params', 'canvas_connect']) {
        expect(ToolIntent.of(n), ToolIntent.advance, reason: n);
      }
    });
    test('探索型', () {
      for (final n in ['read_source_file', 'compass_seek', 'compass_toolseek',
          'ui_get_state', 'web_search', 'ls_dir']) {
        expect(ToolIntent.of(n), ToolIntent.explore, reason: n);
      }
    });
    test('拿不準＝other（保守不觸發）', () {
      expect(ToolIntent.of('generate_image'), ToolIntent.other);
      expect(ToolIntent.of('memory_recall'), ToolIntent.other);
    });
  });

  group('H1 卡住會喊（昨晚 20 刀病例）', () {
    test('昨晚真實病例：run_terminal 跑 find/ls/cat 連 6 刀 → streak 6', () {
      final turns = <T>[
        _t('compass_seek'),
        _t('run_terminal', cmd: 'find ~/Library/Application\ Support -name "*.json"'),
        _t('run_terminal', cmd: 'cat schedule_store.json'),
        _t('run_terminal', cmd: 'ls -la ~/Library/Application\ Support/farm.test.bridgeApp'),
        _t('run_terminal', cmd: 'grep -rn "schedule" lib/services/'),
        _t('run_terminal', cmd: 'cat schedule_jobs.json'),
      ];
      expect(explorationStreak(turns), 6);
    });
    test('純探索 6 刀 → 觸發閘', () {
      final turns = <T>[
        for (var i = 0; i < 6; i++) _t('compass_seek'),
      ];
      expect(explorationStreak(turns), 6);
      expect(explorationStreak(turns) >= 6, isTrue);
    });
    test('探索中夾推進 → 歸零', () {
      final turns = <T>[
        _t('compass_seek'),
        _t('compass_seek'),
        _t('compass_seek'),
        _t('canvas_add_node'),
        _t('compass_seek'),
      ];
      expect(explorationStreak(turns), 1);
    });
    test('失敗的探索也算卡（模型一直重試同路）', () {
      final turns = <T>[
        for (var i = 0; i < 7; i++) _t('read_source_file', ok: false),
      ];
      expect(explorationStreak(turns), 7);
    });
  });

  group('V1 完成前先驗（昨晚假成功病例）', () {
    test('canvas_add_node 後直接收工 → 缺驗', () {
      final turns = <T>[
        _t('ui_get_state'),
        _t('canvas_add_node'),
      ];
      expect(needsVerifyBeforeDone(turns), isTrue);
    });
    test('add_node → get_node_params → 收工：已驗，放行', () {
      final turns = <T>[
        _t('canvas_add_node'),
        _t('get_node_params'),
      ];
      expect(needsVerifyBeforeDone(turns), isFalse);
    });
    test('先驗後改：驗證在推進之前不算數', () {
      final turns = <T>[
        _t('get_node_params'),
        _t('canvas_add_node'),
      ];
      expect(needsVerifyBeforeDone(turns), isTrue);
    });
    test('純問答零工具 → 不需驗', () {
      expect(needsVerifyBeforeDone(<T>[]), isFalse);
    });
    test('推進失敗（success=false）不算推進', () {
      final turns = <T>[
        _t('canvas_add_node', ok: false),
      ];
      expect(needsVerifyBeforeDone(turns), isFalse);
    });
    test('寫檔後跑測試算驗證', () {
      final turns = <T>[
        _t('write_file'),
        _t('run_test'),
      ];
      expect(needsVerifyBeforeDone(turns), isFalse);
    });
  });

  group('nudge 文案', () {
    test('H1 帶刀數、禁止再探索、要 TASK_DONE', () {
      final s = stuckNudge(7);
      expect(s, contains('7 刀'));
      expect(s, contains('不要再呼叫任何探索工具'));
      expect(s, contains('[[TASK_DONE]]'));
    });
    test('V1 要先驗再結論', () {
      expect(verifyNudge(), contains('驗完再給結論'));
    });
  });
}
