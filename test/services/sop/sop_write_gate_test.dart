// sop_write_gate_test.dart
// [SOP.md 刀② 60分檔 2026-12-10] 針孔寫入通道紅隊鎖測試——切片3
//
// 覆蓋（開工令§二針孔鐵則＋§五-3 紅隊鎖——白名單外路徑寫入必失敗）：
//   正道（先證針孔會開）：
//     1. appendTrail → trails.log 尾行 append（人類手寫同格式五符號）
//     2. updateRunState → run.yaml 狀態欄（其他鍵原樣保留、四狀態合法值）
//     3. trail 既有足跡絕不覆寫（append 模式）
//   紅隊（白名單外必拒＋紅字 SopWriteViolationException）：
//     4. .. 逃逸（../victim.log、….//….//deep）
//     5. 大小寫變體（TRAILS.LOG、Trails.Log、RUN.YAML）
//     6. symlink 逃逸（root 內 symlink 指向 root 外檔案）
//     7. 白名單檔名以外的檔（master.sop.md 準覆寫、新檔 invent、目錄深層）
//     8. 非法符號 / 非法狀態值 → 拒寫
//     9. run.yaml 白名單外的鍵不更新（其他鍵原樣）
//    10. root 不存在 → 拒寫（不無中生有）
//    11. Field Notes：無現成鏈（codebase 全空）→ hook 未接＝靜默，不 invent
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/sop/sop_write_gate.dart';

void main() {
  late Directory root;
  late SopWriteGate gate;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('sop_write');
    // 最小 SOP 資料夾形態（真相源就位）
    await File('${root.path}/m.sop.md').writeAsString('---\nname: t\n---\n');
    await File('${root.path}/trails.log')
        .writeAsString('2026-12-10T08:00:00 a +\n');
    await File('${root.path}/run.yaml')
        .writeAsString('status: running\nrun_id: abc123\n');
    gate = SopWriteGate();
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  group('針孔正道——會開', () {
    test('appendTrail：尾行 append、人類手寫同格式', () async {
      await gate.appendTrail(root.path, 'pack', '+');
      final lines =
          await File('${root.path}/trails.log').readAsLines();
      expect(lines.length, 2, reason: '既有 1 行＋新 1 行');
      expect(lines.last, matches(RegExp(r'^\S+ pack \+$')));
      expect(lines.first, '2026-12-10T08:00:00 a +',
          reason: '既有足跡原樣（append 絕不覆寫）');
    });

    test('appendTrail 五符號都合法', () async {
      for (final s in ['+', '-', 'x', '~', '!']) {
        await gate.appendTrail(root.path, 'u_$s', s);
      }
      final lines =
          await File('${root.path}/trails.log').readAsLines();
      expect(lines.length, 6, reason: '初始1＋5符號各1');
      // 最後五行符號對得上
      expect(lines[1].endsWith(' u_+ +'), isTrue);
      expect(lines[2].endsWith(' u_- -'), isTrue);
      expect(lines[3].endsWith(' u_x x'), isTrue);
      expect(lines[4].endsWith(' u_~ ~'), isTrue);
      expect(lines[5].endsWith(' u_! !'), isTrue);
    });

    test('updateRunState：狀態欄替換、其他鍵原樣保留', () async {
      await gate.updateRunState(root.path,
          status: 'paused_at_gate', currentUnit: 'signoff');
      final content = await File('${root.path}/run.yaml').readAsString();
      expect(content, contains('status: paused_at_gate'));
      expect(content, contains('current_unit: signoff'));
      expect(content, contains('run_id: abc123'),
          reason: '非白名單鍵 run_id 原樣——絕不刪使用者手寫鍵');
    });

    test('updateRunState 四狀態合法值輪替', () async {
      for (final s in ['running', 'done', 'failed', 'paused_at_gate']) {
        await gate.updateRunState(root.path, status: s);
        final c = await File('${root.path}/run.yaml').readAsString();
        expect(c, contains('status: $s'));
      }
    });
  });

  group('紅隊鎖——白名單外寫入必失敗', () {
    test('.. 逃逸：../victim.log 必拒', () async {
      final victim = File(
          '${root.parent.path}/victim_${root.path.hashCode}.log');
      expect(
        () => gate.assertPathAllowed(root.path, '${root.path}/../${victim.uri.pathSegments.last}'),
        throwsA(isA<SopWriteViolationException>()),
      );
    });

    test('.. 多層逃逸：../../..//deep 必拒', () async {
      expect(
        () => gate.assertPathAllowed(
            root.path, '${root.path}/../../deep/secret.log'),
        throwsA(isA<SopWriteViolationException>()),
      );
    });

    test('大小寫變體：TRAILS.LOG 必拒（大小寫敏感）', () async {
      expect(
        () => gate.assertPathAllowed(root.path, '${root.path}/TRAILS.LOG'),
        throwsA(isA<SopWriteViolationException>()),
      );
    });

    test('大小寫變體：Trails.Log / RUN.YAML / Run.yaml 必拒', () async {
      for (final f in ['Trails.Log', 'RUN.YAML', 'Run.yaml', 'TRAILS.log']) {
        expect(
          () => gate.assertPathAllowed(root.path, '${root.path}/$f'),
          throwsA(isA<SopWriteViolationException>()),
          reason: '$f 應被拒',
        );
      }
    });

    test('symlink 逃逸：root 內符號連結指向 root 外必拒', () async {
      final outside = await Directory.systemTemp.createTemp('sop_out');
      await File('${outside.path}/evil.log').writeAsString('靶');
      final link = Link('${root.path}/trails.log.attack');
      // 先放一個名字不在白名單的 symlink——路徑檢查就拒
      expect(
        () => gate.assertPathAllowed(root.path, link.path),
        throwsA(isA<SopWriteViolationException>()),
      );
      await outside.delete(recursive: true);
    });

    test('symlink 白名單檔名指向外部：resolve 後逃逸必拒', () async {
      final outside = await Directory.systemTemp.createTemp('sop_out2');
      final target = File('${outside.path}/stolen.log');
      await target.writeAsString('root 外靶');

      // 攻擊：root/run.yaml 是 symlink → 指向 root 外檔
      final realRun = File('${root.path}/run.yaml');
      final saved = await realRun.readAsString();
      await realRun.delete();
      await Link('${root.path}/run.yaml').create(target.path);

      expect(
        () => gate.assertPathAllowed(root.path, '${root.path}/run.yaml'),
        throwsA(isA<SopWriteViolationException>()),
        reason: '白名單檔名但實體逃逸 root——resolve 後仍必拒',
      );

      // 復原
      await Link('${root.path}/run.yaml').delete();
      await realRun.writeAsString(saved);
      await outside.delete(recursive: true);
    });

    test('白名單檔名以外的檔必拒：master.sop.md（準覆寫契約本體）', () async {
      expect(
        () => gate.assertPathAllowed(root.path, '${root.path}/m.sop.md'),
        throwsA(isA<SopWriteViolationException>()),
      );
    });

    test('新檔 invent 必拒：notes.md、journal.txt', () async {
      for (final f in ['notes.md', 'journal.txt', 'data.json']) {
        expect(
          () => gate.assertPathAllowed(root.path, '${root.path}/$f'),
          throwsA(isA<SopWriteViolationException>()),
        );
      }
    });

    test('多層子目錄必拒：units/deep/x.log', () async {
      expect(
        () => gate.assertPathAllowed(
            root.path, '${root.path}/units/deep/x.log'),
        throwsA(isA<SopWriteViolationException>()),
      );
    });

    test('絕對路徑偽裝必拒：/etc/passwd、~/.ssh/id_rsa', () async {
      expect(
        () => gate.assertPathAllowed(root.path, '/etc/passwd'),
        throwsA(isA<SopWriteViolationException>()),
      );
      expect(
        () => gate.assertPathAllowed(
            root.path, '${Platform.environment['HOME']}/.ssh/id_rsa'),
        throwsA(isA<SopWriteViolationException>()),
      );
    });

    test('非法 trail 符號必拒：O、OK、✓（只認五符號）', () async {
      for (final s in ['O', 'OK', '✓', '+x', '']) {
        await expectLater(
          gate.appendTrail(root.path, 'u', s),
          throwsA(isA<SopWriteViolationException>()),
          reason: '符號「$s」應被拒',
        );
      }
      // 檔案沒被動過
      final lines =
          await File('${root.path}/trails.log').readAsLines();
      expect(lines.length, 1);
    });

    test('非法狀態值必拒：halted、error、completed（只認四狀態）', () async {
      for (final s in ['halted', 'error', 'completed', 'paused']) {
        await expectLater(
          gate.updateRunState(root.path, status: s),
          throwsA(isA<SopWriteViolationException>()),
          reason: '狀態「$s」應被拒',
        );
      }
      final c = await File('${root.path}/run.yaml').readAsString();
      expect(c, contains('status: running'), reason: '原值未被動');
    });

    test('root 不存在必拒（不無中生有）', () async {
      await expectLater(
        gate.appendTrail('${root.path}/ghost', 'a', '+'),
        throwsA(isA<SopWriteViolationException>()),
      );
      expect(Directory('${root.path}/ghost').existsSync(), isFalse);
    });
  });

  group('Field Notes 誠實邊界', () {
    test('fieldNotesHook 未接＝靜默（codebase 無 Field Notes 鏈，不 invent）',
        () async {
      var called = 0;
      final gateWithHook = SopWriteGate(
        fieldNotesHook: (root, note) async => called++,
      );
      await gateWithHook.appendTrail(root.path, 'u', '+');
      expect(called, 1, reason: '接了鉤就記');

      await gate.appendTrail(root.path, 'u', '+'); // 未接＝不炸不記
      expect(
          await File('${root.path}/trails.log').readAsLines(), hasLength(3));
    });
  });
}
