// [W3 A案 第一刀 2026-11-25] 回應路由器骨架單元測試——零 DB 純邏輯
// （比照 belief_gate_test 純邏輯核心 pattern；store 走 systemTemp fallback
// 真檔讀寫一測，其餘全部記憶體注入，不依賴 path_provider plugin）
//
// 誠實申報：本刀為「零接縫純庫＋測試」——chat_controller.dart 的 sendMessage
// 一行 hook（L7426 開小隊攔截之後）**尚未落地**，原因：該檔是手機線最熱檔
// （偵察報告 §三風險表🔴，HEAD 附近 e294e1c4 mobile 任務面板 v2 剛動過），
// 未 commit 狀態下多隊並行改同檔衝突風險高。`ResponseRouter.instance.enabled`
// 預設 false 旗標與呼叫簽名已就位，接線留下一刀（一行級：
// `ResponseRouter.instance.decideResponder(conv.groupId, text)` 於 sendMessage
// 開小隊攔截後掛入，respondent 非 null 時覆寫 speaker）。

import 'dart:io' as dart_io;

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/response_router/group_membership.dart';
import 'package:bridge_app/services/response_router/response_router.dart';

void main() {
  GroupMembership base() => const GroupMembership(
        groupId: 'g1',
        memberIds: ['alpha', 'beta', 'gamma'],
        leadId: 'alpha',
        memberNames: {'alpha': 'Al', 'beta': 'Bee', 'gamma': 'Gee'},
      );

  setUp(() {
    GroupMembershipStore.instance.debugReset();
    ResponseRouter.instance.debugResetStreaks();
    ResponseRouter.instance.classifier = null;
    ResponseRouter.instance.enabled = false;
  });

  group('GroupMembership 純函式', () {
    test('add 成員：新增成功且不重複（冪等）', () {
      var m = base().withMember('delta');
      expect(m.memberIds, contains('delta'));
      expect(m.memberIds.length, 4);
      m = m.withMember('delta'); // 再加一次
      expect(m.memberIds.length, 4);
      expect(identical(m.withMember('delta'), m), isTrue); // 冪等＝回原例
    });

    test('remove 成員：移除成功、不在者冪等回原例', () {
      final m = base().withoutMember('beta');
      expect(m.memberIds, isNot(contains('beta')));
      expect(m.memberIds.length, 2);
      expect(identical(m.withoutMember('beta'), m), isTrue);
      // 不在清單者：冪等回原例
      expect(identical(m.withoutMember('nobody'), m), isTrue);
    });

    test('add/remove 純函式：原例不變（不可變性）', () {
      final m = base();
      m.withMember('x').withoutMember('alpha');
      expect(m.memberIds.length, 3);
      expect(m.leadId, 'alpha');
    });

    test('withLead：換 lead 不動清單', () {
      final m = base().withLead('gamma');
      expect(m.leadId, 'gamma');
      expect(m.memberIds.length, 3);
    });

    test('json 往返＋壞輸入 fail-open（缺 leadId/groupId＝整筆作廢）', () {
      final m = base();
      final back = GroupMembership.fromJson(m.toJson());
      expect(back, isNotNull);
      expect(back!.memberIds, m.memberIds);
      expect(back.leadId, 'alpha');
      expect(GroupMembership.fromJson({'memberIds': []}), isNull);
      expect(GroupMembership.fromJson({'groupId': 'g', 'leadId': ''}), isNull);
      expect(
          GroupMembership.fromJson({
                'groupId': 'g',
                'leadId': 'a',
                'memberIds': ['x', 42, null],
              })!.memberIds,
          ['x', '42', 'null']); // 雜質字串化不拋錯（fail-open 視內容）
    });
  });

  group('GroupMembershipStore 持久化（systemTemp fallback 真檔）', () {
    test('save→debugReset→load 往返', () async {
      GroupMembershipStore.instance.debugPut(base());
      await GroupMembershipStore.instance.save();
      GroupMembershipStore.instance.debugReset();
      expect(GroupMembershipStore.instance.find('g1'), isNull);
      await GroupMembershipStore.instance.load();
      final m = GroupMembershipStore.instance.find('g1');
      expect(m, isNotNull);
      expect(m!.leadId, 'alpha');
      expect(m.memberIds, ['alpha', 'beta', 'gamma']);
    });

    test('損毀檔＝視空（fail-open 不拋錯）', () async {
      // 寫入檔後搞壞它，再 load——必須安靜返回空
      GroupMembershipStore.instance.debugPut(base());
      await GroupMembershipStore.instance.save();
      GroupMembershipStore.instance.debugReset();
      // 直接找到 store 落檔位置灌垃圾（路徑＝systemTemp fallback 慣例）
      final f = await _storeFile();
      await f.writeAsString('{ this is not json', flush: true);
      await GroupMembershipStore.instance.load();
      expect(GroupMembershipStore.instance.find('g1'), isNull);
    });
  });

  group('decideResponder 規則鏈', () {
    setUp(() => GroupMembershipStore.instance.debugPut(base()));

    test('@mention 命中登記名（大小寫不拘）', () {
      final d = ResponseRouter.instance.decideResponder('g1', 'hi @Bee 看一下');
      expect(d.respondent, 'beta');
      expect(d.source, ResponderSource.mention);
    });

    test('@mention 命中 id 字面（大小寫不拘）', () {
      final d = ResponseRouter.instance.decideResponder('g1', 'GAMMA 怎麼說');
      // 沒 @ 前綴→不算 mention，走 fail-open
      expect(d.source, ResponderSource.fallbackLead);
      final d2 = ResponseRouter.instance.decideResponder('g1', 'call @GAMMA now');
      expect(d2.respondent, 'gamma');
      expect(d2.source, ResponderSource.mention);
    });

    test('@mention 多名同時被 @ → 不猜，回退 lead', () {
      final d =
          ResponseRouter.instance.decideResponder('g1', '@bee and @gee 你們誰來');
      expect(d.respondent, 'alpha'); // lead
      expect(d.source, ResponderSource.fallbackLead);
    });

    test('@mention 詞界：@abc 不誤命中成員 @ab 名', () {
      GroupMembershipStore.instance.debugPut(const GroupMembership(
        groupId: 'g2',
        memberIds: ['ab'],
        leadId: 'ab',
        memberNames: {'ab': 'ab'},
      ));
      final d = ResponseRouter.instance.decideResponder('g2', '@abcdef 別人');
      expect(d.source, ResponderSource.fallbackLead); // 未命中→lead
      expect(d.respondent, 'ab'); // fail-open 仍是 lead（此群 lead=ab）
    });

    test('無 @ → fail-open lead，永不 null', () {
      for (var i = 0; i < 5; i++) {
        final d = ResponseRouter.instance.decideResponder('g1', '随便聊聊');
        expect(d.respondent, isNotNull);
        expect(d.respondent, 'alpha');
        expect(d.source, ResponderSource.fallbackLead);
      }
    });

    test('查無 membership → 不表態（respondent null＝行為不變，非卡死）', () {
      final d = ResponseRouter.instance.decideResponder('nope', '@bee hi');
      expect(d.source, ResponderSource.noMembership);
      expect(d.respondent, isNull);
      final dNull = ResponseRouter.instance.decideResponder(null, 'hi');
      expect(dNull.source, ResponderSource.noMembership);
    });

    test('空字串/壞輸入 → fail-open lead 永不 null', () {
      for (final msg in ['', '@', '@@', '@ ', '你好']) {
        final d = ResponseRouter.instance.decideResponder('g1', msg);
        expect(d.respondent, isNotNull, reason: 'fail-open 契約: "$msg"');
      }
    });

    test('classifier 縫：注入實作後生效，且只准選群內成員', () {
      ResponseRouter.instance.classifier = _FixedClassifier('beta');
      final d = ResponseRouter.instance.decideResponder('g1', '随便');
      expect(d.respondent, 'beta');
      expect(d.source, ResponderSource.classifier);

      ResponseRouter.instance.classifier = _FixedClassifier('stranger');
      final d2 = ResponseRouter.instance.decideResponder('g1', '随便');
      expect(d2.respondent, 'alpha'); // 選群外者作廢→fail-open lead
      expect(d2.source, ResponderSource.fallbackLead);
    });
  });

  group('fail-open 計數器', () {
    setUp(() => GroupMembershipStore.instance.debugPut(base()));

    test('連續 fallback 累加；@mention 命中歸零', () {
      ResponseRouter.instance.decideResponder('g1', 'a');
      ResponseRouter.instance.decideResponder('g1', 'b');
      expect(ResponseRouter.instance.getFallbackStreak('g1'), 2);
      ResponseRouter.instance.decideResponder('g1', '@beta 妳來');
      expect(ResponseRouter.instance.getFallbackStreak('g1'), 0);
    });

    test('達閾值 20 判定觸發（本刀只判定，降級動作 v2 接）', () {
      for (var i = 0; i < ResponseRouter.degradeThreshold; i++) {
        ResponseRouter.instance.decideResponder('g1', ' chatter $i');
      }
      expect(ResponseRouter.instance.getFallbackStreak('g1'), 20);
      expect(ResponseRouter.instance.isDegradeTriggered('g1'), isTrue);
      expect(ResponseRouter.instance.isDegradeTriggered('other'), isFalse);
    });

    test('noMembership 決策不污染計數', () {
      ResponseRouter.instance.decideResponder('unknown-group', 'x');
      expect(ResponseRouter.instance.getFallbackStreak('unknown-group'), 0);
    });
  });
}

class _FixedClassifier implements ResponseClassifier {
  final String answer;
  _FixedClassifier(this.answer);
  @override
  String? classify(String message, GroupMembership membership) => answer;
}

Future<dart_io.File> _storeFile() async {
  return dart_io.File(
      '${dart_io.Directory.systemTemp.path}/bridge_app/bridge_state/group_memberships.json');
}
