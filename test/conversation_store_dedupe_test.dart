// [D21 重複入列根治 刀2 回歸鎖] 落盤前確定性去重咽喉。
// 病例：agent 通道（8420 send_user_message）發的訊息在 conversations.json
// 出現 16 對重複——指紋 (a) id 差 1~11ms（同呼叫棧近接雙造）、(b) id 完全
// 相同（同毫秒兩條各異物件，Message 無 == 覆寫）。根治刀落在
// ConversationStore.save() 落盤前咽喉（非凍結區），本檔鎖住「殺幽靈、
// 不誤殺」的行為邊界。
import 'dart:io';

import 'package:bridge_app/models/conversation.dart';
import 'package:bridge_app/services/conversation_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Message _m({
  required String id,
  String role = 'user',
  String content = 'x',
  DateTime? at,
}) =>
    Message(id: id, role: role, content: content, timestamp: at ?? DateTime(2026, 12, 21, 12));

void main() {
  group('dedupeBeforeWrite 純函數', () {
    test('同 id 雙入列（同內容同毫秒）→ 留一', () {
      final at = DateTime(2026, 12, 21, 12);
      final out = ConversationStore.dedupeBeforeWrite([
        _m(id: '1796876085810', content: '出貨驗收', at: at),
        _m(id: '1796876085810', content: '出貨驗收', at: at),
      ]);
      expect(out, hasLength(1));
    });

    test('同一 Message 物件入列兩次 → 留一（指紋 b 記憶體形態）', () {
      final m = _m(id: '1796896046747', content: '內部怎麼運作');
      final out = ConversationStore.dedupeBeforeWrite([m, m]);
      expect(out, hasLength(1));
    });

    test('同物件被別則隔開（非相鄰）→ 照樣只留首則', () {
      final dup = _m(id: '111', content: '同一條');
      final out = ConversationStore.dedupeBeforeWrite([
        dup,
        _m(id: '222', role: 'assistant', content: '回覆'),
        dup,
      ]);
      expect(out, hasLength(2));
      expect(out.first, same(dup));
      expect(out.where((m) => m == dup).length, 1);
    });

    test('幽靈雙造（同 role 同內容同毫秒、id 差數 ms）→ 留一（指紋 a）', () {
      final at = DateTime(2026, 12, 10, 19, 43, 39, 696);
      final out = ConversationStore.dedupeBeforeWrite([
        _m(id: '1796903019696', content: '秋天短詩', at: at),
        _m(
            id: '1796903019706',
            content: '秋天短詩',
            at: at.add(const Duration(microseconds: 9)) // 同毫秒（毫秒戳相同）
            ),
      ]);
      expect(out, hasLength(1));
    });

    test('正常對話不誤殺：同文字隔回合（回覆夾在中間）→ 兩則都留', () {
      final t0 = DateTime(2026, 12, 21, 12);
      final out = ConversationStore.dedupeBeforeWrite([
        _m(id: '1', content: '再說一次', at: t0),
        _m(id: '2', role: 'assistant', content: '好的', at: t0.add(const Duration(seconds: 5))),
        _m(id: '3', content: '再說一次', at: t0.add(const Duration(minutes: 2))),
      ]);
      expect(out, hasLength(3));
    });

    test('人手連發同字但不同毫秒相鄰兩則 → 兩則都留（不猜使用者）', () {
      final t0 = DateTime(2026, 12, 21, 12);
      final out = ConversationStore.dedupeBeforeWrite([
        _m(id: '1', content: '在嗎', at: t0),
        _m(id: '2', content: '在嗎', at: t0.add(const Duration(seconds: 3))),
      ]);
      expect(out, hasLength(2));
    });

    test('機器前綴 id（插嘴 _inject / 畫布鏡像 / 小隊）→ 一律放行', () {
      final at = DateTime(2026, 12, 21, 12);
      final out = ConversationStore.dedupeBeforeWrite([
        _m(id: '${at.millisecondsSinceEpoch}_inject', content: '插嘴', at: at),
        _m(id: '${at.millisecondsSinceEpoch + 1}_inject', content: '插嘴', at: at),
        _m(id: 'canvas-mirror-1', content: '鏡像原文', at: at),
        _m(id: 'canvas-mirror-2', content: '鏡像原文', at: at),
      ]);
      expect(out, hasLength(4));
    });
  });

  group('save() 落盤咽喉', () {
    late Directory tempDir;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('bridge_dedupe_store_');
      ConversationStore.debugSetStorageDirectory(tempDir);
    });

    tearDown(() async {
      ConversationStore.debugSetStorageDirectory(null);
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('同對話落盤同 id 雙則 → 磁碟上只有一份', () async {
      final at = DateTime(2026, 12, 21, 12);
      final conv = Conversation(
        id: 'dedupe-1',
        title: '刀2測試',
        createdAt: at,
        updatedAt: at,
        messages: [
          _m(id: '999', content: '幽靈重複', at: at),
          _m(id: '999', content: '幽靈重複', at: at),
        ],
      );
      await ConversationStore.save(conv);
      final saved = await ConversationStore.getById('dedupe-1');
      expect(saved!.messages, hasLength(1));
    });

    test('舊快照終局 save 不蓋掉新訊息（殭屍蓋檔病）', () async {
      final t0 = DateTime(2026, 12, 21, 12);
      // controller A 開跑前快照（1 則）
      final stale = Conversation(
        id: 'zombie-1',
        title: '殭屍save',
        createdAt: t0,
        updatedAt: t0,
        messages: [_m(id: '1', role: 'assistant', content: '舊回覆', at: t0)],
      );
      await ConversationStore.save(stale);
      // controller B（MCP 打入）已落 2 則
      final fresh = stale.copyWith(
        updatedAt: t0.add(const Duration(seconds: 3)),
        messages: [
          ...stale.messages,
          _m(id: '2', content: 'MCP 新訊息', at: t0.add(const Duration(seconds: 1))),
        ],
      );
      await ConversationStore.save(fresh);
      // A 回合結束，拿「開跑前快照＋自己回覆」終局 save（沒看到 B 的訊息）。
      // 真實 controller 的 save 快照 updatedAt 不一定前進（copyWith 預設
      // 保留原值）——這裡用未前進的時間戳測最狠的蓋檔情境。
      final zombie = stale.copyWith(
        messages: [
          ...stale.messages,
          _m(id: '3', role: 'assistant', content: 'A的回覆', at: t0.add(const Duration(seconds: 4))),
        ],
      );
      await ConversationStore.save(zombie);
      final saved = await ConversationStore.getById('zombie-1');
      final ids = saved!.messages.map((m) => m.id).toSet();
      expect(ids, containsAll(<String>{'1', '2', '3'}),
          reason: 'B 的訊息不該被 A 的舊快照蓋掉');
    });
  });
}
