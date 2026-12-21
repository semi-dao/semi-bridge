// [W3 A案 第九刀 2026-11-25] chat_controller「誰回」接縫落地的行為鎖
//
// 驗收對位（OPTIMIZE 任務書 §4）：
// 1. groupId null → routedResponder 完全走原路（指紋定律原值，路由層零觸碰）
// 2. 帶 groupId + 無 membership（現況：無寫入端/未接 load＝空 store）
//    → fail-open 天然回原 companion（語義＝lead=原 companionId，行為不變）
// 3. 帶 groupId + mock membership + @mention 命中 → 路由到該成員
// 4. membership 存在但無 @/多名@ → fail-open 到 leadId
// 5. enabled=false（專案預設）→ 即使一切就緒也不改行為（零回歸總開關鎖）
//
// 註：本檔測的是接縫函式 routedResponder（sendMessage 兩終止點的 speakerId
// 實際呼叫的同一函式——grep 證據：`speakerId: routedResponder(conv, text)`）。
// 不跑完整 sendMessage（那需要 API key/網路，超出純邏輯測試範疇）。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/controllers/chat_controller.dart';
import 'package:bridge_app/models/companion.dart';
import 'package:bridge_app/models/conversation.dart';
import 'package:bridge_app/services/response_router/group_membership.dart';
import 'package:bridge_app/services/response_router/response_router.dart';

Conversation _conv({String? groupId}) => Conversation(
      id: 'c-${groupId ?? 'nogroup'}',
      title: '測試對話',
      createdAt: DateTime(2026, 11, 25),
      updatedAt: DateTime(2026, 11, 25),
      messages: const [],
      groupId: groupId,
    );

Companion _companion(String id) => Companion(
      id: id,
      name: '小葵',
      mbtiCode: 'INFJ',
      role: CompanionRole.general,
    );

GroupMembership _base() => const GroupMembership(
      groupId: 'g1',
      memberIds: ['alpha', 'beta', 'gamma'],
      leadId: 'alpha',
      memberNames: {'alpha': 'Al', 'beta': 'Bee', 'gamma': 'Gee'},
    );

void main() {
  late ChatController c;

  setUp(() {
    c = ChatController();
    GroupMembershipStore.instance.debugReset();
    ResponseRouter.instance.debugResetStreaks();
    ResponseRouter.instance.classifier = null;
  });
  tearDown(() {
    ResponseRouter.instance.enabled = false; // 全域單例——還原預設關
    GroupMembershipStore.instance.debugReset();
    ResponseRouter.instance.debugResetStreaks();
  });

  group('零回歸鎖：groupId null 完全走原路', () {
    test('enabled=true 但對話無 groupId → 原 companion 原值', () {
      ResponseRouter.instance.enabled = true;
      c.activeCompanion = _companion('alpha');
      // 即使 g1 membership 存在，本對話沒綁 groupId——路由層不該被問到
      GroupMembershipStore.instance.debugPut(_base());
      expect(c.routedResponder(_conv(), '@Bee 妳來'), 'alpha');
      expect(ResponseRouter.instance.getFallbackStreak('g1'), 0); // 未被觸碰
    });

    test('無 activeCompanion 時守指紋定律回 native-agent', () {
      ResponseRouter.instance.enabled = true;
      expect(c.routedResponder(_conv(groupId: 'g1'), 'hi'), 'native-agent');
    });

    test('總開關預設關：membership+@mention 全就緒仍走原路', () {
      expect(ResponseRouter.instance.enabled, isFalse); // 專案預設锁死
      c.activeCompanion = _companion('alpha');
      GroupMembershipStore.instance.debugPut(_base());
      expect(c.routedResponder(_conv(groupId: 'g1'), '@Bee 妳來'), 'alpha');
    });
  });

  group('fail-open：帶 groupId 但無 membership＝回原值（＝天然 lead 語義）', () {
    test('空 store（現況：無持久化寫入端）→ 原 companion，不表態', () {
      ResponseRouter.instance.enabled = true;
      c.activeCompanion = _companion('alpha');
      expect(c.routedResponder(_conv(groupId: 'g1'), '今天天氣如何'), 'alpha');
      // noMembership 不污染 fail-open 計數器
      expect(ResponseRouter.instance.getFallbackStreak('g1'), 0);
    });
  });

  group('membership 就緒：真實路由', () {
    setUp(() {
      ResponseRouter.instance.enabled = true;
      // mock membership（記憶體注入，比照第一刀測試法）
      GroupMembershipStore.instance.debugPut(_base());
    });

    test('@mention 單命中 → 路由到該成員（非 lead）', () {
      c.activeCompanion = _companion('alpha'); // 原本會回 alpha
      expect(c.routedResponder(_conv(groupId: 'g1'), '@Bee 妳覺得呢'), 'beta');
    });

    test('無 @ → fail-open 到 leadId（即使原 companion 是別人）', () {
      c.activeCompanion = _companion('someone-else');
      expect(c.routedResponder(_conv(groupId: 'g1'), '随便聊聊'), 'alpha');
    });

    test('多名同時被 @ → 不猜，fail-open 到 leadId', () {
      c.activeCompanion = _companion('someone-else');
      expect(
          c.routedResponder(_conv(groupId: 'g1'), '@Bee @Gee 你們誰來'), 'alpha');
    });

    test('指紋相容：任何輸入回傳皆非空 speakerId（永不匿名）', () {
      c.activeCompanion = _companion('alpha');
      for (final t in ['', ' ', '純文字', '@', '@@', '@unknown']) {
        expect(c.routedResponder(_conv(groupId: 'g1'), t), isNotEmpty);
      }
    });
  });
}
