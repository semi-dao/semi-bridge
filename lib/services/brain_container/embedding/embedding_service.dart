// embedding_service.dart
// EmbeddingGemma 嵌入服務（P1-4: TFLite via flutter_gemma_embeddings）
// 建立日期: 2026-07-02
// 修改日期: 2026-10-15 — EG2（EmbeddingGemma-2）backend 接線
//   [小葵 2026-10-15 Blue 令：EG2 三線上線]
//   新增 llama-server EG2 backend（POST /embeddings）：initialize() 時探測
//   18789 是否掛著 EG2 模型（GGUF arch gemma-embedding2），可用則優先走它，
//   否則 fallback flutter_gemma 300M（行為完全不變）。
//   介面（embedOne/embedBatch/embedQuery 簽名）不變——下游 8+ 檔案零改動。
//   EG2 實測戰報見 docs/EG2_MULTIMODAL_TEST_REPORT.md

import 'dart:async'; // [T6⑤] Timer
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';

import 'eg2_backend.dart';

/// EmbeddingGemma 嵌入服務。
///
/// 雙 backend：
/// 1. [Eg2Backend]——llama-server EG2（768 維，text+vision+audio），優先
/// 2. flutter_gemma 300M（TFLite on-device）——fallback
///
/// - 推論後自動 L2 正規化（cosine similarity 友善）
/// - 若都不可用，fallback 為零向量（讓管線不中斷）
class EmbeddingService {
  static final EmbeddingService instance = EmbeddingService._();
  EmbeddingService._();

  static const String currentModelVersion = 'gemma-300m-v1';

  /// [小葵 2026-10-15] EG2 版本標籤——重嵌入跑批後 DB 中的向量以此為 modelVersion
  static const String eg2ModelVersion = 'eg2-300m-v1';

  /// llama-server EG2 端點——獨立埠 18890（launchd 常駐 <APP_SUPPORT_DIR>.eg2）
  /// 不跟 18789 主生產線（E4B 生成）搶 server：EG2 是 300MB 小模型，獨立常駐無壓力。
  /// [小葵 2026-10-15] 18789 只掛一個模型（App 選的主模型），EG2 共用會 probe 到 E4B。
  static const String eg2Endpoint = 'http://127.0.0.1:18890';

  static const int vectorDimension = 768;

  /// [刀C 2026-12-26] 嵌入診斷探針的查詢字串——**單一真相源**。
  /// InjectionPreparer 零候選輪打此探針區分「嵌入掛了」vs「真無記憶」
  /// （Fable 🟡 空塊率歸因）。定義在此（而非 InjectionPreparer）是為了
  /// 避開 EmbeddingService↔InjectionPreparer 的循環 import。
  static const String kEmbedProbeQuery = '探針';

  bool _initialized = false;
  EmbeddingModel? _model;

  /// EG2 backend 可用性（initialize 時探測一次，之後快取）
  Eg2Backend? _eg2;

  /// 初始化嵌入服務。
  Future<void> initialize() async {
    if (_initialized) return;
    await _tryProbeEg2();
    await _tryGetActiveModel();
    _initialized = true;
  }

  /// 探測 llama-server EG2：health ok + 載入的模型是 gemma-embedding2 架構。
  Future<void> _tryProbeEg2() async {
    _eg2 = await Eg2Backend.probe(eg2Endpoint);
    _scheduleEg2Recheck(); // [T6⑤] EG2 掛掉後週期重探——斷線自癒
  }

  /// [T6⑤ 2026-10-17] EG2 重探——_eg2 為 null 時每 5 分鐘 probe 一次
  /// 18890（launchd 常駐；App 啟動早於 llama-server 就緒的情境也覆蓋）。
  /// probe 成功即停（下次斷線再啟動）。全域零額外開銷：EG2 在線時無 timer。
  Timer? _eg2RecheckTimer;
  void _scheduleEg2Recheck() {
    _eg2RecheckTimer?.cancel();
    if (_eg2 != null) return; // 在線——不需重探
    _eg2RecheckTimer = Timer(const Duration(minutes: 5), () async {
      try {
        _eg2 = await Eg2Backend.probe(eg2Endpoint);
        if (_eg2 != null) {
          debugPrint('[EmbeddingService] EG2 重探成功——斷線自癒');
        } else {
          _scheduleEg2Recheck(); // 再等 5 分鐘
        }
      } catch (_) {
        _scheduleEg2Recheck();
      }
    });
    if (_eg2 != null) {
      debugLogEG2('EG2 backend 上線（${_eg2!.modelKey}）——嵌入走 llama-server');
    }
  }

  /// 嘗試取得已安裝的 embedding model。
  Future<void> _tryGetActiveModel() async {
    try {
      if (FlutterGemma.hasActiveEmbedder()) {
        _model = await FlutterGemma.getActiveEmbedder();
      }
    } catch (_) {
      _model = null;
    }
  }

  /// 模型安裝完成後呼叫，熱載入 embedding model。
  Future<void> reload() async {
    await _model?.close();
    _model = null;
    await _tryProbeEg2();
    await _tryGetActiveModel();
  }

  /// 嵌入單段文字（用於記憶寫入，使用 document 前綴）。
  Future<EmbeddingResult> embedOne(String text) async {
    if (!_initialized) throw StateError('EmbeddingService 未初始化');

    // EG2 優先
    if (_eg2 != null) {
      final vec = await _eg2!.embedTexts([text]);
      if (vec != null && vec.isNotEmpty) {
        return EmbeddingResult(
          modelVersion: eg2ModelVersion,
          chunkIndex: 0,
          vector: _l2Normalize(vec[0]),
          computedAt: DateTime.now(),
        );
      }
      // EG2 暫時失敗 → 落回 300M（不中斷）
    }

    if (_model != null) {
      try {
        final vector = await _model!.generateEmbedding(
          text,
          taskType: TaskType.retrievalDocument,
        );
        return EmbeddingResult(
          modelVersion: currentModelVersion,
          chunkIndex: 0,
          vector: _l2Normalize(vector),
          computedAt: DateTime.now(),
        );
      } catch (_) {
        // 推論失敗 → fallback
      }
    }

// Fallback: 零向量
    return EmbeddingResult(
      modelVersion: 'mock-fallback',
      chunkIndex: 0,
      vector: List.filled(vectorDimension, 0.0),
      computedAt: DateTime.now(),
    );
  }

  /// 批次嵌入多段文字（用於記憶寫入，使用 document 前綴）。
  Future<List<EmbeddingResult>> embedBatch(List<String> texts) async {
    if (!_initialized) throw StateError('EmbeddingService 未初始化');

    // EG2 優先（批次一次請求，比逐條快）
    if (_eg2 != null) {
      final vecs = await _eg2!.embedTexts(texts);
      if (vecs != null && vecs.length == texts.length) {
        return vecs.asMap().entries.map((e) => EmbeddingResult(
              modelVersion: eg2ModelVersion,
              chunkIndex: e.key,
              vector: _l2Normalize(e.value),
              computedAt: DateTime.now(),
            )).toList();
      }
    }

    if (_model != null) {
      try {
        final vectors = await _model!.generateEmbeddings(
          texts,
          taskType: TaskType.retrievalDocument,
        );
        return vectors.asMap().entries.map((e) => EmbeddingResult(
              modelVersion: currentModelVersion,
              chunkIndex: e.key,
              vector: _l2Normalize(e.value),
              computedAt: DateTime.now(),
            )).toList();
      } catch (_) {
        // 推論失敗 → fallback
      }
    }

    // Fallback: 批次零向量
    return texts.asMap().entries.map((e) => EmbeddingResult(
      modelVersion: 'mock-fallback',
      chunkIndex: e.key,
      vector: List.filled(vectorDimension, 0.0),
      computedAt: DateTime.now(),
    )).toList();
  }

  /// 嵌入查詢文字（用於記憶檢索，使用 query 前綴）。
  /// [小葵 2026-10-15 T6/D1] 查詢向量血型鐵則：
  /// 庫向量已 100% eg2-300m-v1——查詢也必須 eg2。EG2 失敗時 throw
  /// （不再 fallback gemma-300M：gemma 查詢向量打 eg2 庫＝跨血型比對，
  /// 距離無意義——Fable 斷鏈④）。呼叫端（HybridSearch._searchSemantic）
  /// 的 catch 會轉全文搜尋（FTS 無血型問題）＝正確降級路徑。
  ///
  /// [刀C 2026-12-26 一次檢索] 本方法＝記憶檢索的唯一向量化匯流點
  /// （S3 ChatInjectionRoute→getFormattedContext→MemoryRetrievalPipeline 與
  /// S11 InjectionPreparer→HybridSearch 兩條路都收口在此）。同輪同查詢
  /// 字串的第二次呼叫直接吃 [_TurnEmbedMemo] 快取——不重跑模型推論。
  /// 病根：S3 與 S11 各檢一次，平均 5.1 秒。
  Future<List<double>> embedQuery(String query) async {
    // [刀C] 同輪快取命中——零推論回傳（向量不可變，共用安全）。
    // 快取查詢在 mock 分支**之前**：測試 override 只替換「貴的推論」，
    // 不繞過快取——否則契約測測不到快取（會假紅）。
    final cached = _turnMemo.lookup(query);
    if (cached != null) return cached;

    _embedQueryRealRuns++;
    // [刀C] 診斷探針歸類——見 _embedQueryProbeRuns 說明（與檢索分開計數）。
    if (query == EmbeddingService.kEmbedProbeQuery) _embedQueryProbeRuns++;

    // [刀C] 測試注入點——mock 向量服務時改走此分派（仍計數，讓「一次
    // 檢索」契約測可斷言真跑次數）。產品路徑永遠 null。
    // 注：EG2 推論本體刻意**內聯在此方法內**（不抽副函式）——T6-① 原始碼
    // 鎖抓「embedQuery 區塊必含 throw StateError('EG2'」守血型鐵則，抽走
    // 會讓鎖失效。改結構前先讀 test/t6_single_space_test.dart。
    final backend = debugQueryEmbedOverride;
    final List<double> vec;
    if (backend != null) {
      vec = await backend(query);
    } else {
      if (!_initialized) throw StateError('EmbeddingService 未初始化');
      // EG2 唯一路徑（查詢與文件同量綱）
      if (_eg2 != null) {
        final v = await _eg2!.embedTexts([query]);
        if (v != null && v.isNotEmpty) {
          vec = _l2Normalize(v[0]);
        } else {
          // [T6] EG2 失敗＝本輪沒有同血型查詢向量——throw 給上層轉全文
          throw StateError('EG2 query embed 失敗（T6：不 fallback 異血型）');
        }
      } else {
        throw StateError('EG2 backend 未掛載（T6：查詢不再走 fallback 模型）');
      }
    }
    _turnMemo.remember(query, vec);
    return vec;
  }

  /// [刀C] 真實嵌入次數觀測（測試斷言用；產品路徑純計數不影響行為）。
  int _embedQueryRealRuns = 0;

  /// [刀C] 「診斷探針」類呼叫的次數——與檢索分開計數。
  /// 病根說明：InjectionPreparer 在零候選輪會打 `embedQuery('探針')` 區分
  /// 「嵌入掛了」vs「真無記憶」（Fable 🟡 空塊率歸因）。那是**診斷**不是檢索
  /// ——若混進檢索計數，「一輪一次檢索」契約測會在零候選輪假紅。
  /// 判定方式： InjectionPreparer 探針字串常數（同檔單一真相源）。
  int _embedQueryProbeRuns = 0;

  /// [刀C] 本輪真實嵌入次數——測試用重置＋讀取。
  @visibleForTesting
  int get embedQueryRealRunsForTest => _embedQueryRealRuns;

  /// [刀C] 本輪「檢索」嵌入次數（總數扣掉診斷探針）。
  @visibleForTesting
  int get embedQueryRetrievalRunsForTest =>
      _embedQueryRealRuns - _embedQueryProbeRuns;

  @visibleForTesting
  void resetEmbedQueryRunsForTest() {
    _embedQueryRealRuns = 0;
    _embedQueryProbeRuns = 0;
    _turnMemo.clear();
  }

  /// [刀C] 測試用 mock 後端——非 null 時 embedQuery 完全改走此函式
  /// （仍計數，讓「一次檢索」契約測可斷言呼叫次數）。
  ///
  /// 連帶解鎖兩道產品閘：`isModelAvailable` 與 `_initialized` 在 override
  /// 在場時一律回 true——否則上游（HybridSearch._searchSemantic、
  /// MemoryRetrievalPipeline）在呼叫 embedQuery **之前**就因閘門降級走
  /// FTS/空結果，永遠到不了計數點（測試會假綠）。此解鎖僅測試可見
  /// （override 是 @visibleForTesting static），產品路徑恆 null＝閘門原樣。
  @visibleForTesting
  static Future<List<double>> Function(String query)? debugQueryEmbedOverride;

  /// [刀C] 同輪查詢向量快取——上界＋TTL 雙保險，防跨輪幽靈命中。
  final _TurnEmbedMemo _turnMemo = _TurnEmbedMemo();

  /// 對向量做 L2 正規化。
  ///
  /// EmbeddingGemma 的原始輸出未正規化。
  /// L2 正規化後 cosine similarity = dot product，
  /// 與 sqlite_vector 的 vector_full_scan distance 計算一致。
  List<double> _l2Normalize(List<double> vector) {
    var sumSq = 0.0;
    for (final v in vector) {
      sumSq += v * v;
    }
    final norm = sqrt(sumSq);
    if (norm == 0.0) return vector;

    return vector.map((v) => v / norm).toList();
  }

  /// 釋放資源。
  Future<void> dispose() async {
    await _model?.close();
    _model = null;
    _initialized = false;
  }

  /// 目前是否使用真實模型（非 fallback）。
  /// [刀C] 測試 override 在場時回 true（見 debugQueryEmbedOverride 說明）。
  bool get isModelAvailable =>
      debugQueryEmbedOverride != null || _eg2 != null || _model != null;

  /// 目前生效的模型版本標籤（EG2 優先）——UI 顯示用。
  String get activeModelVersion =>
      _eg2 != null ? eg2ModelVersion : currentModelVersion;
}

/// [小葵 2026-10-15] EG2 探測/接線紀錄（filter 開發觀察用）
void debugLogEG2(String msg) => debugPrint('[EG2] $msg');

/// [刀C 2026-12-26 一次檢索] 同輪查詢向量快取。
///
/// 設計：**上界＋TTL 雙保險**，不是顯式 begin/end turn——因為兩個呼叫端
/// （S3 ChatInjectionRoute 在 chat_controller、S11 InjectionPreparer 在
/// agent_loop）分屬不同凍結域，無法在不動凍結檔的前提下傳遞 turnId。
/// 改以「短時間窗內同一查詢字串＝同一輪」近似：
///   · [_maxEntries] 上界＝FIFO 淘汰，防長對話累積（記憶體上界保證）
///   · [_ttl] TTL＝逾期自動作廢，防跨輪幽靈命中（同句重問也只慢一次）
/// 聊天是循序管線（一輪內 S3→S11），實務上 TTL 窗內必為同輪；跨輪重複
/// 同句的代價僅「多省一次嵌入」，不是錯答案（查詢向量是純函數，與輪次無關）。
class _TurnEmbedMemo {
  _TurnEmbedMemo();

  /// 快取條目上界（FIFO）——同輪最多 2-3 個不同查詢字串，32 綽綽有餘。
  static const int _maxEntries = 32;

  /// TTL——聊天輪次間隔遠大於此值；涵蓋 S3→S11 之間的 K1 推論與 DB 查詢。
  static const Duration _ttl = Duration(seconds: 10);

  final Map<String, List<double>> _vectors = {};
  final Map<String, DateTime> _at = {};

  List<double>? lookup(String query) {
    final v = _vectors[query];
    if (v == null) return null;
    final at = _at[query];
    if (at == null || DateTime.now().difference(at) > _ttl) {
      // 逾期＝作廢（順手清，避免幽靈條目佔位）
      _vectors.remove(query);
      _at.remove(query);
      return null;
    }
    return v;
  }

  void remember(String query, List<double> vector) {
    if (vector.isEmpty) return; // 零向量不快取——呼叫端要自己走降級路
    while (_vectors.length >= _maxEntries) {
      _vectors.remove(_vectors.keys.first);
      _at.remove(_at.keys.first);
    }
    _vectors[query] = vector;
    _at[query] = DateTime.now();
  }

  void clear() {
    _vectors.clear();
    _at.clear();
  }

  /// 快取命中次數（觀測用——刀C 驗收看「省了幾次嵌入」）。
  int get length => _vectors.length;
}

/// 嵌入結果。
class EmbeddingResult {
  final String modelVersion;
  final int chunkIndex;
  final List<double> vector;
  final DateTime computedAt;

  const EmbeddingResult({
    required this.modelVersion,
    required this.chunkIndex,
    required this.vector,
    required this.computedAt,
  });
}
