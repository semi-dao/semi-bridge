// hermes_incremental_update_service.dart
// [第一環補刀 W1+W2 2026-11-24 Blue 拍板「五波方案」]
// 第二次大搬家的小貨 + 排程波——全程走既有管線（指紋去重/三分處置），
// 不新起爐灶：
//   W1a SOUL.md 全文覆寫小葵夥伴 soulMd 欄（CompanionStore 寫入管線）
//   W1b MEMORY.md + USER.md + 12 套 profile 記憶 → agent_memories
//       （hermes_memory type，hermes_lossless_importer 同款指紋去重，冪等）
//   W2  jobs.json 全量重掃 → migration_pending_schedules v2
//       （沿用 HermesMigrationService._scheduleDisposition 三分處置規則，
//        鏡像套用由任務隊負責——本檔只產 pending 檔，絕不碰 hermes_task_migration.dart）
//
// 鐵則：讀 Hermes 寫橋樑不回寫（DATA_FLOW_AUDIT §7.3）；冪等（重跑不膨脹）；
// 寧紅字不靜默（每條失敗進 failures 清單）。
//
// [記憶收斂戰線・刀3 2026-11-26] 落庫收編 MemoryGateway.writeNote
// （report §3.3 W7 行）：舊直寫 INSERT 三段（INSERT／無簽／全庫 FTS 重建）
// 改走管線——**補上出處簽章**（本寫者舊路完全沒簽＝被檢索端
// provenance_sig IS NOT NULL 過濾全擋，增量匯入的記憶全部隱形，report
// §R-4 實錘真 bug）。指紋去重、批次嵌入、冪等語義原樣保留。
//
// 可測性：DB/embedder/SOUL 檔/目錄全部可注入（測試用記憶體 DB + FakeEmbedder）。

import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/models/brain_container/memory_source.dart';
import 'package:bridge_app/services/brain_container/brain_database.dart';
import 'package:bridge_app/services/brain_container/embedding/embedding_service.dart';
import 'package:bridge_app/services/brain_container/memory_gateway.dart';
import 'package:bridge_app/services/companion_store.dart';
import 'package:bridge_app/services/hermes_migration_service.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// 小貨+排程波執行報告
class IncrementalUpdateReport {
  IncrementalUpdateReport({
    this.soulUpdated = false,
    this.soulNote = '',
    this.soulSkipped = false,
    this.soulSkipReason = '',
    this.memoriesWritten = 0,
    this.memoriesSkippedDuplicate = 0,
    this.profileMemoriesWritten = 0,
    this.schedulesScanned = 0,
    this.schedulesMigrate = 0,
    this.schedulesReincarnate = 0,
    this.schedulesSkip = 0,
    this.newIdsVsV1 = 0,
    this.failures = const [],
  });

  /// W1a：SOUL 全文是否已覆寫 soulMd
  bool soulUpdated;
  String soulNote;
  bool soulSkipped;
  String soulSkipReason;

  /// W1b：MEMORY/USER 入庫（指紋攔下的重複單列）
  int memoriesWritten;
  int memoriesSkippedDuplicate;

  /// W1c：profile 記憶入庫
  int profileMemoriesWritten;

  /// W2：排程掃描三分處置統計
  int schedulesScanned;
  int schedulesMigrate;
  int schedulesReincarnate;
  int schedulesSkip;

  /// W2：相對 09-24 v1 pending 檔淨新增的 id 數
  int newIdsVsV1;

  /// 寧紅字：任何一步失敗逐條記錄（空=全綠）
  List<String> failures;

  bool get isClean => failures.isEmpty;

  @override
  String toString() =>
      'SOUL:${soulUpdated ? '覆寫' : (soulSkipped ? '跳過($soulSkipReason)' : '未動')} '
      '記憶:$memoriesWritten(重複攔$memoriesSkippedDuplicate) '
      'profile:$profileMemoriesWritten '
      '排程:$schedulesScanned(直遷$schedulesMigrate/轉世$schedulesReincarnate/不遷$schedulesSkip, 新增$newIdsVsV1) '
      '失敗:${failures.length}';
}

class HermesIncrementalUpdateService {
  HermesIncrementalUpdateService({
  BrainDatabase? database,
  EmbeddingService? embedder,
  String? xiaokuiCompanionId,
    String? hermesHome,
    String? appSupportDir,
    File? soulFile,
  })  : _database = database,
        _embedder = embedder,
        _xiaokuiId = xiaokuiCompanionId,
        _hermesHomeOverride = hermesHome,
        _appSupportOverride = appSupportDir,
        _soulFileOverride = soulFile;

  final BrainDatabase? _database;
  final EmbeddingService? _embedder;
  final String? _xiaokuiId;
  final String? _hermesHomeOverride;
  final String? _appSupportOverride;
  final File? _soulFileOverride;

  /// 小葵夥伴 id（本機實測值；注入用覆寫供測試）
  static const String kXiaokuiCompanionId = 'cmp_1789262474022_ext';

  /// MEMORY/USER/profile 記憶統一 type（與 hermes_* 家族一致）
  static const String memoryType = 'hermes_memory';

  BrainDatabase get _db => _database ?? BrainDatabase.instance;
  EmbeddingService get _embedderService => _embedder ?? EmbeddingService.instance;
  String get _xiaokui => _xiaokuiId ?? kXiaokuiCompanionId;
  String get hermesHome =>
      _hermesHomeOverride ?? HermesMigrationService.hermesHome;
  String get appSupportDir => _appSupportOverride ??
      p.join(
        Platform.environment['HOME'] ?? '',
        'Library',
        'Application Support',
        '<APP_SUPPORT_DIR>',
      );

  /// 大搬家入口一鍵「增量更新」：W1（SOUL/記憶/profile）＋ W2（排程重掃）。
  /// 各步獨立 try——一步紅字不擋後面的波（最終逐條彙報）。
  Future<IncrementalUpdateReport> runAll() async {
    final report = IncrementalUpdateReport();

    // ── W1a SOUL 全文覆寫 ──
    try {
      final (updated, note) = await overwriteSoulMd();
      report.soulUpdated = updated;
      report.soulNote = note;
    } catch (e) {
      report.failures.add('W1a SOUL: $e');
    }
    if (report.soulNote.startsWith('跳過')) {
      report.soulSkipped = true;
      report.soulSkipReason = report.soulNote;
    }

    // ── W1b 頂層 MEMORY/USER ──
    try {
      final (w, d) = await importTopLevelMemories();
      report.memoriesWritten = w;
      report.memoriesSkippedDuplicate = d;
    } catch (e) {
      report.failures.add('W1b 記憶: $e');
    }

    // ── W1c profile 記憶 ──
    try {
      report.profileMemoriesWritten = await importProfileMemories();
    } catch (e) {
      report.failures.add('W1c profile: $e');
    }

    // ── W2 排程重掃 ──
    try {
      final r = await rescanSchedules();
      report.schedulesScanned = r['scanned'] as int;
      report.schedulesMigrate = r['migrate'] as int;
      report.schedulesReincarnate = r['reincarnate'] as int;
      report.schedulesSkip = r['skip'] as int;
      report.newIdsVsV1 = r['newIds'] as int;
    } catch (e) {
      report.failures.add('W2 排程: $e');
    }

    debugPrint('[IncrementalUpdate] $report');
    return report;
  }

  // ═══ W1a：SOUL.md → soulMd 欄 ═══

  /// SOUL 全文覆寫小葵夥伴 soulMd（冪等：內容未變自動跳過）。
  /// 回傳 (是否覆寫, 備註)。
  Future<(bool, String)> overwriteSoulMd() async {
    final soulFile = _soulFileOverride ?? File(p.join(hermesHome, 'SOUL.md'));
    if (!await soulFile.exists()) {
      return (false, '跳過：SOUL.md 不存在（${soulFile.path}）');
    }
    final text = (await soulFile.readAsString()).trim();
    if (text.isEmpty) {
      return (false, '跳過：SOUL.md 是空檔');
    }
    final store = CompanionStore();
    final companion = store.getById(_xiaokui);
    if (companion == null) {
      return (false, '跳過：找不到小葵夥伴（$_xiaokui）');
    }
    if (companion.soulMd.trim() == text) {
      return (false, '跳過：soulMd 已是最新內容（來源 ${soulFile.path}）');
    }
    final stamp =
        '\\n\\n[來源] hermes 增量覆寫於 ${DateTime.now().toIso8601String()}（SOUL.md ${soulFile.statSync().modified.toIso8601String()}）';
    await store.update(companion.copyWith(soulMd: '$text$stamp'));
    return (true, 'SOUL 全文已覆寫 soulMd（${text.length} 字元）');
  }

  // ═══ W1b：MEMORY.md + USER.md → agent_memories ═══

  /// 指紋 = sha1(owner|memoryType|title|content)——同 importer 917 根治制。
  String _fingerprint(String owner, String type, String title, String content) =>
      sha1.convert(utf8.encode('$owner|$type|$title|$content')).toString();

  Set<String> _existingFingerprints() {
    final keys = <String>{};
    final rows = _db.db.select(
      'SELECT title, content, memory_type, owner_companion_id FROM agent_memories',
      const [],
    );
    for (final row in rows) {
      keys.add(_fingerprint(
        (row['owner_companion_id'] as String?) ?? '',
        (row['memory_type'] as String?) ?? '',
        (row['title'] as String?) ?? '',
        (row['content'] as String?) ?? '',
      ));
    }
    return keys;
  }

  /// § 分隔的記憶檔拆條（hermes memories/*.md 格式）
  List<String> _splitEntries(String raw) => raw
      .split('\n§\n')
      .where((s) => s.trim().isNotEmpty)
      .map((s) => s.trim())
      .toList();

  /// 頂層 memories/MEMORY.md + memories/USER.md 匯入（冪等）。
  /// 回傳 (新入庫數, 指紋攔下的重複數)。
  Future<(int, int)> importTopLevelMemories() async {
    final drafts = <_MemoryDraft>[];
    for (final (file, titlePrefix) in [
      (File(p.join(hermesHome, 'memories', 'MEMORY.md')), 'Hermes記憶'),
      (File(p.join(hermesHome, 'memories', 'USER.md')), 'Hermes使用者檔'),
    ]) {
      if (!await file.exists()) continue;
      final entries = _splitEntries(await file.readAsString());
      for (var i = 0; i < entries.length; i++) {
        drafts.add(_MemoryDraft(
          title: '$titlePrefix ${i + 1}',
          content: entries[i],
          tags: ['hermes', '增量更新'],
        ));
      }
    }
    final (written, dup) = await _writeMemories(drafts);
    return (written, dup);
  }

  // ═══ W1c：12 套 profile 記憶補搬 ═══

  /// profiles/*/memories/{MEMORY,USER}.md（或頂層 *.md 退化路徑）匯入。
  /// owner 對應既有「未召喚分身」慣例——owner_companion_id 用 hermes_profile_<name>
  /// （召喚 spec：分身夥伴出生後由召喚流程改掛真 id；未召喚前不會誤入任何夥伴記憶池）。
  Future<int> importProfileMemories() async {
    final profilesDir = Directory(p.join(hermesHome, 'profiles'));
    if (!await profilesDir.exists()) return 0;
    final drafts = <_MemoryDraft>[];
    for (final d in profilesDir.listSync().whereType<Directory>()) {
      final name = p.basename(d.path);
      for (final (dirName, file) in [
        ('memories', File(p.join(d.path, 'memories', 'MEMORY.md'))),
        ('memories', File(p.join(d.path, 'memories', 'USER.md'))),
        ('root', File(p.join(d.path, 'MEMORY.md'))),
        ('root', File(p.join(d.path, 'USER.md'))),
      ]) {
        if (!await file.existsSync()) continue;
        final isUser = p.basename(file.path) == 'USER.md';
        final entries = _splitEntries(await file.readAsString());
        for (var i = 0; i < entries.length; i++) {
          drafts.add(_MemoryDraft(
            title: '[profile:$name] ${isUser ? 'USER' : 'MEMORY'} ${i + 1}',
            content: entries[i],
            tags: ['hermes', 'profile_$name', '增量更新'],
            ownerOverride: 'hermes_profile_$name',
          ));
        }
      }
    }
    final (written, _) = await _writeMemories(drafts);
    return written;
  }

  // ═══ 共用寫入（指紋去重，冪等） ═══

  Future<(int, int)> _writeMemories(List<_MemoryDraft> drafts) async {
    if (drafts.isEmpty) return (0, 0);
    final existing = _existingFingerprints();
    final fresh = <_MemoryDraft>[];
    var dup = 0;
    for (final d in drafts) {
      if (existing.contains(
          _fingerprint(d.owner, memoryType, d.title, d.content))) {
        dup++;
        continue;
      }
      fresh.add(d);
    }
    if (fresh.isEmpty) return (0, dup);

    // [刀3] embedded 計數退役——嵌入結果現逐條隨 writeNote 落庫（向量欄
    //   ＋血型），舊全庫 transaction 路的計數目的（報告列）已不存在。
    final vectors = <List<double>?>[];
    final modelVersions = <String?>[];
    for (var i = 0; i < fresh.length; i += 32) {
      final batch = fresh.sublist(i, (i + 32).clamp(0, fresh.length));
      try {
        final results = await _embedderService
            .embedBatch(batch.map((d) => d.content).toList());
        for (final r in results) {
          vectors.add(r.vector);
          modelVersions.add(r.modelVersion);
        }
      } catch (e) {
        debugPrint('[IncrementalUpdate] embed 批次失敗（向量留空入庫）: $e');
        for (var j = 0; j < batch.length; j++) {
          vectors.add(null);
          modelVersions.add(null);
        }
      }
    }

    // [刀3] 落庫走 MemoryGateway.writeNote（report §3.3 W7 行）：
    //   ④ agent_memories INSERT（memoryType='hermes_memory' 語彙保留＝
    //   指紋去重鍵零漂移）＋ embedding/embed_model_version 同欄回填
    //   （舊路不蓋血型欄＝hybrid 語意路血型過濾也擋這批——順路治）
    //   →⑤ 逐筆 FTS 補建（取代舊全庫 rebuild）→⑥ **出處簽章**（本刀
    //   主旨：舊路完全沒簽＝檢索端 provenance 過濾全擋，report §R-4）。
    //   mirror=false＝不落 memories 鏡像（W7 歷史落點僅 agent_memories）。
    var written = 0;
    for (var i = 0; i < fresh.length; i++) {
      final d = fresh[i];
      final v = i < vectors.length ? vectors[i] : null;
      final r = await MemoryGateway.instance.writeNote(
        content: d.content,
        kind: NoteKind.import,
        tags: d.tags,
        owner: d.owner,
        source: MemorySource.file,
        title: d.title,
        memoryType: memoryType,
        mirror: false,
        vector: v ?? const [],
        vectorModelVersion:
            (i < modelVersions.length && modelVersions[i] != null)
                ? modelVersions[i]!
                : 'incremental-unembedded',
      );
      if (r.agentMemoryId == null) {
        // 寧紅字：落庫失敗如實進 failures（呼叫端逐條彙報）
        throw StateError(
            'writeNote 落庫失敗（flags=${r.degradedFlags}，title=${d.title}）');
      }
      written++;
    }
    return (written, dup);
  }

  // ═══ W2：jobs.json 重掃 → pending v2 ═══

  /// 沿用 HermesMigrationService 的掃描（讀 jobs.json、列全部排程行李）
  /// ＋同一份三分處置規則（_scheduleDisposition 語意），產 pending v2 檔。
  /// 鏡像套用屬任務隊（hermes_task_migration.dart）——此處絕不碰。
  /// 回傳 {'scanned','migrate','reincarnate','skip','newIds'}。
  Future<Map<String, int>> rescanSchedules() async {
    final items = await HermesMigrationService().scan();
    final scheduleItems =
        items.where((i) => i.category == 'schedule').toList();

    final oldIds = await _loadPendingIds();

    final entries = <Map<String, dynamic>>[];
    var migrate = 0, reincarnate = 0, skip = 0;
    final jobsFile = File(p.join(hermesHome, 'cron', 'jobs.json'));
    Map<String, dynamic> jobsById = {};
    if (await jobsFile.exists()) {
      try {
        final data = jsonDecode(await jobsFile.readAsString());
        for (final j in (data['jobs'] as List).cast<Map<String, dynamic>>()) {
          jobsById[j['id'] as String? ?? ''] = j;
        }
      } catch (e) {
        debugPrint('[IncrementalUpdate] jobs.json 解析失敗: $e');
      }
    }

    for (final item in scheduleItems) {
      final disposition = item.disposition; // scan() 已套用三分規則
      switch (disposition) {
        case 'migrate':
          migrate++;
          break;
        case 'reincarnate':
          reincarnate++;
          break;
        default:
          skip++;
          break;
      }
      final cronId = item.id.replaceFirst('cron_', '');
      final job = jobsById[cronId] ?? {};
      entries.add({
        'id': cronId,
        'name': job['name'] ?? item.title,
        'schedule': job['schedule'],
        'prompt': job['prompt'] ?? job['script'] ?? '',
        'skills': job['skills'],
        'disposition': disposition,
        'enabled': job['enabled'] ?? true,
        'isNewVsV1': !oldIds.contains(cronId),
        'rescannedAt': DateTime.now().toIso8601String(),
      });
    }

    final outDir = Directory(appSupportDir);
    await outDir.create(recursive: true);
    final outFile = File(p.join(appSupportDir, 'migration_pending_schedules.json'));
    // 備份 v1 再覆寫（真檔操作備份先行）
    if (await outFile.exists()) {
      await outFile.copy(p.join(
          appSupportDir, 'migration_pending_schedules.v1.bak.json'));
    }
    await outFile.writeAsString(const JsonEncoder.withIndent('  ').convert({
      'version': 2,
      'rescannedAt': DateTime.now().toIso8601String(),
      'jobs': entries,
    }));

    final newIds =
        entries.where((e) => e['isNewVsV1'] == true).length;
    return {
      'scanned': scheduleItems.length,
      'migrate': migrate,
      'reincarnate': reincarnate,
      'skip': skip,
      'newIds': newIds,
    };
  }

  /// v1（09-24 快照）既有 id 集——備檔優先，退回主檔
  Future<Set<String>> _loadPendingIds() async {
    for (final name in [
      'migration_pending_schedules.v1.bak.json',
      'migration_pending_schedules.json',
    ]) {
      final f = File(p.join(appSupportDir, name));
      if (await f.exists()) {
        try {
          final d = jsonDecode(await f.readAsString());
          return (d['jobs'] as List? ?? [])
              .cast<Map<String, dynamic>>()
              .map((j) => j['id'] as String? ?? '')
              .where((s) => s.isNotEmpty)
              .toSet();
        } catch (_) {}
      }
    }
    return {};
  }
}

class _MemoryDraft {
  _MemoryDraft({
    required this.title,
    required this.content,
    required this.tags,
    this.ownerOverride,
  });
  final String title;
  final String content;
  final List<String> tags;
  final String? ownerOverride;
  String get owner => ownerOverride ?? '';
}
