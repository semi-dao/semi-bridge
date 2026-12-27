// run_terminal_tcc_test.dart
// [TCC 兩刀 2026-12-27] 驗收鎖（案卷：OPENCODE-UPGRADE/案卷-run_terminal-TCC隱私目錄卡死-v0.1）
//
// (a) 探針判定純函式：detectPrivacyDirReference——~/Desktop、$HOME/Documents、
//     絕對路徑變體都算；非路徑段邊界（DesktopBridge）不算。
// (b) 白話提示訊息含「系統設定」與「隱私」字樣。
// (c) killAllActiveProcesses 無現役行程時回 0、不拋錯。
// (d) 探針核心 isPrivacyProbeBlocked／probePrivacyDir（可注入 runner，
//     不依賴 TCC 環境）。
// (e) execute 端到端：注入式探針被扣住時直接回白話 failure，不起真行程。
//
// 鐵則：不跑真 TCC 環境（結果依機器授權狀態而異），探針一律注入假 runner。

import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/core/dev_paths.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_tools/run_terminal_tool.dart';

void main() {
  group('(a) detectPrivacyDirReference——純字串判定', () {
    test('~/Desktop 命中', () {
      expect(detectPrivacyDirReference('ls ~/Desktop'), 'Desktop');
    });
    test('~/Documents/ 帶尾斜線命中', () {
      expect(detectPrivacyDirReference('ls -la ~/Documents/'), 'Documents');
    });
    test(r'$HOME/Downloads 命中', () {
      expect(detectPrivacyDirReference(r'ls $HOME/Downloads'), 'Downloads');
    });
    test(r'${HOME}/Movies 命中', () {
      expect(detectPrivacyDirReference(r'find ${HOME}/Movies -name "*.mov"'), 'Movies');
    });
    test('絕對路徑 /Users/<name>/Desktop 命中', () {
      expect(detectPrivacyDirReference('ls /Users/alice/Desktop'), 'Desktop');
      expect(detectPrivacyDirReference('ls /Users/someone_else/Documents/x.txt'), 'Documents');
    });
    test('管線/引號/分號分隔下仍命中', () {
      expect(detectPrivacyDirReference('ls "~/Desktop" | wc -l'), 'Desktop');
      expect(detectPrivacyDirReference('echo done; ls ~/Downloads'), 'Downloads');
    });
    test('子路徑 ~/Desktop/sub/file 命中（第一路徑段判斷）', () {
      expect(detectPrivacyDirReference('cat ~/Desktop/notes/todo.md'), 'Desktop');
    });
    test(r'裸相對路徑 Desktop/ 命中（工作目錄在 $HOME 下時）', () {
      expect(detectPrivacyDirReference('ls Desktop'), 'Desktop');
      expect(detectPrivacyDirReference('ls ./Documents'), 'Documents');
    });
    test('專案內目錄不誤判——DesktopBridge/myDocuments.md', () {
      expect(detectPrivacyDirReference('ls lib/DesktopBridge/widget.dart'), isNull);
      expect(detectPrivacyDirReference('cat myDocuments.md'), isNull);
      expect(detectPrivacyDirReference('grep -r Desktop lib/'), 'Desktop'); // 裸名當路徑段——保守命中（探針 5 秒兜底，誤判成本低）
    });
    test('無隱私目錄引用回 null', () {
      expect(detectPrivacyDirReference('dart analyze lib/main.dart'), isNull);
      expect(detectPrivacyDirReference('git status'), isNull);
      expect(detectPrivacyDirReference('ls /Users/alice/Developer/bridge_app'), isNull);
      expect(detectPrivacyDirReference(''), isNull);
    });
    test('四個目錄名各自命中', () {
      for (final d in kTccPrivacyDirs) {
        expect(detectPrivacyDirReference('ls ~/$d'), d);
      }
    });
  });

  group('(b) 白話提示訊息', () {
    test('kTccPrivacyHint 含「系統設定」與「隱私」', () {
      expect(kTccPrivacyHint, contains('系統設定'));
      expect(kTccPrivacyHint, contains('隱私'));
      expect(kTccPrivacyHint, contains('bridge_app'));
    });
    test('提示不含巢狀引號（agent 轉述時不會破句）', () {
      expect(kTccPrivacyHint, isNot(contains('"')));
      expect(kTccPrivacyHint, isNot(contains("'")));
    });
  });

  group('(c) killAllActiveProcesses', () {
    test('無現役行程時回 0 且不拋錯', () {
      expect(RunTerminalTool.activeProcessCount, 0);
      expect(() => RunTerminalTool.killAllActiveProcesses(), returnsNormally);
      expect(RunTerminalTool.killAllActiveProcesses(), 0);
    });
    test('連續呼叫冪等（永遠回 0、不拋）', () {
      for (var i = 0; i < 3; i++) {
        expect(RunTerminalTool.killAllActiveProcesses(), 0);
      }
      expect(RunTerminalTool.activeProcessCount, 0);
    });
  });

  group('(d) 探針核心——可注入 runner', () {
    test('exit -1（5 秒無回應）判為扣住', () {
      expect(isPrivacyProbeBlocked((-1, '')), isTrue);
    });
    test('exit -2（行程層例外）判為扣住', () {
      expect(isPrivacyProbeBlocked((-2, 'Spawn failed')), isTrue);
    });
    test('stderr 含 Operation not permitted 判為扣住', () {
      expect(isPrivacyProbeBlocked((1, 'ls: ~/Desktop: Operation not permitted')), isTrue);
    });
    test('stderr 含 permission denied 判為扣住', () {
      expect(isPrivacyProbeBlocked((1, 'permission denied')), isTrue);
    });
    test('exit 0 判為未扣住', () {
      expect(isPrivacyProbeBlocked((0, '')), isFalse);
    });
    test('exit 1 但 stderr 無權限字樣判為未扣住（一般錯誤不是 TCC）', () {
      expect(isPrivacyProbeBlocked((1, 'No such file or directory')), isFalse);
    });
    test('probePrivacyDir 用注入 runner——不碰真 shell', () async {
      var called = 0;
      final blocked = await probePrivacyDir(
        'Desktop',
        runner: (dir) async {
          called++;
          expect(dir, 'Desktop');
          return (-1, '');
        },
      );
      expect(called, 1);
      expect(blocked, isTrue);
    });
    test('probePrivacyDir 注入 runner 回正常→未扣住', () async {
      final blocked = await probePrivacyDir(
        'Movies',
        runner: (dir) async => (0, ''),
      );
      expect(blocked, isFalse);
    });
    test('probePrivacyDir runner 自己拋例外→保守判扣住（寧提示不卡死）', () async {
      final blocked = await probePrivacyDir(
        'Desktop',
        runner: (dir) async => throw StateError('boom'),
      );
      expect(blocked, isTrue);
    });
  });

  group('run_terminal execute 端到端（不起真行程）', () {
    setUp(() => RunTerminalTool.probeRunnerOverride = null);
    tearDown(() => RunTerminalTool.probeRunnerOverride = null);

    test('白名單外指令仍照舊擋（刀T1 不改白名單行為）', () async {
      final r = await RunTerminalTool().execute({'command': 'sqlite3 test.db'});
      expect(r.success, isFalse);
      expect(r.content, contains('不在白名單'));
    });
    test('空 command 照舊擋', () async {
      final r = await RunTerminalTool().execute({'command': ''});
      expect(r.success, isFalse);
    });

    test('【刀T1 核心】探針被扣住→execute 直接回白話 failure、不起真行程', () async {
      // 注入：探針 5 秒無回應（exit -1）＝TCC 彈窗扣住的典型表現。
      RunTerminalTool.probeRunnerOverride = (dir) async {
        expect(dir, 'Desktop');
        return (-1, '');
      };
      final r = await RunTerminalTool().execute({'command': 'ls ~/Desktop'});
      expect(r.success, isFalse);
      // 白話提示原樣落地（使用者/agent 一看就知道去哪裡放行）
      expect(r.content, contains('系統設定'));
      expect(r.content, contains('隱私'));
      expect(r.content, contains('bridge_app'));
      // 誠實：說了「沒有執行」就要真的沒執行——登記表必空、沒起 /bin/sh
      expect(r.content, contains('我沒有執行這條指令'));
      expect(RunTerminalTool.activeProcessCount, 0);
    });

    test('探針被拒（stderr Operation not permitted）→同樣白話 failure', () async {
      RunTerminalTool.probeRunnerOverride =
          (dir) async => (1, 'ls: ~/Desktop: Operation not permitted');
      final r = await RunTerminalTool().execute({'command': 'ls -la ~/Desktop/'});
      expect(r.success, isFalse);
      expect(r.content, contains('系統設定'));
      expect(r.content, contains('Desktop'));
    });

    test('探針正常放行（exit 0）→不擋、流程繼續到真執行', () async {
      // 探針放行後 execute 會起真 /bin/sh。用 `timeout 3`（白名單內）包一條
      // 一定失敗的 ls：本機 TCC 已放行→毫秒級 exit 非 0；未放行→3 秒被
      // timeout 砍掉 exit 124——**兩種機器狀態都在 3 秒內收尾**，測試不依賴
      // TCC 授權狀態，也不會踩到 600s 兜底。
      RunTerminalTool.probeRunnerOverride = (dir) async => (0, '');
      final r = await RunTerminalTool()
          .execute({'command': 'timeout 3 ls ~/Desktop/__tcc_probe_nonexistent_dir__'});
      // 既有行為：exit 非 0 仍 success 帶「注意」——這裡只驗流程真的走到執行層
      expect(r.success, isTrue);
      expect(r.content, contains('Exit code:'));
      expect(RunTerminalTool.activeProcessCount, 0, reason: '行程結束後登記表必除名');
    }, timeout: const Timeout(Duration(seconds: 15)));

    test('無隱私目錄引用→探針根本不跑（runner 不被呼叫）', () async {
      var called = 0;
      RunTerminalTool.probeRunnerOverride = (dir) async {
        called++;
        return (-1, '');
      };
      // 公開版：專案根動態取（工作目錄＝套件根），不寫死個人絕對路徑
      final pubspec = '${Directory.current.path}/pubspec.yaml';
      final r = await RunTerminalTool().execute({'command': 'ls $pubspec'});
      expect(called, 0, reason: '一般指令零探針開銷');
      expect(r.success, isTrue);
    });
  });
}
