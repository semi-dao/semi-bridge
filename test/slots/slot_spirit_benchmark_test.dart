// slot_spirit_benchmark_test.dart
// 🧭 羅盤精靈速度×正確度基準（Blue 第三輪令：日常→特攻級）
// fixture 對齊 slot_behavior_v2_test.dart（addFromRepo 後必 update 轉 running）
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_tools/slot_request_tool.dart';
import 'package:bridge_app/services/slots/slot_registry.dart';
import 'package:bridge_app/services/slots/slot_spirit.dart';

void main() {
  late Directory tmp;
  late SlotRegistry registry;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('slot_bm_');
    registry = SlotRegistry.test(tmp);
    registry.setRootOverride(tmp);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Future<void> addSlot(String label,
      {String status = SlotStatus.running}) async {
    final rec = await registry.addFromRepo('https://github.com/acme/$label',
        label: label, category: '內容創作');
    if (status != SlotStatus.pending) {
      await registry.update(rec.copyWith(status: status));
    }
  }

  group('🧭 速度基準（特攻級量級）', () {
    test('100 張卡 × 50 查詢 < 3 秒（吞吐）', () async {
      for (var i = 0; i < 100; i++) {
        await addSlot('tool_$i');
      }
      final sw = Stopwatch()..start();
      for (var i = 0; i < 50; i++) {
        await SlotRequestTool(registry: registry)
            .execute({'need': '幫我找 tool_${i % 100} 相關工具'});
      }
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(3000),
          reason: '50 查詢耗 ${sw.elapsedMilliseconds}ms');
    });

    test('單查詢 < 100ms（互動級延遲，100卡）', () async {
      for (var i = 0; i < 100; i++) {
        await addSlot('tool_$i');
      }
      final sw = Stopwatch()..start();
      final r = await SlotRequestTool(registry: registry)
          .execute({'need': '用 tool_42'});
      sw.stop();
      expect(r.metadata?['cards'], contains('tool_42'));
      expect(sw.elapsedMilliseconds, lessThan(100),
          reason: '單查 ${sw.elapsedMilliseconds}ms');
    });
  });

  group('🎯 正確度——日常級', () {
    test('精確名稱 → 命中卡', () async {
      await addSlot('mermview');
      await addSlot('chart-maker');
      final r = await SlotRequestTool(registry: registry)
          .execute({'need': '開 mermview 畫圖'});
      expect(r.metadata?['cards'], contains('mermview'));
      expect(r.content, contains('slot_invoke'));
    });

    test('中文意圖 → 命中卡', () async {
      await addSlot('圖表工廠');
      await addSlot('mermview');
      final r = await SlotRequestTool(registry: registry)
          .execute({'need': '我要做圖表'});
      expect((r.metadata?['cards'] as List?) ?? [], contains('圖表工廠'),
          reason: '中文意圖沒命中——category 命中');
    });

    test('拼字近似 mermviw → 誠實處理不炸', () async {
      await addSlot('mermview');
      final r = await SlotRequestTool(registry: registry)
          .execute({'need': '用 mermviw'});
      expect(r.success, isTrue);
    });
  });

  group('🎯 正確度——特攻級', () {
    test('多意圖混句 → 兩卡都入選', () async {
      await addSlot('mermview');
      await addSlot('chart-maker');
      final r = await SlotRequestTool(registry: registry)
          .execute({'need': '先畫 mermview 再用 chart-maker 出圖'});
      final cards = (r.metadata?['cards'] as List).cast<String>();
      expect(cards, contains('mermview'));
      expect(cards, contains('chart-maker'));
    });

    test('無關閒聊 → 零誤配（誠實不亂配）', () async {
      await addSlot('mermview');
      await addSlot('chart-maker');
      final r = await SlotRequestTool(registry: registry)
          .execute({'need': '今天天氣如何聊聊心情'});
      final cards = (r.metadata?['cards'] as List?) ?? [];
      expect(cards, isEmpty, reason: '閒聊誤配了: $cards');
      expect(r.content, contains('沒有'));
    });

    test('30 干擾卡 → 目標卡排第一', () async {
      for (var i = 0; i < 30; i++) {
        await addSlot('noise_tool_$i');
      }
      await addSlot('target-weapon');
      final r = await SlotRequestTool(registry: registry)
          .execute({'need': '用 target-weapon 執行'});
      final cards = (r.metadata?['cards'] as List).cast<String>();
      expect(cards.first, 'target-weapon');
    });

    test('帶錯工具回報 → 學習記錄寫入不炸（fail-open）', () async {
      await addSlot('mermview');
      final ok = await SlotSpirit.recordFeedback(
        toolName: 'mermview',
        need: '文字處理',
        reason: 'agent 拿 mermview 但任務要文字處理——帶錯了',
      );
      expect(ok, isA<bool>());
    });
  });

  group('🛡 邊界與誠實', () {
    test('空軍火庫 → 誠實說沒有', () async {
      final r = await SlotRequestTool(registry: registry)
          .execute({'need': '做任何事'});
      expect(r.content, contains('沒有'));
    });

    test('停用卡不入選', () async {
      await addSlot('mermview', status: SlotStatus.disabled);
      final r = await SlotRequestTool(registry: registry)
          .execute({'need': '用 mermview'});
      expect(r.metadata?['cards'] ?? [], isNot(contains('mermview')));
    });

    test('超長 need 300 字不炸', () async {
      await addSlot('mermview');
      final r = await SlotRequestTool(registry: registry)
          .execute({'need': '幫我' * 150 + 'mermview'});
      expect(r.success, isTrue);
    });
  });
}
