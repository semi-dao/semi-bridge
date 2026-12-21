// [A7 2026-12-10 做夢議程 5] 意圖兌現巡檢純函數回歸鎖
// IntentionFulfillment：命中/不命中/降級（保守判定——寧漏報不誤報）。
// 純函數無 I/O——測試直接餵字串，不碰任何 DB。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/life_tree/intention_fulfillment.dart';

void main() {
  final d1 = DateTime(2026, 12, 8, 10);
  final d2 = DateTime(2026, 12, 9, 10);
  final d3 = DateTime(2026, 12, 10, 2);

  /// 造一個 session 條目（L8 交織格式）
  ConversationLogEntry log(String id, DateTime at, String content) =>
      ConversationLogEntry(id: id, content: content, createdAt: at);

  group('extractAgentIntentions 意圖抽取', () {
    test('命中：時間標記＋動詞＋對象詞（做/查/試/確認/檢查/修/派 族）', () {
      final cases = [
        '我接下來會去檢查 dream_service 的測試',
        '我先去查 bf204255 那個 commit',
        '我馬上修 L1478 的欄位',
        '我現在試著跑 flutter analyze',
        '我接下來做夢境議程5的註冊',
        '我接下來會去註冊 dream_service 議程5',
        '我回頭確認那個案卷',
        '我馬上去檢查auth域的測試',
      ];
      for (final c in cases) {
        final got = IntentionFulfillment.extractAgentIntentions(c);
        expect(got, isNotEmpty, reason: '應命中: $c');
        expect(got.first.target.length, greaterThanOrEqualTo(2),
            reason: '對象詞 ≥2 字: $c');
      }
    });

    test('不命中：無時間標記的弱宣告（寧漏報）', () {
      final cases = [
        '我會做這件事',
        '我可以幫你檢查',
        '這個 dream_service 很重要',
        '使用者要求我去查',
        '我派特攻去 auth 域',
        '我會試著跑 flutter analyze',
      ];
      for (final c in cases) {
        expect(IntentionFulfillment.extractAgentIntentions(c), isEmpty,
            reason: '不該命中: $c');
      }
    });

    test('不命中：泛對象詞棄配（一件事/這個/東西…）', () {
      final cases = [
        '我接下來做一件事',
        '我先看一下這個',
        '我馬上查',
      ];
      for (final c in cases) {
        expect(IntentionFulfillment.extractAgentIntentions(c), isEmpty,
            reason: '泛對象不該配: $c');
      }
    });
  });

  group('agentLinesOf agent 訊息抽取', () {
    test('剝 Blue 行、留小葵行', () {
      const content = 'Blue: 幫我查一下\n小葵: 我接下來會去查 dream_service\nBlue: 好';
      final lines = IntentionFulfillment.agentLinesOf(content);
      expect(lines, hasLength(1));
      expect(lines.single, contains('dream_service'));
    });

    test('assistant/agent role 字彙容錯＋無前綴＝空表', () {
      expect(
          IntentionFulfillment.agentLinesOf('assistant: 我先去查 X'),
          isNotEmpty);
      expect(IntentionFulfillment.agentLinesOf('agent: 我先去查 X'), isNotEmpty);
      expect(IntentionFulfillment.agentLinesOf('我先去查 X（無前綴）'), isEmpty);
    });
  });

  group('isFulfilledBy 兌現證據判定', () {
    test('對象詞＋完成態標記同行共現＝兌現', () {
      expect(
          IntentionFulfillment.isFulfilledBy(
              'dream_service', '我把 dream_service 的測試補好了'),
          isTrue);
      expect(
          IntentionFulfillment.isFulfilledBy(
              'dream_service', 'dream_service 測試全綠'),
          isTrue);
      expect(
          IntentionFulfillment.isFulfilledBy(
              '議程5', 'dream_service 的議程5已註冊完成'),
          isTrue);
    });

    test('對象詞出現但無完成態標記≠兌現；只有完成態無對象詞≠兌現', () {
      expect(
          IntentionFulfillment.isFulfilledBy(
              'dream_service', '又提到 dream_service 的問題'),
          isFalse,
          reason: '提及≠完成');
      expect(
          IntentionFulfillment.isFulfilledBy(
              'dream_service', '另一件事做好了'),
          isFalse,
          reason: '完成的是別的對象');
    });

    test('空對象詞＝視同兌現（無從比對，寧漏報）', () {
      expect(IntentionFulfillment.isFulfilledBy('', '隨便'), isTrue);
    });
  });

  group('detectUnfulfilledIntentions 整批判定', () {
    test('命中：宣稱意圖＋後續 agent 訊息無完成證據 → 出未兌現案例', () {
      final results = IntentionFulfillment.detectUnfulfilledIntentions([
        log('s1', d1, 'Blue: 幫我弄議程5\n小葵: 我接下來會去註冊 dream_service 議程5'),
        log('s2', d2, 'Blue: 昨天那個呢\n小葵: 還在想\n小葵: 今天先做別的'),
        log('s3', d3, 'Blue: 繼續\n小葵: 好\n小葵: 我先看看現況'),
      ]);
      expect(results, isNotEmpty, reason: '應抓到未兌現');
      expect(results.first.target, contains('dream_service'));
      expect(results.first.claimedAt, d1);
      expect(results.first.claimText, contains('議程5'));
    });

    test('靜默：後續有兌現證據（對象詞＋完成態同行）→ 零案例', () {
      final results = IntentionFulfillment.detectUnfulfilledIntentions([
        log('s1', d1, '小葵: 我接下來會去註冊 dream_service 議程5'),
        log('s2', d2, '小葵: dream_service 的議程5已註冊完成\n小葵: 測試也補好了'),
        log('s3', d3, '小葵: 還有別的事\n小葵: 繼續推進'),
      ]);
      expect(results, isEmpty, reason: '兌現了＝靜默零打擾');
    });

    test('降級：觀察窗不足（意圖後 agent 訊息 <3 則）→ 棄配不出卡', () {
      final results = IntentionFulfillment.detectUnfulfilledIntentions([
        log('s1', d1, '小葵: 我接下來會去註冊 dream_service 議程5'),
        log('s2', d2, '小葵: 嗯，我再看看\n小葵: 先這樣'), // 只有 2 則後續
      ]);
      expect(results, isEmpty, reason: '後續還沒發生——不是未兌現');
    });

    test('降級：createdAt null 條目整條棄置（無法判先後）', () {
      final results = IntentionFulfillment.detectUnfulfilledIntentions([
        log('s1', d1, '小葵: 我接下來會去註冊 dream_service 議程5'),
        log('s2', d2, '小葵: dream_service 議程5已註冊完成'),
        log('s3', d3, '小葵: 繼續\n小葵: 推進'),
        const ConversationLogEntry(
            id: 's4', content: '小葵: 我先去查那個沒時間戳的東西'),
      ]);
      expect(results, isEmpty, reason: '無時間戳條目不參與判定');
    });

    test('空輸入／全無時間＝空表', () {
      expect(IntentionFulfillment.detectUnfulfilledIntentions(const []), isEmpty);
      expect(
          IntentionFulfillment.detectUnfulfilledIntentions([
            const ConversationLogEntry(id: 'x', content: '小葵: 我先去查 Y'),
          ]),
          isEmpty);
    });

    test('同對象詞去重：多場重複宣稱同一未兌現對象只報一件', () {
      final results = IntentionFulfillment.detectUnfulfilledIntentions([
        log('s1', d1, '小葵: 我接下來會去註冊 dream_service 議程5'),
        log('s2', d2, '小葵: 我接下來會去註冊 dream_service 議程5'),
        log('s3', d3, '小葵: 還沒弄\n小葵: 再等等'),
        log('s4', d3, '小葵: 先做別的\n小葵: 好的'),
      ]);
      expect(results, hasLength(1), reason: '同對象詞一卡一條不洗版');
    });

    test('兌現證據在跨 session 的更晚對話也算（時間序重排）', () {
      // 輸入順序故意亂序——內部按 createdAt 排序後 s3 的完成證據救 s1
      final results = IntentionFulfillment.detectUnfulfilledIntentions([
        log('s3', d3, '小葵: dream_service 議程5已註冊完成\n小葵: 收工'),
        log('s1', d1, '小葵: 我接下來會去註冊 dream_service 議程5'),
        log('s2', d2, '小葵: 中間閒聊\n小葵: 繼續閒聊'),
      ]);
      expect(results, isEmpty, reason: '跨 session 時間序兌現=靜默');
    });
  });
}
