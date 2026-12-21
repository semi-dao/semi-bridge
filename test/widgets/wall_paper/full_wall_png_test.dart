// 整合視覺驗收：七卡裝進外殼渲染整面牆（1920×900 裝機尺寸）。
// 產出 full_wall_null.png（D1 全降級＝盲選圖基準）＋full_wall_data.png（假資料）。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/wall_paper/newspaper_wall.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/hero_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/door_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/clock_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/mini_lists_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/mind_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/soul_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/bridge_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_data.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_theme.dart';

const outDir = '/tmp/wall_paper_d';
final _key = GlobalKey();

Future<void> _shoot(
    WidgetTester tester, WallPaperData data, String name) async {
  tester.view.physicalSize = const Size(1920, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: WallPaperTheme.serifFamilyFallback.first),
      home: RepaintBoundary(
        key: _key,
        child: Scaffold(
          backgroundColor: const Color(0xFF0B0F14),
          body: NewspaperWall(
            date: DateTime(2026, 12, 9),
            data: data,
            hero: HeroCard(slot: data.hero, date: DateTime(2026, 12, 9)),
            door: DoorCard(slot: data.door),
            clock: ClockCard(slot: data.clock),
            mini: MiniListsCard(slot: data.mini),
            mind: MindCard(data: data.mind),
            soul: SoulCard(data: data.soul),
            bridge: BridgeCard(data: data.bridge),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    final boundary =
        _key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.0);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$outDir/$name').writeAsBytesSync(bytes!.buffer.asUint8List());
    debugPrint('saved $outDir/$name');
  });
}

void main() {
  Directory(outDir).createSync(recursive: true);

  testWidgets('整面牆 全降級（D1 程序化）', (tester) async {
    await _shoot(tester, WallPaperData.empty(), 'full_wall_null.png');
  });

  testWidgets('整面牆 假資料填充', (tester) async {
    await _shoot(
      tester,
      WallPaperData(
        hero: const HeroSlot(
          kicker: '農場日記・下',
          title: '稻稈倒伏的方向，跟風同歲',
          bodyLines: [
            '上午巡了一圈東區，水位比昨天降了半指。',
            '稻稈倒伏的方向，跟風同歲。',
            '竹籬新編的一段撐住了夕陽。',
          ],
          diaryWordCount: 812,
          place: '員山',
          pageCount: 3,
          captionLine1: '農場，07:12',
          captionLine2: '晨光・1/250',
          igDraftFirstLine: '倒伏不是失敗，是風寫給田的筆記。',
        ),
        door: const DoorSlot(
          planName: '溫室北拱上樑',
          actionSentence: '週五前把斜撐全部定位',
          todoTop2: ['斜撐螺栓補齊', '備料盤點'],
          drawingIndex: 3,
          drawingTotal: 8,
        ),
        clock: const ClockSlot(
          countdownDays: 12,
          countdownLabel: '竹構送審',
          timedTodoTime: '19:30',
          timedTodoLabel: '寄圖',
        ),
        mini: const MiniSlot(
          dreamTitles: ['拱下的光', '稻浪倒著走', '雨後竹節聲'],
          quietTitles: ['慢就是快', '水自己會找路', '留白給風'],
        ),
        mind: const MindSlot(
          caption: '深談 042・23:18',
          question: '如果不必立刻回答，你會先承認什麼？',
          answerLines: ['我會先承認：慢下來不是停下來。', '留白的地方，其實都在呼吸。'],
          meta: '專訪式問答／Q07',
        ),
        soul: const SoulSlot(
          caption: '夢境記錄・05:40',
          title: '拱下的光落在水面',
          bodyLines: ['拱是很寬的，光從縫裡排著隊進來。', '水面把每一道光都稱了一遍。'],
          morningReadingMeta: '晨讀筆記・「他的異象，何等的甘甜」',
        ),
        bridge: BridgeSlot(
          title: '畫格即證詞',
          bodyLines: ['黑白鉛筆把記憶壓成薄片。', '新入庫：鼠族、沙漠的後嗣'],
          meta: '書籤停在 137 頁・收藏 042',
          covers: const [
            BridgeCover(title: '鼠族', status: '讀畢'),
            BridgeCover(title: '沙漠的後嗣', status: '在讀'),
            BridgeCover(title: '山頭火詩選', status: '閒置'),
          ],
        ),
      ),
      'full_wall_data.png',
    );
  });
}
