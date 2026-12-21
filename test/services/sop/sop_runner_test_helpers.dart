// sop_runner_test_helpers.dart
// [SOP.md 刀② 60分檔] 測試共用假件——FakeSeam 注入接縫＋copyDir 乾淨副本
import 'dart:io';

import 'package:bridge_app/services/sop/sop_contract.dart';
import 'package:bridge_app/services/sop/sop_runner.dart';

/// 假接縫——記錄呼叫序，模擬成功/指定失敗（不真跑任何工具）。
class FakeSeam extends SopUnitSeam {
  @override
  String get seamName => 'FakeSeam';

  final List<String> calls = [];
  final Set<String> failUnits;
  FakeSeam({this.failUnits = const {}});

  @override
  Future<SopUnitRunResult> runUnit(
    SopContract contract,
    SopUnit unit, {
    Map<String, String> upstreamOutputs = const {},
  }) async {
    calls.add(unit.id);
    if (failUnits.contains(unit.id)) {
      return SopUnitRunResult(
        unitId: unit.id,
        success: false,
        symbol: 'x',
        output: '',
        error: '模擬失敗',
      );
    }
    return SopUnitRunResult(
      unitId: unit.id,
      success: true,
      symbol: '+',
      output: '${unit.id} 產出',
    );
  }
}

/// 資料夾副本（絕不改 fixture 正本——測試鐵則）。
Future<void> copyDir(Directory src, Directory dest) async {
  await dest.create(recursive: true);
  for (final e in src.listSync(followLinks: false)) {
    if (e is File) {
      await File('${dest.path}/${e.uri.pathSegments.last}')
          .writeAsBytes(await e.readAsBytes());
    } else if (e is Directory) {
      final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
      await copyDir(e, Directory('${dest.path}/$name'));
    }
  }
}
