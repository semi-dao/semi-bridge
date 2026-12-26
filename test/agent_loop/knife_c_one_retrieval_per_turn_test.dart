// knife_c_one_retrieval_per_turn_test.dart
// [刀C 2026-12-26] 記憶注入收斂為一次檢索——契約鎖
//
// 病根（偵察定讞）：記憶三重注入＋兩次向量檢索平均 5.1 秒。
// S3 ChatInjectionRoute（chat_controller 注入點）與 S11 InjectionPreparer
// （agent_loop 注入點）各自檢一次，互不知道對方已經檢過。
//
// 修法（選路見下方「選路理由」）：
//   · EmbeddingService.embedQuery ＝ 兩條路唯一的向量化匯流點（已驗證：
//     BrainContainerService._embedder 與 HybridSearchService 都吃同一個
//     EmbeddingService.instance）→ 在此加同輪查詢向量快取。
//   · InjectionPreparer.canonicalRetrievalQuery ＝ S3/S11 共用檢索鍵
//     （剝歷史包裝＋digestOf 截斷）。S3 傳 fullUserMessage（含歷史包裝）
//     經此正規化後＝S11 傳 latestUserMessage 經 digestOf 的同一字串。
//   · InjectPipeline.enrichWith 查詢從 `_clipQuery`（前 60 字）改吃完整
//     digest——與 K1 路同鍵，S11 內部 K1/M0 兩次嵌入收成一次。
//
// 選路理由（task 給兩條路：「S11 吃 S3 已有結果」或「S3 走 InjectionPreparer
// 漏斗」）：兩條都不可行——
//   · S11 吃 S3 結果：S3 的產物是 getFormattedContext 的**格式化時間軸字串**
//     （無 createdAt/speaker 中繼資料），且 S11 呼叫點在 agent_loop :727
//     屬刀A 區域（並行作戰禁區）；chat_controller 呼叫點屬凍結法禁區。
//   · S3 走 InjectionPreparer 漏斗：S3 走的是 BrainContainerService kNN
//     （connectionRepo.findSimilarMemories，threshold 0.5、帶關聯展開），
//     S11 走 HybridSearch（RRF＋sqlite-vec）——**兩個不同檢索引擎、不同
//     分數量綱**，且 c4 快照鎖明文鎖死 fact 路「逐字直調 getFormattedContext」。
//     換引擎＝破壞 fact 零漂移契約＋K1 名次分數/M0 餘弦分數量綱打架。
//   → 改走第三條路：**不動任何檢索引擎、不動任何呼叫點**，只收斂
//     「向量化」這個真正重複且昂貴的步驟（5.1 秒來自模型推論，不是 SQL kNN）。
//     兩條路檢索語意零改動，只共用同一次 embedQuery 推論。
//
// 本測鎖四件事（mock 向量服務計數）：
//   ① 快取契約：同字串 N 次呼叫 → 真跑 1 次
//   ② 檢索鍵對齊：S3(fullUserMessage) 與 S11(latest) 產生同一鍵
//   ③ S11 內部統一：prepare() 全程只 1 次真嵌入（K1+M0 同鍵）
//   ④ 端到端：S3→S11 同輪序列 → 真跑總數 = 1
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/brain_container/embedding/embedding_service.dart';
import 'package:bridge_app/services/brain_container/injection_preparer.dart';

/// mock 向量服務——計數真跑次數（＝模型推論次數）。
/// 回傳固定非零向量（零向量會被上游當「嵌入失敗」降級，測不到快取）。
List<double> _fakeVec(String q) => List<double>.generate(
    EmbeddingService.vectorDimension, (i) => 0.01 * ((i % 7) + 1));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> embeddedQueries;

  setUp(() {
    embeddedQueries = [];
    EmbeddingService.instance.resetEmbedQueryRunsForTest();
    EmbeddingService.debugQueryEmbedOverride = (q) async {
      embeddedQueries.add(q);
      return _fakeVec(q);
    };
  });

  tearDown(() {
    EmbeddingService.debugQueryEmbedOverride = null;
    EmbeddingService.instance.resetEmbedQueryRunsForTest();
  });

  // 與 chat_controller 組裝格式同款（:2490）——歷史包裝的 fullUserMessage。
  const latestMsg = '列出 ~/Downloads 最近修改的 5 個檔案';
  const fullUserMessage = '以下是之前的對話歷史：\n\n'
      '[使用者]\n你好\n\n---\n\n'
      '[夥伴]\n你好！今天想一起做什麼？\n\n---\n\n'
      '使用者最新訊息：$latestMsg';

  group('[刀C] ① 同輪查詢向量快取契約', () {
    test('同字串連續 3 次呼叫 → 真跑 1 次（第 2/3 次吃快取）', () async {
      final e = EmbeddingService.instance;
      final v1 = await e.embedQuery('同一個查詢');
      final v2 = await e.embedQuery('同一個查詢');
      final v3 = await e.embedQuery('同一個查詢');
      expect(e.embedQueryRealRunsForTest, 1,
          reason: '同字串必須只向量化一次——這是刀C 的核心契約');
      expect(embeddedQueries, hasLength(1));
      // 快取回傳必須是同一組值（向量不可變，共用安全）
      expect(v1, equals(v2));
      expect(v2, equals(v3));
    });

    test('不同字串 → 各自真跑（快取不誤命中）', () async {
      final e = EmbeddingService.instance;
      await e.embedQuery('查詢A');
      await e.embedQuery('查詢B');
      expect(e.embedQueryRealRunsForTest, 2,
          reason: '不同查詢不得共用向量（否則檢索結果錯置）');
    });

    test('reset 後快取清空 → 重新真跑', () async {
      final e = EmbeddingService.instance;
      await e.embedQuery('查詢X');
      expect(e.embedQueryRealRunsForTest, 1);
      e.resetEmbedQueryRunsForTest();
      await e.embedQuery('查詢X');
      expect(e.embedQueryRealRunsForTest, 1,
          reason: 'reset 必須連快取一起清（否則測試之間互相污染）');
    });
  });

  group('[刀C] ② S3/S11 檢索鍵對齊（一次檢索的前提）', () {
    test('canonicalRetrievalQuery(歷史包裝串) == digestOf(原始最新訊息)', () {
      final s3Key = InjectionPreparer.canonicalRetrievalQuery(fullUserMessage);
      final s11Key = InjectionPreparer.digestOf(latestMsg);
      expect(s3Key, s11Key,
          reason: 'S3 傳含歷史包裝的 fullUserMessage、S11 傳原始 latest——'
              '兩邊正規化後必須是同一字串，否則快取永不命中（刀C 失效）');
    });

    test('非包裝訊息：正規化＝digestOf 原文（零漂移——c4 快照鎖前提）', () {
      // c4 快照鎖的 10 條事實問句皆此類（無歷史包裝）
      const bare = 'bge-m3 是多少維';
      expect(InjectionPreparer.canonicalRetrievalQuery(bare),
          InjectionPreparer.digestOf(bare),
          reason: '無包裝時正規化必須是 digestOf 本身（c4 fact 零漂移的根據）');
      expect(InjectionPreparer.canonicalRetrievalQuery(bare), bare,
          reason: '長度 ≤320 → digestOf 原樣 → 檢索鍵與改前完全相同');
    });

    test('剝包裝正確性：還原出原始最新訊息（不是整串歷史）', () {
      final s3Key = InjectionPreparer.canonicalRetrievalQuery(fullUserMessage);
      expect(s3Key, isNot(contains('以下是之前的對話歷史')),
          reason: '歷史包裝不得進檢索鍵（歷史噪音稀釋本輪語意訊號）');
      expect(s3Key, contains('Downloads'),
          reason: '本輪真正的查詢意圖必須保留');
      expect(s3Key.length, lessThan(fullUserMessage.length),
          reason: '正規化後必然短於含歷史的原串');
    });

    test('長訊息：正規化走 digestOf 頭150＋尾150（指令在尾端不丟）', () {
      final longMsg = '${'前' * 400}使用者最新訊息：'
          '${'問' * 100}關鍵指令在這裡';
      final key = InjectionPreparer.canonicalRetrievalQuery(longMsg);
      expect(key, contains('關鍵指令在這裡'),
          reason: 'digest 頭150＋尾150 必須保住尾端指令（ZETA-77 教訓）');
      expect(key, isNot(contains('使用者最新訊息：')));
    });
  });

  group('[刀C] ③ S11 InjectionPreparer 內部統一（K1+M0 同鍵）', () {
    test('prepare() 全程只 1 次「檢索」嵌入——M0 與 K1 共用鍵', () async {
      // k1:false 隔離 K1 分類器的 I/O，純看 M0 enrich 路的嵌入次數。
      // （K1 需要模型/DB，測試環境不可用；其嵌入鍵與 M0 已由原始碼鎖保證同為 digest）
      await InjectionPreparer.instance.prepare(latestMsg, k1: false);
      // 計「檢索」嵌入（扣掉診斷探針）——探針是 Fable 🟡 空塊率歸因用的
      // 遙測，不是檢索；混進來會在零候選輪（本測試環境 DB 未開＝必零候選）假紅。
      expect(EmbeddingService.instance.embedQueryRetrievalRunsForTest, 1,
          reason: 'M0 enrich 路的檢索鍵必須是 digestOf(latest)（與 K1 同鍵）——'
              '改前是 _clipQuery 前 60 字，與 K1 鍵不同＝同輪兩次嵌入');
      expect(embeddedQueries.first, InjectionPreparer.digestOf(latestMsg),
          reason: '第一筆（檢索）嵌入的查詢必須正好是 digestOf(latest)，與 K1 路對齊');
    });

    test('零候選輪的診斷探針不改變「一輪一次檢索」契約', () async {
      // 本測試環境 DB 未開 → enrich 必零候選 → 觸發探針（embedQuery('探針')）。
      // 鎖：探針是可辨識的第二類呼叫，不算檢索。
      await InjectionPreparer.instance.prepare(latestMsg, k1: false);
      final probeCalls =
          embeddedQueries.where((q) => q == EmbeddingService.kEmbedProbeQuery);
      expect(probeCalls, isNotEmpty,
          reason: '零候選輪應觸發探針（否則本測沒測到探針分類）');
      expect(EmbeddingService.instance.embedQueryRetrievalRunsForTest, 1,
          reason: '探針必須被排除在檢索計數外');
      // 總數＝檢索 1 ＋ 探針 N（N≥1）——探針是常數字串，同輪只會真跑一次。
      expect(EmbeddingService.instance.embedQueryRealRunsForTest,
          greaterThanOrEqualTo(2),
          reason: '探針確實有跑（否則上面的探針分類斷言沒意義）');
    });

    test('探針字串同輪只真跑一次（常數字串吃快取）', () async {
      final e = EmbeddingService.instance;
      await e.embedQuery(EmbeddingService.kEmbedProbeQuery);
      await e.embedQuery(EmbeddingService.kEmbedProbeQuery);
      expect(e.embedQueryRealRunsForTest, 1,
          reason: '探針是常數字串——跨輪重複也只慢一次，之後吃快取');
      expect(e.embedQueryRetrievalRunsForTest, 0,
          reason: '純探針呼叫不得計入檢索');
    });
  });

  group('[刀C] ④ 端到端：S3→S11 同輪序列＝一次向量化', () {
    test('S3 檢索後 S11 檢索 → 兩邊同鍵，真跑總數 = 1', () async {
      final e = EmbeddingService.instance;
      // 模擬同輪序列：S3 用正規化鍵檢索（ChatInjectionRoute 的行為），
      // 接著 S11 用同一正規化鍵檢索（InjectionPreparer 的行為）。
      final s3Key = InjectionPreparer.canonicalRetrievalQuery(fullUserMessage);
      final s11Key = InjectionPreparer.digestOf(latestMsg);
      expect(s3Key, s11Key, reason: '前置：兩邊鍵必須相同（② 已鎖，此處複驗）');

      await e.embedQuery(s3Key); // S3 的檢索（getFormattedContext 內部）
      await e.embedQuery(s11Key); // S11 的檢索（HybridSearch 內部）

      expect(e.embedQueryRealRunsForTest, 1,
          reason: 'S3 與 S11 同輪各檢一次 → 向量推論必須只跑一次（刀C 目標）');
      expect(embeddedQueries, hasLength(1));
    });

    test('對照組（病根重現鎖）：不同鍵時兩次都真跑——證明修法有效', () async {
      final e = EmbeddingService.instance;
      // 改前的實況：S3 嵌入整串歷史包裝、S11 嵌入 digest → 兩個不同字串
      await e.embedQuery(fullUserMessage); // 改前 S3 的鍵
      await e.embedQuery(InjectionPreparer.digestOf(latestMsg)); // 改前 S11 的鍵
      expect(e.embedQueryRealRunsForTest, 2,
          reason: '對照組：鍵不同就必須兩次都真跑——這正是改前的 5.1 秒病根；'
              '若此測變綠（=1）代表快取誤命中，是更嚴重的 bug');
    });
  });
}
