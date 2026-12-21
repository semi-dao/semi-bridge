// 「此刻牆」報紙化外殼（工單A）
// 結構真相源：《此刻牆重製-結構還原-Claude-20261209.md》§A1（板結構/masthead/footer）
// ＋ §C1（masthead 槽位）；kimi.html 原稿 CSS 一比一移植。
//
// 外殼只做三件事：
//   1. masthead：此刻牆 serif30＋AT THIS MOMENT muted／六詞導航（鐘擺、靈魂＝ember 點，
//      其餘 sage@.7）／右側日期「二〇二六・十二月九日　星期二」＋「第 NNN 期」
//   2. board：Row（左 42% hero 槽）＋右側三帶 Column（8:6:4）
//      帶1＝door(55%)｜clock+mini 直排(45%)；帶2＝mind(43%)｜soul(57%)；帶3＝bridge 橫貫
//   3. footer：編輯注＋「● 圖像將由你的生活補上」
//
// 七個槽位 widget 參數（hero/door/clock/mini/mind/soul/bridge）由工單B/C/D 塞卡；
// default＝D1 降級的素色佔位（不缺格、不空殼）。
//
// 鐵則：每檔 LayoutBuilder＋% 定位，禁寫死 px 座標。
import 'package:flutter/widgets.dart';

import '../../../theme/bridge_design_system.dart';
import '../../../theme/bridge_motion.dart';
import 'wall_paper_data.dart';
import 'wall_paper_theme.dart';

/// masthead 六詞導航（C1 順序＝卡片編號順序）。
const List<String> kWallNavWords = ['水流', '門', '鐘擺', '心腦', '靈魂', '橋'];

/// 創刊日（masthead 期數起算，施工規格工單A：自 2026-01-01）。
final DateTime kWallInauguralDate = DateTime(2026, 1, 1);

/// masthead 導航單詞（圓點＋詞）。
@immutable
class WallNavItem {
  const WallNavItem(this.word, this.dotColor);
  final String word;
  final Color dotColor;
}

/// 六詞導航列表：第 3（鐘擺）、5（靈魂）＝ember，其餘 sage@.7（A4）。
List<WallNavItem> wallNavItems() {
  final sageSoft = WallPaperTheme.sage.withValues(alpha: 0.7);
  return [
    WallNavItem('水流', sageSoft),
    WallNavItem('門', sageSoft),
    WallNavItem('鐘擺', WallPaperTheme.ember),
    WallNavItem('心腦', sageSoft),
    WallNavItem('靈魂', WallPaperTheme.ember),
    WallNavItem('橋', sageSoft),
  ];
}

// ---------------------------------------------------------------------------
// 純函數（測試鎖）：日期與期數（C1 派生槽位）
// ---------------------------------------------------------------------------

/// 國字數字表（年/月/日用）。
const List<String> _kChineseDigits = [
  '〇', '一', '二', '三', '四', '五', '六', '七', '八', '九'
];

/// 阿拉伯數字 → 國字（純函數；僅處理 0–9999）。
String wallChineseNumber(int n) {
  if (n < 0) return n.toString();
  if (n < 10) return _kChineseDigits[n];
  // 月份/日期範圍（10–99）：十位＋「十」＋個位
  final tens = n ~/ 10, ones = n % 10;
  if (n < 100) {
    final tensChar = tens == 1 ? '' : _kChineseDigits[tens];
    final onesChar = ones == 0 ? '' : _kChineseDigits[ones];
    return '$tensChar十$onesChar';
  }
  if (n < 10000) {
    final b = StringBuffer();
    for (final d in n.toString().split('')) {
      b.write(_kChineseDigits[int.parse(d)]);
    }
    return b.toString();
  }
  return n.toString();
}

/// 星期國字表（週一＝一）。
const List<String> _kWeekdayChinese = ['一', '二', '三', '四', '五', '六', '日'];

/// 國字星期（DateTime.weekday 1=一 … 7=日）。
String wallChineseWeekday(DateTime date) => _kWeekdayChinese[date.weekday - 1];

/// 國字日期行：C1 格式「二〇二六・十二月九日　星期二」。
/// （全形空格 U+3000 置於日期與星期之間——照原稿）
String wallChineseDateLine(DateTime date) {
  final y = wallChineseNumber(date.year);
  final m = wallChineseNumber(date.month);
  final d = wallChineseNumber(date.day);
  return '$y・$m月$d日　星期${wallChineseWeekday(date)}';
}

/// 期數：自創刊日（2026-01-01）起算天數，三位補零。
/// 語意＝「第 NNN 期」：當日為第 1 期（含當天）。
String wallIssueNumber(DateTime date, [DateTime? inaugural]) {
  final base = (inaugural ?? kWallInauguralDate);
  final a = DateTime(base.year, base.month, base.day);
  final b = DateTime(date.year, date.month, date.day);
  final days = b.difference(a).inDays + 1;
  final n = days < 1 ? 1 : days;
  return n.toString().padLeft(3, '0');
}

/// 期數行：C1 派生槽「{最近節氣}後 N 日・第 NNN 期」的第二段。
/// （節氣表不在工單A 範圍——外殼先出「第 NNN 期」；節氣由接線層補前綴。）
String wallIssueLine(DateTime date) => '第 ${wallIssueNumber(date)} 期';

// ---------------------------------------------------------------------------
// 外殼 widget
// ---------------------------------------------------------------------------

/// 「此刻牆」報紙化外殼。
///
/// [hero]/[door]/[clock]/[mini]/[mind]/[soul]/[bridge]＝七槽 widget 參數，
/// 由工單B/C/D 的卡片塞入；default＝D1 降級素色佔位（卡底＋邊框，不出內容）。
///
/// [data] 僅供外殼讀 masthead/footer 派生欄位（editorNote）；卡片讀自己的槽。
/// [date] 用於 masthead 日期/期數（測試注入固定日期；default＝now）。
class NewspaperWall extends StatefulWidget {
  const NewspaperWall({
    super.key,
    this.hero,
    this.door,
    this.clock,
    this.mini,
    this.mind,
    this.soul,
    this.bridge,
    this.data,
    this.date,
    this.onSlotTap,
  });

  final Widget? hero;
  final Widget? door;
  final Widget? clock;
  final Widget? mini;
  final Widget? mind;
  final Widget? soul;
  final Widget? bridge;
  final WallPaperData? data;
  final DateTime? date;

  /// 槽位點擊（開 reader 靜讀；接線層用，工單A 僅留參數）。
  final void Function(String slotKey)? onSlotTap;

  @override
  State<NewspaperWall> createState() => _NewspaperWallState();
}

class _NewspaperWallState extends State<NewspaperWall> {
  // [Blue 12-12 七刷令] 整牆底圖 hover 態（65% 深玻璃 → 90% 加深）。
  bool _wallHovering = false;

  // 原構造參數轉發（build 本體零改動）。
  Widget? get hero => widget.hero;
  Widget? get door => widget.door;
  Widget? get clock => widget.clock;
  Widget? get mini => widget.mini;
  Widget? get mind => widget.mind;
  Widget? get soul => widget.soul;
  Widget? get bridge => widget.bridge;
  WallPaperData? get data => widget.data;
  DateTime? get date => widget.date;
  void Function(String slotKey)? get onSlotTap => widget.onSlotTap;

  @override
  Widget build(BuildContext context) {
    final d = date ?? DateTime.now();
    final ds = BridgeDSColors.of(context);
    return MouseRegion(
      // [Blue 12-12 七刷令] 此刻牆整面底圖＝跟小卡同款深玻璃（65%），
      // 滑鼠移入牆範圍→90% 加深（與小卡/磚塊同款動作）。
      onEnter: (_) => setState(() => _wallHovering = true),
      onExit: (_) => setState(() => _wallHovering = false),
      child: AnimatedContainer(
      duration: BridgeDS.durationFast,
      curve: Curves.easeOut,
      // B0 wall 底：原 135° 三色標（實色）→ 深玻璃單一色（12-12 七刷令）
      decoration: BoxDecoration(
        color: _wallHovering
            ? const Color(0xE606070F) // 夜色 06070F · 90%
            : ds.surfaceGlassDeep, // 65%（頂欄按鈕單一真相源）
        border: Border.all(width: 1, color: WallPaperTheme.wallBorder),
      ),
      child: Padding(
        // CSS border-box：1px 外框吃掉內部空間（文檔算式 840−2−…=696）
        padding: const EdgeInsets.all(1),
        child: Stack(
          children: [
            const _WallGlows(),
            Padding(
              padding: WallPaperTheme.wallPadding,
              child: Column(
                children: [
                  _Masthead(date: d),
                  SizedBox(height: WallPaperTheme.boardTopGap),
                  Expanded(child: _Board(hero: hero, door: door, clock: clock, mini: mini, mind: mind, soul: soul, bridge: bridge, onSlotTap: onSlotTap)),
                  // [Blue 12-12 十五刷令] footer（編輯注＋提示句）刪除，
                  // 高度让給版面（橋帶抬高）。
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

/// wall 兩處光暈（左上 8%/0% 冷、右下 94%/100% 暖）。
class _WallGlows extends StatelessWidget {
  const _WallGlows();

  @override
  Widget build(BuildContext context) {
    // [2026-12-11 Blue 令·刪層] 原在此的 wallGlowCold/wallGlowWarm 兩顆巨型
    // 徑向光暈圓（BoxShape.circle + RadialGradient，半徑=對角*0.34/0.32）＝
    // Blue 紅圈標記的「滿版深灰色圓形圖層」本體。首頁滿版底層改由
    // HomeGalaxyBackdrop（3D 星系即時畫面）擔任，氛圍光不再靠圓盤。
    return const SizedBox.shrink();
  }
}

// ---------------------------------------------------------------------------
// masthead（A4：三欄 1fr auto 1fr、gap 24、高 56、下邊線 line-strong）
// ---------------------------------------------------------------------------

class _Masthead extends StatelessWidget {
  const _Masthead({required this.date});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    // [Blue 12-18 令·六詞導航下架] 中欄「水流·門·鐘擺·心腦·靈魂·橋」六詞
    // ＋彩球導航自版面移除。渲染層（_SectionNav/_NavWord/wallNavItems）
    // 保留在檔案內（@visibleForTesting），復活＝中欄位置加回一行。
    return SizedBox(
      height: WallPaperTheme.mastheadHeight,
      child: Container(
        decoration: const BoxDecoration(
          border: Border(
            bottom: BorderSide(
              width: 1,
              color: WallPaperTheme.lineStrong,
            ),
          ),
        ),
        // 三欄 1fr auto 1fr（A4）：左右 Expanded 等分、中間 nav 自然寬
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                widthFactor: 1,
                child: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: _Brand(),
                ),
              ),
            ),
            SizedBox(width: WallPaperTheme.mastheadGap),
            Expanded(
              child: _Edition(date: date),
            ),
          ],
        ),
      ),
    );
  }
}

/// 左欄：此刻牆（serif 30 / 600 / ls .12em）＋ AT THIS MOMENT（14 muted / ls .16em），baseline 對齊。
class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          '此刻牆',
          style: TextStyle(
            fontFamilyFallback: WallPaperTheme.serifFamilyFallback,
            fontSize: WallPaperTheme.mastheadH1,
            fontWeight: FontWeight.w600,
            height: 1.0,
            letterSpacing: WallPaperTheme.mastheadH1LetterSpacing,
            color: WallPaperTheme.paper,
          ),
        ),
        SizedBox(width: WallPaperTheme.brandGap),
        Text(
          'AT THIS MOMENT',
          style: TextStyle(
            fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
            fontSize: WallPaperTheme.base,
            letterSpacing: WallPaperTheme.brandSubLetterSpacing,
            color: WallPaperTheme.muted,
          ),
        ),
      ],
    );
  }
}

/// 中欄：六詞導航（14 paper-soft / ls .12em，各帶 4px 圓點；3、5＝ember）。
/// [Blue 12-18 令下架] masthead 不再掛載；保留本體供復活（加回掛載一行即可）。
// ignore: unused_element
class _SectionNav extends StatelessWidget {
  const _SectionNav({required this.navs});

  final List<WallNavItem> navs;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        for (var i = 0; i < navs.length; i++) ...[
          _NavWord(item: navs[i]),
          if (i < navs.length - 1)
            SizedBox(width: WallPaperTheme.navGap),
        ],
      ],
    );
  }
}

class _NavWord extends StatelessWidget {
  const _NavWord({required this.item});

  final WallNavItem item;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        // 4px 圓點（margin: 0 7px 3px 0 → baseline 下方 3px）
        Container(
          width: WallPaperTheme.navDotSize,
          height: WallPaperTheme.navDotSize,
          margin: const EdgeInsets.only(
            right: WallPaperTheme.navDotGap,
            bottom: 3,
          ),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: item.dotColor,
          ),
        ),
        Text(
          item.word,
          style: TextStyle(
            fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
            fontSize: WallPaperTheme.base,
            letterSpacing: WallPaperTheme.navWordLetterSpacing,
            color: WallPaperTheme.paperSoft,
          ),
        ),
      ],
    );
  }
}

/// 右欄：右對齊兩行（14 / lh 1.45 / ls .06em）。
/// 第一行「二〇二六・十二月九日　星期二」；第二行「第 NNN 期」（muted）。
class _Edition extends StatelessWidget {
  const _Edition({required this.date});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          wallChineseDateLine(date),
          style: TextStyle(
            fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
            fontSize: WallPaperTheme.base,
            height: 1.45,
            letterSpacing: WallPaperTheme.editionLetterSpacing,
            color: WallPaperTheme.paperSoft,
          ),
        ),
        Text(
          wallIssueLine(date),
          style: TextStyle(
            fontFamilyFallback: WallPaperTheme.sansFamilyFallback,
            fontSize: WallPaperTheme.base,
            height: 1.45,
            letterSpacing: WallPaperTheme.editionLetterSpacing,
            color: WallPaperTheme.muted,
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// board（A1：Row 左42% hero＋右側三帶 8:6:4）
// ---------------------------------------------------------------------------

class _Board extends StatelessWidget {
  const _Board({
    required this.hero,
    required this.door,
    required this.clock,
    required this.mini,
    required this.mind,
    required this.soul,
    required this.bridge,
    required this.onSlotTap,
  });

  final Widget? hero;
  final Widget? door;
  final Widget? clock;
  final Widget? mini;
  final Widget? mind;
  final Widget? soul;
  final Widget? bridge;
  final void Function(String slotKey)? onSlotTap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0) {
          return const SizedBox.shrink();
        }
        // hero＝左 42%（工單A 定案：外殼用固定比例，span 語意由卡片層保留）
        final heroWidth = w * 0.42;
        final rightWidth = w - heroWidth - WallPaperTheme.gridGap;
        // 三帶高比 8:5.5:4.5（12-12 十五刷：footer 刪、橋帶加高）
        const bands = 8.0 + 5.5 + 4.5;
        final gap2 = WallPaperTheme.gridGap * 2;
        final band1 = (h - gap2) * 8 / bands;
        final band2 = (h - gap2) * 5.5 / bands;
        final band3 = (h - gap2) * 4.5 / bands;

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 左：hero 槽（10×18 格語意；外殼固定 42% 寬、全高）
            SizedBox(
              width: heroWidth,
              height: h,
              child: _SlotShell(
                slotKey: 'hero',
                onSlotTap: onSlotTap,
                radius: 16, // [Blue 12-12 十一刷令] 01 欄位右側兩角圓角 16
                // [Blue 12-12 十八刷令] 01 左上／左下兩角倒圓角 29
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(29),
                  bottomLeft: Radius.circular(29),
                  topRight: Radius.circular(16),
                  bottomRight: Radius.circular(16),
                ),
                child: hero,
              ),
            ),
            SizedBox(width: WallPaperTheme.gridGap),
            Expanded(
              child: SizedBox(
                height: h,
                child: Column(
                  children: [
                    // 帶1：door(55%)｜clock+mini 直排(45%)
                    SizedBox(
                      height: band1,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: rightWidth * 0.55,
                            child: _SlotShell(
                              slotKey: 'door',
                              onSlotTap: onSlotTap,
                              child: door,
                            ),
                          ),
                          SizedBox(width: WallPaperTheme.gridGap),
                          Expanded(
                            child: _ClockMiniColumn(
                              clock: clock,
                              mini: mini,
                              onSlotTap: onSlotTap,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: WallPaperTheme.gridGap),
                    // 帶2：mind(43%)｜soul(57%)
                    SizedBox(
                      height: band2,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: rightWidth * 0.43,
                            child: _SlotShell(
                              slotKey: 'mind',
                              onSlotTap: onSlotTap,
                              child: mind,
                            ),
                          ),
                          SizedBox(width: WallPaperTheme.gridGap),
                          Expanded(
                            child: _SlotShell(
                              slotKey: 'soul',
                              onSlotTap: onSlotTap,
                              child: soul,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: WallPaperTheme.gridGap),
                    // 帶3：bridge 橫貫
                    SizedBox(
                      height: band3,
                      width: double.infinity,
                      child: _SlotShell(
                        slotKey: 'bridge',
                        onSlotTap: onSlotTap,
                        child: bridge,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 帶1 右側：clock（7×5）＋mini（7×3）直排（span 語意 5:3；各自獨立卡殼）。
class _ClockMiniColumn extends StatelessWidget {
  const _ClockMiniColumn({
    required this.clock,
    required this.mini,
    required this.onSlotTap,
  });

  final Widget? clock;
  final Widget? mini;
  final void Function(String slotKey)? onSlotTap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final h = constraints.maxHeight;
        if (!h.isFinite || h <= 0) return const SizedBox.shrink();
        // clock:mini = 5:3（grid rows）
        const ratio = 5.0 + 3.0;
        final clockH = (h - WallPaperTheme.gridGap) * 5 / ratio;
        return Column(
          children: [
            SizedBox(
              height: clockH,
              child: _SlotShell(slotKey: 'clock', onSlotTap: onSlotTap, child: clock),
            ),
            SizedBox(height: WallPaperTheme.gridGap),
            Expanded(
              child: _SlotShell(slotKey: 'mini', onSlotTap: onSlotTap, child: mini),
            ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// 槽位外殼（A3：clip antiAlias、圓角 3、邊框 1px line；D1 降級素色佔位）
// ---------------------------------------------------------------------------

/// 槽位殼：接受外部卡片 child；null → D1 素色佔位（卡底＋邊框，無內容）。
class _SlotShell extends StatelessWidget {
  const _SlotShell({
    required this.slotKey,
    required this.onSlotTap,
    required this.child,
    this.radius,
    this.borderRadius,
  });

  final String slotKey;
  final void Function(String slotKey)? onSlotTap;
  final Widget? child;
  /// 倒圓角覆寫（null＝共用 cardRadius 8）。[Blue 12-12 十一刷令] hero=16。
  final double? radius;
  /// 四角各自覆寫（優先於 radius）。[Blue 12-12 十八刷令] hero 左右不对称。
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onSlotTap == null ? null : () => onSlotTap!(slotKey),
      child: _CardSurface(
        radius: radius,
        borderRadius: borderRadius,
        child: child ?? const _DegradedSlotFill(),
      ),
    );
  }
}

/// 卡片通用面（A3）：圓角 3、邊框 1px line、卡底深玻璃、clip antiAlias。
/// [Blue 12-12 六刷令] 底色＝頂欄按鈕同款深玻璃（surfaceGlassDeep 65%）；
/// hover＝紫亮框＋底色加深 90%（0xE606070F），與左側小卡完全同款動作。
/// [Blue 12-16 令] 平常態紫框 alpha 0.3 固定值改「常態呼吸」：0.20↔0.45
/// 律動（共用 BridgeBreathClock，與 3D 星系紫線同頻同步）；hover＝呼吸
/// 鎖亮（全亮紫不動）。框 1px 恆定，粗細不參與呼吸。
class _CardSurface extends StatefulWidget {
  const _CardSurface({required this.child, this.radius, this.borderRadius});

  final Widget? child;
  /// 倒圓角覆寫（null＝共用 cardRadius）。
  final double? radius;
  /// 四角各自覆寫（優先於 radius）。
  final BorderRadius? borderRadius;

  @override
  State<_CardSurface> createState() => _CardSurfaceState();
}

class _CardSurfaceState extends State<_CardSurface> {
  bool _hovering = false;

  @override
  void initState() {
    super.initState();
    BridgeBreathClock.instance.attach();
  }

  @override
  void dispose() {
    BridgeBreathClock.instance.detach();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // [Reduced Motion] 呼吸純裝飾：降級＝clock 定格中位（alpha 常亮 0.325）
    BridgeBreathClock.instance.setReducedMotion(
      BridgeMotion.resolve(context, const Duration(milliseconds: 1)) ==
          Duration.zero,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ds = BridgeDSColors.of(context);
    final r = widget.radius ?? WallPaperTheme.cardRadius;
    // 四角覆寫優先；內層裁切＝各角 -1（1px 實心框內縮）。
    final BorderRadius br;
    if (widget.borderRadius != null) {
      br = widget.borderRadius!;
    } else {
      br = BorderRadius.circular(r);
    }
    final BorderRadius brInner = BorderRadius.only(
      topLeft: _shrink1(br.topLeft),
      topRight: _shrink1(br.topRight),
      bottomLeft: _shrink1(br.bottomLeft),
      bottomRight: _shrink1(br.bottomRight),
    );
    // [Blue 12-12 七刷令] 紫框改「實心填補描邊」：外層=框色實心圓角矩形，
    // 內層 padding 1 後=填色。框是 1px 實心帶而非 stroke——border stroke 落在
    // 小數像素網格上四邊 AA 取樣不同＝寬窄不一（Blue「四邊不對準」根因）。
    // RepaintBoundary 隔離呼吸重繪：只重畫框色層，卡內容（圖/文）零重繪。
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: BridgeBreathClock.instance,
          builder: (context, _) {
            // [Blue 12-16 三刷令] 對齊星系線亮度語意（galaxy.html v156 章魚光：
            // 波谷 0.45 不熄滅、波峰推到 1.9 倍過衝）——卡框谷 0.30、峰 0.95，
            // 亮時「像大腦圖譜的線一樣亮」（參數非顏色 token）；hover＝鎖亮全紫
            // （alpha 1），底色同步加深不參與呼吸。
            final alpha = _hovering
                ? 1.0
                : bridgeBreathLerp(BridgeBreathClock.instance.value,
                    min: 0.30, max: 0.95);
            return AnimatedContainer(
              duration: BridgeDS.durationFast,
              curve: Curves.easeOut,
              decoration: BoxDecoration(
                color: ds.accentPurple.withValues(alpha: alpha),
                borderRadius: br,
              ),
              padding: const EdgeInsets.all(1),
              child: ClipRRect(
                borderRadius: brInner,
                child: AnimatedContainer(
                  duration: BridgeDS.durationFast,
                  curve: Curves.easeOut,
                  color: _hovering
                      ? const Color(0xE606070F) // 夜色 06070F · 90%
                      : ds.surfaceGlassDeep, // 65%（頂欄按鈕單一真相源）
                  child: SizedBox.expand(child: widget.child),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 1px 實心框內縮：各角半徑 -1（下限 1）。
Radius _shrink1(Radius rad) =>
    Radius.circular(rad.x > 1 ? rad.x - 1 : 1);

/// D1 降級素色佔位：卡底＋邊框（由 _CardSurface 提供），
/// 內部不渲染任何內容槽（禁空殼文字）。
class _DegradedSlotFill extends StatelessWidget {
  const _DegradedSlotFill();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
