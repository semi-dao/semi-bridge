// live_coverage_probe_test.dart — [清單1-P3] 真抽樣本（tagged: live, 預設跳過）
// 不是回歸測試——是 coverage 實跑取證工具。跑法：
//   flutter test test/services/live_coverage_probe_test.dart --dart-define=LIVE_PROBE=1
// 或直接：
//   flutter test test/services/live_coverage_probe_test.dart -n live --dart-define=LIVE_PROBE=1

import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/services/entity_graph/concept_extractor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 只有明確 --dart-define=LIVE_PROBE=1 才跑（CI/日常回歸不碰 DGX）
  final live = const bool.fromEnvironment('LIVE_PROBE');

  test('live: 真抽 5 檔 vault 文字（DGX 蜂兵）→ coverage 數字', () async {
    if (!live) {
      // skip: 回歸環境不打 DGX（禮貌鐵則）
      return;
    }
    final dbPath =
        '${Platform.environment['HOME']}/Library/Application Support/farm.test.bridgeApp/brain_container.db';
    // 只讀取——絕不寫真庫（probe 是取證不是污染）
    final db = sqlite3ReadOnly(dbPath);

    final rows = db.select(
      "SELECT id, substr(content,1,60) AS head FROM memories "
      "WHERE archived = 0 AND length(content) > 20 "
      "ORDER BY created_at DESC LIMIT 5",
    );

    // ignore: avoid_print
    print('─── 真抽樣本（5 檔，DGX qwen3.8-flash-next）───');
    for (final row in rows) {
      final result = await ConceptExtractor.instance.extractFromText(
        sourceId: row['id'] as String,
        text: (row['head'] as String),
      );
      // ignore: avoid_print
      print('檔 ${row['id']}：ok=${result.ok} '
          '關係數=${result.relations.length}');
      for (final r in result.relations) {
        // ignore: avoid_print
        print('  ${r.sourceLabel} —${r.relationType.name}→ ${r.targetLabel} '
            '(${r.confidence.name})');
      }
    }
  }, skip: !live);
}

// 只讀開 sqlite（file: URI + immutable 防意外寫）
dynamic sqlite3ReadOnly(String path) {
  return _SqliteReadOnlyDelegate(path);
}

class _SqliteReadOnlyDelegate {
  // 用 sqlite3 command-line 只讀查——避免 test 環境載 sqlite3 native 讀真庫
  final String dbPath;
  _SqliteReadOnlyDelegate(this.dbPath);

  List<Map<String, dynamic>> select(String sql) {
    final proc = Process.runSync(
        'sqlite3', ['-readonly', dbPath, '-json', sql]);
    final out = proc.stdout as String;
    if (out.trim().isEmpty) return [];
    final List<dynamic> decoded = jsonDecode(out) as List<dynamic>;
    return decoded.cast<Map<String, dynamic>>();
  }
}
