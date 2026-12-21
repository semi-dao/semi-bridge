// meaning_gauge_service_test.dart
// [向量庫補完計劃 §C2 2026-12-20] 意義雷達讀側單測——
// fixture 從 brain_state 兩份真報告截片段做成（drift significant_topics 3 條
// ＋ trajectory stuck_list 4 條／宣稱 stuck_count=28 保留截短差異），
// 經 MeaningGaugeService.testDirOverride 注入 tmp 目錄。
//
// 鎖定行為：真格式解析、缺檔降級（單缺/雙缺）、stale 旗標（>7 天）、
// 排序（漂移 maxRate 降序／打轉 members 降序）、打轉 count 以宣稱數為準、
// 原生產格式 stalled_topics 退回路徑。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/life_tree/meaning_gauge_service.dart';

/// 真檔截取（2026-12-20 自 brain_state/drift_report_v1.json significant_topics
/// 前 3 條 + cluster_count/significant_count；格式欄位一律保留原樣）
const driftFixture = '''
{
  "generated_at": "2026-12-19T20:52:31.100788",
  "significance_threshold": 0.03,
  "bucket_ms": 7776000000,
  "significant_topics": [
    {"topic": "合作備忘錄草案", "members": 3, "max_rate": 1.029999,
     "significant_steps": [{"from": "2026-09-04T08:00:00.000",
       "to": "2026-12-03T08:00:00.000", "bucket_gap": 1,
       "rate": 1.029999, "significant": true}]},
    {"topic": "團隊簡介", "members": 8, "max_rate": 1.016642,
     "significant_steps": [{"from": "2026-09-04T08:00:00.000",
       "to": "2026-12-03T08:00:00.000", "bucket_gap": 1,
       "rate": 1.016642, "significant": true}]},
    {"topic": "龍舌蘭", "members": 154, "max_rate": 0.0412,
     "significant_steps": [{"from": "2026-06-06T08:00:00.000",
       "to": "2026-09-04T08:00:00.000", "bucket_gap": 1,
       "rate": 0.0412, "significant": true}]}
  ],
  "cluster_count": 288,
  "significant_count": 25
}''';

/// 真檔截取（trajectory_report_v1.json 煙霧重建格式：scanned_at/clusters_total/
/// stuck_count=28 宣稱/stuck_list 前 4 條（真檔清單本就短於宣稱數，保留差異）/
/// sample_most_moved/note）
const trajectoryFixture = '''
{
  "scanned_at": "2026-12-19T20:45",
  "clusters_total": 93,
  "stuck_count": 28,
  "stuck_list": [
    {"cluster": "畫布工作流", "members": 2, "length": 0.0358, "stuck": true},
    {"cluster": "國度人才培訓", "members": 11, "length": 0.0264, "stuck": true},
    {"cluster": "雙層架構提案", "members": 4, "length": 0.0456, "stuck": true},
    {"cluster": "山門若水", "members": 3, "length": 0.0119, "stuck": true}
  ],
  "sample_most_moved": [
    {"cluster": "團隊簡介", "members": 24, "length": 1.0036, "stuck": false}
  ],
  "note": "指挥官重現煙霧（特攻 smoke 腳本自清，報告檔重建成）"
}''';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('meaning_gauge');
    MeaningGaugeService.testDirOverride = dir.path;
  });
  tearDown(() {
    MeaningGaugeService.resetForTest();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  void write(String name, String content) =>
      File('${dir.path}/$name').writeAsStringSync(content);

  test('真格式解析：兩份報告齊全 → 儀表完整塌縮', () {
    write('drift_report_v1.json', driftFixture);
    write('trajectory_report_v1.json', trajectoryFixture);
    final g = MeaningGaugeService.instance.readGauge()!;
    expect(g.driftItems.length, 3);
    expect(g.driftCount, 3);
    // count 以宣稱 stuck_count=28 為準（清單被截短到 4 條）
    expect(g.stalledCount, 28);
    expect(g.stalledItems.length, 4);
    expect(g.clustersTotal, 288); // 兩份取較大（288 > 93）
    expect(g.scannedAt, isNotNull);
    expect(g.hasData, isTrue);
  });

  test('缺檔降級：兩份都缺 → null（不擲錯）', () {
    expect(MeaningGaugeService.instance.readGauge(), isNull);
  });

  test('缺檔降級：單缺軌跡報告 → 漂移側照常顯示、打轉清單空', () {
    write('drift_report_v1.json', driftFixture);
    final g = MeaningGaugeService.instance.readGauge()!;
    expect(g.driftItems.length, 3);
    expect(g.stalledItems, isEmpty);
    expect(g.stalledCount, 0);
    expect(g.clustersTotal, 288);
  });

  test('缺檔降級：單缺漂移報告 → 打轉側照常顯示', () {
    write('trajectory_report_v1.json', trajectoryFixture);
    final g = MeaningGaugeService.instance.readGauge()!;
    expect(g.driftItems, isEmpty);
    expect(g.stalledCount, 28);
    expect(g.clustersTotal, 93);
  });

  test('破 JSON 檔 → 等同缺檔（解析失敗誠實降級）', () {
    write('drift_report_v1.json', '{「這不是 json');
    write('trajectory_report_v1.json', trajectoryFixture);
    final g = MeaningGaugeService.instance.readGauge()!;
    expect(g.driftItems, isEmpty);
    expect(g.stalledCount, 28);
  });

  test('stale 旗標：報告超過 7 天 → isStale=true', () {
    write('drift_report_v1.json', driftFixture); // generated 2026-12-19
    write('trajectory_report_v1.json', trajectoryFixture);
    final fresh = MeaningGaugeService.instance
        .readGauge(now: DateTime.parse('2026-12-22T00:00:00'))!;
    expect(fresh.isStale, isFalse);
    final old = MeaningGaugeService.instance
        .readGauge(now: DateTime.parse('2027-01-05T00:00:00'))!; // +17 天
    expect(old.isStale, isTrue);
  });

  test('排序：漂移清單依 max_rate 降序', () {
    write('drift_report_v1.json', driftFixture);
    final g = MeaningGaugeService.instance.readGauge()!;
    expect(g.driftItems.map((e) => e.topic).toList(),
        ['合作備忘錄草案', '團隊簡介', '龍舌蘭']);
    expect(g.driftItems.first.maxRate, closeTo(1.029999, 1e-9));
  });

  test('排序：打轉清單依 members 降序', () {
    write('trajectory_report_v1.json', trajectoryFixture);
    final g = MeaningGaugeService.instance.readGauge()!;
    expect(g.stalledItems.map((e) => e.topic).toList(),
        ['國度人才培訓', '雙層架構提案', '山門若水', '畫布工作流']);
  });

  test('原生產格式相容：無 stuck_list 時退回 stalled_topics（cluster/topic 鍵通吃）',
      () {
    write('trajectory_report_v1.json', jsonEncode({
      'generated_at': '2026-12-19T20:45:00.000',
      'stall_threshold': 0.05,
      'stalled_topics': [
        {'topic': '舊格式議題', 'members': 5, 'length': 0.02, 'single': false},
        {'cluster': '鍵名不同議題', 'members': 2, 'length': 0.01},
      ],
      'stalled_count': 2,
    }));
    final g = MeaningGaugeService.instance.readGauge()!;
    expect(g.stalledItems.length, 2);
    expect(g.stalledItems.first.topic, '舊格式議題'); // members 5 > 2
    expect(g.stalledItems[1].topic, '鍵名不同議題');
    expect(g.stalledCount, 2);
  });

  test('兩份時間取較新者作為掃描時間', () {
    write('drift_report_v1.json', driftFixture); // 20:52:31
    write('trajectory_report_v1.json', trajectoryFixture); // 20:45
    final g = MeaningGaugeService.instance.readGauge()!;
    expect(g.scannedAt!.isAfter(DateTime.parse('2026-12-19T20:50:00')), isTrue);
  });
}
