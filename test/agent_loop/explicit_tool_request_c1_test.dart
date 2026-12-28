import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';

/// [封頂刀 C1 2026-12-28] 直通道繞過正則——病例 14:31「幫我在畫布上建一個文字節點」
/// 舊版「幫我(建|…)」要求動詞緊貼，漏網→K1 判 chat→禁工具 prompt→模型幻覺
/// 「已經幫你放到畫布上了」＝零工具假成功。
void main() {
  final re = explicitToolRequestPattern;
  group('行動請求必繞過直通道', () {
    for (final q in [
      '幫我在畫布上建一個文字節點，標題寫「封頂測試」，建好跟我說一聲就好。',
      '幫我建一個節點',
      '幫我把這個存起來',
      '幫我在畫布上加一個節點',
      '幫我排一個排程任務',
      '幫我用終端機列出檔案',
      '可以幫我把這段翻成英文嗎',
      '幫我記住這件事',
      '好啊，刷新一下，看看現在最新的前三條',
    ]) {
      test(q, () => expect(re.hasMatch(q), isTrue));
    }
  });
  group('聊天不誤判', () {
    for (final q in [
      '我今天好累喔',
      '幫我想一下這句話什麼意思',
      '你有什麼感覺？',
      '你覺得我該怎麼做',
      '幫我個忙，聽我說',
      '早安',
      '這個想法怎麼樣',
    ]) {
      test(q, () => expect(re.hasMatch(q), isFalse));
    }
  });
}
