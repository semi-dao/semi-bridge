// 安檢跑批（test harness 包裝——dart run 被 flutter 汙染，借 test runner 跑）
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/slots/hermes_skills_gate.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Hermes skills 入境安檢跑批', () async {
    final home = Platform.environment['HOME']!;
    // 公開版 2026-12-28：依賴開發機真環境（CI runner 無此物）→ skip 非 fail。
    if (!Directory('$home/Documents/skills').existsSync()) {
      markTestSkipped('開發機 ~/Documents/skills/ 不存在（CI 環境）');
      return;
    }
    final localSkills = Directory('$home/Documents/skills')
        .listSync()
        .whereType<File>()
        .map((f) => f.path.split('/').last.replaceAll('.md', ''))
        .toSet();

    final reports = await HermesSkillsGate.audit(
      hermesSkillsDir: '$home/.hermes/skills',
      existingSkillNames: localSkills,
    );

    await HermesSkillsGate.writeReport(
        reports, '/tmp/hermes_skills_audit_report.md');

    final green = reports.where((r) => r.verdict == 'GREEN').length;
    final yellow = reports.where((r) => r.verdict == 'YELLOW').length;
    final red = reports.where((r) => r.verdict == 'RED').length;
    final skip = reports.where((r) => r.verdict == 'SKIP_LOCAL').length;
    // ignore: avoid_print
    print('RESULT 總計 ${reports.length}：GREEN=$green YELLOW=$yellow RED=$red SKIP=$skip');
    expect(reports, isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
