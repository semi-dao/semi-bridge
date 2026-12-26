// [刀S 2026-12-26] 系統訊息身分——單元測試（純函數）＋source 一致性守衛。
//
// 病例（12-26 10:51 Blue 實測抓包）：對話串出現看門狗紅字「這輪卡住了…
// 我自動重發一次」，署名顯示「AI」、且宣稱重發但對話一片寂靜。
//
// 三缺陷：
//  (1) 署名「AI」：desktop_chat_panel ?? 'AI' fallback；controller 落的
//      系統訊息沒帶 speakerId。修：speakerId='system'（資料層）＋
//      resolveSpeakerName 查名（永不回「AI」）。
//  (2) 重發沒響：舊輪取消殘渣（:9246 _isLoading=false）殺新輪。修：
//      _watchdogBite 等 1 秒讓舊輪收尾再 sendDirectMessage。
//  (3) 文案假成功：咬合即說「自動重發」。修：只說「已中止」；重發
//      沒入列才紅字（landed 對賬）。
//
// 測試分工（dart-source-consistency-guard skill 慣例）：
//  - 本檔純函數鎖「查名行為」
//  - source 守衛鎖「文字在不在＋順序對不對」（毫秒級、零 plugin）
//  - 重發路徑的**行為**（真起 controller 跑 watchdog）需 path_provider＋
//    CompanionStore＋AgentLoop 全家桶，chat_controller_test fixture
//    不含這條鏈——誠實標明：測不了，只鎖 source 契約（見下方 ⚠️ 註解）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/agent_loop/system_speaker.dart';

void main() {
  group('[刀S] resolveSpeakerName——純函數查名', () {
    String? byId(String id) => {'cmp_a': '小葵', 'cmp_b': '小橋'}[id];

    test('system → 「系統」', () {
      expect(resolveSpeakerName('system', companionNameOf: byId), '系統');
    });

    test('native-agent → 「原生 Agent」（既有指紋定律不回歸）', () {
      expect(resolveSpeakerName('native-agent', companionNameOf: byId),
          '原生 Agent');
    });

    test('夥伴 → 夥伴名', () {
      expect(resolveSpeakerName('cmp_a', companionNameOf: byId), '小葵');
      expect(resolveSpeakerName('cmp_b', companionNameOf: byId), '小橋');
    });

    test('null／空字串 → 「系統」（永不「AI」）', () {
      expect(resolveSpeakerName(null, companionNameOf: byId), '系統');
      expect(resolveSpeakerName('', companionNameOf: byId), '系統');
    });

    test('查無此 id 的夥伴 → 「系統」（未知來源歸系統，不裸露 id、不「AI」）', () {
      final n = resolveSpeakerName('ghost_id', companionNameOf: byId);
      expect(n, '系統');
      expect(n, isNot(contains('AI')));
      expect(n, isNot(contains('ghost')));
    });

    test('companionNameOf 拋例外不影響 system/native 判定（查表順序：常數先於查庫）', () {
      String? thrower(String id) => throw StateError('store not ready');
      expect(resolveSpeakerName('system', companionNameOf: thrower), '系統');
      expect(() => resolveSpeakerName('cmp_a', companionNameOf: thrower),
          throwsStateError);
    });

    test('常數指紋（守衛與 UI 共用同一組字串）', () {
      expect(kSystemSpeakerId, 'system');
      expect(kSystemSpeakerName, '系統');
      expect(kNativeAgentSpeakerId, 'native-agent');
      expect(kNativeAgentSpeakerName, '原生 Agent');
    });
  });

  group('[刀S] source 一致性守衛——系統訊息必帶 speakerId=system', () {
    late String controller;
    late String panel;
    late String mobile;
    setUpAll(() {
      controller = File('lib/controllers/chat_controller.dart').readAsStringSync();
      panel = File('lib/screens/desktop/desktop_chat_panel.dart').readAsStringSync();
      mobile = File('lib/widgets/mobile/mobile_chat_three_tier.dart').readAsStringSync();
    });

    test('controller 落盤的看門狗系統訊息帶 speakerId=kSystemSpeakerId', () {
      final f = controller.indexOf('void _appendSystemNotice(String msg)');
      expect(f, greaterThan(0), reason: '看門狗系統訊息出口必須存在');
      final body = controller.substring(f, f + 900);
      expect(body.contains('speakerId: kSystemSpeakerId'), isTrue,
          reason: '_appendSystemNotice 必須帶系統身分（指紋定律）');
      expect(body.contains("'kind': 'squad_error'"), isTrue,
          reason: 'kind 維持 squad_error——E6 交叉裁判 kWatchdogNonOutputKinds 靠它排除');
    });

    test('_watchdogBite 四則紅字全走 _appendSystemNotice，不走無身分的 _appendSystemError', () {
      final f = controller.indexOf('Future<void> _watchdogBite(Duration elapsed)');
      final g = controller.indexOf('void _appendSystemNotice(String msg)');
      expect(f, greaterThan(0));
      expect(g, greaterThan(f), reason: '_appendSystemNotice 定義在 _watchdogBite 之後');
      final bite = controller.substring(f, g);
      expect(bite.contains('_appendSystemError('), isFalse,
          reason: '_watchdogBite 不得再用 _appendSystemError（無 speakerId＝署名「AI」）');
      expect(bite.contains('_appendSystemNotice('), isTrue);
      expect('_appendSystemNotice('.allMatches(bite).length, greaterThanOrEqualTo(4),
          reason: '咬合＋冪等鎖＋沒入列對賬＋不再重發＝至少四則系統紅字');
    });

    test('缺陷(2) 根因修復：重發前先等舊輪收尾（delayed 在 sendDirectMessage 之前）', () {
      final f = controller.indexOf('Future<void> _watchdogBite(Duration elapsed)');
      final g = controller.indexOf('void _appendSystemNotice(String msg)');
      final bite = controller.substring(f, g);
      final d = bite.indexOf('await Future<void>.delayed(const Duration(seconds: 1))');
      final s = bite.indexOf('await sendDirectMessage(retry)');
      expect(d, greaterThan(0), reason: '等舊輪收屍的 delayed 必須在場（刀S 根因修復）');
      expect(s, greaterThan(d), reason: 'delayed 必須排在 sendDirectMessage 之前');
      // 同段必須有根因註解指紋（病例可考）
      expect(bite.contains('isCancelled: () => _isLoading == false'), isTrue,
          reason: '根因註解必須點名跨輪共享的取消旗標');
    });

    test('缺陷(3) 文案如實：咬合紅字不宣稱「自動重發」；沒入列才紅字', () {
      final f = controller.indexOf('Future<void> _watchdogBite(Duration elapsed)');
      final g = controller.indexOf('void _appendSystemNotice(String msg)');
      final bite = controller.substring(f, g);
      final firstNotice = bite.indexOf("_appendSystemNotice('這輪卡住了：");
      expect(firstNotice, greaterThan(0));
      final firstNoticeText = bite.substring(firstNotice, firstNotice + 200);
      expect(firstNoticeText.contains('我已中止這一輪'), isTrue,
          reason: '咬合紅字只宣稱已發生的事（已中止）');
      expect(firstNoticeText.contains('自動重發'), isFalse,
          reason: '咬合紅字不得宣稱自動重發（假成功）');
      expect(bite.contains("m.timestamp.isAfter(biteAt)"), isTrue,
          reason: '重發入列對賬（landed）必須在場');
      expect(bite.contains("'自動重發沒能入列（訊息未送出）。請再送一次訊息。'"),
          isTrue, reason: '沒入列的如實紅字必須在場');
      expect(bite.contains("if (!landed)"), isTrue);
      // 宣稱順序鎖：沒入列紅字在 sendDirectMessage 之後（對賬在後、宣稱不在前）
      final nf = bite.indexOf("'自動重發沒能入列");
      final s = bite.indexOf('await sendDirectMessage(retry)');
      expect(nf, greaterThan(s));
    });

    test('缺陷(1) UI 層：desktop_chat_panel 與手機版零「AI」fallback，署名走 resolveSpeakerName', () {
      // 鐵則（dart-source-consistency-guard skill）：拼接用 + 不用 juxtaposition，
      // 跳脫一律放進單引號字串裡用雙引號外包。
      const ai = "AI";
      const fallbackA = "?? '$ai'";
      const fallbackB = "return '$ai'";
      const fallbackC = ": '$ai'";
      const importLine =
          "import '../../services/agent_loop/system_speaker.dart'";
      for (final (name, src) in [('desktop_chat_panel', panel), ('mobile_chat_three_tier', mobile)]) {
        expect(src.contains(fallbackA), isFalse,
            reason: '$name 不得有 ?? 無身分 fallback');
        expect(src.contains(fallbackB), isFalse,
            reason: '$name 不得 return 無身分 fallback');
        expect(src.contains(fallbackC), isFalse,
            reason: '$name 不得以無身分字串為顯示名');
        expect(src.contains('resolveSpeakerName('), isTrue,
            reason: '$name 署名必須走 system_speaker.resolveSpeakerName（資料層）');
        expect(src.contains(importLine), isTrue,
            reason: '$name 必須 import system_speaker');
      }
      // 桌面兩站（1632/1812 原址）都在
      expect('resolveSpeakerName('.allMatches(panel).length, greaterThanOrEqualTo(2),
          reason: 'desktop_chat_panel 兩個泡泡站都必須走資料層查名');
    });

    test('system_speaker 本體：終端 fallback 永不回無身分字串', () {
      final src = File('lib/services/agent_loop/system_speaker.dart').readAsStringSync();
      // 抽出可執行碼（去註解）後不得有該字面（單引號或雙引號包夾皆算）
      final code = src.replaceAll(RegExp(r'//[^\n]*'), '');
      const ai = "AI";
      expect(code.contains("'$ai'"), isFalse,
          reason: 'system_speaker.dart 可執行碼不得出現無身分字面（單引號）');
      expect(code.contains('"$ai"'), isFalse,
          reason: 'system_speaker.dart 可執行碼不得出現無身分字面（雙引號）');
    });

    test('⚠️ 誠實邊界：重發路徑「行為」未測（只鎖 source 契約）', () {
      // _watchdogBite 需 path_provider（BudgetLedger/ConversationStore）、
      // CompanionStore、AgentLoop、ApiService 全家桶；chat_controller_test
      // fixture 不含這條鏈。source 守衛抓不到「delayed 被 if(false) 短路」
      // 類 mutant（dart-source-consistency-guard skill 明載）。
      // 行為驗證留給活體：下次看門狗咬合時對帳 conversations.json——
      // 重發 user 訊息之後必須跟著 ledger 新 LLM 條目（10:51 病例＝零條目）。
      expect(true, isTrue);
    });
  });
}
