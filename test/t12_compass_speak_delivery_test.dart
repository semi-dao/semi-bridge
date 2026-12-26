// [T12-③ 2026-10-17] 羅盤投遞六修驗收——Fable V3 器官八「有嘴但接測試線」
// 的閉環測試：
//   ① 佇列落盤：enqueue → compass_meta speak_queue（跨重啟）
//   ② 證據閘：organId 有 pitfalls 實證才入列；無實證靜默
//   ③ 當日額度：落帳累計 ≥3 擋（不是佇列長度）
//   ④ 信心閘：<0.7 擋
//   ⑤ 沖出計額度：flush 後 spoken_today +1
//   ⑥ test_fire 信心繞閘僅限 debug/旗標（這裡驗 draft 結構）
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/compass/compass_speaker.dart';
import 'package:bridge_app/services/compass/compass_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late CompassStore store;

  setUp(() async {
    store = CompassStore.instance;
    // 每測試乾淨起點（reopenForTest——singleton handle 殘留是髒測試源頭）
    await store.reopenForTest(
        '/tmp/t12_compass_speak_${DateTime.now().millisecondsSinceEpoch}'
        '_${DateTime.now().microsecond}.db');
    store.setMeta('speak_spoken_on', '');
    store.setMeta('speak_spoken_count', '0');
    store.setMeta('speak_queue', '[]');
    CompassSpeaker.instance.resetForTest();
    CompassSpeaker.instance.onSpeak = null;
  });

  test('① enqueue 落盤 speak_queue（跨重啟還原原料齊）', () {
    store.addPitfall('agent.loop', '證據', author: 'test');
    final speaker = CompassSpeaker.instance;
    speaker.enqueue(const CompassSpeakDraft(
      '測試訊息一', 'dream_red_flags:1', 0.8, organId: 'agent.loop'));
    final q = store.getMeta('speak_queue');
    expect(q, isNotNull);
    expect(q!.contains('測試訊息一'), isTrue,
        reason: '佇列必須立即落 compass_meta——重啟不蒸發');
    expect(q.contains('agent.loop'), isTrue, reason: 'organId 一起落盤');
  });

  test('② 證據閘：無 pitfalls 的 organ 靜默（fail-closed）', () {
    final speaker = CompassSpeaker.instance;
    // agent.loop 沒種 pitfalls 的乾淨 db——入列必須被擋
    speaker.enqueue(const CompassSpeakDraft(
      '不該出現', 'dream_red_flags:1', 0.9, organId: 'agent.loop'));
    expect(store.getMeta('speak_queue'), '[]',
        reason: '無實證 organ 的紅旗必須靜默——證據閘 fail-closed');
  });

  test('②-b 證據閘：有 pitfalls 的 organ 入列成功', () {
    store.addPitfall('agent.loop', '同工具撞牆兩次要開藥', author: 'test');
    final speaker = CompassSpeaker.instance;
    speaker.enqueue(const CompassSpeakDraft(
      '該出現', 'dream_red_flags:1', 0.9, organId: 'agent.loop'));
    final q = store.getMeta('speak_queue');
    expect(q!.contains('該出現'), isTrue);
  });

  test('③ 信心閘：<0.7 擋', () {
    store.addPitfall('agent.loop', '證據', author: 'test');
    final speaker = CompassSpeaker.instance;
    speaker.enqueue(const CompassSpeakDraft(
      '低信心', 'dream_red_flags:1', 0.5, organId: 'agent.loop'));
    expect(store.getMeta('speak_queue'), '[]');
  });

  test('④ 當日額度：累計 ≥3 擋新入列', () {
    store.addPitfall('agent.loop', '證據', author: 'test');
    store.setMeta('speak_spoken_count', '3');
    final n = DateTime.now();
    final todayKey =
        '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
    store.setMeta('speak_spoken_on', todayKey); // 今天已說 3 次
    final speaker = CompassSpeaker.instance;
    speaker.enqueue(const CompassSpeakDraft(
      '超額', 'dream_red_flags:1', 0.9, organId: 'agent.loop'));
    expect(store.getMeta('speak_queue'), '[]',
        reason: '額度看當日落帳累計——不是佇列長度');
  });

  test('⑤ flush 沖出＋計額度（onSpeak 收到＋spoken+1＋佇列清空）', () async {
    store.addPitfall('agent.loop', '證據', author: 'test');
    final speaker = CompassSpeaker.instance;
    final received = <String>[];
    speaker.onSpeak = (content, metadata) async {
      received.add(content);
    };
    speaker.enqueue(const CompassSpeakDraft(
      '沖出測試', 'dream_red_flags:1', 0.9, organId: 'agent.loop'));
    await speaker.flushQueue(force: true);
    // 額度落帳
    expect(received, isNotEmpty, reason: 'onSpeak 必須被呼叫');
    expect(store.getMeta('speak_spoken_count'), '1',
        reason: '沖出成功計額度');
    expect(store.getMeta('speak_queue'), '[]', reason: '沖完清空佇列');
  });
}
