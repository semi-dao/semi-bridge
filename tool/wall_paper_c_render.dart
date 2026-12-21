// 渲染驗證 harness（僅本機跑、不進 CI）：
// 真實渲染 1920x840 的 NewspaperWall（塞入 C 工單三卡）→ PNG。
// 用法：flutter test --update-goldens tool/wall_paper_c_render.dart
// 之後 tool/goldens_wall_c/wall_paper_c_cards.png 即真實渲染產物。
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/wall_paper/clock_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/door_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/mini_lists_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/newspaper_wall.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_data.dart';

/// 把 repo 內打包字體註冊成主題 fallback 家族名，供 golden 渲染 CJK。
/// widget-test 環境無 macOS 系統字，直接渲染會 tofu；用 Noto Sans TC 頂 sans，
/// Caveat 頂 serif 家族名（repo 無 CJK serif 資產，誠實列差異）。
Future<void> _registerTestFonts() async {
  Future<void> load(String asset, String family) async {
    final data = await File(asset).readAsBytes();
    final bytes = Future<ByteData>.value(
        ByteData.view(Uint8List.fromList(data).buffer));
    final loader = FontLoader(family)..addFont(bytes);
    await loader.load();
  }

  await load('assets/fonts/NotoSansTC-Regular.ttf', 'PingFang TC');
  await load('assets/fonts/NotoSansTC-Medium.ttf', 'Microsoft JhengHei');
  await load('assets/fonts/NotoSansTC-Regular.ttf', 'Songti TC');
  await load('assets/fonts/NotoSansTC-Regular.ttf', 'Noto Serif CJK TC');
  await load('assets/fonts/NotoSansTC-Regular.ttf', 'PMingLiU');
  await load('assets/fonts/NotoSansTC-Regular.ttf', 'Noto Sans CJK TC');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(_registerTestFonts);

  testWidgets('render wall with C cards to PNG', (tester) async {
    tester.view.physicalSize = const Size(1920, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFF02070A),
        body: Center(
          child: RepaintBoundary(
            child: NewspaperWall(
              date: DateTime(2026, 12, 9),
              door: const DoorCard(
                slot: DoorSlot(
                  planName: '竹構造模型・屋架試作 A-03',
                  actionSentence: '讓一座竹亭，先站進風裡。',
                  todoTop2: ['標案圖說下午送審', 'VR 場景只留入口與光'],
                  drawingIndex: 3,
                  drawingTotal: 5,
                ),
              ),
              clock: ClockCard(
                slot: const ClockSlot(
                  countdownDays: 6,
                  countdownLabel: '竹構送審',
                  timedTodoTime: '19:30',
                  timedTodoLabel: '寄圖',
                ),
                nowOverride: DateTime(2026, 12, 9, 18, 40),
              ),
              mini: const MiniListsCard(
                slot: MiniSlot(
                  dreamTitles: ['海邊的紅色電梯', '回到舊教室'],
                  quietTitles: ['洗澡後十分鐘', '廟口無人午後'],
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull, reason: '零佈局例外');

    await expectLater(
      find.byType(RepaintBoundary).first,
      matchesGoldenFile('goldens_wall_c/wall_paper_c_cards.png'),
    );
  }, timeout: const Timeout(Duration(minutes: 3)));
}
