// memory_gateway.dart
// [記憶收斂戰線・刀1 2026-11-25] MemoryGateway——writeFact / writeNote 兩入口。
//
// 藍本：/tmp/mem_converge/report.md §3（寫讀收斂設計）。刀1＝**並存零改動**：
// 本檔只做「編排」，七个管線步驟全部復用現成機件，既有寫者檔案一刀不動：
//
//   ① validation      → memories 側由 [MemoryWriter.writeMany] 原生過濾
//                       （「橋：橋：」嵌套拒收 memory_writer.dart:39-45、
//                        mock-fallback 向量拒收 :48-60）。gateway 側只補
//                        一條空內容檢查（agent_memories.title/content NOT
//                        NULL 契約前置）。
//   ② belief_gate     → [BeliefGate.checkL4] 現成 singleton（僅 layer==L4，
//                       比照 memory_layer_service.dart:107-115）。拒→降 L7
//                       ＋tag belief_pending＋title「[待驗證]」前綴——
//                       dream_once_tool.dart:119-127 現成模式上收。
//   ③ supersede/until  → until→expires_at 解析＝[MemoryHealth.safeExpiresAt]
//                       （現成，由 MemoryWriter 寫時呼叫）；topic 鍵以
//                       `topic:<key>` tag 進 memories.tags，寫時合併由
//                       [MemoryHealthMerger.applyTopicMerge] 在 MemoryWriter
//                       同一 transaction 內執行（memory_writer.dart:138-160
//                       現成）。agent_memories 表無 superseded_by 欄（schema
//                       限制，report §R-2），讀時純函式重算照舊不動。
//   ④ 落庫             → memories 鏡像＝[MemoryWriter.writeMany] 本體（現成
//                       transaction＋rooms 計數＋vector_as_f32 寫入）；
//                       agent_memories 真相源＝INSERT（寫法比照
//                       memory_layer_service.dart:117-121 W2 現成 pattern）。
//                       ⚠ 誠實偏離：report §3.2-④ 理想是「同 transaction 雙
//                       落庫」，但 MemoryWriter 自管 BEGIN/COMMIT，刀1 零改動
//                       前提下無法把它塞進度外 transaction → 兩段式寫入，
//                       半套風險由 fail-open flags 如實申報（report §R-1）。
//   ⑤ FTS             → memories_fts 由 MemoryWriter 現成補
//                       （memory_writer.dart:126-136）；agent_memories_fts
//                       用 [_syncAgentMemoryFts]，SQL 形狀逐字對齊
//                       agent_knowledge_service.dart:593-609 _syncMemoryFts。
//   ⑥ 簽章             → [MemoryProvenanceService.sign] 現成 HMAC 簽＋
//                       UPDATE provenance_sig（比照 W2 同步簽寫法
//                       memory_layer_service.dart:122-128）。Keychain 不可用
//                       → 記錄不擋寫入（比照 W3 fail-open 註解）。
//   ⑦ supersede 執行   → memories 側 ③ 已在 transaction 內完成；本檔只做事後
//                       SELECT 匯報 supersededIds（巨集觀結果欄位，非新邏輯）。
//
// 錯誤處理＝fail-open 對齊既有路：任何單步失敗記進 degradedFlags，不拖垮主體
// （比照 memory_writer.dart:141-159「合併失敗跳過、寫入照常」與 W3 補簽 fail-open）。
//
// 可測性：生產單例 [MemoryGateway.instance] 全部走現成機件；測試可注入口
// rawDb／memoriesMirror／gateCheck 三個縫（僅供 golden 雙路 diff，生產預設
// 不經注入路徑）。
//
// ⚠ 刀2（2026-11-25）：agent 系寫者 W2（MemoryLayerService.write）、
//   W3（AgentKnowledgeService.createMemory）、W4（agent_tool_registry
//   onL4Write）、L0 主路（onL0Write，吸收 W5 鏡像職責）已改接本入口；
//   W5 mirrorL0ToAgentMemories 整支刪除（雙落庫由 writeFact ④ 原生完成）。

// ignore_for_file: deprecated_member_use
// [刀4] MemoryWriter 直呼入口已 @Deprecated——本檔是其合法內部呼叫點
// （gateway 鏡像段復用內部實作，migration message 指向本入口）。

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:bridge_app/models/brain_container/brain_room.dart';
import 'package:bridge_app/models/brain_container/memory.dart';
import 'package:bridge_app/models/brain_container/memory_source.dart';
import 'package:bridge_app/services/belief_gate.dart';
import 'package:bridge_app/services/brain_container/brain_database.dart';
import 'package:bridge_app/services/brain_container/embedding/embedding_service.dart'; // [刀2] 空向量時補嵌入（gateway 註解所指的「刀2 接 EG2」）
import 'package:bridge_app/services/brain_container/memory_health.dart';
import 'package:bridge_app/services/brain_container/memory_provenance_service.dart';
import 'package:bridge_app/services/brain_container/persistence/memory_draft.dart';
import 'package:bridge_app/services/brain_container/persistence/memory_writer.dart';
import 'package:bridge_app/services/memory_layer_service.dart' show MemoryLayer;

/// writeNote 的敘事種類（report §3.1）。layer 映射為編排參數，非新邏輯：
/// conversation→L8 對話精華、reflection→L10 反思、import→L9 原始、
/// insight→L6 教訓（比照鏡像寫者 W5 的 L9、W6/W7 匯入落點）。
enum NoteKind {
  conversation(MemoryLayer.l8Talks),
  reflection(MemoryLayer.l10Reflection),
  import(MemoryLayer.l9Raw),
  insight(MemoryLayer.l6Lessons);

  const NoteKind(this.layer);
  final MemoryLayer layer;
}

/// gateway 寫入結果（report §3.2 → MemoryWriteResult）。
class MemoryWriteResult {
  /// agent_memories 真相源 id（落庫失敗時 null）
  final String? agentMemoryId;

  /// memories 鏡像寫入的 id 清單（MemoryWriter.writeMany 原樣回傳）
  final List<String> memoryIds;

  /// 實際落庫層（L4 被拒時＝L7）
  final MemoryLayer layerUsed;

  /// L4 時的 BeliefGate 判定（其他層 null＝未過 gate）
  final BeliefGateVerdict? gateVerdict;

  /// 被本次寫入標記 superseded_by 的舊條 id（事後 SELECT 匯報）
  final List<String> supersededIds;

  /// fail-open 降級記錄——每一步失敗都如实寫在這裡（不吞錯）
  final List<String> degradedFlags;

  /// 驗證拒收（空內容等）——整筆未寫入
  final bool rejected;

  const MemoryWriteResult({
    this.agentMemoryId,
    this.memoryIds = const [],
    required this.layerUsed,
    this.gateVerdict,
    this.supersededIds = const [],
    this.degradedFlags = const [],
    this.rejected = false,
  });

  @override
  String toString() => 'MemoryWriteResult(agent=$agentMemoryId, '
      'memories=${memoryIds.length}, layer=${layerUsed.code}, '
      'superseded=${supersededIds.length}, flags=$degradedFlags'
      '${rejected ? ', REJECTED' : ''})';
}

/// memories 鏡像寫入器縫——生產預設直達 [MemoryWriter.writeMany]；
/// 測試注入等價複製（golden 雙路 diff 用，見測試檔註解）。
typedef MemoriesMirror = Future<List<Memory>> Function(List<MemoryDraft>);

/// belief gate 縫——生產預設 [BeliefGate.checkL4]；測試注入 stub 驗降級鏈。
typedef GateChecker = Future<BeliefGateVerdict> Function({
  required String assertion,
  bool manualOverride,
});

/// 記憶寫入閘道——記憶收斂的未來單一入口（刀1 並存版）。
class MemoryGateway {
  MemoryGateway({
    Database Function()? rawDb,
    MemoriesMirror? memoriesMirror,
    GateChecker? gateCheck,
  })  : _rawDb = rawDb ?? (() => BrainDatabase.instance.db),
        _memoriesMirror = memoriesMirror ?? _defaultMemoriesMirror,
        _gateCheck = gateCheck ?? _defaultGateCheck;

  static final MemoryGateway instance = MemoryGateway();

  final Database Function() _rawDb;
  final MemoriesMirror _memoriesMirror;
  final GateChecker _gateCheck;

  /// [刀3] writeNote 專用單調計數（id 後綴防撞，見 writeNote 內註解）
  int _noteSeq = 0;

  /// 生產預設鏡像＝現成 [MemoryWriter]（validation/supersede/FTS/rooms
  /// 全部是其現成內建邏輯，gateway 一毫重寫）。
  static Future<List<Memory>> _defaultMemoriesMirror(
          List<MemoryDraft> drafts) =>
      MemoryWriter(database: BrainDatabase.instance).writeMany(drafts);

  /// 生產預設 gate＝現成 [BeliefGate.checkL4] singleton。
  static Future<BeliefGateVerdict> _defaultGateCheck(
          {required String assertion, bool manualOverride = false}) =>
      BeliefGate.instance
          .checkL4(assertion: assertion, manualOverride: manualOverride);

  // ── 入口一：原子事實 ─────────────────────────────────────────────

  /// 原子事實（一句斷言）——管線 ①validation→②belief_gate→③supersede/until
  /// →④落庫→⑤FTS→⑥簽章→⑦supersede 匯報，順序固定（report §3.2）。
  ///
  /// [vector]/[vectorModelVersion]：刀1 由呼叫端帶嵌入來（刀2 才接 EG2
  /// embedding 服務）；空向量＝memories 鏡像以 vector_as_f32(空) 寫入，
  /// 向量檢索自然跳過該筆（不謊報可達）。
  Future<MemoryWriteResult> writeFact({
    required String content,
    required MemoryLayer layer,
    String? topic,
    List<String> tags = const [],
    String owner = 'shared',
    required MemorySource source,
    MemorySpeaker speaker = MemorySpeaker.unknown,
    bool manualOverride = false,
    String title = '',
    /// [刀2] agent_memories.memory_type 覆寫——W3 createMemory（persona_card/
    /// skill 等語意型）與 W4（'belief'）需要保留原 memory_type 語義；
    /// 未給＝預設層碼小寫（比照 W2 現成寫法 `memoryType ?? layer.code.
    /// toLowerCase()`，行為不變）。
    String? memoryType,
    List<double> vector = const [],
    String vectorModelVersion = 'gateway-direct',
    String subCategory = 'fact',
    BrainRoom room = BrainRoom.stream,
    int importance = 3,
  }) async {
    final flags = <String>[];

    // ① validation（gateway 側）：空內容拒收——agent_memories.title/content
    //   NOT NULL 契約前置。「橋：橋：」嵌套與 mock-fallback 由 MemoryWriter
    //   現成過濾（鏡像段會如實退空清單→記 flag）。
    if (content.trim().isEmpty) {
      debugPrint('[MemoryGateway] writeFact 空內容——拒收');
      return MemoryWriteResult(
          layerUsed: layer,
          degradedFlags: const ['empty_content_rejected'],
          rejected: true);
    }
    // 嵌套鏈「橋：橋：」＝MemoryWriter.writeMany 現成規則（心脏星防護令，
    // memory_writer.dart:35-45）——gateway 前置同款判定，兩路行為一致：
    // 整筆拒收、一庫都不寫（鏡像段同規則會退件，前置省得寫半套）。
    if (content.trim().startsWith('橋：橋：')) {
      debugPrint('[MemoryGateway] writeFact 嵌套污染鏈——拒收（比照 '
          'MemoryWriter 心脏星防護令）');
      return MemoryWriteResult(
          layerUsed: layer,
          degradedFlags: const ['nested_chain_rejected'],
          rejected: true);
    }

    // [刀2] 空向量＝現場補嵌入（gateway 刀1 註解「刀2 才接 EG2 embedding
    //   服務」的兌現點）：模型可用→嵌入後鏡像筆進向量檢索可達；模型不可用
    //   /失敗＝維持空向量鏡像（向量路自然跳過，不謊報可達，fail-open）。
    var effectiveVector = vector;
    var effectiveModelVersion = vectorModelVersion;
    if (effectiveVector.isEmpty) {
      try {
        final embedder = EmbeddingService.instance;
        if (embedder.isModelAvailable) {
          final emb = await embedder.embedOne(content);
          if (emb.vector.isNotEmpty) {
            effectiveVector = emb.vector;
            effectiveModelVersion = emb.modelVersion;
          } else {
            flags.add('embed_empty');
          }
        }
      } catch (e) {
        debugPrint('[MemoryGateway] ⚠️ 補嵌入失敗（鏡像照常空向量寫入）: $e');
        flags.add('embed_failed');
      }
    }

    // ② belief_gate：僅 L4（比照 W2）。拒絕→降 L7（dream_once_tool 模式）。
    var layerUsed = layer;
    BeliefGateVerdict? verdict;
    var effectiveTags = List<String>.of(tags);
    var effectiveTitle = title.isNotEmpty ? title : _deriveTitle(content);
    if (layer == MemoryLayer.l4Environment) {
      try {
        verdict = await _gateCheck(
            assertion: '$effectiveTitle $content',
            manualOverride: manualOverride);
        if (!verdict.allowed) {
          debugPrint('[MemoryGateway] L4 被 BeliefGate 拒'
              '（證據 ${verdict.evidenceCount}/3）→ 降 L7 存證待驗');
          layerUsed = MemoryLayer.l7ProjectCold;
          effectiveTags = [...effectiveTags, 'belief_pending'];
          effectiveTitle = '[待驗證] $effectiveTitle';
          flags.add('belief_gate_rejected');
        }
      } catch (e) {
        // gate 自身故障＝保守放行（BeliefGate 內部已 fail-open，這裡兜底）
        debugPrint('[MemoryGateway] BeliefGate 呼叫失敗（放行）: $e');
        flags.add('belief_gate_error');
      }
    }

    // ③ supersede/until 預備：topic 鍵→`topic:<key>` tag（memories 寫時合併
    //   索引＋agent 讀時重算共用同一 tag 語彙——MemoryHealth 現成字首）。
    final effectiveTopicTags = <String>[
      ...effectiveTags,
      if (topic != null && topic.trim().isNotEmpty)
        '${MemoryHealth.topicTagPrefix}${topic.trim()}',
    ];

    // ④a 落庫（真相源）：agent_memories INSERT——比照 W2（memory_layer_service
    //   .dart:117-121）寫法。各步獨立 try/catch fail-open（比照既有路單步不拖垮主體）。
    final db = _rawDb();
    final agentId = 'mem_${DateTime.now().microsecondsSinceEpoch}';
    final memTitle = effectiveTitle;
    try {
      db.execute(
        '''
        INSERT INTO agent_memories
          (id, title, content, tags, memory_type, layer, owner_companion_id, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, datetime('now'))
      ''',
        [
          agentId,
          memTitle,
          content,
          effectiveTopicTags.join(','),
          memoryType ?? layerUsed.code.toLowerCase(),
          layerUsed.code,
          owner,
        ],
      );
    } catch (e) {
      debugPrint('[MemoryGateway] ⚠️ agent_memories 落庫失敗（繼續鏡像）: $e');
      return MemoryWriteResult(
        layerUsed: layerUsed,
        gateVerdict: verdict,
        degradedFlags: [...flags, 'agent_write_failed'],
      );
    }

    // ⑤a agent FTS：SQL 形狀逐字比照 _syncMemoryFts（agent_knowledge_service
    //   .dart:593-609）——external-content 表必補 rowid，否則 R3/R5 召回不到。
    try {
      _syncAgentMemoryFts(db, agentId);
    } catch (e) {
      debugPrint('[MemoryGateway] ⚠️ agent_memories_fts 補建失敗: $e');
      flags.add('agent_fts_failed');
    }

    // ⑥ 簽章：現成 MemoryProvenanceService.sign＋UPDATE（比照 W2 同步簽；
    //   Keychain 不可用＝記錄不擋寫入，比照 W3 fail-open——無章條目會被
    //   啟動稽核隔離＋檢索過濾，雙保險在機件內已有）。
    try {
      final sig = await MemoryProvenanceService.instance
          .sign(agentId, memTitle, owner);
      if (sig == null) {
        flags.add('sign_unavailable');
      } else {
        db.execute(
          'UPDATE agent_memories SET provenance_sig = ? WHERE id = ?',
          [sig, agentId],
        );
      }
    } catch (e) {
      debugPrint('[MemoryGateway] ⚠️ 簽章失敗（寫入照常）: $e');
      flags.add('sign_failed');
    }

    // ④b memories 鏡像（向量索引層）：整段交現成 MemoryWriter——其內部
    //   現成完成 ①嵌套/mock-fallback 過濾、until→expires_at 解析、
    //   topic 寫時合併（applyTopicMerge 同 transaction）、memories_fts 補建、
    //   rooms 計數。失敗＝記 flag，agent 真相源已落地不受拖累（fail-open）。
    List<String> memoryIds = const [];
    try {
      final draft = MemoryDraft(
        content: content,
        room: room,
        subCategory: subCategory,
        agent: 'memory_gateway',
        companionId: '',
        source: source,
        speaker: speaker,
        project: '',
        tags: effectiveTopicTags,
        importance: importance,
        vector: effectiveVector,
        vectorModelVersion: effectiveModelVersion,
        chunkIndex: 0,
        totalChunks: 1,
      );
      final written = await _memoriesMirror([draft]);
      memoryIds = written.map((m) => m.id).toList();
      if (memoryIds.isEmpty) {
        // 空清單＝被 MemoryWriter 現成過濾規則退件（嵌套鏈或 mock-fallback）
        flags.add('memories_mirror_rejected_or_empty');
      }
    } catch (e) {
      debugPrint('[MemoryGateway] ⚠️ memories 鏡像失敗（agent 真相源已落地）: $e');
      flags.add('memories_mirror_failed');
    }

    // ⑦ supersede 匯報：實際被標記的舊條＝事後 SELECT（UPDATE 帶
    //   superseded_by IS NULL 防重，冪等，report §R-5）。讀取失敗記 flag。
    List<String> supersededIds = const [];
    if (memoryIds.isNotEmpty) {
      try {
        final placeholders = List.filled(memoryIds.length, '?').join(',');
        supersededIds = [
          for (final r in db.select(
            'SELECT id FROM memories WHERE superseded_by IN ($placeholders)',
            memoryIds,
          ))
            r['id'] as String,
        ];
      } catch (e) {
        debugPrint('[MemoryGateway] ⚠️ superseded 匯報查詢失敗: $e');
        flags.add('superseded_report_failed');
      }
    }

    return MemoryWriteResult(
      agentMemoryId: agentId,
      memoryIds: memoryIds,
      layerUsed: layerUsed,
      gateVerdict: verdict,
      supersededIds: supersededIds,
      degradedFlags: flags,
    );
  }

  // ── 入口二：敘事長文 ─────────────────────────────────────────────

  /// 敘事長文（對話精華/匯入 chunk/反思）——同一管線剪枝：
  /// ①（空內容）→④（agent_memories＋可選 memories 向量鏡像）→⑤→⑥。
  /// 無 ②belief_gate、③supersede、⑦supersede 執行（敘事不互相取代，
  /// report §3.2 writeNote 剪枝說明）。
  ///
  /// [timestamp]：匯入回填時間（agent 側 created_at 回填；memories 側
  /// 誠實申報——MemoryWriter 不接受外部時間戳，鏡像筆 created_at 為寫入時刻，
  /// 刀3 匯入刀再處理）。
  Future<MemoryWriteResult> writeNote({
    required String content,
    required NoteKind kind,
    List<String> tags = const [],
    String owner = 'shared',
    required MemorySource source,
    MemorySpeaker speaker = MemorySpeaker.unknown,
    DateTime? timestamp,
    /// [刀3] title 覆寫——匯入寫者自帶標題（W6 session title、
    ///   W7「Hermes記憶 N」編號、import marker 專用 title）。未給＝
    ///   _deriveTitle 現成行為（比照 writeFact 的 title 參數先例）。
    String title = '',
    /// [刀3] agent_memories.memory_type 覆寫——W6 恆 'hermes_conversation'、
    ///   W7 恆 'hermes_memory'：兩支寫者的**指紋去重公式、isAlreadyImported
    ///   計數雙保險、v19 層歸屬 migration** 全部引用此型別字彙，覆寫不得
    ///   漂移（917 重複事故教訓：去重鍵變＝全量重搬）。未給＝kind.name
    ///   （刀1 現成行為不變）。
    String? memoryType,
    /// [刀3] memories 鏡像開關——writeNote「可選 memories 向量鏡像」
    ///   （report §3.2-④「可選」的兌現）。W6/W7 落點歷史＝僅
    ///   agent_memories（含 embedding 欄），傳 false 保住落點零漂移；
    ///   預設 true＝刀1 現成行為（帶向量才鏡像）。
    bool mirror = true,
    List<double> vector = const [],
    String vectorModelVersion = 'gateway-direct',
  }) async {
    final flags = <String>[];
    if (content.trim().isEmpty) {
      debugPrint('[MemoryGateway] writeNote 空內容——拒收');
      return MemoryWriteResult(
          layerUsed: kind.layer,
          degradedFlags: const ['empty_content_rejected'],
          rejected: true);
    }
    final layerUsed = kind.layer;
    final noteTags = [
      ...tags,
      'note:${kind.name}',
    ];
    // [刀3] 自帶 title／memory_type 直通（語義保留＝行為零漂移）
    final noteTitle = title.trim().isNotEmpty ? title.trim() : _deriveTitle(content);
    final effectiveMemType = memoryType ?? kind.name;

    final db = _rawDb();
    // [刀3] writeNote 迴圈寫者（W6 逐 session、W7 逐條）可能同微秒連發——
    //   加單調計數後綴防 PRIMARY KEY 相撞（比照舊 W6/W7 id 的隨機後綴語義，
    //   採計數＝可測且不引入 Random 依賴）。writeFact 不動（刀1/刀2 現狀）。
    _noteSeq = (_noteSeq + 1) & 0xffffff;
    final agentId =
        'mem_${DateTime.now().microsecondsSinceEpoch}_${_noteSeq.toRadixString(16)}';
    // [刀3] agent 側向量欄——W6/W7 歷史落點本就把 f32 BLOB 寫進
    //   agent_memories.embedding（hybrid _searchAgentMemoriesSemantic 的
    //   向量路＋血型過濾 embed_model_version 依賴它）。呼叫端帶嵌入來＝
    //   同欄回填（血型如實標 modelVersion）；未帶＝NULL（語意路自然跳過）。
    Uint8List? embBytes;
    String? embModelVersion;
    if (vector.isNotEmpty) {
      embBytes = Uint8List(vector.length * 4);
      final view = ByteData.view(embBytes.buffer);
      for (var j = 0; j < vector.length; j++) {
        view.setFloat32(j * 4, vector[j], Endian.little);
      }
      embModelVersion = vectorModelVersion;
    }
    try {
      // ④ 落庫：寫法比照 W2；timestamp 給定＝回填 created_at（寫法比照
      //   W6 lossless importer 的來源時間回填精神）。
      if (timestamp == null) {
        db.execute(
          '''
          INSERT INTO agent_memories
            (id, title, content, tags, memory_type, layer, owner_companion_id,
             created_at, embedding, embed_model_version)
          VALUES (?, ?, ?, ?, ?, ?, ?, datetime('now'), ?, ?)
        ''',
          [
            agentId,
            noteTitle,
            content,
            noteTags.join(','),
            effectiveMemType,
            layerUsed.code,
            owner,
            embBytes,
            embModelVersion,
          ],
        );
      } else {
        db.execute(
          '''
          INSERT INTO agent_memories
            (id, title, content, tags, memory_type, layer, owner_companion_id,
             created_at, embedding, embed_model_version)
          VALUES (?, ?, ?, ?, ?, ?, ?, datetime(?, 'unixepoch'), ?, ?)
        ''',
          [
            agentId,
            noteTitle,
            content,
            noteTags.join(','),
            effectiveMemType,
            layerUsed.code,
            owner,
            // [刀3] sqlite datetime(int,'unixepoch')＝UTC（與舊 W6 的
            //   datetime(ts,'unixepoch') 同軌）——epoch 直接喂，不經本地時區。
            timestamp.toUtc().millisecondsSinceEpoch ~/ 1000,
            embBytes,
            embModelVersion,
          ],
        );
      }
    } catch (e) {
      debugPrint('[MemoryGateway] ⚠️ writeNote agent 落庫失敗: $e');
      return MemoryWriteResult(
        layerUsed: layerUsed,
        degradedFlags: [...flags, 'agent_write_failed'],
      );
    }

    try {
      _syncAgentMemoryFts(db, agentId);
    } catch (e) {
      debugPrint('[MemoryGateway] ⚠️ writeNote agent FTS 補建失敗: $e');
      flags.add('agent_fts_failed');
    }

    try {
      final sig = await MemoryProvenanceService.instance
          .sign(agentId, noteTitle, owner);
      if (sig == null) {
        flags.add('sign_unavailable');
      } else {
        db.execute(
          'UPDATE agent_memories SET provenance_sig = ? WHERE id = ?',
          [sig, agentId],
        );
      }
    } catch (e) {
      debugPrint('[MemoryGateway] ⚠️ writeNote 簽章失敗（寫入照常）: $e');
      flags.add('sign_failed');
    }

    // 可選 memories 鏡像（report：writeNote「向量為主」——呼叫端帶
    // 嵌入來才鏡像，鏡像段＝MemoryWriter 現成機件全權處理）。
    // [刀3] mirror=false＝跳過（W6/W7 歷史落點僅 agent_memories，零漂移）。
    List<String> memoryIds = const [];
    if (mirror && vector.isNotEmpty) {
      try {
        final written = await _memoriesMirror([
          MemoryDraft(
            content: content,
            room: BrainRoom.stream,
            subCategory: 'note_${kind.name}',
            agent: 'memory_gateway',
            companionId: '',
            source: source,
            speaker: speaker,
            project: '',
            tags: noteTags,
            importance: 3,
            vector: vector,
            vectorModelVersion: vectorModelVersion,
            chunkIndex: 0,
            totalChunks: 1,
          ),
        ]);
        memoryIds = written.map((m) => m.id).toList();
        if (memoryIds.isEmpty) flags.add('memories_mirror_rejected_or_empty');
      } catch (e) {
        debugPrint('[MemoryGateway] ⚠️ writeNote memories 鏡像失敗: $e');
        flags.add('memories_mirror_failed');
      }
    }

    return MemoryWriteResult(
      agentMemoryId: agentId,
      memoryIds: memoryIds,
      layerUsed: layerUsed,
      degradedFlags: flags,
    );
  }

  // ── 管理入口（刀4：MCP UPDATE 旁路收編）────────────────────────

  /// memories 表管理性 UPDATE——原 bridge_mcp_server 星系編輯三路直寫
  /// 旁路（UPDATE memories SET archived/tags/title，report §1 補充旁路）
  /// 收編至此：管理寫一律經 gateway，管線外零直寫 memories 的口子收斂。
  ///
  /// 語義＝原地管理（封存/改標籤/改名），非記憶寫入：不過 belief_gate、
  /// 不做 supersede（可見性欄不動）、不新增列。memories_fts 只索引
  /// content（title/tags/archived 不在索引欄）——無需 FTS 同步。
  /// 回傳是否實際命中列（id 不存在＝false，呼叫端如實回報）。
  bool manageMemoryUpdate({
    required String id,
    String? title,
    List<String>? tags,
    bool? archived,
  }) {
    if (id.trim().isEmpty) return false;
    if (title == null && tags == null && archived == null) return false;
    final db = _rawDb();
    final sets = <String>[];
    final args = <Object?>[];
    if (title != null) {
      // ⚠ 誠實申報：memories 表 schema 無 title 欄（DDL 全書 grep 零
      // ADD COLUMN title——舊 MCP rename 旁路對 memory 的 UPDATE 在 live
      // DB 本來就會 SQL logic error 炸掉，是旁路的殭屍分支）。PRAGMA
      // 偵測欄位存在才寫；不存在＝靜默跳過＋記錄，不讓管理寫炸整段。
      final cols = db
          .select('PRAGMA table_info(memories)')
          .any((c) => c['name'] == 'title');
      if (cols) {
        sets.add('title = ?');
        args.add(title);
      } else {
        debugPrint('[MemoryGateway] manageMemoryUpdate：memories 無 title 欄'
            '（rename 對 memory 為殭屍操作），跳過 title=$title');
      }
    }
    if (tags != null) {
      sets.add('tags = ?');
      args.add(jsonEncode(tags));
    }
    if (archived != null) {
      sets.add('archived = ?');
      args.add(archived ? 1 : 0);
    }
    sets.add("updated_at = (strftime('%s','now')*1000)");
    db.execute(
      'UPDATE memories SET ${sets.join(', ')} WHERE id = ?',
      [...args, id],
    );
    // 命中判定＝UPDATE 前後存在性（sqlite3 execute 回傳 void，以 SELECT 對帳）
    return db
        .select('SELECT 1 FROM memories WHERE id = ?', [id])
        .isNotEmpty;
  }

  // ── 內部編排小件（皆為現成 SQL 形狀的轉譯，非新邏輯）──────────

  /// agent_memories_fts rowid 級補建——SQL 形狀逐字比照
  /// AgentKnowledgeService._syncMemoryFts（agent_knowledge_service.dart:593）。
  void _syncAgentMemoryFts(Database db, String id) {
    final row = db.select(
      'SELECT rowid, title, content, tags FROM agent_memories WHERE id = ?',
      [id],
    );
    if (row.isEmpty) return;
    final r = row.first;
    db.execute(
      'INSERT INTO agent_memories_fts(rowid, title, content, tags) VALUES (?, ?, ?, ?)',
      [
        r['rowid'],
        r['title'] as String? ?? '',
        r['content'] as String? ?? '',
        r['tags'] as String? ?? '',
      ],
    );
  }

  /// agent_memories.title NOT NULL——未指定 title 時以內容首行截斷 derive
  /// （比照 W3 createMemory 呼叫端慣例：title=一句話摘要）。
  static String _deriveTitle(String content) {
    final line = content.trim().split('\n').first;
    return line.length <= 60 ? line : '${line.substring(0, 60)}…';
  }
}
