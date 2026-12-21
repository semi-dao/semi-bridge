// 插槽行為化 v2 測試（Blue 拍板 2026-11-26）
//
// 五項驗收對位：
// ① agent prompt 含「找羅盤精靈要」且不含全卡清單 → promptHint 分組
//    （全卡清單不出現的鎖在 skill_prompt_injector_test.dart 雲端分組）
// ② slot_request 回傳正確卡 → slot_request 分組
// ③ 帶錯工具 → feedback 記錄 → feedback 分組
// ④ slot_invoke 產出入庫 → slot_invoke 分組
// ⑤ 燈號判定（本地可用/需雲端）→ 燈號分組
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_tools/slot_invoke_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_tools/slot_request_tool.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/bridge_action_executor.dart';
import 'package:bridge_app/services/skills/skill_catalog.dart';
import 'package:bridge_app/services/slots/slot_registry.dart';
import 'package:bridge_app/services/slots/slot_spirit.dart';
import 'package:bridge_app/services/slots/slot_web_bridge.dart';

void main() {
  late Directory tmp;
  late SlotRegistry registry;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('slot_v2_test_');
    registry = SlotRegistry.test(tmp);
    registry.setRootOverride(tmp);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Future<SlotRecord> addSlot({
    required String label,
    String repo = 'https://github.com/acme/chartmaker',
    String category = '內容創作',
    String status = SlotStatus.running,
  }) async {
    final rec = await registry.addFromRepo(repo, label: label, category: category);
    if (status != SlotStatus.pending) {
      await registry.update(rec.copyWith(status: status));
    }
    return registry.getById(rec.id)!;
  }

  group('① 精靈 prompt 注入一句話（沒卡不注入）', () {
    test('registry 無卡＋目錄未載 → null（不注入廢話，零回歸）', () {
      final hint = SlotSpirit.promptHint(
        registry: registry,
        catalog: SkillCatalog.test(Directory('${tmp.path}/nocache')),
      );
      expect(registry.isLoaded, isFalse); // addFromRepo 還沒呼叫過
      expect(hint, isNull);
    });

    test('registry 空（載入過但零卡）→ null', () async {
      await registry.ensureLoaded();
      final hint = SlotSpirit.promptHint(
        registry: registry,
        catalog: SkillCatalog.test(Directory('${tmp.path}/nocache')),
      );
      expect(hint, isNull);
    });

    test('有插槽卡 → 含『找羅盤精靈要』一句且不含任何卡清單', () async {
      await addSlot(label: '圖表工廠');
      final hint = SlotSpirit.promptHint(registry: registry);
      expect(hint, isNotNull);
      expect(hint, contains('找羅盤精靈要'));
      expect(hint, contains('slot_request'));
      // 卡名不出現在注入段（非全注鐵則）
      expect(hint, isNot(contains('圖表工廠')));
    });

    test('停用的插槽卡不影響（registry 有卡即注入一句）', () async {
      final s = await addSlot(label: '停用的', status: SlotStatus.disabled);
      expect(s.status, SlotStatus.disabled);
      expect(SlotSpirit.promptHint(registry: registry),
          contains('找羅盤精靈要'));
    });
  });

  group('② slot_request 精靈挑卡', () {
    test('插槽名命中 → 回傳正確卡＋slot_invoke 用法', () async {
      await addSlot(label: 'mermview');
      final tool = SlotRequestTool(registry: registry);
      final r = await tool.execute({'need': '幫我開 mermview 畫一張圖'});
      expect(r.success, isTrue);
      expect(r.content, contains('mermview'));
      expect(r.content, contains('slot_invoke'));
      expect(r.metadata?['cards'], contains('mermview'));
    });

    test('停用卡不入選（停用連動面）', () async {
      await addSlot(label: 'mermview', status: SlotStatus.disabled);
      final r =
          await SlotRequestTool(registry: registry).execute({'need': '用 mermview'});
      expect(r.metadata?['cards'] ?? [], isNot(contains('mermview')));
    });

    test('要不到武器 → 誠實空軍火庫訊息（不假裝有）', () async {
      final r = await SlotRequestTool(registry: registry)
          .execute({'need': '做任何事'});
      expect(r.success, isTrue);
      expect(r.content, contains('沒有'));
    });

    test('need 空參數 → 誠實失敗', () async {
      final r = await SlotRequestTool().execute({'need': '  '});
      expect(r.success, isFalse);
    });
  });

  group('⑤ 燈號判定（本地 4B 無 tool-calling＝物理牆）', () {
    test('網頁插槽（GitHub 源）→ 需雲端', () async {
      final s = await addSlot(label: 'chart');
      expect(SlotSpirit.needsCloudForAgent(s), isTrue);
    });

    test('skill:// 卡 → 本地可用（有被動注入通道）', () async {
      final rec = SlotRecord(
        id: 'sk1',
        userLabel: 'some-skill',
        sourceRepo: 'skill://hermes__some-skill',
        category: 'Skill',
        status: SlotStatus.running,
        createdAt: DateTime(2026, 11, 26),
      );
      expect(SlotSpirit.needsCloudForAgent(rec), isFalse);
    });

    test('插件插槽（skill://plugin）同屬 skill 通道 → 本地可用', () {
      final rec = SlotRecord(
        id: 'p1',
        userLabel: 'plugin-x',
        sourceRepo: 'skill://plugin-x',
        category: '開發技能',
        status: SlotStatus.running,
        createdAt: DateTime(2026, 11, 26),
      );
      expect(SlotSpirit.needsCloudForAgent(rec), isFalse);
    });
  });

  group('④ slot_invoke 軟通道執行＋產出入庫', () {
    test('Runner 未開 → 誠實失敗＋feedback，不假裝成功', () async {
      await addSlot(label: 'chart');
      final feedbacks = <String, String>{};
      final tool = SlotInvokeTool(
        registry: registry,
        feedbackWriter: ({required title, required content, required tags}) async {
          feedbacks[title] = content;
        },
      );
      final r = await tool.execute(
          {'slot_name': 'chart', 'instruction': '畫個長條圖'});
      expect(r.success, isFalse);
      // 帶錯/斷鏈學習：feedback 有記錄
      expect(feedbacks.values.join(), contains('chart'));
    });

    test('找不到插槽 → 失敗＋feedback 記錄', () async {
      final feedbacks = <String, String>{};
      final tool = SlotInvokeTool(
        registry: registry,
        feedbackWriter: ({required title, required content, required tags}) async {
          feedbacks[title] = content;
        },
      );
      final r = await tool.execute(
          {'slot_name': '不存在', 'instruction': '做事'});
      expect(r.success, isFalse);
      expect(feedbacks, isNotEmpty);
      expect(feedbacks.values.first, contains('不存在'));
    });

    test('通道在＋回讀有文字 → 成功＋產出入庫（入庫參數如規檔）', () async {
      final slot = await addSlot(label: 'chart');
      SlotWebBridge.instance.attach(slot.id, (js) async {
        if (js.contains('innerText')) return '圖表已生成：Q1=10 Q2=20';
        return null; // 注入指令的 dispatchEvent 回 null
      });
      addTearDown(() => SlotWebBridge.instance.detach(slot.id));

      final stored = <String, String>{};
      final tool = SlotInvokeTool(
        registry: registry,
        memoryWriter: ({required title, required content, required tags}) async {
          stored[title] = content;
        },
      );
      final r = await tool.execute(
          {'slot_name': 'chart', 'instruction': '畫個長條圖'});
      expect(r.success, isTrue);
      expect(r.content, contains('Q1=10'));
      expect(r.content, contains('已入知識庫'));
      // 產出照 App 規檔入庫（標題＋內容含指令與結果）
      expect(stored.keys.single, contains('chart'));
      expect(stored.values.single, contains('畫個長條圖'));
      expect(stored.values.single, contains('Q1=10'));
    });

    test('停用卡 ≠ 可調用插槽（running 閘門）', () async {
      await addSlot(label: 'chart', status: SlotStatus.disabled);
      final tool = SlotInvokeTool(
        registry: registry,
        feedbackWriter:
            ({required title, required content, required tags}) async {},
      );
      final r = await tool.execute(
          {'slot_name': 'chart', 'instruction': '畫圖'});
      expect(r.success, isFalse);
    });
  });

  group('③ 帶錯工具 feedback 記憶（SlotSpirit.recordFeedback）', () {
    test('寫入器收到 experience 標題＋換武器建議', () async {
      String? capturedTitle;
      String? capturedContent;
      String? capturedTags;
      final ok = await SlotSpirit.recordFeedback(
        toolName: 'slot_invoke',
        need: '做圖表',
        reason: '插槽沒開著',
        feedbackWriter:
            ({required title, required content, required tags}) async {
          capturedTitle = title;
          capturedContent = content;
          capturedTags = tags;
        },
      );
      expect(ok, isTrue);
      expect(capturedTitle, contains('做圖表'));
      expect(capturedTitle, contains('失敗'));
      expect(capturedContent, contains('插槽沒開著'));
      expect(capturedContent, contains('換武器'));
      expect(capturedTags, contains('experience'));
    });
  });

  group('工具註冊面', () {
    test('withDefaults 註冊 slot_request＋slot_invoke（单一工具，非一卡一工具）', () {
      final reg = AgentToolRegistry.withDefaults(
        bridgeActionExecutor: BridgeActionExecutor(),
        brainContainerService: null,
      );
      expect(reg.has('slot_request'), isTrue);
      expect(reg.has('slot_invoke'), isTrue);
    });

    test('unregister API（S4 只進不出缺口補齊）', () {
      final reg = AgentToolRegistry.withDefaults(
        bridgeActionExecutor: BridgeActionExecutor(),
        brainContainerService: null,
      );
      expect(reg.unregister('slot_invoke'), isTrue);
      expect(reg.has('slot_invoke'), isFalse);
      expect(reg.unregister('slot_invoke'), isFalse); // 二次註銷不炸
    });
  });
}
