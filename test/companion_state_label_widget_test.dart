// [夥伴七狀態詞表 2026-12-22] widget 層回歸鎖：七態各自顯示正確 label＋token 色
//
// 搭配 companion_state_lexicon_test.dart（純對映層）——本測鎖「顯示面」：
// store setStage → companionStateFor → companionStateVisual → label 文字正確、
// 顏色全部來自 BridgeDSColors token（禁硬編碼色）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/companion_state_lexicon.dart';
import 'package:bridge_app/services/conversation_activity_store.dart';
import 'package:bridge_app/theme/bridge_design_system.dart';
import 'package:bridge_app/theme/tier_style.dart';

late ThemeData _hostTheme;

Widget _wrap(Widget child) {
  return MaterialApp(
    theme: _hostTheme,
    home: Scaffold(body: child),
  );
}

void main() {
  late ConversationActivityStore store;
  final ctrl = Object();

  setUpAll(() async {
    // TierStyle.of() 要求 TierTheme 已註冊（比照 brain_reflection_panel_test 先例）
    final tierTheme = await loadDefaultTierTheme();
    _hostTheme = ThemeData.dark()
        .copyWith(extensions: [tierTheme, BridgeDSColors.dark]);
  });

  setUp(() {
    store = ConversationActivityStore.instance;
    store.clearAllForTest();
  });

  Future<void> pumpStage(WidgetTester tester, String? stage) async {
    store.start('w-1', ctrl);
    store.setStage('w-1', stage);
    await tester.pumpWidget(_wrap(
      Builder(
        builder: (context) {
          final st = companionStateFor('w-1', store: store) ??
              CompanionState.working;
          final visual =
              companionStateVisual(context, st, rawStage: stage);
          return CompanionStateLabel(visual: visual);
        },
      ),
    ));
  }

  testWidgets('七態各自顯示正確 label（stage → 顯示文字）', (tester) async {
    final cases = <String?, String>{
      'thinking': '思考中',
      'tool_start': '執行中',
      'tool_done': '執行中',
      'paused': '暫停中',
      'waiting': '等待你',
      'timeout': '出錯了',
      'error': '出錯了',
      null: '執行中', // 運行中但 stage 未明＝保守 working（燈不滅）
    };
    for (final entry in cases.entries) {
      await pumpStage(tester, entry.key);
      expect(find.text(entry.value), findsOneWidget,
          reason: 'stage=${entry.key} 應顯示「${entry.value}」');
      store.finish('w-1', owner: ctrl);
    }
  });

  testWidgets('idle 態（無活動）顯示閒置＋textMuted token 色', (tester) async {
    await tester.pumpWidget(_wrap(
      Builder(
        builder: (context) {
          final st = companionStateFor('nobody', store: store)!;
          expect(st, CompanionState.idle);
          final visual = companionStateVisual(context, st);
          expect(visual.color, BridgeDSColors.of(context).textMuted,
              reason: '顏色必須走 token，禁硬編碼');
          return CompanionStateLabel(visual: visual);
        },
      ),
    ));
    expect(find.text('閒置'), findsOneWidget);
  });

  testWidgets('waiting 色走 accentPurple token、error 色走 accentRed token',
      (tester) async {
    await tester.pumpWidget(_wrap(
      Builder(
        builder: (context) {
          final w = companionStateVisual(context, CompanionState.waiting);
          final e = companionStateVisual(context, CompanionState.error);
          expect(w.color, BridgeDSColors.of(context).accentPurple);
          expect(e.color, BridgeDSColors.of(context).accentRed);
          return Row(children: [
            CompanionStateLabel(visual: w),
            CompanionStateLabel(visual: e),
          ]);
        },
      ),
    ));
    expect(find.text('等待你'), findsOneWidget);
    expect(find.text('出錯了'), findsOneWidget);
  });
}
