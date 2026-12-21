// [A8 2026-12-10 做夢掃描餵料] 十字路口回溯補記純函數回歸鎖
// CrossroadBackfill：命中/不命中/上限閘/選擇動作閘（保守——寧漏報
// 不誤報）。純函數無 I/O——測試直接餵字串，不碰任何 DB。
// 寫入側（fake store 斷言 whyNotTaken=null＋來源標記）在
// dream_service_test.dart A8 區。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/life_tree/crossroad_backfill.dart';
import 'package:bridge_app/services/life_tree/intention_fulfillment.dart';

void main() {
  final d1 = DateTime(2026, 12, 8, 10);
  final d2 = DateTime(2026, 12, 9, 10);
  final d3 = DateTime(2026, 12, 10, 2);

  ConversationLogEntry log(String id, DateTime at, String content) =>
      ConversationLogEntry(id: id, content: content, createdAt: at);

  group('extractCrossroads 十字路口抽取', () {
    test('命中：列點式（方案A…方案B）——兩側有語意內容', () {
      final cases = [
        '方案A：先寫測試再動刀，方案B：直接改 chat_controller',
        '選項一是走 MCP 通道，選項二是走 HTTP 直連',
        '做法一 cache 全量，做法二 lazy 載入',
      ];
      for (final c in cases) {
        final got = CrossroadBackfill.extractCrossroads(c);
        expect(got, isNotEmpty, reason: '應命中: $c');
        expect(got.first.thought, contains('選'), reason: '摘錄應含選項語: $c');
      }
    });

    test('命中：要嘛…要嘛…（繁體）', () {
      final got = CrossroadBackfill
          .extractCrossroads('要嘛本地跑小模型，要嘛打雲端 API 處理');
      expect(got, isNotEmpty);
      expect(got.first.thought, contains('本地跑小模型'));
    });

    test('命中：簡體容錯（要幺）', () {
      final got = CrossroadBackfill
          .extractCrossroads('要幺先遷移資料庫，要幺先改接口層');
      expect(got, isNotEmpty, reason: '簡體容錯應命中');
    });

    test('不命中：普通陳述句／單一選項／無明確列點結構', () {
      final cases = [
        '我先去看一下現況',
        '這個做法很好',
        '也可以考慮別的做法',
        '或者我們晚點再說',
        '方案A 很棒', // 只有一個選項標記——沒有第二個
        '要嘛試試看', // 只有一個要嘛
      ];
      for (final c in cases) {
        expect(CrossroadBackfill.extractCrossroads(c), isEmpty,
            reason: '不該命中: $c');
      }
    });

    test('不命中：裸代號 A 或 B（無語意錨）', () {
      expect(CrossroadBackfill.extractCrossroads('選 A 或 B'),
          isEmpty, reason: '單字母選項太短');
    });

    test('不命中：分隔太遠的「或」（跨句誤串防護）', () {
      // 「或者」弱式不採——寧漏報
      expect(CrossroadBackfill.extractCrossroads('我用 X。或者他會用 Y'),
          isEmpty, reason: '「或者」當連接詞不採');
    });
  });

  group('hasDecisionAfter 選擇動作閘', () {
    final cr = CrossroadChoice(
        thought: '當時列過兩個選項', decidedAt: d1, sourceText: 'x');

    test('命中：後續 agent 行有選擇標記（我選／採用／決定）', () {
      final after = [
        (d2, '我選方案A，先寫測試'),
        (d3, '收工'),
      ];
      expect(CrossroadBackfill.hasDecisionAfter(cr, after), isTrue);
    });

    test('不命中：後續只是閒聊／沒下決定', () {
      final after = [
        (d2, '還在想，兩個都有道理'),
        (d3, '再看看好了'),
      ];
      expect(CrossroadBackfill.hasDecisionAfter(cr, after), isFalse,
          reason: '只列選項沒選＝還在路口，不算走過');
    });

    test('不命中：空後續', () {
      expect(CrossroadBackfill.hasDecisionAfter(cr, const []), isFalse);
    });
  });

  group('detectCrossroads 整批判定', () {
    test('命中：列選項＋後續選擇 → 補記素材（帶時間戳）', () {
      final results = CrossroadBackfill.detectCrossroads([
        log('s1', d1,
            'Blue: 怎麼弄\n小葵: 方案A：先寫測試再動刀，方案B：直接改'
            'chat_controller\n小葵: 兩個都可行'),
        log('s2', d2, '小葵: 我決定先走方案A，穩一點'),
        log('s3', d3, '小葵: 好，收工'),
      ]);
      expect(results, isNotEmpty, reason: '應抓到十字路口');
      expect(results.first.decidedAt, d1, reason: '時間戳=列選項的行');
      expect(results.first.thought, contains('先寫測試'));
      expect(results.first.thought, contains('chat_controller'));
    });

    test('靜默：列了選項但從未選擇 → 零素材（討論中非路口）', () {
      final results = CrossroadBackfill.detectCrossroads([
        log('s1', d1, '小葵: 方案A：先寫測試，方案B：直接改'),
        log('s2', d2, '小葵: 兩個都有道理，我再想想'),
        log('s3', d3, '小葵: 明天再說'),
      ]);
      expect(results, isEmpty, reason: '沒走過路口不補記');
    });

    test('靜默：選擇動作在列選項「之前」不算（時間序閘）', () {
      final results = CrossroadBackfill.detectCrossroads([
        log('s1', d1, '小葵: 我決定用方案A'),
        log('s2', d2, '小葵: 方案A：先寫測試，方案B：直接改'),
        log('s3', d3, '小葵: 就這樣'),
      ]);
      // 邊界：s2 之後無選擇動作 → 不補。
      // （誠實標注：s1 的選擇在 s2 之前，掃描器不回頭配——寧漏報）
      expect(results, isEmpty);
    });

    test('上限閘：8 個十字路口只回 5 個（防灌水）', () {
      final entries = <ConversationLogEntry>[
        for (var i = 0; i < 8; i++)
          log('s$i', DateTime(2026, 12, 1 + i),
              '小葵: 方案A：做法甲$i 號，方案B：做法乙$i 號'),
        log('s9', DateTime(2026, 12, 10), '小葵: 我選方案A'),
      ];
      final results = CrossroadBackfill.detectCrossroads(entries);
      expect(results, hasLength(5), reason: '一次做夢補記上限 5 筆');
    });

    test('靜默路徑：無十字路口 → 零素材（回歸鎖）', () {
      final results = CrossroadBackfill.detectCrossroads([
        log('s1', d1, 'Blue: 幫我查\n小葵: 我先去查 dream_service'),
        log('s2', d2, '小葵: 查完了'),
      ]);
      expect(results, isEmpty);
    });

    test('空輸入／全無時間戳 → 空表', () {
      expect(CrossroadBackfill.detectCrossroads(const []), isEmpty);
      expect(
          CrossroadBackfill.detectCrossroads([
            const ConversationLogEntry(
                id: 'x', content: '小葵: 方案A：a 號，方案B：b 號'),
          ]),
          isEmpty, reason: '無時間戳無法判先後——整條棄置');
    });

    test('只掃 agent 行：Blue 列的選項不算（紀律④）', () {
      final results = CrossroadBackfill.detectCrossroads([
        log('s1', d1, 'Blue: 方案A：你來做，方案B：我自己做'),
        log('s2', d2, '小葵: 我選方案A'),
      ]);
      expect(results, isEmpty, reason: 'Blue 的選項不是 agent 的岔路');
    });
  });

  group('常數鎖（防未來重構悄悄改）', () {
    test('上限 5、來源標記字串、截斷長', () {
      expect(CrossroadBackfill.kMaxBackfillPerDream, 5);
      expect(CrossroadBackfill.kSourceMark, 'dream_scan_backfill');
      expect(CrossroadBackfill.kThoughtClip, 60);
    });
  });
}
