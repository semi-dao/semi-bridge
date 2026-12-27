import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_tools/run_terminal_tool.dart';

/// [刀T1b 2026-12-27] 可卸除式卷宗（/Volumes）探針補洞——病例：取用 DATA 碟
/// 時 TCC 彈「可卸除式卷宗」視窗，T1 四目錄探針沒涵蓋→工具無聲卡 600 秒。
void main() {
  group('刀T1b：/Volumes 引用一律先探針', () {
    test('絕對路徑命中', () {
      expect(detectPrivacyDirReference('ls /Volumes/DATA'), '/Volumes');
    });
    test('帶檔名也命中', () {
      expect(detectPrivacyDirReference('cat /Volumes/DATA/x.txt'), '/Volumes');
    });
    test('普通指令不誤傷', () {
      expect(detectPrivacyDirReference('ls ~/Desktop'), 'Desktop');
      expect(detectPrivacyDirReference('grep foo lib/'), isNull);
    });
  });
  group('刀T1b：探針判定沿用 T1 規則', () {
    test('扣住（5s timeout）→ blocked', () async {
      final blocked = await probePrivacyDir('/Volumes',
          runner: (_) async => (-1, ''));
      expect(blocked, isTrue);
    });
    test('放行 → not blocked', () async {
      final blocked = await probePrivacyDir('/Volumes',
          runner: (_) async => (0, ''));
      expect(blocked, isFalse);
    });
  });
}
