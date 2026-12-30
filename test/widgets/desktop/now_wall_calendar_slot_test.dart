// [Blue 12-29 令·合併] 03 鐘擺整欄＝行事曆；04 心腦＝單殼全高
// （夢境列表＋安靜時刻為主體，深談卡退役；mini 槽不再另開殼）。
// 結構斷言：行事曆對齊帶1頂、吃滿帶1高；mind 殼吃滿帶2；mini 參數不渲染。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/wall_paper/newspaper_wall.dart';

Widget _slot(String tag) => SizedBox(key: ValueKey(tag), child: Text(tag));

void main() {
  testWidgets('帶1 右欄＝行事曆整欄；帶2 mind 單殼吃滿、mini 不渲染', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NewspaperWall(
          hero: _slot('hero'),
          door: _slot('door'),
          clock: _slot('calendar'),
          mini: _slot('mini'), // 退役槽：仍可傳，但不得渲染
          mind: _slot('mind'),
          soul: _slot('soul'),
          bridge: _slot('bridge'),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100)); // 呼吸動畫→固定步進

    final cal = tester.getRect(find.byKey(const ValueKey('calendar')));
    final mind = tester.getRect(find.byKey(const ValueKey('mind')));
    final soul = tester.getRect(find.byKey(const ValueKey('soul')));
    final door = tester.getRect(find.byKey(const ValueKey('door')));
    final bridge = tester.getRect(find.byKey(const ValueKey('bridge')));

    // mini 槽退役：不得出現在牆上
    expect(find.byKey(const ValueKey('mini')), findsNothing,
        reason: 'mini 槽已併入 mind（Blue 12-29 合併令），不得另開殼');

    // 行事曆吃滿帶1右欄：頂對 door 頂、底＝door 底
    expect((cal.top - door.top).abs() < 2, isTrue, reason: '行事曆沒對齊帶1頂');
    expect((cal.bottom - door.bottom).abs() < 2, isTrue,
        reason: '行事曆沒吃滿帶1 底（cal=${cal.bottom} door=${door.bottom}）');

    // mind 殼吃滿帶2：與 soul 同頂同底、底貼帶3 上方 gap
    expect((mind.top - soul.top).abs() < 2, isTrue, reason: 'mind 沒對齊帶2 頂');
    expect((mind.bottom - soul.bottom).abs() < 2, isTrue, reason: 'mind 沒吃滿帶2 底');
    expect(mind.bottom, lessThan(bridge.top), reason: 'mind 不得壓到帶3');
  });
}
