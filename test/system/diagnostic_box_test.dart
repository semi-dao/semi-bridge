// [小葵 2026-10-31 黑盒子] 刀二測試——診斷黑盒子
//
// 鐵則：全部用可注入 tmp 目錄（DiagnosticBox.forTest），
// 絕不碰真 App Support（不呼叫 instance.init() 無參版本）。
//
// 覆蓋項：
// - ring buffer 上限（200 條）
// - jsonl 輪替（>1MB → .1，僅保留一份）
// - markdown 匯出含白話段＋技術附錄
// - 敏感過濾（路徑截斷到根目錄層、token 遮蔽）
import 'dart:io';

import 'package:bridge_app/services/system/diagnostic_box.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmpDir;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('diag_box_test_');
  });

  tearDown(() async {
    if (await tmpDir.exists()) {
      // [2026-11-25 測試清雷隊] box.log 的持久化走 unawaited 串行鏈，
      // 部分同步 test 結尾未 flush——全量平行跑時落盤可能晚於本 teardown，
      // delete 撞「Directory not empty / Invalid argument」誤報紅（flaky，
      // 單檔跑永不觸發）。殘餘寫入只 print 不擲錯，tmp 目錄由系統回收，
      // 故刪除失敗視為成功，不讓清理競態汙染測試結果。
      try {
        await tmpDir.delete(recursive: true);
      } catch (_) {
        // 忽略：尚有未落盤的 unawaited 寫入參戰，交給 OS 回收
      }
    }
  });

  group('ring buffer 上限', () {
    test('超過 200 條丟最舊——buffer 恆 ≤ maxEvents', () async {
      final box = DiagnosticBox.forTest(tmpDir.path);
      for (var i = 0; i < 250; i++) {
        box.log('lifecycle', 'event-$i');
      }
      await box.flush(); // 排隊中的持久化落盤（fd 有限，不可併發狂開）
      expect(box.events.length, DiagnosticBox.maxEvents);
      // 最舊的 0..49 被丟掉，最舊剩 50
      expect(box.events.first['detail'], 'event-50');
      expect(box.events.last['detail'], 'event-249');
    });

    test('recent(n) 回傳時間正序的最近 n 條', () {
      final box = DiagnosticBox.forTest(tmpDir.path);
      for (var i = 0; i < 10; i++) {
        box.log('lifecycle', 'e$i');
      }
      final r = box.recent(3);
      expect(r.length, 3);
      expect(r.first['detail'], 'e7');
      expect(r.last['detail'], 'e9');
    });
  });

  group('jsonl 持久化與輪替', () {
    test('log() 會 append 到 diagnostic_box.jsonl', () async {
      final box = DiagnosticBox.forTest(tmpDir.path);
      await box.init(baseDir: tmpDir.path);
      await box.flush(); // init 的啟動事件走同一條串行鏈——先等它落盤
      final f = File('${tmpDir.path}/diagnostic_box.jsonl');
      expect(await f.exists(), isTrue);
      final before = (await f.readAsLines()).length;
      box.log('memory', '測試事件');
      await box.flush(); // 等串行鏈落盤（race-free，不靠 sleep 猜）
      final lines = await f.readAsLines();
      expect(lines.length, before + 1);
      expect(lines.last, contains('測試事件'));
    });

    test('超過門檻輪替成 .1（僅一份）——輪替後繼續 append', () async {
      // 門檻壓小（maxBytes 可注入），不必真寫爆 1MB
      final box = DiagnosticBox.forTest(tmpDir.path, maxBytes: 500);
      await box.init(baseDir: tmpDir.path);
      for (var i = 0; i < 40; i++) {
        box.log('lifecycle', '輪替測試-$i-abcdefghijklmnopqrstuvwxyz');
      }
      await box.flush();
      final main = File('${tmpDir.path}/diagnostic_box.jsonl');
      final rotated = File('${tmpDir.path}/diagnostic_box.jsonl.1');
      expect(await main.exists(), isTrue);
      expect(await main.length(), lessThanOrEqualTo(500 + 200)); // 一條餘量
      expect(await rotated.exists(), isTrue,
          reason: '超過門檻應已輪替出 .1');
      // 再寫輪——.1 只有一份，不會長出 .2
      for (var i = 0; i < 40; i++) {
        box.log('lifecycle', '第二輪-$i-abcdefghijklmnopqrstuvwxyz');
      }
      await box.flush();
      expect(await File('${tmpDir.path}/diagnostic_box.jsonl.2').exists(),
          isFalse, reason: '輪替僅保留一份 .1，不得長出 .2');
    });

    test('重啟回載歷史（jsonl round-trip）', () async {
      final box1 = DiagnosticBox.forTest(tmpDir.path);
      await box1.init(baseDir: tmpDir.path);
      box1.log('safe_mode', '進入安全模式測試');
      await box1.flush();

      // 模擬重啟：新實例同目錄 init
      final box2 = DiagnosticBox.forTest(tmpDir.path);
      await box2.init(baseDir: tmpDir.path);
      final kinds = box2.events.map((e) => e['kind']).toList();
      expect(kinds, contains('safe_mode'),
          reason: '歷史應從 jsonl 回載，重啟不斷片');
    });
  });

  group('markdown 匯出', () {
    test('含白話摘要段與技術附錄時間軸', () {
      final box = DiagnosticBox.forTest(tmpDir.path);
      box.log('lifecycle', 'App 啟動');
      box.log('safe_mode', '進入安全模式');
      box.log('circuit_breaker', '熔斷：單輪 12000 筆超過上限');
      final md = box.exportMarkdown();
      expect(md, contains('# 橋樑 App 診斷報告'));
      expect(md, contains('## 白話摘要'));
      expect(md, contains('## 技術附錄'));
      expect(md, contains('安全模式'));
      expect(md, contains('熔斷'));
      expect(md, contains('12000'));
    });

    test('白話段會講人話：崩潰/安全模式/熔斷都有對應判讀', () {
      final box = DiagnosticBox.forTest(tmpDir.path);
      expect(box.plainSummary(), contains('沒有記錄到任何異常事件'));
      box.log('crash_log_tail', 'jetsam 線索');
      expect(box.plainSummary(), contains('異常結束'));
      box.log('safe_mode', '進入');
      expect(box.plainSummary(), contains('安全模式'));
      box.log('circuit_breaker', '跳脫');
      expect(box.plainSummary(), contains('熔斷'));
    });

    test('exportToFile 用 fallbackDir 直接寫檔（繞過 file_picker）', () async {
      final box = DiagnosticBox.forTest(tmpDir.path);
      box.log('lifecycle', '測試匯出');
      final outDir = '${tmpDir.path}/out';
      final path = await box.exportToFile(fallbackDir: outDir);
      expect(path, isNotNull);
      expect(File(path!).existsSync(), isTrue);
      expect(await File(path).readAsString(),
          contains('橋樑 App 診斷報告'));
    });
  });

  group('敏感過濾（資料主權紅線）', () {
    test('路徑消毒：絕對路徑只留根目錄層', () {
      final s = DiagnosticBox.sanitize(
          '掃描 ${Platform.environment['HOME']}/Developer/bridge_app/lib 失敗');
      expect(s, isNot(contains('bridge_app')));
      expect(s, isNot(contains('semiwasabi/Developer/bridge_app')));
      expect(s, contains('${Platform.environment['HOME']}/…'));
    });

    test('/Volumes 路徑同樣消毒', () {
      final s = DiagnosticBox.sanitize(
          '備份 /data/橋樑計劃/04-備份 進監看');
      expect(s, isNot(contains('橋樑計劃')));
      expect(s, contains('/data/…'));
    });

    test('token 遮蔽：API key 與長 hex 不外洩', () {
      final s = DiagnosticBox.sanitize('key=sk-abc123def456ghi789jkl012 ok');
      expect(s, isNot(contains('sk-abc123')));
      expect(s, contains('<已遮蔽>'));
      final s2 = DiagnosticBox.sanitize('jwt=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.xxx.yyy');
      expect(s2, isNot(contains('eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9')));
    });

    test('寫入黑盒子的事件一律先消毒（防禦縱深）', () {
      final box = DiagnosticBox.forTest(tmpDir.path);
      box.log('lifecycle', '路徑 ${Platform.environment['HOME']}/secret/notes.md 有事');
      final detail = box.events.last['detail']!;
      expect(detail, isNot(contains('secret')));
    });

    test('匯出報告全文不含未消毒的深層路徑', () {
      final box = DiagnosticBox.forTest(tmpDir.path);
      box.log('crash_log_tail', '檔案 ${Platform.environment['HOME']}/Library/Preferences/app.plist 損');
      final md = box.exportMarkdown();
      expect(md, isNot(contains('Preferences')));
      expect(md, isNot(contains('app.plist')));
    });
  });
}
