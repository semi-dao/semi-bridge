/// [OPTIMIZE W1 刀3 2026-11-24] Judge prompt manifest 版本化——防評分標準偷偷漂移
///
/// 規則：評分用 prompt 檔（.md）配一份 manifest.json，每條 prompt 記
/// sha256 + version。載入時驗 hash：
/// - 內容與 hash 相符 → 載入成功
/// - 內容變了但 version 沒 bump → **拒絕載入**（丟 [JudgeManifestException]）
/// - 內容變了且 version bump → 通過（並回報 hash 也變了，供人工確認後重鎖 hash）
///
/// 設計取自「評分標準是合約的一部分」：改 rubric 措辭=改評測定義，
/// 必須留下 version 痕跡，不許無聲漂移。
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

class JudgeManifestException implements Exception {
  final String message;
  JudgeManifestException(this.message);
  @override
  String toString() => 'JudgeManifestException: $message';
}

/// 單條 prompt 的登記資料
class JudgePromptEntry {
  /// 相對路徑（相對 manifest.json 所在目錄），例 'prompts/task_completeness.md'
  final String path;

  /// 邏輯識別名（載入後用這個取本文）
  final String id;

  /// 人工維護的版本號——改內容必 bump，否則載入拒絕
  final String version;

  /// 內容指紋（sha256 hex, 小寫）
  final String sha256;

  const JudgePromptEntry({
    required this.path,
    required this.id,
    required this.version,
    required this.sha256,
  });

  Map<String, dynamic> toJson() => {
        'path': path,
        'id': id,
        'version': version,
        'sha256': sha256,
      };

  factory JudgePromptEntry.fromJson(Map<String, dynamic> j) =>
      JudgePromptEntry(
        path: j['path'] as String,
        id: j['id'] as String,
        version: j['version'] as String,
        sha256: (j['sha256'] as String).toLowerCase(),
      );
}

/// 一份 judge prompt manifest。
///
/// 純函數核心：[check] 只吃「manifest 內容字串 + 檔名→內容 map」，
/// 不碰檔案系統；IO 載入只是外殼，測試可直接餵記憶體內容。
class JudgePromptManifest {
  static const schemaVersion = 1;

  final List<JudgePromptEntry> entries;

  const JudgePromptManifest({required this.entries});

  /// manifest.json 本文 → manifest 物件（不驗 hash，驗 hash 是 [check]）
  factory JudgePromptManifest.fromJson(String manifestJson) {
    final root = Map<String, dynamic>.from(
      const JsonDecoder().convert(manifestJson) as Map,
    );
    final sv = (root['schemaVersion'] as num?)?.toInt();
    if (sv != schemaVersion) {
      throw JudgeManifestException(
          'manifest schemaVersion=$sv，本實作只支援 $schemaVersion');
    }
    return JudgePromptManifest(
      entries: (root['prompts'] as List? ?? const [])
          .map((e) =>
              JudgePromptEntry.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
    );
  }

  static String sha256Hex(String content) =>
      sha256.convert(utf8.encode(content)).toString();

  /// 驗收並載入：[fileContents]＝路徑→本文。回傳 id→本文。
  ///
  /// 逐條規則：
  /// 1. hash 相符 → OK
  /// 2. hash 不符 → 拒絕（JudgeManifestException，附提示要 bump version）
  static Map<String, String> check(
    JudgePromptManifest manifest,
    Map<String, String> fileContents,
  ) {
    final loaded = <String, String>{};
    for (final entry in manifest.entries) {
      final content = fileContents[entry.path];
      if (content == null) {
        throw JudgeManifestException(
            'prompt「${entry.id}」檔案缺失：${entry.path}');
      }
      final actual = sha256Hex(content);
      if (actual != entry.sha256) {
        throw JudgeManifestException(
          'prompt「${entry.id}」內容與 manifest hash 不符且 version='
          '${entry.version} 未隨內容更新——評分標準漂移防線攔截。'
          '要改 rubric：改 md 後 bump version 並重算 sha256'
          '（實際 hash=$actual）。',
        );
      }
      loaded[entry.id] = content;
    }
    return loaded;
  }

  /// 產生/重鎖 manifest 用的輔助：從檔案內容算出一條 entry。
  /// （version 由呼叫端手動給——工具不自動 bump，留痕要人拍板。）
  static JudgePromptEntry sealEntry({
    required String path,
    required String id,
    required String version,
    required String content,
  }) =>
      JudgePromptEntry(
        path: path,
        id: id,
        version: version,
        sha256: sha256Hex(content),
      );

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'prompts': entries.map((e) => e.toJson()).toList(),
      };

  String toJsonString() =>
      '${const JsonEncoder.withIndent('  ').convert(toJson())}\n';
}
