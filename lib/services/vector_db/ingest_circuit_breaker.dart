// ingest_circuit_breaker.dart
// [小葵 2026-10-31 熔斷器] 刀三：索引熔斷器——素材索引循環的防暴衝保險絲。
//
// 起源：10-30 暴衝案——使用者把 12G 備份搬進監看根目錄，素材索引器
// 遞迴全掃吃進 62,726 筆 → embedding 循環 → Dart heap 83GB →
// 被 macOS jetsam 連環殺。治本排除（04-備份）已由 commit ff38072e 落地；
// 本檔是「保險絲」：任何單輪量異常就熔斷暫停，待明確重試。
//
// [小葵 2026-12-10 星系治理二期 刀三] 三項手術：
// 1. 判據改「單輪新增量」：舊閘 A 以「單輪 records 總量」判暴衝——
//    存量大根（DATA 11,032 列）每輪必熔＝永久瞎（定讞證據 12-10）。
//    正常存量是事實不是暴衝；新增爆量才是失控遞迴。呼叫端改傳
//    「本輪實際新增/寫入筆數」，上限語意不變（10000）。
// 2. 半開冷卻自動退熔：circuit-open 帶冷卻時鐘（預設 30 分鐘），
//    到期轉 half-open——下一輪自動重試一輪；再熔才續 open（連續
//    3 次半開失敗 → 鎖死待人工 resetCircuits）。熔斷是「活的系統」
//    的自癒姿勢不是死刑（Blue 令）。
// 3. resetCircuits 真實入口：活動中心掛牌重試按鈕（system_activity_card
//    直呼）＋MCP rescan?reset=true（既有）。全庫原本零實裝呼叫點。
//
// 設計（SELF_RESCUE_THREE_BLADES_PLAN.md 刀三，前版）：
// - 閘 A：單輪 fullScan 累積 records > scanMaxRecords → 拋 ScanAbortedException
//   （asset_index_service._scanDirectory 觸發），該 root 進 circuit-open。
// - 閘 B：generateEmbeddings pending > embedMaxPending → 拒跑本輪，
//   開嵌入熔斷旗標（全循環層級，不綁 root）。
// - 兩道閘都「寧可暫停，不可暴衝」；週期兜底/watcher 自動重掃
//   只走 half-open 一輪，連續失敗才鎖死。
// - 事件廣播：白話繁中事件字串，供 DiagnosticBox 訂閱（合約：
//   Stream<String>，收尾小葵接線）。
// - 限額可調：brain_meta 鍵 'ingest_circuit_limits'（JSON
//   {"scanMaxRecords":10000,"embedMaxPending":5000}），讀不到用預設。

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../brain_container/brain_database.dart';

/// 閘 A 觸發時拋出的熔斷例外。
///
/// [小葵 2026-10-31 熔斷器] 注意：_scanDirectory 內部有 catch-all 的
/// try/catch（吞一般 IO 例外），呼叫端必須 `on ScanAbortedException`
/// rethrow 穿透，否則熔斷訊號會被吞掉、暴衝照樣發生。
class ScanAbortedException implements Exception {
  /// 觸發熔斷的根目錄（正規化後）
  final String root;

  /// 觸發當下已累積的檔案數
  final int count;

  /// 本輪上限（scanMaxRecords）
  final int limit;

  const ScanAbortedException(this.root, this.count, this.limit);

  @override
  String toString() =>
      'ScanAbortedException: $root 單輪 $count 筆超過上限 $limit（熔斷）';
}

/// [星系治理二期 毒根 2026-12-10] 毒根降級例外——掃描層偵測到根目錄
/// 持續 IO 異常（EINTR 等）時拋出，呼叫端標 degraded 隔離不連坐。
class RootDegradedException implements Exception {
  /// 降級原因（白話繁中，如「掃描被系統訊號中斷（EINTR）」）
  final String reason;

  /// 觸發的根目錄
  final String root;

  const RootDegradedException(this.root, this.reason);

  @override
  String toString() => 'RootDegradedException: $root $reason';
}

/// 限額設定（brain_meta 'ingest_circuit_limits' 的形狀）
class IngestCircuitLimits {
  /// 單輪掃描累積檔案數上限（閘 A；刀三改語意=單輪「新增」量）
  final int scanMaxRecords;

  /// 嵌入佇列 pending 數上限（閘 B）
  final int embedMaxPending;

  const IngestCircuitLimits({
    this.scanMaxRecords = 10000,
    this.embedMaxPending = 5000,
  });

  factory IngestCircuitLimits.fromJson(Map<String, dynamic> json) {
    return IngestCircuitLimits(
      scanMaxRecords:
          (json['scanMaxRecords'] as num?)?.toInt() ?? 10000,
      embedMaxPending:
          (json['embedMaxPending'] as num?)?.toInt() ?? 5000,
    );
  }

  Map<String, dynamic> toJson() => {
        'scanMaxRecords': scanMaxRecords,
        'embedMaxPending': embedMaxPending,
      };
}

/// 單一 root 的熔斷狀態機（刀三半開冷卻）。
class _RootCircuit {
  DateTime openedAt;
  int halfOpenFailures;

  _RootCircuit(this.openedAt, {this.halfOpenFailures = 0});
}

/// 素材索引熔斷器（單例）。
///
/// 狀態單一真相源：
/// - `_rootCircuits`：閘 A 熔斷中的 root（含開啟時間與半開失敗計數）
/// - `embedCircuitOpen`：閘 B 嵌入熔斷旗標（generateEmbeddings 進場檢查）
/// - `events`：白話繁中事件廣播（DiagnosticBox 訂閱合約）
class IngestCircuitBreaker {
  IngestCircuitBreaker._();
  static final IngestCircuitBreaker instance = IngestCircuitBreaker._();

  static const _limitsKey = 'ingest_circuit_limits';

  /// 預設限額（brain_meta 讀不到時用）
  static const IngestCircuitLimits defaultLimits = IngestCircuitLimits();

  IngestCircuitLimits _limits = defaultLimits;
  bool _limitsLoaded = false;

  // ── 刀三常數 ──
  /// 半開冷卻：熔斷 30 分鐘後自動轉半開（放行一輪試探）
  static const Duration cooldown = Duration(minutes: 30);

  /// 半開連續失敗幾次後鎖死（待人工 resetCircuits）
  static const int maxHalfOpenFailures = 3;

  /// 閘 A：熔斷中的 root（狀態機）
  final Map<String, _RootCircuit> _rootCircuits = {};

  /// 閘 B：嵌入熔斷旗標（開啟時間，null=未熔）
  DateTime? _embedOpenedAt;

  /// 閘 B 半開失敗計數
  int _embedHalfOpenFailures = 0;

  /// 事件廣播（白話繁中，給 DiagnosticBox 訂閱）
  final StreamController<String> _events =
      StreamController<String>.broadcast();
  Stream<String> get events => _events.stream;

  // ── 限額 ──

  /// 目前生效的限額
  IngestCircuitLimits get limits => _limits;

  /// 從 brain_meta 載入限額（讀不到/解析失敗用預設）。
  ///冪等：已載入過不再重讀（重設限額後 App 重啟自然生效）。
  void loadLimits() {
    if (_limitsLoaded) return;
    _limitsLoaded = true;
    try {
      final db = BrainDatabase.instance.db;
      final rows = db.select(
        'SELECT value FROM brain_meta WHERE key = ?',
        [_limitsKey],
      );
      if (rows.isNotEmpty) {
        final raw = rows.first['value'] as String?;
        if (raw != null && raw.isNotEmpty) {
          _limits = IngestCircuitLimits.fromJson(
              jsonDecode(raw) as Map<String, dynamic>);
          debugPrint('[CircuitBreaker] 限額載入（DB 覆寫）: '
              'scan=$_limits.scanMaxRecords embed=${_limits.embedMaxPending}');
          return;
        }
      }
    } catch (e) {
      debugPrint('[CircuitBreaker] 限額載入失敗（用預設）: $e');
    }
    _limits = defaultLimits;
  }

  /// 同步載入限額（DB 未初始化時不炸——用預設，下次有 DB 再載）
  void _ensureLimits() {
    if (_limitsLoaded) return;
    loadLimits();
  }

  // ── 閘 A：掃描熔斷（刀三半開冷卻版） ──

  /// 該 root 是否熔斷中（_scanDirtyRoots / watcher 檢查）。
  ///
  /// 刀三語意：冷卻到期（>30min）的 root 回報 false——半開，
  /// 下一輪自動放行試探一輪（活的系統自動退熔，不靠重啟）。
  /// 例外：鎖死（半開連續 3 敗）的 root 永遠 true——待人工
  /// resetCircuits（自動退熔停用）。
  bool isRootOpen(String root) {
    final c = _rootCircuits[root];
    if (c == null) return false;
    if (c.halfOpenFailures >= maxHalfOpenFailures) {
      return true; // 鎖死：冷卻到期也不放行
    }
    final age = _now().difference(c.openedAt);
    if (age >= cooldown) {
      // 冷卻到期：半開（回報未熔斷，放行一輪）。真正的試探結果
      // 由 markHalfOpenResult() 在掃描結束後回報。
      return false;
    }
    return true;
  }

  /// 鎖死（人工 reset 前不再自動退熔）的 root——UI 顯示用。
  bool isRootLocked(String root) {
    final c = _rootCircuits[root];
    return c != null && c.halfOpenFailures >= maxHalfOpenFailures;
  }

  /// 全部熔斷中的 root（含半開中；唯讀快照）
  List<String> get openRoots => List.unmodifiable(_rootCircuits.keys);

  /// [刀二/刀三 UI] 有任何熔斷掛著（root 或嵌入）？
  /// [blade6 12-11] 毒根降級也算「有事掛著」——hasOpenState 是活動中心
  /// 掛牌的總開關（degraded-only 時 _buildCircuitSection 顯示降級文案），
  /// 不含 _degradedRoots 會讓毒根靜默＝違反「禁靜默」令。
  bool get hasOpenState =>
      _rootCircuits.isNotEmpty || embedCircuitOpen || _degradedRoots.isNotEmpty;

  /// 閘 A 觸發：root 進熔斷（記時鐘）、發事件。
  /// [刀三] 若 root 已在半開（=本次是半開試探失敗）→ 失敗計數 +1；
  /// 連續 3 次半開失敗 → 鎖死（事件白話說明待人工）。
  void tripScan(String root, int count) {
    _ensureLimits();
    final existing = _rootCircuits[root];
    if (existing != null) {
      existing.halfOpenFailures++;
      existing.openedAt = _now();
      final locked = existing.halfOpenFailures >= maxHalfOpenFailures;
      final msg = locked
          ? '熔斷（鎖死待人工）：$root 半開重試第 ${existing.halfOpenFailures} '
              '次再熔，自動退熔已停用——請在系統活動中心按〔重試巡邏〕'
              '或確認資料夾後再試'
          : '熔斷：$root 單輪新增 $count 筆超過上限 ${_limits.scanMaxRecords}'
              '（半開重試第 ${existing.halfOpenFailures} 次失敗，'
              '${existing.halfOpenFailures >= maxHalfOpenFailures ? "鎖死" : "${cooldown.inMinutes} 分鐘後再試"}）';
      debugPrint('[CircuitBreaker] $msg');
      _emit(msg);
      return;
    }
    _rootCircuits[root] = _RootCircuit(_now());
    final msg = '熔斷：$root 單輪新增 $count 筆超過上限 ${_limits.scanMaxRecords}，'
        '已暫停該資料夾的自動巡邏（${cooldown.inMinutes} 分鐘後自動半開重試，'
        '連續 3 次再熔才鎖死）';
    debugPrint('[CircuitBreaker] $msg');
    _emit(msg);
  }

  /// [刀三] 半開試探成功——掃描一輪完整跑完沒再熔 → 銷熔斷。
  /// IncrementalIngestService 在該 root 掃描成功後呼叫。
  void markScanSuccess(String root) {
    if (_rootCircuits.remove(root) != null) {
      final msg = '半開重試成功：$root 巡邏已自動恢復（無需人工介入）';
      debugPrint('[CircuitBreaker] $msg');
      _emit(msg);
    }
  }

  // ── 閘 B：嵌入熔斷（同款半開冷卻） ──

  /// 嵌入熔斷旗標（generateEmbeddings 進場檢查；冷卻到期自動半開）
  bool get embedCircuitOpen {
    final opened = _embedOpenedAt;
    if (opened == null) return false;
    return _now().difference(opened) < cooldown;
  }

  /// 閘 B 半開試探成功（嵌入一輪跑完）→ 銷旗標。
  void markEmbedSuccess() {
    if (_embedOpenedAt != null) {
      _embedOpenedAt = null;
      _embedHalfOpenFailures = 0;
      final msg = '嵌入循環半開重試成功，已自動恢復';
      debugPrint('[CircuitBreaker] $msg');
      _emit(msg);
    }
  }

  /// 閘 B 觸發：開嵌入熔斷旗標、發事件。
  void tripEmbed(int pending) {
    _ensureLimits();
    if (_embedOpenedAt != null) {
      _embedHalfOpenFailures++;
      _embedOpenedAt = _now();
      final locked = _embedHalfOpenFailures >= maxHalfOpenFailures;
      final msg = locked
          ? '熔斷（鎖死待人工）：待嵌入檔案 $pending 筆半開重試第 '
              '$_embedHalfOpenFailures 次再超上限，自動退熔停用'
          : '熔斷：待嵌入檔案 $pending 筆超過上限 ${_limits.embedMaxPending}，'
              '嵌入循環暫停（${cooldown.inMinutes} 分鐘後自動半開重試）';
      debugPrint('[CircuitBreaker] $msg');
      _emit(msg);
      return;
    }
    _embedOpenedAt = DateTime.now();
    final msg = '熔斷：待嵌入檔案 $pending 筆超過上限 ${_limits.embedMaxPending}，'
        '嵌入循環已暫停（${cooldown.inMinutes} 分鐘後自動半開重試）';
    debugPrint('[CircuitBreaker] $msg');
    _emit(msg);
  }

  // ── 毒根隔離（星系治理二期 2026-12-10）──

  /// 毒根：EINTR 類持續 IO 異常的 root。值 = 連續失敗輪數。
  /// 連續 3 輪 degraded → 30 分鐘內跳過該根；到期自動重試一輪。
  final Map<String, int> _degradedRoots = {};

  /// degraded 根的降級時間（計 30 分鐘冷卻用）
  final Map<String, DateTime> _degradedAt = {};

  /// [毒根] 該 root 是否處於降級冷卻（掃描層跳過用）。
  /// 連續 3 輪 EINTR 才降級；30 分鐘到期回 false（自動重試一輪）。
  bool isRootDegraded(String root) {
    final failures = _degradedRoots[root] ?? 0;
    if (failures < 3) return false;
    final since = _degradedAt[root];
    if (since == null) return false;
    return _now().difference(since) < degradedCooldown;
  }

  /// [毒根] 降級冷卻時長（與熔斷冷卻同款 30 分鐘）
  static const Duration degradedCooldown = Duration(minutes: 30);

  /// [毒根 12-11] 掃描逾時時長（blade6 執行期護甲）。
  /// 預設 120 秒：單一子目錄列舉超過即視為毒（EINTR 卡死型），該 root
  /// 走降級佇列。指紋制外的第二層防線（毒=「輪次不結束」，降級計數
  /// 建立在「輪次會結束」的假設上——blade6 修正此設計盲點）。
  static const Duration rootScanTimeout = Duration(seconds: 120);

  /// [星系治理二期 blade8 12-11] 單檔 IO 逾時（尾段護甲）。
  /// 掃描輪尾部的檔案級 open()（manifest 落盤、搬家偵測 hash 讀取）
  /// 掛死時的脫困上限。活體病理：TCC 核准卡死讓 open() 永不返回
  /// （12-11 裝機版實錘 40+ 分鐘）；15 秒是「大檔 SHA256 讀取」與
  /// 「毒檔卡死」的分界——正常 3.3MB 照片數百 ms、25GB 極端大檔
  /// 也不該超過 15s（順序讀 ~2GB/s）。逾時≠毒根（單檔毒點不連坐，
  /// 只放棄該檔的 hash/搬家判定，整輪照走）。
  static const Duration fileIoTimeout = Duration(seconds: 15);

  /// [星系治理二期 blade8 12-11] fullScan 尾段逾時（manifest 落盤+
  /// records 入庫的整體護甲）。預設 90 秒：存量 11k 檔的批次 DB 寫入
  /// 實測秒級，manifest JSON 序列化 1.2MB 亦秒級；超過即視為尾段
  /// 毒化——本輪 manifest/DB 尾段放棄（掃描結果丟棄，不降級不熔斷：
  /// 下輪重掃冪等），輪次仍會結束＝降級制/指紋制的前提恢復。
  /// 注意與 rootScanTimeout 語意分離：尾段毒≠根層列舉毒（前者多為
  /// manifest 落盤點的 TCC 卡死，後者為列舉 EINTR——同一毒環境、
  /// 不同暴露面、不同對策）。
  static const Duration fullScanTailTimeout = Duration(seconds: 90);

  /// [毒根] 掃描層回報一次 IO 異常（如 EINTR）。連續 3 輪 → degraded。
  void noteRootIoError(String root, String reason) {
    final n = (_degradedRoots[root] ?? 0) + 1;
    _degradedRoots[root] = n;
    if (n == 3) {
      _degradedAt[root] = _now();
      final msg = '毒根降級：$root 掃描連續 $n 輪被中斷（$reason）——'
          '該資料夾暫停 30 分鐘後重試，其他資料夾照常巡邏（不連坐）';
      debugPrint('[CircuitBreaker] 🟠 $msg');
      _emit(msg);
    } else {
      debugPrint('[CircuitBreaker] 毒根計數 ($root): $n/3 輪（$reason）');
    }
  }

  /// [毒根] 重試成功（一輪掃描完整跑完）→ 清計數復原。
  void noteRootScanSuccess(String root) {
    if (_degradedRoots.remove(root) != null) {
      _degradedAt.remove(root);
      final msg = '毒根復原：$root 掃描成功，恢復正常巡邏';
      debugPrint('[CircuitBreaker] ✅ $msg');
      _emit(msg);
    }
    // 同款服務熔斷半開復原（刀三）
    markScanSuccess(root);
  }

  /// [毒根] 降級中的 root 清單（UI 顯示用，唯讀）
  List<String> get degradedRoots => List.unmodifiable(_degradedRoots.keys);

  // ── 明確重試（刀三：真實入口=活動中心按鈕＋MCP rescan?reset=true） ──

  /// 明確重試入口。清除所有熔斷狀態（root 狀態機 + 嵌入旗標）；
  /// 是否真的重掃由呼叫端再標 dirty 觸發（重試 = 允許下一輪跑，
  /// 不是立刻自動跑）。UI 直呼（system_activity_card）＋MCP 帶
  /// reset=true 呼——兩個真實入口。
  void resetCircuits() {
    if (_rootCircuits.isEmpty &&
        _embedOpenedAt == null &&
        _degradedRoots.isEmpty) {
      return;
    }
    final roots = List<String>.from(_rootCircuits.keys);
    _rootCircuits.clear();
    _embedOpenedAt = null;
    _embedHalfOpenFailures = 0;
    _degradedRoots.clear();
    _degradedAt.clear();
    final msg = '熔斷已重置：${roots.length} 個根目錄恢復巡邏，嵌入循環恢復';
    debugPrint('[CircuitBreaker] $msg');
    _emit(msg);
  }

  // ── 內部 ──

  void _emit(String msg) {
    if (!_events.isClosed) {
      _events.add(msg);
    }
    // [刀二黑盒子合約] 熔斷事件同步進黑盒子（main 接線後）。
    try {
      // ignore: implementation_imports
      DiagnosticBoxHook.onCircuitEvent?.call(msg);
    } catch (_) {/* 未接線零依賴 */}
  }

  /// [小葵 2026-10-31 熔斷器] 測試輔助：完全重置（含限額快取）。
  /// 只為測試隔離存在；正式流程一律走 resetCircuits()。
  @visibleForTesting
  void resetForTest() {
    _rootCircuits.clear();
    _embedOpenedAt = null;
    _embedHalfOpenFailures = 0;
    _degradedRoots.clear();
    _degradedAt.clear();
    _limits = defaultLimits;
    _limitsLoaded = false;
  }

  /// [測試輔助] 時間注入——半開冷卻判定的 fake time 源。
  /// 正式環境走 DateTime.now()。
  @visibleForTesting
  DateTime Function() testClock = DateTime.now;

  /// isRootOpen/embedCircuitOpen 用 testClock（測試可撥快 30 分鐘）。
  DateTime _now() => testClock();
}

/// [刀二合約] 黑盒子反向接線座——熔斷器不 import DiagnosticBox
///（依賴方向：main.dart 接線，這裡只認 callback 座）。未接線全 null。
class DiagnosticBoxHook {
  static void Function(String msg)? onCircuitEvent;
}
