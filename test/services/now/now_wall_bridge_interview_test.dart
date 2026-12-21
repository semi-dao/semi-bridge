// [2026-12-08 五環節版位落地·刀5] 橋專訪——起承轉合偵測純函數鎖：
//   (a) 起承轉合命中：真人問句＋assistant 實質回答＋≥2 輪來回（≥4 條
//       實質訊息）＝訪談候選出卡（question/answer/title/rounds）
//   (b) fail-open 空池：壞 JSON/空表/讀不到＝空表（呼叫端不出卡不留黑槽）
//   (c) 稀缺閘·鮮度：updatedAt 距今 >7 天＝過期候選不出
//   (d) 稀缺閘·上限：一週 cap（預設 3）＝最多取 3 篇
//   (e) 噪音攔截：[畫布狀態]/（系統記錄)/工具殼訊息不算輪數不算問句
//   (f) 單問單答（快問快答 2 輪）＝不是訪談不出卡
//   (g) 金句萃取 bridgeQuoteSentence：剝模型 tag/情緒標籤殼、句讀切句、
//       過短(＜10)=無料、超長截 42＋刪節號
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/now/now_content.dart';

/// 測試用對話 JSON 構造器（比照真實 conversations.json 結構）。
String _conv(String id, String title, DateTime updatedAt,
        List<Map<String, String>> messages) =>
    '{"id":"$id","title":"$title","updatedAt":"${updatedAt.toIso8601String()}","messages":['
    '${messages.map((m) => '{"role":"${m['role']}","content":${jsonEncode(m['content'])}}').join(',')}]}';

void main() {
  final now = DateTime(2026, 12, 8, 18, 0);

  test('(a) 起承轉合命中——真人問句＋多輪來回＋assistant 實質答＝出卡', () {
    final json = '[${_conv('c1', '幫我看現在的畫面', now, [
      {'role': 'user', 'content': '橋，幫我看現在的畫面，好不好'},
      {'role': 'assistant', 'content': '【OpenAI｜小橋】<emotion>喜</emotion>好，我看到畫布上有三個節點。先把證據釘住再說，我們一個一個核對。'},
      {'role': 'user', 'content': '那你覺得哪個先處理，說來聽聽'},
      {'role': 'assistant', 'content': '先處理左邊那個，因為它連著兩條線，改了它兩邊都會動。'},
      {'role': 'user', 'content': '嗯，那就這樣辦吧'},
    ])}]';
    final picked = pickBridgeInterviews(json, now: now);
    expect(picked, hasLength(1));
    final c = picked.first;
    expect(c['question'], '橋，幫我看現在的畫面，好不好');
    // 金句答＝最長實質句（第二答比第一答長→勝出）；剝掉【tag】與
    // <emotion> 殼；句讀切在句號（，不切＝口語連讀）
    expect(c['answer'], '先處理左邊那個，因為它連著兩條線，改了它兩邊都會動');
    expect(c['answer'], isNot(contains('【OpenAI')));
    expect(c['answer'], isNot(contains('<emotion>')));
    expect(c['title'], '幫我看現在的畫面');
    expect(int.parse(c['rounds']!), greaterThanOrEqualTo(4));
  });

  test('(b) fail-open 空——壞 JSON／空表＝空列表（不出卡不留黑槽）', () {
    expect(pickBridgeInterviews('not json {{{', now: now), isEmpty);
    expect(pickBridgeInterviews('[]', now: now), isEmpty);
    expect(pickBridgeInterviews('', now: now), isEmpty);
    // 頂層包 conversations 殼也認（chat_controller 兩種落檔形態相容）
    expect(pickBridgeInterviews('{"conversations":[]}', now: now), isEmpty);
  });

  test('(c) 稀缺閘·鮮度——8 天前對話＝過期不出（7 天內才算新訪談）', () {
    final old = _conv('c1', '舊對話', now.subtract(const Duration(days: 8)), [
      {'role': 'user', 'content': '這個問題你怎麼看，我想聽你說'},
      {'role': 'assistant', 'content': '我覺得要先看數據再下結論，證據會說話。'},
      {'role': 'user', 'content': '那你再說清楚一點'},
      {'role': 'assistant', 'content': '簡單說就是：先量測，再判斷，最後才動手。'},
    ]);
    expect(pickBridgeInterviews('[$old]', now: now), isEmpty);
  });

  test('(d) 稀缺閘·上限——5 篇新候選只取 3（一週 ≤3 篇）', () {
    final convs = List.generate(
      5,
      (i) => _conv('c$i', '對話$i', now.subtract(Duration(hours: i)), [
        {'role': 'user', 'content': '第 $i 個問題：這件事你怎麼看，說來聽聽'},
        {'role': 'assistant', 'content': '先別急，把前提核對清楚再往下走。'},
        {'role': 'user', 'content': '好，那你繼續說'},
        {'role': 'assistant', 'content': '把前置條件都驗過之後，結論自然會浮出來。'},
      ]),
    );
    final picked = pickBridgeInterviews('[${convs.join(',')}]', now: now);
    expect(picked, hasLength(kBridgeInterviewWeeklyCap));
  });

  test('(e) 噪音攔截——畫布狀態/系統記錄/工具殼訊息不算輪不算問句', () {
    final json = '[$_conv('
        '"c1", "畫布對話", now, ['
        '{"role":"user","content":"[畫布狀態] canvas updated with 3 nodes"}, '
        '{"role":"assistant","content":"（系統記錄）任務已排程"}, '
        '{"role":"user","content":"```mermaid graph TD; A-->B```"}, '
        '{"role":"assistant","content":"操作已取消"}])]';
    expect(pickBridgeInterviews(json, now: now), isEmpty);
  });

  test('(f) 單問單答（2 輪）＝快問快答不是訪談——不出卡', () {
    final json = '[$_conv('
        '"c1", "快問快答", now, ['
        '{"role":"user","content":"今天天氣好嗎，你覺得呢"}, '
        '{"role":"assistant","content":"看起來會放晴，適合出去走走透透氣。"}])]';
    expect(pickBridgeInterviews(json, now: now), isEmpty);
  });

  test('(g) bridgeQuoteSentence——剝殼/句讀切句/長度夾持', () {
    // 剝模型 tag＋情緒標籤殼；主句 ≥10 字時切在句號（。）
    expect(
        bridgeQuoteSentence(
            '【OpenAI｜小橋】<emotion>喜</emotion><confidence>0.8</confidence>先把證據釘住再說，我們一個一個核對完再動手。'),
        '先把證據釘住再說，我們一個一個核對完再動手');
    // 句讀（。）切主句（句號前 ≥10 字才切）
    expect(bridgeQuoteSentence('這一句足夠長了所以會切。第二句。'), '這一句足夠長了所以會切');
    // 換行後第一段＋句讀切（段內主句 ≥10 字）
    expect(bridgeQuoteSentence('這個首段的內容非常足夠長。次段'), '這個首段的內容非常足夠長');
    // 太短＝無料
    expect(bridgeQuoteSentence('好。'), '');
    // 超長截 42＋刪節號
    final long = 'a' * 60;
    expect(bridgeQuoteSentence(long), '${'a' * 42}…');
  });
}
