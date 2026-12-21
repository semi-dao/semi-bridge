// memory_search_facade.dart
// [記憶收斂戰線・刀4 收尾 2026-11-26] 檢索統一入口 MemorySearchFacade。
//
// 藍本：/tmp/mem_converge/report.md §4——「5 套收成 1＋1」：
//   · hybrid 主幹（R5 原體，RRF 機件現成）＝本 facade 的 search()
//   · 注入軌（工作域 L1-L3 全量，非 search）＝本 facade 的 workingInjection()
//     （口徑統一指到 facade；內部照舊走 MemoryLayerService，report 註明
//      注入軌不屬於 search 入口、保持獨立——本檔只做入口收口不做合併）
//
// 五套收編對照（report §4 處置表）：
//   R5 hybrid      → search() 主幹本體（本檔轉接，零重寫）
//   R2 retrieveMemories → 呼叫端（getFormattedContext 等）改調 search()
//   R3 searchMemories   → memoriesFts 一路子路徑＝searchMemories()（帶
//                          layer 過濾參數補回 R1 的分層需求）
//   R1 分層檢索          → 殭屍入口直接砍（生產零呼叫者，MemoryLayerService
//                          .search 已刪——刀4 落地）
//   R4 MemoryStore.search → 路徑2（prefs）砍召回降 last-resort；路徑1 收編
//                          ＝本檔 searchMemoriesAsEntities 的 memories 表路
//
// 可見性：agent_memories 路一律帶 superseded_by/expires_at 欄級過濾
// （刀4 前置A 補欄＋前置B backfill 補標；SQL 走 strftime 零 bind 參數）。

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:bridge_app/models/brain_container/brain_room.dart';
import 'package:bridge_app/models/brain_container/memory.dart';
import 'package:bridge_app/models/brain_container/memory_source.dart';
import 'package:bridge_app/services/brain_container/brain_container_service.dart';
import 'package:bridge_app/services/brain_container/brain_database.dart';
import 'package:bridge_app/services/brain_container/memory_supersede_backfill.dart';
import 'package:bridge_app/services/brain_container/pipeline/memory_retrieval_pipeline.dart';
import 'package:bridge_app/services/memory_layer_service.dart';
import 'package:bridge_app/services/memory_store.dart';
import 'package:bridge_app/services/search/memory_intent_classifier.dart';
import 'package:bridge_app/services/vector_db/drift_observer_service.dart';
import 'package:bridge_app/services/vector_db/hybrid_search_service.dart';

/// 統一檢索入口單例。
class MemorySearchFacade {
  MemorySearchFacade._();
  static final MemorySearchFacade instance = MemorySearchFacade._();

  /// 統一語意/全文檢索（R5 hybrid 主幹轉接）。
  ///
  /// [layer] 可選（R1 砍除後的分層需求承接——傳 MemoryLayer.code 只召回
  /// 該層 agent 條目；null＝全層）。實作＝hybrid 主幹 + agent 表層過濾
  /// 精簡路（layer 給定時走 SQL 過濾路，FTS＋until/supersede 雙過濾）。
  Future<HybridSearchResults> search({
    required String query,
    SearchMode mode = SearchMode.hybrid,
    int limit = 20,
    String? projectId,
    bool includeTechnical = false,
    bool expand = true,
    String? layer,
  }) async {
    if (query.trim().isEmpty) return const HybridSearchResults();
    if (layer == null) {
      // 主幹：hybrid 十階段原體（現成機件，零重寫）
      return HybridSearchService.instance.search(
        query: query,
        mode: mode,
        limit: limit,
        projectId: projectId,
        includeTechnical: includeTechnical,
        expand: expand,
      );
    }
    // 分層過濾路（R1 承接）：agent_memories 表 FTS/LIKE 直查＋欄級可見性
    final hits = _agentLayerHits(query, layer, limit);
    return HybridSearchResults(
      memoryHits: hits,
      assetHits: const [],
    );
  }

  /// 注入軌入口收口（工作域 L1-L3 全量——非 search，report §4 保持獨立）。
  /// chat_controller 的呼叫點經本方法進（單一入口口徑），內部照舊
  /// MemoryLayerService.buildInjectionSection（純函式重算雙保險不動）。
  (String, List<LayerEntry>) workingInjection() =>
      MemoryLayerService.instance.buildInjectionSection();

  // ── [A1 對話意圖路由器 2026-12-19] ──────────────────────────────

  /// 意圖分類器（規則式，純函式，零依賴——[向量庫補完計劃 §A1]）。
  static const MemoryIntentClassifier _intentClassifier =
      MemoryIntentClassifier();

  /// 帶意圖策略層的檢索入口：先跑 [MemoryIntentClassifier] 分類意圖，
  /// 再依意圖選召回策略。
  ///
  /// ★ 過渡態（A3/A4 服務未落地前）：三種意圖的**召回內容完全等於
  /// [search()] 原體**（同一實作同一路徑，零差異），差別只在回傳物件
  /// 多帶 `intent` 標籤欄位：
  ///   · 'fact'             → 現行近鄰單發（search 原體，策略本來就不變）
  ///   · 'decision_history' → 標籤預留給未來 A3 軌跡查詢服務換查詢用；
  ///                          現在**不換查詢**，只打標籤
  ///   · 'blind_spot'       → 標籤預留給未來 A4 空白偵測服務；同理只打標籤
  /// 這是刻意設計：先讓意圖標籤在執行鏈上流動（比照刀4「facade 收流」
  /// 哲學——入口先統一，換引擎/換策略只改這裡一處），A3/A4 落地時改
  /// 本方法內部策略分派即可，呼叫端簽名不動。
  ///
  /// 除 [searchWithIntent] 外本 facade 其余入口（search/retrieve/
  /// workingInjection）語意零改動；chat_controller 凍結法——本方法
  /// 現無生產呼叫端，接入聊天注入軌需另案派工。
  Future<IntentAwareSearchResult> searchWithIntent({
    required String query,
    SearchMode mode = SearchMode.hybrid,
    int limit = 20,
    String? projectId,
    bool includeTechnical = false,
    bool expand = true,
    String? layer,
  }) async {
    final intent = _intentClassifier.classify(query);
    // 過渡態：召回一律走 search() 原體（意圖不改查詢，只改標籤）。
    final results = await search(
      query: query,
      mode: mode,
      limit: limit,
      projectId: projectId,
      includeTechnical: includeTechnical,
      expand: expand,
      layer: layer,
    );
    return IntentAwareSearchResult(
      intent: intent.value,
      intentEnum: intent,
      results: results,
      query: query,
    );
  }

  /// 召回內容不變、只取意圖標籤的輕量入口（彈窗/日誌等不必真檢索的場合）。
  MemoryIntent classifyIntent(String query) =>
      _intentClassifier.classify(query);

  // ── [向量庫補完計劃 §C4 2026-12-20] 注入軌真策略 ──────────────────
  // A1 收官時註明的「過渡態只打標籤」在此退役：非 fact 意圖開始換查詢。
  // fact 路零漂移由「contextFormatted ＝ getFormattedContext 純直通
  //（同單例同參數）」結構性保證，快照鎖單測鎖死。

  /// 注入用格式化上下文——getFormattedContext 的入口收口純直通。
  /// C4 注入軌（ChatInjectionRoute）的 fact 路經此進，行為與直呼原版一致。
  Future<String> contextFormatted(String query) =>
      BrainContainerService.instance.getFormattedContext(query);

  /// 依意圖選召回策略的注入上下文組裝（C4 真策略，非 fact 意圖專用）。
  ///
  /// · decision_history → retrieve limit 放大（5→10）＋時間降權：組裝時
  ///   先按時間（舊→新）為主要排序軸、similarity 只做入選閾值——把
  ///   「當初怎麼決定」的舊條從近鄰壓抑中解放出來（同 getFormattedContext
  ///   的時間軸敘事精神，放大深度版）。
  /// · blind_spot → 現行召回＋drift 報告（A5 落盤）顯著漂移議題旁證一輪，
  ///   貼在注入尾端（「有沒有別的我漏掉的」→ 打轉/漂移雷達的議題清單）。
  /// · fact → 語意同 contextFormatted（防誤用兜底）。
  /// DB 未開／模型不可用 → 各支路降空字串（比照 getFormattedContext 契約）。
  Future<String> contextForIntent({
    required String query,
    required MemoryIntent intent,
  }) async {
    switch (intent) {
      case MemoryIntent.fact:
        return contextFormatted(query);
      case MemoryIntent.decisionHistory:
        return _decisionHistoryContext(query);
      case MemoryIntent.blindSpot:
        return _blindSpotContext(query);
    }
  }

  /// 決策史策略：retrieve limit 5→10 ＋時間軸主排序（舊→新）。
  /// 格式化格式與 getFormattedContext 同款（記憶 N（時間｜speaker=）: 內容）。
  Future<String> _decisionHistoryContext(String query) async {
    final results = await retrieve(query: query, limit: 10);
    final ordered = results.where((r) => r.content.isNotEmpty).toList()
      ..sort((a, b) {
        // 時間降權＝時間為主要排序軸：舊條優先入列（決策史敘事）；
        // similarity 已由 retrieve 管入選，此處不再讓高分新條插隊。
        final at = a.createdAt;
        final bt = b.createdAt;
        if (at == null && bt == null) return 0;
        if (at == null) return 1;
        if (bt == null) return -1;
        return at.compareTo(bt);
      });
    return _formatTimeline(ordered);
  }

  /// 盲區策略：現行召回（getFormattedContext 原體不動）＋A5 漂移顯著議題旁證。
  Future<String> _blindSpotContext(String query) async {
    final base = await contextFormatted(query);
    String topics;
    try {
      topics = _driftTopicHint();
    } catch (e) {
      debugPrint('[MemorySearchFacade] drift 旁證失敗（略過）: $e');
      topics = '';
    }
    if (topics.isEmpty) return base;
    return base.isEmpty ? topics : '$base\n$topics';
  }

  /// 讀 A5 漂移報告的顯著議題清單（比照 meaning_gauge_service 讀法，
  /// 只讀現成落盤檔 drift_report_v1.json，零重算）。查無 → 空字串。
  String _driftTopicHint() {
    final f = File(DriftObserverService.reportPath);
    if (!f.existsSync()) return '';
    final report = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    final topics = (report['significant_topics'] as List? ?? const [])
        .map((e) => (e as Map)['topic']?.toString() ?? '')
        .where((t) => t.isNotEmpty)
        .take(5)
        .join('、');
    if (topics.isEmpty) return '';
    return '⚠ 漂移顯著議題（可能在打轉、值得回頭看有沒有漏的）: $topics';
  }

  /// 時間軸注入格式化——與 BrainContainerService.getFormattedContext 同款語法
  /// （「記憶 N（時間｜speaker=）: 內容」，speaker= 前綴為必要語法 spike 001）。
  String _formatTimeline(List<RetrievalResult> ordered) {
    final now = DateTime.now();
    return _formatTimelineStatic([
      for (final r in ordered)
        (
          when: r.createdAt == null
              ? '時間未知'
              : _relativeTimeDays(now.difference(r.createdAt!).inDays),
          speaker: r.speaker,
          content: r.content,
        ),
    ]);
  }

  static String _formatTimelineStatic(
      List<({String when, MemorySpeaker speaker, String content})> entries) {
    final buffer = StringBuffer();
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      buffer.write('記憶 ${i + 1}（${e.when}｜speaker=${e.speaker.name}）: ${e.content}');
      if (i < entries.length - 1) buffer.write(' | ');
    }
    return buffer.toString();
  }

  /// 相對時間語義——與 BrainContainerService._relativeTime／TimeSenseService 一致。
  static String _relativeTimeDays(int days) {
    if (days <= 0) return '今天';
    if (days == 1) return '昨天';
    if (days < 7) return '$days 天前';
    if (days < 30) return '${(days / 7).round()} 週前';
    if (days < 365) return '${(days / 30).round()} 個月前';
    return '${(days / 365).round()} 年前';
  }


  /// [讀側收流 2026-11-26] R2 retrieveMemories 的統一入口收編。
  ///
  /// 語意＝ BrainContainerService.retrieveMemories 原體直通（向量檢索
  /// pipeline＋衰減 access_count 強化，零改寫——「facade 收流後檢索結果
  /// 與直呼版一致」由「同一實作同一物件」結構性保證，測試鎖行為面）。
  /// 存在意義＝讓「讀側統一入口」真的在執行鏈上：生產呼叫端
  /// （desktop_chat_panel 語意閃現／brain_container_screen 房間瀏覽＋
  /// 搜尋／chat_controller＋smart_memory_extractor 向量去重／
  /// brain_pipeline searchRecent）一律經本方法進，未來換引擎/加欄級
  /// 可見性過濾只改這裡一處。
  Future<List<RetrievalResult>> retrieve({
    required String query,
    BrainRoom? roomFilter,
    int limit = 5,
    // DI 保險：BrainContainerServiceAdapter 等可注入候選 service 的包裝層
    // 經此參數保留注入語意（null＝單例，多數生產呼叫端）。
    BrainContainerService? via,
  }) =>
      (via ?? BrainContainerService.instance).retrieveMemories(
        query: query,
        roomFilter: roomFilter,
        limit: limit,
      );

  /// memories 表精確字面路（R4 路徑1 收編）：superseded/expires 欄級過濾
  /// ＝現行事實（R5 同款，等於順便升級）。
  ///
  /// DB 未開（全掛）時降 prefs last-resort（[prefsLastResortSearch]，
  /// 標記非召回）——DB 已初始化但查無＝回空，**不**回頭撈 prefs
  /// （SQLite 是權威來源，比照舊 R4 路徑1 的誠實契約）。
  Future<List<Memory>> searchMemories(String query, {int limit = 50}) async {
    final q = query.toLowerCase().trim();
    if (q.isEmpty) return const [];
    try {
      if (BrainDatabase.instance.isInitialized) {
        final rows = BrainDatabase.instance.db.select(
          "SELECT * FROM memories WHERE archived = 0 AND chunk_index = 0 "
          "AND superseded_by IS NULL "
          "AND (expires_at IS NULL OR expires_at > ?) "
          "AND LOWER(content) LIKE ? ORDER BY importance DESC, created_at DESC LIMIT ?",
          [DateTime.now().millisecondsSinceEpoch, '%$q%', limit],
        );
        return rows.map((r) => Memory.fromMap(r)).toList();
      }
    } catch (e) {
      debugPrint('[MemorySearchFacade] memories 路失敗，降 last-resort: $e');
    }
    // ignore: deprecated_member_use_from_same_package
    return prefsLastResortSearch(q);
  }

  /// DB 全掛時的 last-resort（prefs 字串清單 contains）。
  ///
  /// ⚠ 非召回路（report §4 R4「標記非召回」）：只在 SQLite 完全不可用時
  /// 供 UI 降級展示，永不接回 prompt 注入軌。prefs 清單只減不增
  /// （寫路已隨 MemoryStore.add 封存）。
  @Deprecated('last-resort 降級展示專用——非召回路，新代码勿接')
  Future<List<Memory>> prefsLastResortSearch(String query) async {
    // 讀 MemoryStore 的 prefs 清單（經其相容讀 getAll，DB 本體不動）
    final memories = await MemoryStore.getAll();
    final q = query.toLowerCase().trim();
    if (q.isEmpty) return const [];
    return [
      for (final content in memories.where((m) => m.toLowerCase().contains(q)))
        _minimalMemory(content),
    ];
  }

  // ── 內部 ─────────────────────────────────────────────────────────

  /// 分層 agent 條目召回（R1 砍除承接路）：FTS 先行、CJK 走 LIKE，
  /// 一律帶 provenance 章＋欄級可見性過濾。
  List<MemoryHit> _agentLayerHits(String query, String layer, int limit) {
    try {
      if (!BrainDatabase.instance.isInitialized) return const [];
      final db = BrainDatabase.instance.db;
      final vis =
          MemorySupersedeBackfill.visibilityClause(colPrefix: 'm.');
      final hasCjk = RegExp(r'[\u4e00-\u9fff]').hasMatch(query);
      if (hasCjk) {
        final like = '%$query%';
        final rows = db.select(
          'SELECT m.id, m.title, m.content, m.created_at FROM agent_memories m '
          "WHERE m.is_archived = 0 AND m.layer = ? AND m.provenance_sig IS NOT NULL $vis "
          'AND (m.title LIKE ? OR m.content LIKE ?) '
          'ORDER BY m.created_at DESC LIMIT ?',
          [layer, like, like, limit],
        );
        return [
          for (final r in rows)
            MemoryHit(
              id: 'agent:${r['id'] as String}',
              content: r['content'] as String,
              room: 'agent_memory',
              score: 0.5,
            ),
        ];
      }
      final rows = db.select(
        'SELECT m.id, m.title, m.content FROM agent_memories m '
        'JOIN agent_memories_fts f ON f.rowid = m.rowid '
        "WHERE agent_memories_fts MATCH ? AND m.is_archived = 0 AND m.layer = ? "
        'AND m.provenance_sig IS NOT NULL ' +
            vis +
            ' ORDER BY rank LIMIT ?',
        ['"$query"', layer, limit],
      );
      return [
        for (final r in rows)
          MemoryHit(
            id: 'agent:${r['id'] as String}',
            content: r['content'] as String,
            room: 'agent_memory',
            score: 0.5,
          ),
      ];
    } catch (e) {
      debugPrint('[MemorySearchFacade] 分層路失敗: $e');
      return const [];
    }
  }

  static Memory _minimalMemory(String content) {
    final now = DateTime.now();
    return Memory(
      id: 'prefs-${content.hashCode}',
      content: content,
      room: BrainRoom.fromStringOrDefault(null),
      subCategory: 'prefs',
      agent: 'memory_store',
      companionId: '',
      source: MemorySource.idea,
      project: '',
      tags: const [],
      importance: 3,
      createdAt: now,
      updatedAt: now,
      accessCount: 0,
      archived: false,
      chunkIndex: 0,
      totalChunks: 1,
    );
  }
}
