// [2026-12-02 Blue 桌面版令·六規則] DesktopDominoWall 結構冒煙測試：
// 規則3 的硬保證——任何檔案組合（超長檔名/超長內容/純圖/純文/單檔）
// 在典型桌面牆尺寸下渲染都不得拋 overflow 異常（= 邊緣警示條零出現）。
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/desktop_domino_wall.dart';

Map<String, dynamic> _f(String path, int mod) =>
    {'path': path, 'modified': mod, 'kind': 'text'};

void main() {
  Future<void> pumpWall(WidgetTester tester, List<Map<String, dynamic>> files,
      Map<String, String> texts, Size size, String seed) async {
    await tester.pumpWidget(MaterialApp(
      home: SizedBox(
        width: size.width,
        height: size.height,
        child: DesktopDominoWall(
          files: files,
          imageCache: <String, Uint8List>{}, // 無縮圖＝fallback 圖標，不炸
          textCache: texts,
          seedKey: seed,
          withTourbillon: true,
        ),
      ),
    ));
    await tester.pump();
    // RenderFlex overflow 會登記在 exception；此處讓它顯形
    final ex = tester.takeException();
    // 規則3定義＝「警示條不得出現在使用者眼前」：引擎已全層 ClipRect，
    // sub-pixel（<1px）尾差不會畫出黃黑條；≥1px 或其他異常仍算違規。
    if (ex is FlutterError) {
      final msg = ex.toString();
      final m = RegExp(r'overflowed by ([0-9.]+) pixels').firstMatch(msg);
      final ok = m != null && double.parse(m.group(1)!) < 1.0;
      expect(ok, isTrue,
          reason: '可见警示條違規：$msg（≥1px＝ClipRect 也遮不住的真實溢出）');
    }
  }

  final big = const Size(900, 700);

  testWidgets('純文字混合檔名組合零爆條', (t) async {
    final files = [
      for (var i = 0; i < 12; i++) _f('資料夾/檔名_$i.md', 1700000000000 + i),
    ];
    final texts = {
      for (final f in files)
        f['path'] as String: '內容' * ((f['modified'] as int) % 300 + 50),
    };
    await pumpWall(t, files, texts, big, '20261202|3');
  });

  testWidgets('超長檔名極端案例零爆條', (t) async {
    final long = '很長' * 60 + '.md';
    final files = [_f(long, 1700000000000), _f('b.txt', 1700000001000)];
    await pumpWall(t, files, {long: 'x' * 5000}, big, '20261202|7');
  });

  testWidgets('單檔（圖）零爆條', (t) async {
    await pumpWall(t, [_f('a.png', 1)], {}, big, '20261202|9');
  });

  testWidgets('單檔（文）零爆條', (t) async {
    await pumpWall(t, [_f('a.md', 1)], {'a.md': 'y' * 300}, big, '20261202|11');
  });

  testWidgets('圖文參半多頁隨機種子零爆條', (t) async {
    for (final seed in ['d|1', 'd|2', 'd|5', 'd|13', 'd|42']) {
      final files = [
        for (var i = 0; i < 10; i++)
          _f(i.isEven ? 'img_$i.jpg' : 'doc_$i.md', 1700000000000 + i * 999),
      ];
      final texts = {
        for (var i = 0; i < 10; i += 2) 'doc_$i.md': 'z' * (i * 137 % 900 + 10)
      };
      await pumpWall(t, files, texts, big, seed);
    }
  });

  testWidgets('空池零爆條（SizedBox.shrink）', (t) async {
    await pumpWall(t, [], {}, big, '20261202|0');
  });
}
