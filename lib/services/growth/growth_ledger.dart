// growth_ledger.dart
// [RSI P1 2026-11-27 Task 1.1] GrowthLedger 匯流表——L2 唯一新建資料表。
//
// 四大器官（夢卡/傷口/紅旗/fork）的經驗全部匯流進這張表：
//   digested_at 空欄 = 工作佇列（消化引擎的进料口）
//   action_id     = 引擎動作的身份（P2 遞迴降權的 7 天回看單位）
//
// 設計鐵則（計劃書 .hermes/plans/20261127_093500-rsi-recursive-self-improvement.md）：
// - emit fail-open：本表掛了絕不阻斷原器官寫入（圖3 模式：try/catch+lastError）
// - 同庫不同表：住 causal_ledger.db（與 agent_causal_ledger/life_tree_* 同庫，
//   零新 DB 檔；LifeTreeStore 同款路徑解析＋dbPathOverride 測試注入）
// - 資料衛生（v1.1 修訂3）：payload_json 內 `_origin` 欄分流標記
//   real=真實互動資料 / self=引擎自生成資料，防 model collapse
// - 環形緩衝：lesson_cited 這類計數筆會高頻刷入，上限 5000 筆
//
// kind 語彙（P1 定案）：
//   tool_failure        工具失敗（record() 通用攔截，真實工具 objectively 失敗）
//   tool_format_failure 工具呼叫格式失敗（tool:"工具名稱" 型別——名字根本不是
//                       註冊工具，= 模型一時沒學會格式的客觀證據）
//   dream_card          夢結論卡落成（dream_scheduler）
//   red_flag            紅旗開卡（red_flag_reporter）
//   fork                反事實分叉記帳（causal_fork_service）
//   lesson_cited        教訓被 prompt 軌引用（行為差異指標計數，兩條軌都 emit）
//   action_metric       引擎動作落地的指標快照（7 天回看基準，P2）
//   action_demoted      指標不動→自動降權標記（P2 遞迴）
//   forced_scan         紅旗停帳 7 天→強制全類掃描（P2）

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

/// 一筆匯流帳
class GrowthRow {
  final int id;
  final String sourceOrgan;
  final String? sourceRef;
  final String kind;
  final Map<String, dynamic> payload;
  final DateTime? digestedAt;
  final String? actionId;
  final DateTime createdAt;

  const GrowthRow({
    required this.id,
    required this.sourceOrgan,
    this.sourceRef,
    required this.kind,
    this.payload = const {},
    this.digestedAt,
    this.actionId,
    required this.createdAt,
  });

  String get origin => payload['_origin'] as String? ?? 'real';
}

/// 格式失敗偵測（純函式，可測試）——工具名根本不是合法 identifier
/// （註冊表工具名一律 snake_case）即視為格式崩潰的客觀證據。
/// 真實病例（2026-11-27 18:50-18:58 第六輪，conv 1795751113331）：
/// actionTrail 出現 tool:"工具名稱" ok:false——模型把欄位標題当成了工具名。
bool looksLikeToolCallFormatFailure(String toolName) {
  if (toolName.isEmpty) return true;
  // 明確的佔位符字面量（模型照抄 prompt 欄位名）
  const literals = {'工具名稱', '工具名', '工具名称', 'tool_name', 'tool name', 'Tool'};
  if (literals.contains(toolName)) return true;
  // 一般法則：合法工具名是 snake_case identifier；含空白/中文/連字號/句點
  // 都不是任何已註冊工具
  return !RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(toolName);
}

/// GrowthLedger——經驗匯流表（唯一寫入口同 LifeTreeStore 咽喉點模式）
class GrowthLedger {
  GrowthLedger._();
  static final GrowthLedger instance = GrowthLedger._();

  /// 測試注入——絕不碰真庫（LifeTreeStore 同款鐵則）
  @visibleForTesting
  static String? dbPathOverride;

  Database? _db;

  /// fail-open 但留痕——素描服務前車之鑑：靜默腐爛比失敗可怕
  String? lastError;

  @visibleForTesting
  void resetForTest() {
    _db?.dispose();
    _db = null;
    lastError = null;
  }

  Future<void> initialize({String? dbPath}) async {
    if (_db != null) return;
    try {
      _db = _open(dbPath);
    } catch (e) {
      lastError = 'initialize: $e';
      debugPrint('[GrowthLedger] init 失敗（fail-open，器官照常運作）: $e');
    }
  }

  Database _open([String? dbPath]) {
    final path = dbPath ??
        dbPathOverride ??
        _defaultPath();
    final db = sqlite3.open(path);
    db.execute('PRAGMA journal_mode = WAL');
    db.execute('''
      CREATE TABLE IF NOT EXISTS growth_ledger (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        source_organ TEXT NOT NULL,
        source_ref TEXT,
        kind TEXT NOT NULL,
        payload_json TEXT,
        digested_at TEXT,
        action_id TEXT,
        created_at TEXT NOT NULL
      )
    ''');
    db.execute('CREATE INDEX IF NOT EXISTS idx_gl_queue '
        'ON growth_ledger(kind, digested_at)');
    db.execute('CREATE INDEX IF NOT EXISTS idx_gl_action '
        'ON growth_ledger(action_id)');
    db.execute('CREATE INDEX IF NOT EXISTS idx_gl_created '
        'ON growth_ledger(created_at)');
    // 環形緩衝（lesson_cited 高頻計數筆防膨脹）
    db.execute('DELETE FROM growth_ledger WHERE id <= '
        '(SELECT MAX(id) FROM growth_ledger) - 5000');
    return db;
  }

  /// 與 LifeTreeStore 同庫同解析鏈（權威 bridge_app，fallback farm 變體）
  String _defaultPath() {
    final home = Platform.environment['HOME'] ?? '.';
    var p = '$home/Library/Application Support/bridge_app/causal_ledger.db';
    if (!File(p).existsSync()) {
      final alt =
          '$home/Library/Application Support/<APP_SUPPORT_DIR>/causal_ledger.db';
      if (File(alt).existsSync()) return alt;
    }
    return p;
  }

  /// 記一筆匯流。fail-open：絕不 throw、絕不影響呼叫端器官。
  /// 未 initialize（純單測環境）時 no-op——禁止惰性開檔誤建真庫
  /// （LifeTree 2026-09-21 測試污染真 causal_ledger.db 的前車之鑑）。
  /// [origin]：資料衛生分流標記（v1.1 修訂3）——'real'=真實互動資料、
  /// 'self'=引擎自生成（防 model collapse 的自資料壟斷）。
  void emit({
    required String sourceOrgan,
    String? sourceRef,
    required String kind,
    Map<String, dynamic>? payload,
    String? actionId,
    String origin = 'real',
  }) {
    final db = _db;
    if (db == null) return; // 未啟動＝未啟用（fail-open 語意）
    try {
      final body = <String, dynamic>{
        if (payload != null) ...payload,
        '_origin': origin,
      };
      db.execute(
        'INSERT INTO growth_ledger '
        '(source_organ, source_ref, kind, payload_json, action_id, created_at) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        [
          sourceOrgan,
          sourceRef,
          kind,
          jsonEncode(body),
          actionId,
          DateTime.now().toIso8601String(),
        ],
      );
    } catch (e) {
      lastError = 'emit($kind): $e';
      debugPrint('[GrowthLedger] emit 失敗（fail-open留痕）kind=$kind: $e');
    }
  }

  /// 未消化筆（工作佇列）。fail-open：失敗回空。
  List<GrowthRow> undigested({String? kind, int limit = 100}) {
    final db = _db;
    if (db == null) return const [];
    try {
      final rows = kind == null
          ? db.select(
              'SELECT * FROM growth_ledger WHERE digested_at IS NULL '
              'ORDER BY id ASC LIMIT ?',
              [limit])
          : db.select(
              'SELECT * FROM growth_ledger WHERE digested_at IS NULL '
              'AND kind = ? ORDER BY id ASC LIMIT ?',
              [kind, limit]);
      return [for (final r in rows) _row(r)];
    } catch (e) {
      lastError = 'undigested: $e';
      return const [];
    }
  }

  /// 標記消化完成＋綁動作身分（遞迴降權的 7 天回看單位）
  int markDigested(Iterable<int> ids, {String? actionId}) {
    final db = _db;
    if (db == null || ids.isEmpty) return 0;
    var n = 0;
    final now = DateTime.now().toIso8601String();
    for (final id in ids) {
      try {
        if (actionId == null) {
          db.execute(
              'UPDATE growth_ledger SET digested_at = ? WHERE id = ? AND digested_at IS NULL',
              [now, id]);
        } else {
          db.execute(
              'UPDATE growth_ledger SET digested_at = ?, action_id = ? '
              'WHERE id = ? AND digested_at IS NULL',
              [now, actionId, id]);
        }
        n++;
      } catch (e) {
        lastError = 'markDigested: $e';
        return n;
      }
    }
    return n;
  }

  /// 某 kind 最近 N 天的筆數（行為差異指標計數用；-1=資料源故障）
  int countSince({required String kind, int days = 7}) {
    final db = _db;
    if (db == null) return -1;
    try {
      final cutoff =
          DateTime.now().subtract(Duration(days: days)).toIso8601String();
      final r = db.select(
          'SELECT COUNT(*) AS n FROM growth_ledger WHERE kind = ? AND created_at > ?',
          [kind, cutoff]);
      return r.first['n'] as int;
    } catch (_) {
      return -1;
    }
  }

  /// [RSI-B+ 切片2] 某 kind 最近 N 天的完整筆（做夢端證據來源要用 payload
  /// 內容——user_feedback 的 👎 要對齊輪次旁的失敗事件）。
  /// fail-open：失敗/未啟用回空清單。
  List<GrowthRow> listSince({required String kind, int days = 7, int limit = 300}) {
    final db = _db;
    if (db == null) return const [];
    try {
      final cutoff =
          DateTime.now().subtract(Duration(days: days)).toIso8601String();
      final rows = db.select(
          'SELECT * FROM growth_ledger WHERE kind = ? AND created_at > ? '
          'ORDER BY id DESC LIMIT ?',
          [kind, cutoff, limit]);
      return [for (final r in rows) _row(r)];
    } catch (e) {
      lastError = 'listSince: $e';
      return const [];
    }
  }

  /// 有 action_id 的動作群（7 天回看用）：action_id → 最早出現時間
  Map<String, DateTime> actionFirstSeen({DateTime? olderThan}) {
    final db = _db;
    if (db == null) return const {};
    try {
      final rows = olderThan == null
          ? db.select(
              'SELECT action_id, MIN(created_at) AS first_at FROM growth_ledger '
              'WHERE action_id IS NOT NULL AND kind != \'action_demoted\' '
              'GROUP BY action_id')
          : db.select(
              'SELECT action_id, MIN(created_at) AS first_at FROM growth_ledger '
              'WHERE action_id IS NOT NULL AND kind != \'action_demoted\' '
              'AND created_at < ? GROUP BY action_id',
              [olderThan.toIso8601String()]);
      final out = <String, DateTime>{};
      for (final r in rows) {
        final t = DateTime.tryParse(r['first_at'] as String? ?? '');
        if (t != null) out[r['action_id'] as String] = t;
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  /// 已降權的動作（冪等防重複降權）
  Set<String> demotedActions() {
    final db = _db;
    if (db == null) return const {};
    try {
      final rows = db.select(
          'SELECT DISTINCT action_id FROM growth_ledger '
          "WHERE kind = 'action_demoted' AND action_id IS NOT NULL");
      return {for (final r in rows) r['action_id'] as String};
    } catch (_) {
      return const {};
    }
  }

  /// [RSI-B+ 切片3] lesson_cited 引用筆的時間軸（慢迴路「有無回應」判定了用）
  /// fail-open：失敗回空清單（空清單=無證據，慢迴路寧可不開卡不可誤開）。
  List<DateTime> lessonCitedTimeline({int limit = 500}) {
    final db = _db;
    if (db == null) return const [];
    try {
      final rows = db.select(
          "SELECT created_at FROM growth_ledger WHERE kind = 'lesson_cited' "
          'ORDER BY id DESC LIMIT ?',
          [limit]);
      return [
        for (final r in rows)
          DateTime.tryParse(r['created_at'] as String? ?? '')
      ].whereType<DateTime>().toList();
    } catch (_) {
      return const [];
    }
  }

  /// 動作落地時的指標快照（7 天回看基準）：action_id → payload
  Map<String, Map<String, dynamic>> actionMetricSnapshots() {
    final db = _db;
    if (db == null) return const {};
    try {
      final rows = db.select(
          'SELECT action_id, payload_json FROM growth_ledger '
          'WHERE kind = \'action_metric\' AND action_id IS NOT NULL');
      return {
        for (final r in rows)
          r['action_id'] as String: _decode(r['payload_json']),
      };
    } catch (_) {
      return const {};
    }
  }

  GrowthRow _row(Row r) => GrowthRow(
        id: r['id'] as int,
        sourceOrgan: r['source_organ'] as String,
        sourceRef: r['source_ref'] as String?,
        kind: r['kind'] as String,
        payload: _decode(r['payload_json']),
        digestedAt: r['digested_at'] == null
            ? null
            : DateTime.tryParse(r['digested_at'] as String),
        actionId: r['action_id'] as String?,
        createdAt: DateTime.tryParse(r['created_at'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
      );

  static Map<String, dynamic> _decode(dynamic raw) {
    if (raw is! String || raw.isEmpty) return const {};
    try {
      final v = jsonDecode(raw);
      return v is Map<String, dynamic> ? v : const {};
    } catch (_) {
      return const {};
    }
  }
}
