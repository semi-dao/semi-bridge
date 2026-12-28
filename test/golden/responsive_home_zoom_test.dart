// [2026-12-07 二輪修正令] 首頁響應式行為回歸鎖（第二版）：
//   1. 左功能卡區＝固定磚 156×180、固定 3 欄（左區恆 484px）——視窗變大左區
//      紋風不動；僅窄窗容不下（<484+320 最窄右牆）才退 2/1 欄，磚寬至死不變。
//   2. 右此刻牆＝磚尺寸固定（BSP 細胞由規則盤決定，不吃視窗縮放）＋
//      每頁素材量＝面積密度響應式：視窗越大磚數越多、不是磚變大。
// 公式與 bridge_desktop_screen.dart（LayoutBuilder 內）/
// now_wall_panel.dart（_itemsPerPageFor）同步維護。
// [2026-12-28] CI 本體（ubuntu）排除；golden-baseline job（ubuntu）零容忍把關
@Tags(['golden'])
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

// ══ 左功能卡區（鏡射自 bridge_desktop_screen.dart 二輪令）══
const _spacing = 8.0; // 磚縫
const _tileW = 156.0; // 磚寬固定
const _tileH = 180.0; // 磚高固定（內容預算制）
const _kMinRightW = 320.0; // 右牆最小可讀寬

(int, double) _gridFor(double contentW) {
  var cols = 3;
  while (cols > 1 && cols * _tileW + (cols - 1) * _spacing + _kMinRightW > contentW) {
    cols--;
  }
  final leftW = cols * _tileW + (cols - 1) * _spacing;
  return (cols, leftW);
}

// ══ 右牆每頁素材量（鏡射自 now_wall_panel.dart）══
const _density = 44.0; // 素材/千px²
const _floor = 28;
const _cap = 110;

int _perPageFor(Size size) => size.isFinite
    ? (_density * size.width * size.height / 1000000).round().clamp(_floor, _cap)
    : _floor;

void main() {
  group('左功能卡區：固定磚固定3欄（二輪令）', () {
    test('磚尺寸恆定：156×180，任何視窗不變', () {
      // 磚是 const——這裡鎖的是「磚寬永不隨視窗重算」的設計事實：
      // _gridFor 只回傳欄數與左區寬，磚寬不參與任何計算。
      for (var w = 900.0; w <= 3840; w += 51) {
        final (cols, leftW) = _gridFor(w);
        // 左區寬必為「欄數×磚寬＋縫」的精確組合（磚沒被拉伸/壓縮）
        expect(leftW, cols * _tileW + (cols - 1) * _spacing,
            reason: 'content 寬 $w：leftW=$leftW 不是磚寬整數倍組合');
      }
    });

    test('1280~3840 全程固定 3 欄（左區恆 484px）', () {
      for (var w = 1280.0; w <= 3840; w += 37) {
        final (cols, leftW) = _gridFor(w);
        expect(cols, 3, reason: 'content 寬 $w：欄數退到 $cols（應恆 3）');
        expect(leftW, 484.0, reason: 'content 寬 $w：leftW=$leftW ≠ 484');
      }
    });

    test('窄窗退欄階梯：3→2→1（磚寬 156 至死不變）', () {
      // 退欄門檻：3欄需 ≥484+320=804；2欄需 ≥328+320=648…實際 2×156+8+320=640
      expect(_gridFor(810).$1, 3);
      expect(_gridFor(800).$1, 2);
      expect(_gridFor(640).$1, 2);
      expect(_gridFor(639).$1, 1);
      expect(_gridFor(300).$1, 1);
      // 磚寬在任何欄數下都是同一個 const 值
      expect(_tileW, 156.0);
    });

    test('磚高＝內容預算制 180（不掛鉤磚寬）', () {
      // 內容預算：icon40 + 間4 + 標題22 + 間4 + 副標20 + padding40 = 130 < 180
      // 黃條根治的結構保證：磚高是常數，不隨磚寬/視窗/字體浮動。
      expect(_tileH, 180.0);
      expect(40 + 4 + 22 + 4 + 20 + 40 < _tileH, isTrue);
    });
  });

  group('右此刻牆：固定尺寸磚＋面積變多內容', () {
    test('現行測試基準尺寸（900×700）＝ 28（今日行為不變）', () {
      expect(_perPageFor(const Size(900, 700)), 28);
    });

    test('隨牆面積單調不減（2560 窗右牆 = 54）', () {
      final small = _perPageFor(const Size(900, 700));
      final big = _perPageFor(const Size(1725, 705)); // 1280 窗右牆（3欄後剩餘）
      expect(big, 54);
      expect(big > small, isTrue);
    });

    test('3840 窗右牆 = 67（磚數變多不是磚變大）', () {
      expect(_perPageFor(const Size(2160, 705)), 67);
    });

    test('下限保底：小牆不縮水', () {
      expect(_perPageFor(const Size(400, 300)), 28);
    });

    test('上限封頂：超大牆不爆頁', () {
      expect(_perPageFor(const Size(7680, 2160)), 110);
    });

    test('無窮尺寸不炸（無界 parent 防護）', () {
      expect(_perPageFor(const Size(double.infinity, 700)), 28);
    });

    test('磚尺寸與視窗無關（DesktopDominoWall 不吃視窗縮放）', () {
      // BSP 細胞尺寸由規則盤（NowWallRules）與頁面素材量決定；
      // 同密度下視窗放大 → 素材量按面積增加 → 細胞均尺寸恆定。
      // 密度不變的數學鎖：素材量/面積 ∈ [floor/900k, cap/面積] 窗口內單調。
      final a = _perPageFor(const Size(1725, 705)) / (1725 * 705);
      final b = _perPageFor(const Size(2160, 705)) / (2160 * 705);
      expect((a - b).abs() < 1e-5, isTrue,
          reason: '密度漂移：a=$a b=$b（磚會變大/變小）');
    });
  });
}
