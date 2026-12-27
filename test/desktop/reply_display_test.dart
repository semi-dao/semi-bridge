import 'package:flutter_test/flutter_test.dart';
import '../../lib/screens/desktop/widgets/chat_display_triad.dart';

void main() {
  for (final entry in {
    '[自動重發] 好': '好',
    '[系統通知]收到': '收到',
    '[notice]': '（這輪沒有產生文字回覆）',
    '  ': '（這輪沒有產生文字回覆）',
    '[0]': '[0]',
    '[系統](url)': '[系統](url)',
    '[系統設計]': '[系統設計]',
    '例 [系統]': '例 [系統]',
  }.entries) {
    test(
      '顯示 ${entry.key}',
      () => expect(replyDisplayText(entry.key), entry.value),
    );
  }
}
