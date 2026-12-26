// [語音打字鈕分離 2026-12-21 Blue 拍板] 快速鍵設定彈窗＋熱鍵聽寫測試
//
// 覆蓋：
// 1. 彈窗「請按一個鍵」→ 模擬按鍵 → 顯示鍵名 → 自動完成並關閉（一鍵到位）
// 2. 含修飾鍵組合（⌃⇧D）顯示鍵名
// 3. 已設定態：顯示目前鍵名＋清除連結→清除後 isSet=false
// 4. 熱鍵 toggle 語意：按一次 start、再按 stop
// 5. 互斥：全雙工活躍時按熱鍵→不啟動 start
// 6. yieldToFullDuplex：聽寫中全雙工啟動→聽寫無條件讓位停止
import 'package:bridge_app/services/voice/voice_typing_hotkey.dart';
import 'package:bridge_app/theme/bridge_design_system.dart';
import 'package:bridge_app/theme/tier_registry.dart';
import 'package:bridge_app/theme/tier_style.dart';
import 'package:bridge_app/widgets/voice/voice_typing_button.dart';
import '../mobile/test_manifest_string.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    VoiceTypingHotkey.registerOverride = (_) async => true;
    VoiceTypingHotkey.unregisterOverride = (_) async => true;
    VoiceTypingHotkey.instance.clearHotkey();
  });

  tearDown(() {
    VoiceTypingHotkey.registerOverride = null;
    VoiceTypingHotkey.unregisterOverride = null;
    VoiceTypingHotkey.notice = null;
  });

  Widget wrap(Widget child) => MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          extensions: [
            BridgeDSColors.dark,
            TierTheme.fromManifest(
              TierRegistry.fromManifestString(TestManifestString.bridgeDefault),
            ),
          ],
        ),
        home: Scaffold(body: child),
      );

  group('快速鍵設定彈窗', () {
    testWidgets('未設定：顯示「請按一個鍵」', (tester) async {
      await tester.pumpWidget(wrap(const VoiceTypingButton()));
      await tester.pumpAndSettle();
      expect(find.byType(VoiceTypingButton), findsOneWidget);
      // 未設定＝無鍵名角標
      expect(find.textContaining('F2'), findsNothing);

      await tester.tap(find.byIcon(Icons.keyboard_voice_rounded));
      await tester.pumpAndSettle();
      expect(find.text('請按一個鍵'), findsOneWidget);
    });

    testWidgets('按一個鍵（F2）→ 顯示鍵名 → 完成並關閉', (tester) async {
      await tester.pumpWidget(wrap(const VoiceTypingButton()));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.keyboard_voice_rounded));
      await tester.pumpAndSettle();

      // 模擬按下 F2（比照既有慣例走 HardwareKeyboard.instance）
      HardwareKeyboard.instance.handleKeyEvent(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.f2,
          logicalKey: LogicalKeyboardKey.f2,
          timeStamp: Duration(milliseconds: 1),
        ),
      );
      await tester.pump(); // 顯示「已設定 F2」
      expect(find.text('已設定'), findsOneWidget);
      // 彈窗關閉後，按鈕 tiny 角標才單獨顯示 F2（彈窗开着時角標＋chip 兩處都合法）
      await tester.pumpAndSettle(); // 自動關閉
      expect(VoiceTypingHotkey.instance.isSet, isTrue);
      expect(VoiceTypingHotkey.instance.label, 'F2');
      expect(find.byType(VoiceTypingHotkeyDialog), findsNothing);
      expect(find.text('F2'), findsOneWidget); // 實綠態 tiny 角標
    });

    testWidgets('含修飾鍵組合（⌃⇧D）→ 鍵名含符號', (tester) async {
      await tester.pumpWidget(wrap(const VoiceTypingButton()));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.keyboard_voice_rounded));
      await tester.pumpAndSettle();

      // 按住 ctrl+shift 再按 D
      HardwareKeyboard.instance.handleKeyEvent(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.controlLeft,
          logicalKey: LogicalKeyboardKey.controlLeft,
          timeStamp: Duration(milliseconds: 1),
        ),
      );
      HardwareKeyboard.instance.handleKeyEvent(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.shiftLeft,
          logicalKey: LogicalKeyboardKey.shiftLeft,
          timeStamp: Duration(milliseconds: 2),
        ),
      );
      HardwareKeyboard.instance.handleKeyEvent(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyD,
          logicalKey: LogicalKeyboardKey.keyD,
          timeStamp: Duration(milliseconds: 3),
        ),
      );
      await tester.pumpAndSettle();
      expect(VoiceTypingHotkey.instance.isSet, isTrue);
      expect(VoiceTypingHotkey.instance.label, contains('D'));
      expect(VoiceTypingHotkey.instance.label, contains('⌃'));
      expect(VoiceTypingHotkey.instance.label, contains('⇧'));
    });

    testWidgets('已設定：顯示鍵名＋清除連結→清除後 isSet=false', (tester) async {
      await VoiceTypingHotkey.instance
          .setHotkey(LogicalKeyboardKey.f7, const []);
      await tester.pumpWidget(wrap(const VoiceTypingButton()));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.keyboard_voice_rounded));
      await tester.pumpAndSettle();

      expect(find.text('目前快速鍵'), findsOneWidget);
      expect(find.text('按新鍵可直接覆蓋'), findsOneWidget);
      expect(find.text('清除'), findsOneWidget);

      await tester.tap(find.text('清除'));
      await tester.pumpAndSettle();
      expect(VoiceTypingHotkey.instance.isSet, isFalse);
      expect(find.byType(VoiceTypingHotkeyDialog), findsNothing);
    });

    testWidgets('只按修飾鍵不完成設定（等一般鍵）', (tester) async {
      await tester.pumpWidget(wrap(const VoiceTypingButton()));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.keyboard_voice_rounded));
      await tester.pumpAndSettle();

      HardwareKeyboard.instance.handleKeyEvent(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.shiftLeft,
          logicalKey: LogicalKeyboardKey.shiftLeft,
          timeStamp: Duration(milliseconds: 1),
        ),
      );
      await tester.pump();
      // 還在等待態（未設定、彈窗未關）
      expect(VoiceTypingHotkey.instance.isSet, isFalse);
      expect(find.text('請按一個鍵'), findsOneWidget);
    });
  });

  group('熱鍵按住語意與互斥（12-22 改 hold-to-talk，比照 VoiceKey）', () {
    test('按下 start、放開 stop', () async {
      var starts = 0;
      var stops = 0;
      VoiceTypingHotkey.instance.bindPage(
        start: () async => starts++,
        stop: () async => stops++,
        duplexActive: () => false,
      );
      await VoiceTypingHotkey.instance.onHotkeyPressed();
      expect(starts, 1);
      expect(VoiceTypingHotkey.instance.isDictating, isTrue);
      // 按住期間 auto-repeat 重複按下＝冪等不重啟
      await VoiceTypingHotkey.instance.onHotkeyPressed();
      expect(starts, 1);
      await VoiceTypingHotkey.instance.onHotkeyReleased();
      expect(stops, 1);
      expect(VoiceTypingHotkey.instance.isDictating, isFalse);
      // 沒在聽寫時放開＝no-op
      await VoiceTypingHotkey.instance.onHotkeyReleased();
      expect(stops, 1);
    });

    test('全雙工活躍時按熱鍵→不啟動，走通知', () async {
      var starts = 0;
      final notices = <String>[];
      VoiceTypingHotkey.notice = notices.add;
      VoiceTypingHotkey.instance.bindPage(
        start: () async => starts++,
        stop: () async {},
        duplexActive: () => true,
      );
      await VoiceTypingHotkey.instance.onHotkeyPressed();
      expect(starts, 0);
      expect(notices.length, 1);
      expect(notices.first, contains('全雙工'));
    });

    test('yieldToFullDuplex：聽寫中全雙工啟動→讓位停止', () async {
      var stops = 0;
      VoiceTypingHotkey.instance.bindPage(
        start: () async {},
        stop: () async => stops++,
        duplexActive: () => false,
      );
      await VoiceTypingHotkey.instance.onHotkeyPressed();
      expect(VoiceTypingHotkey.instance.isDictating, isTrue);
      VoiceTypingHotkey.instance.yieldToFullDuplex();
      await Future<void>.delayed(Duration.zero);
      expect(stops, 1);
      expect(VoiceTypingHotkey.instance.isDictating, isFalse);
    });

    test('unbindPage 只除自己', () async {
      var starts = 0;
      late Future<void> Function() myStart;
      myStart = () async => starts++;
      VoiceTypingHotkey.instance.bindPage(
        start: myStart,
        stop: () async {},
        duplexActive: () => false,
      );
      VoiceTypingHotkey.instance.unbindPage(start: myStart, stop: () async {});
      // stop 用不同 closure，但 start 已除→page 視為未綁
      await VoiceTypingHotkey.instance.onHotkeyPressed();
      expect(starts, 0);
    });
  });

  group('持久化與重掛', () {
    test('setHotkey 存檔＋restore 重掛', () async {
      SharedPreferences.setMockInitialValues({});
      await VoiceTypingHotkey.instance
          .setHotkey(LogicalKeyboardKey.f2, const [HotKeyModifier.alt]);
      expect(VoiceTypingHotkey.instance.label, '⌥F2');
      // 模擬重開程序：clearHotkey（async，須 await：除名＋刪檔＋清記憶體態）
      await VoiceTypingHotkey.instance.clearHotkey();
      expect(VoiceTypingHotkey.instance.isSet, isFalse);
      await VoiceTypingHotkey.instance.restore();
      expect(VoiceTypingHotkey.instance.isSet, isFalse);
      // 重現「有存檔」情境：直接寫 prefs 再 restore（比照真實冷啟動）
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('voice_typing_hotkey_key', LogicalKeyboardKey.f2.keyId);
      await prefs.setStringList(
          'voice_typing_hotkey_mods', [HotKeyModifier.alt.index.toString()]);
      await VoiceTypingHotkey.instance.restore();
      expect(VoiceTypingHotkey.instance.isSet, isTrue);
      expect(VoiceTypingHotkey.instance.label, '⌥F2');
    });
  });
}
