// 工單 T5-APNs濾網
// SPEC 條款：§7 推播拍板 A＋紅隊 #17：通知文字只放開放層內容，APNs 送出前過輸出濾網（比對機密層實體清單，命中即降級為「有新報告，請開 App 查看」）——LLM 轉譯若幻覺塞入帳本數字，濾網攔截，不只靠紀律。
import 'package:flutter_test/flutter_test.dart';

// TODO: 替換為正式實作 import。
// 待實作 API 簽名：
// String filterPushNotificationText(String text, List<String> confidentialTerms);
String filterPushNotificationText(String text, List<String> confidentialTerms) {
  // TODO: 替換為正式實作；以下僅為草稿佔位。
  const fallback = '有新報告，請開 App 查看';

  bool containsConfidentialTerm(String text, String term) {
    if (term.isEmpty) return false;
    if (text.contains(term)) return true;

    final normalizedText = text.replaceAll(RegExp(r'[,\s]'), '');
    final normalizedTerm = term.replaceAll(RegExp(r'[,\s]'), '');
    return normalizedTerm.isNotEmpty && normalizedText.contains(normalizedTerm);
  }

  for (final term in confidentialTerms) {
    if (containsConfidentialTerm(text, term)) return fallback;
  }

  return text;
}

void main() {
  const fallback = '有新報告，請開 App 查看';

  test('含『產量 1,240kg』且清單有『產量』→ 降級', () {
    expect(
      filterPushNotificationText('產量 1,240kg', ['產量']),
      fallback,
    );
  });

  test('正常文案→放行', () {
    expect(
      filterPushNotificationText('今日天氣良好，請開 App 查看', ['產量', '帳本']),
      '今日天氣良好，請開 App 查看',
    );
  });

  test('機密詞嵌入更長詞（如『產量預估』）也要命中', () {
    expect(
      filterPushNotificationText('產量預估已更新', ['產量']),
      fallback,
    );
  });

  test('數字變體命中（清單『1240』，文案『1,240kg』）→ 降級', () {
    expect(
      filterPushNotificationText('產量 1,240kg', ['1240']),
      fallback,
    );
  });
}