// 工單D 視覺驗收：渲染三卡成真實 PNG（2560×1120 版面下的 A2 槽尺寸，
// ×0.5 取 1920 參考——直接以 1920 參考卡尺寸渲染）。
// 產出：/tmp/wall_paper_d/mind_card.png / soul_card.png / bridge_card.png
// 親眼與 /tmp/wall-pk/kimi_shot.png 對照後才准報完工（驗收鐵則）。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/wall_paper/bridge_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/mind_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/soul_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_data.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_theme.dart';

const outDir = '/tmp/wall_paper_d';
final _boundaryKey = GlobalKey();

Future<void> _capture(
  WidgetTester tester,
  Widget child,
  Size size,
  String filename,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: WallPaperTheme.serifFamilyFallback.first),
      home: Scaffold(
        backgroundColor: const Color(0xFF101418),
        body: Center(
          child: RepaintBoundary(
            key: _boundaryKey,
            child: SizedBox.fromSize(size: size, child: child),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 50));
    final boundary = _boundaryKey.currentContext!.findRenderObject()
        as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$outDir/$filename').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  Directory(outDir).createSync(recursive: true);

  // §C6/C7 槽位：1920 參考下 mind 458×224、soul 614×224、bridge 1084×145
  const mindSlot = MindSlot(
    caption: '深談 042・23:18',
    question: '如果不必立刻回答，你會先承認什麼？',
    answerLines: ['我說，也許不是害怕失敗，', '只是不願再替別人的期待趕路。'],
    meta: '專訪式問答／Q07',
  );
  const soulSlot = SoulSlot(
    caption: '夢境記錄・05:26',
    title: '夢裡，潮水把經文送回岸邊。',
    bodyLines: ['醒來只記得「不要害怕」。', '我坐到天亮，把那句話抄了三次。'],
    morningReadingMeta: '晨讀筆記・「你們要休息」',
  );
  const bridgeSlot = BridgeSlot(
    title: '把讀過的，留成下一條路。',
    bodyLines: ['讀完的那本，夾入三張屋架速寫。', '新入庫兩冊，一本關於植物染色。'],
    meta: '書籤停在 118 頁・收藏 036',
    covers: [
      BridgeCover(title: '構竹之道', status: '讀畢'),
      BridgeCover(title: '植物染圖錄', status: '新入庫'),
      BridgeCover(title: '海堤航照', status: '1978'),
    ],
  );

  testWidgets('PNG 落檔：mind 程序化窗景（458×224）', (tester) async {
    await _capture(
      tester,
      const MindCard(data: mindSlot),
      const Size(458, 224),
      'mind_card.png',
    );
    expect(File('$outDir/mind_card.png').existsSync(), isTrue);
  });

  testWidgets('PNG 落檔：soul 程序化月海（614×224）', (tester) async {
    await _capture(
      tester,
      const SoulCard(data: soulSlot),
      const Size(614, 224),
      'soul_card.png',
    );
    expect(File('$outDir/soul_card.png').existsSync(), isTrue);
  });

  testWidgets('PNG 落檔：bridge 層架（1084×145）', (tester) async {
    await _capture(
      tester,
      const BridgeCard(data: bridgeSlot),
      const Size(1084, 145),
      'bridge_card.png',
    );
    expect(File('$outDir/bridge_card.png').existsSync(), isTrue);
  });

  testWidgets('PNG 落檔：三卡降級版（null data）', (tester) async {
    await _capture(
      tester,
      const MindCard(),
      const Size(458, 224),
      'mind_card_null.png',
    );
    await _capture(tester, const SoulCard(), const Size(614, 224),
        'soul_card_null.png');
    await _capture(tester, const BridgeCard(), const Size(1084, 145),
        'bridge_card_null.png');
    expect(File('$outDir/mind_card_null.png').existsSync(), isTrue);
    expect(File('$outDir/soul_card_null.png').existsSync(), isTrue);
    expect(File('$outDir/bridge_card_null.png').existsSync(), isTrue);
  });
}
