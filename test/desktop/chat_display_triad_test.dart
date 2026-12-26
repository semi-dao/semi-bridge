// [刀②③⑥ 顯示三件套 2026-12-24] 純函數單元測試。
//
// case 覆蓋：
// 刀②：error 指紋判定／視窗內倒數遞減／視窗期已過退場／欄位軌道（attempt+at）／
//      專屬渲染 kind 與 user 訊息不動。
// 刀③：首句標題抽取（句末標點/粗體首塊/換行/截斷/空內容降級）／
//      完成標籤「Thought: 標題 · 用時 Ns」／<1s 顯示 1 秒／思考載體判定。
// 刀⑥：chip 截斷／加入去重／撤回／落盤收編移出／TTL 殭屍修剪。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/models/conversation.dart';
import 'package:bridge_app/screens/desktop/widgets/chat_display_triad.dart';

final _t0 = DateTime(2026, 12, 24, 12, 0, 0);

Message _msg(
  String id, {
  String role = 'assistant',
  String content = 'x',
  Map<String, dynamic>? meta,
  DateTime? timestamp,
}) =>
    Message(
      id: id,
      role: role,
      content: content,
      timestamp: timestamp ?? _t0,
      metadata: meta,
    );

void main() {
  group('刀② retry 倒數列', () {
    test('error 指紋：連線失敗/發生錯誤/這輪卡住了', () {
      expect(
          isRetryCandidateErrorMessage(
              _msg('a', content: '連線失敗: timeout\n\n目前主腦連線被中斷')),
          isTrue);
      expect(
          isRetryCandidateErrorMessage(_msg('b', content: '發生錯誤: boom')),
          isTrue);
      expect(
          isRetryCandidateErrorMessage(_msg('c', content: '這輪卡住了：3 分鐘')),
          isTrue);
    });

    test('非指紋不動：一般回覆/user 訊息/專屬渲染 kind', () {
      expect(isRetryCandidateErrorMessage(_msg('a', content: '你好啊')),
          isFalse);
      expect(
          isRetryCandidateErrorMessage(
              _msg('b', role: 'user', content: '連線失敗')),
          isFalse);
      expect(
          isRetryCandidateErrorMessage(_msg('c',
              content: '連線失敗',
              meta: {'kind': 'loop_observation_chain'})),
          isFalse);
    });

    test('鏡像軌道：視窗內倒數遞減、視窗期已過退場', () {
      final err = _msg('e', content: '連線失敗: x');
      // 線性倒數：剩餘時間本身向上取整（elapsed=1s → 剩 2；2.5s → 剩 1；
      // 整數邊界 0/1/2/3s 依 ceil 語意顯示，非整秒寧可多報 1 秒）。
      expect(
          retryCountdownLabel(err, now: _t0), '重試中，3 秒後再來');
      expect(
          retryCountdownLabel(err,
              now: _t0.add(const Duration(seconds: 1))), '重試中，2 秒後再來');
      expect(
          retryCountdownLabel(err,
              now: _t0.add(const Duration(seconds: 2, milliseconds: 500))),
          '重試中，1 秒後再來');
      expect(
          retryCountdownLabel(err,
              now: _t0.add(const Duration(seconds: 4))),
          isNull);
      // 未來時間戳（時鐘漂移）不顯示
      expect(
          retryCountdownLabel(_msg('f',
              content: '連線失敗', timestamp: _t0.add(const Duration(minutes: 1))),
              now: _t0),
          isNull);
    });

    test('欄位軌道（比照 OpenCode retry{attempt,at}）：有欄位以欄位為準',
        () {
      final atMs =
          _t0.add(const Duration(seconds: 30)).millisecondsSinceEpoch;
      final m = _msg('r', meta: {
        'retry': {'attempt': 2, 'retryAtMs': atMs}
      });
      expect(hasRetryMetadata(m), isTrue);
      expect(retryCountdownLabel(m, now: _t0), '重試中，第 2 次，30 秒後再來');
      expect(
          retryCountdownLabel(m,
              now: _t0.add(const Duration(seconds: 31))),
          '重試中，第 2 次，正在送出…');
    });

    test('開關：常量存在且編譯期可用', () {
      expect(kKnife2RetryCountdownEnabled, isTrue);
      expect(kKnife3ThinkingFoldEnabled, isTrue);
      expect(kKnife6QueuedDockEnabled, isTrue);
    });
  });

  group('刀③ thinking 單行摺疊', () {
    test('首句標題抽取：句末標點截斷', () {
      expect(extractThoughtTitle('我先看看這個檔案。然後再決定怎麼改。'),
          '我先看看這個檔案');
      expect(extractThoughtTitle('要不要用 grep？這個目錄很大'), '要不要用 grep');
    });

    test('首塊規則：粗體標題優先（比照 OpenCode reasoningSummary）', () {
      expect(
          extractThoughtTitle('**檢查 PR workflow**\n\n內文內文'),
          '檢查 PR workflow');
    });

    test('換行也算句界；無標點超長截斷加省略號', () {
      expect(extractThoughtTitle('第一行\n第二行'), '第一行');
      final long = '一' * 60;
      final t = extractThoughtTitle(long, maxLen: 40);
      expect(t.length, 41); // 40 字 + 省略號
      expect(t.endsWith('…'), isTrue);
    });

    test('空內容降級通用標題', () {
      expect(extractThoughtTitle('   '), '思考過程');
    });

    test('完成收攏標籤「想了 N秒：標題」（比照 OpenCode Thought for Ns 白話）', () {
      expect(
          thoughtCompletedLabel('先看檔案。剩下的不重要。',
              const Duration(seconds: 4)),
          '想了 4秒：先看檔案');
      expect(
          thoughtCompletedLabel('短', const Duration(milliseconds: 300)),
          '想了 1秒：短');
    });

    test('思考載體判定：思考鏈泡泡/reasoning 欄位/一般泡泡', () {
      expect(
          isThinkingBearingMessage(
              _msg('a', meta: {'kind': 'loop_observation_chain'})),
          isTrue);
      expect(
          isThinkingBearingMessage(
              _msg('b', meta: {'reasoning': ' 內部思考 '})),
          isTrue);
      expect(isThinkingBearingMessage(_msg('c')), isFalse);
      expect(
          isThinkingBearingMessage(_msg('d', meta: {'reasoning': '  '})),
          isFalse);
    });

    test('thinkingBodyOf：reasoning 欄位優先，否則泡泡本體', () {
      expect(
          thinkingBodyOf(_msg('a',
              content: '泡泡', meta: {'reasoning': '思考全文'})),
          '思考全文');
      expect(thinkingBodyOf(_msg('b', content: '泡泡')), '泡泡');
    });

    test('跑動中恆占一行文案為固定字串', () {
      expect(kThinkingRunningLabel, '正在思考…');
    });
  });

  group('刀⑥ queued dock', () {
    QueuedMirrorEntry _e(String id, String text, {int secAgo = 0}) =>
        QueuedMirrorEntry(
          id: id,
          text: text,
          enqueuedAt: _t0.subtract(Duration(seconds: secAgo)),
        );

    test('chip 截斷：換行拍平、超長加省略號', () {
      expect(queuedChipLabel('第一行\n第二行'), '第一行 第二行');
      final long = '字' * 40;
      final label = queuedChipLabel(long, maxLen: 24);
      expect(label.length, 25);
      expect(label.endsWith('…'), isTrue);
    });

    test('加入：未收編同文本去重、不同文本入列', () {
      var list = <QueuedMirrorEntry>[];
      list = queuedMirrorAdd(list, _e('1', '幫我查天氣'));
      list = queuedMirrorAdd(list, _e('2', '幫我查天氣 ')); // 同文本（trim 後）
      expect(list.length, 1);
      list = queuedMirrorAdd(list, _e('3', '順便查股價'));
      expect(list.length, 2);
    });

    test('撤回：純移除', () {
      var list = [_e('1', 'a'), _e('2', 'b')];
      list = queuedMirrorRemove(list, '1');
      expect(list.map((e) => e.id), ['2']);
    });

    test('落盤收編：文字出現在對話 user 訊息即移出 dock', () {
      var list = [_e('1', '幫我查天氣'), _e('2', '还没落盤的')];
      final messages = [
        _msg('u1', role: 'user', content: '幫我查天氣'),
        _msg('a1', content: '好的'),
      ];
      list = queuedMirrorAbsorb(list, messages);
      expect(list.map((e) => e.id), ['2']);
    });

    test('TTL 修剪：超時未收編的鏡像移出', () {
      var list = [_e('1', 'old', secAgo: 400), _e('2', 'fresh', secAgo: 10)];
      list = queuedMirrorPrune(list, now: _t0);
      expect(list.map((e) => e.id), ['2']);
    });
  });
}
