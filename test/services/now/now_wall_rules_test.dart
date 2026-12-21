// [2026-12-02 Blue 自然語言排版框架] NowWallRules 單元鎖：
// ①未知鍵忽略 ②越界值 clamp（agent 寫錯不白屏）③上下限顛倒自愈對調
// ④layoutMode 只認 cell/shelf ⑤revert 回上一版
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/now/now_wall_rules.dart';

void main() {
  setUp(() => NowWallRules.instance
      .applyJson(NowWallRules.defaults, notify: false));

  test('未知鍵忽略不动', () {
    NowWallRules.instance.applyJson({'hacked': true, 'gapPx': 30});
    expect(NowWallRules.instance.gapPx, 24); // clamp 上限
  });

  test('越界負值 clamp 到下界', () {
    NowWallRules.instance.applyJson({
      'bigImageWidthMin': -5, 'bigImageWidthMax': 99,
      'smallImageCount': -3, 'maxTitleBarsPerStack': 999,
    });
    final r = NowWallRules.instance;
    expect(r.bigImageWidthMin, 0.30);
    expect(r.bigImageWidthMax, 0.85);
    expect(r.smallImageCount, 0);
    expect(r.maxTitleBarsPerStack, 12);
  });

  test('上下限顛倒自動對調（自愈不紅字）', () {
    NowWallRules.instance
        .applyJson({'bigImageWidthMin': 0.70, 'bigImageWidthMax': 0.40});
    final r = NowWallRules.instance;
    expect(r.bigImageWidthMin, lessThan(r.bigImageWidthMax));
  });

  test('layoutMode 只認 cell/shelf/bubble，其他值忽略', () {
    NowWallRules.instance.applyJson({'layoutMode': 'chaos'});
    expect(NowWallRules.instance.layoutMode, 'bubble'); // 預設基線
    NowWallRules.instance.applyJson({'layoutMode': 'shelf'});
    expect(NowWallRules.instance.layoutMode, 'shelf');
    NowWallRules.instance.applyJson({'layoutMode': 'bubble'});
    expect(NowWallRules.instance.layoutMode, 'bubble');
  });

  test('非數字字串忽略（tryParse fail-open）', () {
    NowWallRules.instance.applyJson({'gapPx': '很大', 'smallImageCount': '很多'});
    expect(NowWallRules.instance.gapPx, 8);
    expect(NowWallRules.instance.smallImageCount, 2);
  });
}
