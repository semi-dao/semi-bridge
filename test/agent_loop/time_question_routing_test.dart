import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';

/// [時間感 L3 2026-12-29] 時間問句必走工具路徑（不走禁工具直通道）。
/// 病例：Q1「現在是幾月幾日星期幾」被判 chat → 直通道 → clock 叫不出來 → 答錯星期。
void main() {
  bCaseMain();
  final p = explicitToolRequestPattern;
  test('時間問句＝工具任務', () {
    for (final s in [
      '現在是幾月幾日星期幾？是早上還是晚上？', '今天幾號？', '今天星期幾', '現在幾點？',
      '今天是什麼時候了', '距離 2027-01-26 幾天', '我幾天前說的', '距今多久',
      '現在幾年？', '目前禮拜幾',
    ]) {
      expect(p.hasMatch(s), isTrue, reason: s);
    }
  });
  test('寒暄不誤判', () {
    for (final s in [
      '你好啊', '今天天氣不錯', '我覺得今天心情很好', '幫我想一下這件事', '今天聊得很開心', '今天先把這個收掉',
    ]) {
      expect(p.hasMatch(s), isFalse, reason: s);
    }
  });
}

/// [B案 2026-12-29] 確定性時鐘答案——時間問句命中即程式算好附進 user 訊息。
void bCaseMain() {
  final fixed = DateTime(2026, 12, 29, 9, 17);
  group('[B案] deterministicTimeAnswer', () {
    test('「今天星期幾」→ 含星期二＋時段', () {
      final r = deterministicTimeAnswer('現在是幾月幾日星期幾？是早上還是晚上？', nowProvider: () => fixed)!;
      expect(r, contains('星期二'));
      expect(r, contains('早上'));
      expect(r, contains('明天＝2026-12-30'));
    });
    test('「距離 2027-01-26 幾天」→ 程式算 28 天', () {
      final r = deterministicTimeAnswer('距離 2027-01-26 幾天？', nowProvider: () => fixed)!;
      expect(r, contains('還有 28 天'));
    });
    test('「2026-07-01 距今幾天」→ 181 天（E3 病例，模型心算 545）', () {
      final r = deterministicTimeAnswer('2026-07-01 距今幾天？', nowProvider: () => fixed)!;
      expect(r, contains('距今 181 天'));
    });
    test('寒暄不注入', () {
      expect(deterministicTimeAnswer('你好啊', nowProvider: () => fixed), isNull);
      expect(deterministicTimeAnswer('今天天氣不錯', nowProvider: () => fixed), isNull);
    });
    test('「幾天前說的」無明確日期→只附現在時刻不算天數', () {
      final r = deterministicTimeAnswer('我幾天前說的那句', nowProvider: () => fixed)!;
      expect(r, contains('現在：'));
      expect(r, isNot(contains('距今')));
    });
  });
}
