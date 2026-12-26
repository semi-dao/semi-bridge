/// PluginExporter — agent-plugins.org v1.0.0 規範形包裹匯出（A線 刀 O1）
///
/// [A線 2026-10-29] 對稱於 [PluginManifest]（inbound 咽喉）的 outbound 咽喉：
/// SlotRecord + skillsDir 來源檔 → 產出 spec 相容包裹到指定目錄：
/// - `plugin.json`：`$schema` = 1.0.0 canonical id、name 過 §5.5 slug 化、
///   displayName/version/author/homepage/repository/license/keywords 全欄位
/// - `skills/<skill-name>/SKILL.md`：從 skillsDir 的 `<plugin>__<skill>.md`
///   拍平命名反查拆名還原成 spec 要求的子目錄形
/// - SemiDAO 專有（certified/permissions/origin）→
///   `extensions["net.semidao.registry"]`——**用 spec 的擴充區機制攜帶
///   我們的治理資料**，不污染核心封閉集（別的 client 會忽略未知欄位）。
///
/// 格式知識集中在 PluginManifest（進）＋PluginExporter（出）兩個咽喉點，
/// 宿主層永遠不直接碰 spec 細節。
library;

import 'dart:convert';
import 'dart:io';

import '../slots/slot_registry.dart';
import 'plugin_manifest.dart';

/// 匯出報告——數字誠實呈現
class PluginExportReport {
  /// plugin.json 寫入的絕對路徑
  final String pluginJsonPath;

  /// 實際還原成 `skills/<name>/SKILL.md` 的數
  final int exported;

  /// 拆名後不合法（路徑逃脫/空名）而跳過的數（窄失敗邊界）
  final int skipped;

  const PluginExportReport({
    required this.pluginJsonPath,
    required this.exported,
    this.skipped = 0,
  });

  @override
  String toString() => 'PluginExportReport(出 $exported、跳 $skipped)';
}

class PluginExporter {
  /// [A線 刀 O1] SemiDAO 治理資料掛載點（spec 合法的 reverse-domain 擴充區）
  static const String semidaoExtensionKey = 'net.semidao.registry';

  /// sourceRepo 為空時的 fallback repository 值（誠實標示來源）
  static const String fallbackRepository = 'https://github.com/SemiDAO/bridge_app';

  /// §5.5 slug 化——不合規的 plugin name 修成合規：
  /// 小寫化、非法字元→`-`、壓縮重複 `-`、去首尾 `-`、禁 `--`/`..`、
  /// 首尾必須字母數字、上限 64 字元。空/全非法 → `plugin` 保底。
  static String slugifyName(String raw) {
    var s = raw.trim().toLowerCase();
    s = s.replaceAll(RegExp(r'[^a-z0-9.-]'), '-');
    s = s.replaceAll(RegExp(r'\.{2,}'), '.');
    s = s.replaceAll(RegExp(r'-{2,}'), '-');
    s = s.replaceAll(RegExp(r'^[-.]+'), '');
    s = s.replaceAll(RegExp(r'[-.]+$'), '');
    if (s.length > 64) s = s.substring(0, 64);
    s = s.replaceAll(RegExp(r'[-.]+$'), '');
    if (s.isEmpty) s = 'plugin';
    return s;
  }

  /// 匯出 SlotRecord 對應的 plugin 包裹到 [outputDir]。
  ///
  /// [skillsDir]：拍平命名慣例的來源目錄——底下有
  /// `<pluginName>__<skillName>.md`。只收前綴符合 [pluginName] 的檔案
  /// （預設 pluginName = slug(record.userLabel)）。
  ///
  /// 回 null＝來源 skills 目錄不存在（呼叫方決定算不算失敗）。
  /// 空 skills 也能匯出（合法包裹，spec §6.2：缺 skills/ 不是錯誤）。
  Future<PluginExportReport?> export(
    SlotRecord record,
    Directory skillsDir,
    Directory outputDir, {
    String? pluginName,
    String? description,
    String? license,
    List<String>? keywords,
  }) async {
    if (!await skillsDir.exists()) return null;
    final name = slugifyName(pluginName ?? record.userLabel);

    // ── 收集屬於這個 plugin 的拍平 skills ──
    final prefix = '${name}__';
    final skills = <String, String>{}; // skillName -> SKILL.md 內容
    var skipped = 0;
    for (final e in skillsDir.listSync(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      if (!e.path.toLowerCase().endsWith('.md')) continue;
      final base = e.uri.pathSegments.last;
      if (!base.startsWith(prefix)) continue;
      final skillName = base
          .substring(prefix.length)
          .replaceAll(RegExp(r'\.md$', caseSensitive: false), '');
      // 紅隊基本功：拆出的 skill 名不得含路徑分隔或逃脫段
      if (skillName.isEmpty ||
          skillName.contains('/') ||
          skillName.contains('\\') ||
          skillName == '.' ||
          skillName == '..' ||
          skillName.contains('..')) {
        skipped++;
        continue;
      }
      try {
        skills[skillName] = await e.readAsString();
      } catch (_) {
        skipped++; // 讀不動只跳該 skill（窄失敗邊界）
      }
    }

    // ── 產出包裹 ──
    await outputDir.create(recursive: true);
    final repo = record.sourceRepo.trim();
    final manifest = <String, dynamic>{
      r'$schema': PluginManifest.supportedSchemaUrl,
      'name': name,
      'displayName': record.userLabel,
      'version': (record.version == null || record.version!.trim().isEmpty)
          ? '1.0.0'
          : record.version!.trim(),
      'description': description ?? '',
      'author': {'name': record.origin ?? 'SemiDAO Bridge'},
      if (repo.isNotEmpty) 'homepage': repo,
      'repository': repo.isNotEmpty ? repo : fallbackRepository,
      'license': license ?? '',
      'keywords': keywords ??
          (record.category.trim().isEmpty ? <String>[] : [record.category]),
      'extensions': {
        semidaoExtensionKey: {
          'certified': record.certified,
          'permissions': record.permissions,
          if (record.origin != null) 'origin': record.origin,
        },
      },
    };
    final pluginJsonPath = '${outputDir.path}/plugin.json';
    await File(pluginJsonPath)
        .writeAsString(const JsonEncoder.withIndent('  ').convert(manifest),
            flush: true);

    // skills/<skill-name>/SKILL.md 還原（內容逐字保留）
    for (final entry in skills.entries) {
      final dir = Directory('${outputDir.path}/skills/${entry.key}');
      await dir.create(recursive: true);
      await File('${dir.path}/SKILL.md').writeAsString(entry.value, flush: true);
    }

    return PluginExportReport(
      pluginJsonPath: pluginJsonPath,
      exported: skills.length,
      skipped: skipped,
    );
  }
}
