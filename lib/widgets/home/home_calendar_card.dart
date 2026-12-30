// [Blue 12-29 令] 首頁行事曆卡——「排程任務依類型編顏色，Agent 設好排程自動登記
// 在行事曆，時間快到提醒；下面一日進度條標注今天幾點有什麼任務。」
//
// 掛載點：bridge_desktop_screen.dart 功能格網 topRow 的陀飛輪時鐘卡（clockCard）
// 下方，寬同 clockSlotW（320）。
//
// 資料真相源（兩源合併、鏡像去重）：
//   ① schedule_store.json（Hermes cron 鏡像）→ ScheduleRegistry.instance.loadAll()
//   ② 畫布 schedule 節點（Agent 正門 canvas_add_node type=schedule 建的）
//      → EntityGraphService.getCanvasNodes(canvasId: null)，只取「非鏡像」
//      （params 無 hermesJobId）——鏡像卡已在 ① 出現，不重複計。
//
// 設計鐵則：文字層級全走 Tier（14pt 恆定，不縮字）；顏色全走 BridgeDSColors
// token（六類色＝scheduleCategoryColor）；零裝飾（紙張質感暖棕影，禁 glass/glow）。
//
// 本檔分兩層：純函數層（calendar* / todayOccurrences / upcomingWithin——可測、
// 零 widget 依賴）＋ widget 層（HomeCalendarCard）。時間源可注入（測試用 nowOverride）。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/entity_graph/entity.dart';
import '../../models/schedule_card.dart';
import '../../services/digital_asset_registry_store.dart';
import '../../services/entity_graph/entity_graph_service.dart';
import '../../services/memory_store.dart';
import '../../services/project_door_store.dart';
import '../../services/schedule_category.dart';
import '../../services/schedule_registry.dart';
import '../../services/semicanvas/schedule_engine.dart';
import '../../theme/bridge_design_system.dart';
import '../../theme/tier.dart';
import '../../theme/tier_style.dart';

// ═══════════════════════════════════════════════════════════════════
// 純函數層（可測）
// ═══════════════════════════════════════════════════════════════════

/// 行事曆上的一筆「排程事件」（store 卡或畫布節點皆投影成此型）
class CalendarEvent {
  final String id;
  final String name;
  final ScheduleCategory category;
  final List<DateTime> todayTimes; // 今日預計觸發時刻（已排序、去重）

  const CalendarEvent({
    required this.id,
    required this.name,
    required this.category,
    required this.todayTimes,
  });
}

/// 月份格（6×7＝42 格）——周一為首欄（Dart DateTime.weekday 1=週一）。
/// 回傳 42 個元素：每個是該格的「日期」（可能是前後月補格，帶真實日期），
/// 當月外日期以 `isCurrentMonth` 判斷——呼叫端自決要不要畫。
/// 今天索引＝當月日期中 today 的位置。
int calendarTodayIndex(DateTime now) {
  final first = DateTime(now.year, now.month, 1);
  final lead = first.weekday - 1; // 週一=0 … 週日=6
  return lead + now.day - 1;
}

/// 當月格數（6×7 恆 42 格；本函數回傳當月實際天數供測試斷言「格數＝當月天數」）
int calendarDaysInMonth(DateTime now) =>
    DateTime(now.year, now.month + 1, 0).day;

/// 當月 42 格的日期清單（含前後月補格；index 對齊 calendarTodayIndex）
List<DateTime> calendarGridDates(DateTime month) {
  final first = DateTime(month.year, month.month, 1);
  final lead = first.weekday - 1;
  final start = first.subtract(Duration(days: lead));
  return [for (var i = 0; i < 42; i++) start.add(Duration(days: i))];
}

/// 單一排程卡 → 今日觸發時刻（可能 0~N 個；cron step 表達式如 */15 會有多個）
///
/// rawSchedule 形態（對齊 ScheduleRegistry 的轉換真相）：
///   · interval：`every 10m`／`每 30 分鐘`——registry.estimateNext 對此回 null，
///     行事曆自算：以 now 為基準對齊下一個 N 分鐘刻度，之後每 N 分鐘一個直到日末
///   · once：`once 2027-03-09T08:00:00+08:00`——用 registry 的 nextRun（ISO 帶時區
///     要 toLocal），落今日且未過才計
///   · 5 欄 cron（`30 8 * * 6`）：解析 min/hour 欄位（支援 `*/n`、`a-b`、清單 `a,b`）；
///     dow 欄位比對今日星期（cron 0=週日）；dom/mon 非 `*` 的每月指定日只在日期吻合時計。
///     今日時刻 ≥ 現在時刻才算（已過的今日時刻不畫，避免時間軸一開始就擠滿過去）。
List<DateTime> todayOccurrencesForCard(ScheduleCard card, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final raw = card.rawSchedule.trim();
  if (raw.isEmpty) return const [];
  // interval：every Nm / 每 N 分鐘
  final everyMin = parseIntervalMinutes(raw);
  if (everyMin != null) {
    return _intervalOccurrences(everyMin, now);
  }
  if (raw.startsWith('once')) {
    var n = card.nextRun;
    if (n != null && n.isUtc) n = n.toLocal();
    if (n != null && _sameDay(n, now) && n.isAfter(now)) return [n];
    return const [];
  }
  final parts = raw.split(RegExp(r'\s+'));
  if (parts.length != 5) return const [];
  final mins = _expandCronField(parts[0], 0, 59);
  final hours = _expandCronField(parts[1], 0, 23);
  if (mins == null || hours == null) return const [];
  // 日／月欄位：非 * 的「每月指定日」只在今天吻合時觸發
  final dom = parts[2], mon = parts[3];
  if (dom != '*' && !_cronFieldMatches(dom, now.day)) return const [];
  if (mon != '*' && !_cronFieldMatches(mon, now.month)) return const [];
  // 星期欄位：cron 0=週日；Dart weekday 1=週一..7=週日 → 轉 cron 慣例
  final dowCron = now.weekday % 7;
  if (parts[4] != '*' && !_cronFieldMatches(parts[4], dowCron)) return const [];
  final out = <DateTime>[];
  for (final h in hours) {
    for (final m in mins) {
      final t = DateTime(today.year, today.month, today.day, h, m);
      if (t.isAfter(now)) out.add(t);
    }
  }
  out.sort();
  return out;
}

/// 解析 interval 描述 → 分鐘數（`every 10m`／`every 1h`／`每 30 分鐘`／`每 2 小時`）。
/// 非 interval 形態回 null。
int? parseIntervalMinutes(String raw) {
  final r = RegExp(
    r'^every\s+(\d+)\s*([smhd])$',
    caseSensitive: false,
  ).firstMatch(raw);
  if (r != null) {
    final n = int.parse(r.group(1)!);
    return switch (r.group(2)!.toLowerCase()) {
      's' => math.max(1, n ~/ 60), // 秒級對齊到分鐘（至少 1）
      'm' => n,
      'h' => n * 60,
      'd' => n * 60 * 24,
      _ => null,
    };
  }
  final zh = RegExp(r'^每\s*(\d+)\s*(分鐘|小時|天|秒)').firstMatch(raw);
  if (zh != null) {
    final n = int.parse(zh.group(1)!);
    return switch (zh.group(2)!) {
      '秒' => math.max(1, n ~/ 60),
      '分鐘' => n,
      '小時' => n * 60 * 60 ~/ 60,
      '天' => n * 60 * 24,
      _ => null,
    };
  }
  return null;
}

/// interval 今日刻點：從 now 之後第一個 N 分鐘對齊刻起，每 N 分鐘一個到日末。
/// 「對齊」＝以當日 00:00 為原點（與 cron 排程同一刻度哲學：10m 排程永遠在
/// :00/:10/:20…觸發，與 now 無關漂移）。
List<DateTime> _intervalOccurrences(int everyMin, DateTime now) {
  final dayStart = DateTime(now.year, now.month, now.day);
  final dayEnd = dayStart.add(const Duration(days: 1));
  final out = <DateTime>[];
  for (
    var t = dayStart;
    t.isBefore(dayEnd);
    t = t.add(Duration(minutes: everyMin))
  ) {
    if (t.isAfter(now)) out.add(t);
  }
  return out;
}

/// 畫布 schedule 節點 → 今日觸發時刻（複用 ScheduleEngine.calcNextFirePublic——
/// 與引擎同邏輯，不在行事曆端重寫一套）。
List<DateTime> todayOccurrencesForCanvasNode(
  Map<String, dynamic> params,
  DateTime now,
) {
  if (params['paused'] == true) return const [];
  final next = ScheduleEngine.calcNextFirePublic(params, now);
  if (next == null) return const [];
  // calcNextFire 回「下次」（可能明天）；只計落在今日者
  return _sameDay(next, now) ? [next] : const [];
}

/// 兩源合併 → 行事曆事件清單（鏡像去重：畫布節點 params 帶 hermesJobId＝鏡像，
/// 已在 store 卡出現，跳過）。純函數、可測。
List<CalendarEvent> buildCalendarEvents({
  required List<ScheduleCard> cards,
  required List<Map<String, dynamic>> canvasScheduleParams,
  DateTime? now,
}) {
  final n = now ?? DateTime.now();
  final out = <CalendarEvent>[];
  for (final c in cards) {
    if (!c.enabled) continue;
    final times = todayOccurrencesForCard(c, n);
    // 無今日時刻的卡仍保留在清單（月曆格要顯示「未來某日有排程」），
    // 但今日時間軸與快到提醒只吃 todayTimes 非空者。
    out.add(
      CalendarEvent(
        id: c.id,
        name: c.name,
        category: inferCategory(c),
        todayTimes: times,
      ),
    );
  }
  for (final p in canvasScheduleParams) {
    if (p['hermesJobId'] != null) continue; // 鏡像去重
    final times = todayOccurrencesForCanvasNode(p, n);
    if (times.isEmpty) continue; // 今日無觸發的畫布節點不上行事曆（誠實邊界）
    out.add(
      CalendarEvent(
        id: 'canvas:${p['nodeId'] ?? p['label'] ?? ''}',
        name: (p['label'] as String?) ?? (p['title'] as String?) ?? '畫布排程',
        category: inferCategoryFromText(
          name: (p['label'] as String?) ?? (p['title'] as String?) ?? '',
          skills: const [],
          script: null,
        ),
        todayTimes: times,
      ),
    );
  }
  return out;
}

/// 月曆格「有排程」判斷——該日（前後月補格也判）有無任何啟用排程會落在該日。
/// 規則同 todayOccurrencesForCard，但以「該日 00:00 起算」為基準（未來日整日都算）。
/// interval 型（每 N 分鐘）排除——它每天都是「有」，畫上去整個月都是點＝噪音。
bool dayHasSchedule(ScheduleCard card, DateTime day) {
  if (!card.enabled) return false;
  if (parseIntervalMinutes(card.rawSchedule.trim()) != null) return false;
  final probe = DateTime(day.year, day.month, day.day, 0, 1);
  return todayOccurrencesForCard(card, probe).isNotEmpty;
}

/// 快到提醒——0–10 分鐘內（含邊界）即將觸發的事件，依時刻排序。
List<CalendarEvent> upcomingWithin({
  required List<CalendarEvent> events,
  required DateTime now,
  Duration window = const Duration(minutes: 10),
}) {
  final until = now.add(window);
  final out = <CalendarEvent>[];
  for (final e in events) {
    for (final t in e.todayTimes) {
      if (!t.isBefore(now) && t.isAfter(now) && !t.isAfter(until)) {
        out.add(
          CalendarEvent(
            id: e.id,
            name: e.name,
            category: e.category,
            todayTimes: [t],
          ),
        );
        break;
      }
    }
  }
  out.sort((a, b) => a.todayTimes.first.compareTo(b.todayTimes.first));
  return out;
}

// ── 小工具 ──────────────────────────────────────────────

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// cron 欄位展開（支援 `*`、`*/n`、`a-b`、`a,b,c`、混合 `a-b/c`、單值）
List<int>? _expandCronField(String f, int lo, int hi) {
  final out = <int>{};
  for (final part in f.split(',')) {
    if (part.isEmpty) return null;
    final stepParts = part.split('/');
    final rangeStr = stepParts[0];
    final step = stepParts.length == 2 ? int.tryParse(stepParts[1]) : 1;
    if (step == null || step <= 0) return null;
    int a, b;
    if (rangeStr == '*') {
      a = lo;
      b = hi;
    } else if (rangeStr.contains('-')) {
      final ab = rangeStr.split('-');
      if (ab.length != 2) return null;
      final x = int.tryParse(ab[0]), y = int.tryParse(ab[1]);
      if (x == null || y == null) return null;
      a = x;
      b = y;
    } else {
      final v = int.tryParse(rangeStr);
      if (v == null) return null;
      if (stepParts.length == 2) {
        // `n/step` 語意＝從 n 起每 step
        a = v;
        b = hi;
      } else {
        a = v;
        b = v;
      }
    }
    for (var i = a; i <= b; i += step) {
      if (i >= lo && i <= hi) out.add(i);
    }
  }
  if (out.isEmpty) return null;
  final list = out.toList()..sort();
  return list;
}

bool _cronFieldMatches(String f, int v) {
  final e = _expandCronField(f, 0, 99);
  return e != null && e.contains(v);
}

String two(int n) => n.toString().padLeft(2, '0');

// ═══════════════════════════════════════════════════════════════════
// Widget 層
// ═══════════════════════════════════════════════════════════════════

// ── 資料載入器（widget 用；測試可注入）──

/// 行事曆資料快照（widget 端狀態）
class HomeCalendarData {
  final List<CalendarEvent> events;
  final List<ScheduleCard> cards; // 供月曆格「有排程」判斷（含無今日時刻者）
  HomeCalendarData(this.events, this.cards);
}

/// 兩源讀取（store＋畫布非鏡像節點）。fail-quiet：任一源讀不到＝空清單不炸首頁。
Future<HomeCalendarData> loadHomeCalendarData() async {
  var cards = <ScheduleCard>[];
  try {
    // forceReload：60 秒刷新要拿到新鮮 nextRun（registry 5 分鐘快取會讓刷新失真）；
    // store 是幾十 KB 的小 JSON，重讀成本可忽略。
    cards = await ScheduleRegistry.instance.loadAll(forceReload: true);
  } catch (_) {}
  var canvasNodes = <Map<String, dynamic>>[];
  try {
    final graph = EntityGraphService.withSqliteCanvasStore(
      memoryStore: MemoryStore(),
      doorStore: ProjectDoorStore(),
      assetStore: DigitalAssetRegistryStore(),
    );
    final nodes = await graph.getCanvasNodes(canvasId: null);
    for (final e in nodes) {
      if (e.props.nodeType != WorkflowNodeType.schedule) continue;
      final p = Map<String, dynamic>.from(e.props.params);
      p['nodeId'] = e.entity.id;
      if (e.entity.title.isNotEmpty) p['title'] = e.entity.title;
      canvasNodes.add(p);
    }
  } catch (_) {}
  return HomeCalendarData(
    buildCalendarEvents(cards: cards, canvasScheduleParams: canvasNodes),
    cards,
  );
}

// ── 行事曆卡本體 ──

/// 行事曆卡本體。兩種版型：
/// - 側欄版（預設）：定寬 320，月曆 14pt、今日排程 2 條＋N。
/// - 牆欄版（[fill]＝true）：[Blue 12-29 令] 此刻牆「03 鐘擺／提醒與時間」
///   整欄換行事曆——寬高吃滿父層 Expanded、月曆字級放大、今日排程
///   可列 6 條＋N（欄寬約 150~250、欄高＝牆高，直向空間充裕）。
///
/// - [nowOverride] 測試注入現在時刻；[dataLoader] 測試注入資料（避免碰活體 store）。
/// - 每 60 秒刷新（Timer.periodic；dispose 清掉）。
class HomeCalendarCard extends StatefulWidget {
  final DateTime? nowOverride;
  final Future<HomeCalendarData> Function()? dataLoader;

  /// 吃滿父層版型（牆欄用）：寬高不設限（父層 Expanded 給多少吃多少）。
  final bool fill;

  /// [12-29 報紙牆嵌入] true＝裸體：不畫卡殼/邊框/影子/內距——外殼
  /// （CalendarSlotCard）已是報紙紙底＋WallSectionLabel，卡內只出內容。
  final bool embed;

  const HomeCalendarCard({
    super.key,
    this.nowOverride,
    this.dataLoader,
    this.fill = false,
    this.embed = false,
  });

  @override
  State<HomeCalendarCard> createState() => _HomeCalendarCardState();
}

class _HomeCalendarCardState extends State<HomeCalendarCard> {
  HomeCalendarData? _data;
  Timer? _tick;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _now = widget.nowOverride ?? DateTime.now();
    _load();
    _tick = Timer.periodic(const Duration(seconds: 60), (_) {
      if (!mounted) return;
      setState(() => _now = widget.nowOverride ?? DateTime.now());
      _load();
    });
  }

  Future<void> _load() async {
    final loader = widget.dataLoader ?? loadHomeCalendarData;
    final d = await loader();
    if (mounted) setState(() => _data = d);
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ds = BridgeDSColors.of(context);
    final data = _data;
    final now = _now;
    final upcoming = data == null
        ? const <CalendarEvent>[]
        : upcomingWithin(events: data.events, now: now);
    final todayList = data == null
        ? const <CalendarEvent>[]
        : (data.events.where((e) => e.todayTimes.isNotEmpty).toList()
            ..sort((a, b) => a.todayTimes.first.compareTo(b.todayTimes.first)));
    final shown = todayList.take(widget.fill ? 6 : 2).toList();
    final rest = todayList.length - shown.length;
    // [fill 版] 牆欄直向空間充裕：月曆字級 14→15、行高 28→34（七欄×34×6
    // ≈ 204＋表頭，欄高 ≥ 400 即容納；更矮由外層 SingleChildScrollView 誠實裁）。
    final dayFontSize = widget.fill ? 15.0 : 14.0;
    final gridRowHeight = widget.fill ? 34.0 : 28.0;

    // [Blue 12-29 令·刀一] TierTheme 容錯：牆引擎（DesktopDominoWall）其他
    // 元件只依賴 BridgeDSColors、不依賴 TierTheme——行事曆掛進牆後，
    // 無 TierTheme 的宿主（尺寸矩陣測試、極簡 Scaffold）不可 throw。
    // 取不到 → 以字級/字重 fallback（顏色由 ds 補），卡照常渲染。
    TextStyle tierOr(Tier t, {double? fs, FontWeight? fw}) {
      try {
        return TierStyle.of(context, t).toTextStyle();
      } on StateError {
        return TextStyle(
          fontSize: fs ?? 14,
          fontWeight: fw ?? FontWeight.w400,
          color: ds.textPrimary,
        );
      }
    }

    final titleStyle = tierOr(Tier.listItemTitle, fs: 16, fw: FontWeight.w600);
    final bodyStyle = tierOr(Tier.cardBody, fs: 14);
    final alertStyle = tierOr(Tier.statusWarning, fs: 14, fw: FontWeight.w600)
        .copyWith(color: ds.accentRed);
    final mutedStyle = bodyStyle.copyWith(color: ds.textMuted);
    final dayNumberStyle = widget.fill
        ? bodyStyle.copyWith(fontSize: dayFontSize)
        : bodyStyle;

    // [刀一窄欄配套] 卡體依可用寬度建構：fill 版由外層 LayoutBuilder 餵寬
    // （鐘擺欄 12% 配比，1600 牆≈187、窄窗可至 ≈90）；標題列窄寬只留
    // 「M 月」，年份/「行事曆」字樣收掉（Flexible ellipsis 在 <70px 仍會
    // 被「M 月」本體擠爆——直接不畫才是結構性零警示條）。
    Widget buildCard({required double? availW, required double? minH}) {
      final narrow = availW != null && availW < 150;
      // tiny：超窄牆欄（< 120px，例 700 寬窗 × 12% 配比）——月曆格/時間軸
      // 不可讀，誠實降級（見 buildCard 內各段）。
      final tiny = availW != null && availW < 120;
      final sidePad = narrow ? 8.0 : 14.0;
      // [12-29 報紙牆嵌入] embed＝裸體（外殼已是紙底）；fill＝寬吃滿。
      final Widget shell = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── 標題列：月份（＋寬裕時年份／「行事曆」）──
            Row(
              children: [
                // Flexible+ellipsis：超窄欄（< 65px，fallback 字型 Ahem 全寬）
                // 「12 月」仍可能爆——裁字不爆條。
                Flexible(
                  child: Text(
                    '${now.month} 月',
                    style: titleStyle,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (!narrow) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '${now.year}',
                      style: mutedStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '行事曆',
                      style: mutedStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
            // ── 快到提醒（0–10 分鐘內才顯示）──
            if (upcoming.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                '⏰ ${two(upcoming.first.todayTimes.first.hour)}:'
                '${two(upcoming.first.todayTimes.first.minute)} 即將：${upcoming.first.name}',
                style: alertStyle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
            const SizedBox(height: 6),
            // ── 迷你月曆（tiny 欄寬 < 120 不畫：7 欄每格 < 15px 已不可讀，
            // 改「今日 N 日・星期」大字誠實降級；側欄/正常牆欄照舊）──
            if (tiny)
              Text(
                '${now.day} 日・${const ['一', '二', '三', '四', '五', '六', '日'][now.weekday - 1]}',
                style: dayNumberStyle.copyWith(
                    fontSize: 22, fontWeight: FontWeight.w700),
              )
            else ...[
              _MiniMonthGrid(
                now: now,
                data: data,
                dayNumberStyle: dayNumberStyle,
                mutedStyle: mutedStyle,
                todayColor: ds.textPrimary,
                rowHeight: gridRowHeight,
                dotFor: (c) => scheduleCategoryColor(context, c),
              ),
              const SizedBox(height: 8),
              // ── 今日時間軸（一日進度條）──
              _DayTimeline(
                events: data?.events ?? const [],
                now: now,
                trackColor: ds.surfaceElevated,
                cursorColor: ds.accentRed,
                labelStyle: mutedStyle,
                colorFor: (c) => scheduleCategoryColor(context, c),
              ),
            ],
            const SizedBox(height: 6),
            // ── 今日排程清單（側欄版最多 2 條＋N；牆欄版 6 條＋N）──
            // tiny 欄：省略時刻字（60px 內「09:00 ■名稱」必溢），只色點＋名稱
            if (shown.isNotEmpty)
              for (final e in shown)
                Text.rich(
                  TextSpan(
                    children: [
                      if (!tiny)
                        TextSpan(
                          text:
                              '${two(e.todayTimes.first.hour)}:'
                              '${two(e.todayTimes.first.minute)} ',
                          style: bodyStyle,
                        ),
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Container(
                          width: 8,
                          height: 8,
                          margin: const EdgeInsets.only(right: 5),
                          decoration: BoxDecoration(
                            color: scheduleCategoryColor(context, e.category),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      TextSpan(text: e.name, style: bodyStyle),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                )
            else
              Text('今日無排程', style: mutedStyle),
            if (rest > 0) Text('＋$rest', style: mutedStyle),
          ],
      );
      return widget.embed
          ? shell
          : Container(
        // fill 版：寬吃滿父層；高 ≥ 父層高（內容少也撐滿，多則可滾）。
        width: widget.fill ? double.infinity : 320,
        constraints: minH == null ? null : BoxConstraints(minHeight: minH),
        padding: EdgeInsets.fromLTRB(sidePad, 10, sidePad, 10),
        decoration: BoxDecoration(
          color: ds.surface,
          borderRadius: BorderRadius.circular(BridgeDS.roundComfortable),
          border: Border.all(color: ds.borderSubtle),
          // 紙雕暖棕影（Blue 12-25 美學令：紙張質感、禁 glass/glow）
          boxShadow: [
            BoxShadow(
              color: ds.textPrimary.withValues(alpha: 0.06),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: shell,
      );
        }

    if (!widget.fill) return buildCard(availW: null, minH: null);
    // 牆欄版：SizedBox.expand 先吃滿父層（Column 在 loose 約束下會縮成
    // 內容高——測試實錘 700 父層只吃到 600）；LayoutBuilder 餵實際寬
    // （窄欄標題列收字）＋實際高（卡體 minHeight 撐滿欄體，超出可滾）。
    return SizedBox.expand(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(BridgeDS.roundComfortable),
        child: LayoutBuilder(
          builder: (context, c) => SingleChildScrollView(
            child: buildCard(
              availW: c.maxWidth.isFinite ? c.maxWidth : null,
              minH: c.maxHeight.isFinite ? c.maxHeight : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// 迷你月曆（6×7；周一為首欄）。日期數字 14pt 恆定（不縮字）。
class _MiniMonthGrid extends StatelessWidget {
  final DateTime now;
  final HomeCalendarData? data;
  final TextStyle dayNumberStyle;
  final TextStyle mutedStyle;
  final Color todayColor;
  final Color Function(ScheduleCategory) dotFor;

  /// 日期列高（側欄版 28；牆欄 fill 版 34——字級放大配套）。
  final double rowHeight;

  const _MiniMonthGrid({
    required this.now,
    required this.data,
    required this.dayNumberStyle,
    required this.mutedStyle,
    required this.todayColor,
    required this.dotFor,
    this.rowHeight = 28,
  });

  @override
  Widget build(BuildContext context) {
    final dates = calendarGridDates(now);
    final todayIdx = calendarTodayIndex(now);
    final cards = data?.cards ?? const <ScheduleCard>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 星期表頭（周一～週日）
        Row(
          children: [
            for (final w in const ['一', '二', '三', '四', '五', '六', '日'])
              Expanded(
                child: Text(w, textAlign: TextAlign.center, style: mutedStyle),
              ),
          ],
        ),
        const SizedBox(height: 2),
        for (var row = 0; row < 6; row++)
          SizedBox(
            height: rowHeight, // 文字行高＋色點列 6px（側欄 28／牆欄 34）
            child: Row(
              children: [
                for (var col = 0; col < 7; col++)
                  Expanded(
                    child: Builder(
                      builder: (context) {
                        final i = row * 7 + col;
                        final d = dates[i];
                        final inMonth = d.month == now.month;
                        final isToday = i == todayIdx;
                        // 該日排程類型色點（去重、最多 3 點）
                        final cats = <ScheduleCategory>{};
                        if (inMonth && cards.isNotEmpty) {
                          for (final c in cards) {
                            if (dayHasSchedule(c, d)) {
                              cats.add(inferCategory(c));
                              if (cats.length >= 3) break;
                            }
                          }
                        }
                        // [Blue 12-29 令·刀一窄欄配套] 日期字級隨格寬自適應：
                        // 牆欄 fill 版鐘擺欄僅 ~12% 牆寬（1600 牆≈190px→格寬
                        // ≈27px），兩位數日期在 27px 格會換行→Column 溢位
                        // （黃黑條）。字級＝min(格寬−4, 目標字級)，並強制
                        // 單行不換行；側欄版格寬 ≈42 不受影響。
                        return LayoutBuilder(
                          builder: (context, cell) {
                            final cellW = cell.maxWidth.isFinite
                                ? cell.maxWidth
                                : 42.0;
                            final maxFs = (cellW - 4)
                                .clamp(9.0, dayNumberStyle.fontSize ?? 14)
                                .toDouble();
                            final cellStyle = dayNumberStyle.copyWith(
                              fontSize: maxFs,
                              height: 1.1,
                            );
                            Widget dayText(Color? color, {bool bold = false}) =>
                                Text(
                                  '${d.day}',
                                  textAlign: TextAlign.center,
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.visible,
                                  style: cellStyle.copyWith(
                                    fontWeight: bold ? FontWeight.w700 : null,
                                    color: color,
                                  ),
                                );
                            return Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (isToday)
                                  dayText(todayColor, bold: true)
                                else if (inMonth)
                                  dayText(null)
                                else
                                  dayText(mutedStyle.color),
                                SizedBox(
                                  height: 6,
                                  // [12-29 窄欄 overflow 修] W=700 一格僅 ~13px，
                                  // 6 類色點 36px 爆 39。FittedBox 縮點不縮字
                                  // （Blue：縮窗＝內容變少絕非字變小——點不是字）。
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      for (final c in cats)
                                        Container(
                                          width: 4,
                                          height: 4,
                                          margin: const EdgeInsets.symmetric(
                                            horizontal: 1,
                                          ),
                                          decoration: BoxDecoration(
                                            color: dotFor(c),
                                            shape: BoxShape.circle,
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
                      },
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 今日時間軸（00–24）。刻點＝排程預計觸發時刻；游標＝現在時刻。
class _DayTimeline extends StatelessWidget {
  final List<CalendarEvent> events;
  final DateTime now;
  final Color trackColor;
  final Color cursorColor;
  final TextStyle labelStyle;
  final Color Function(ScheduleCategory) colorFor;

  const _DayTimeline({
    required this.events,
    required this.now,
    required this.trackColor,
    required this.cursorColor,
    required this.labelStyle,
    required this.colorFor,
  });

  @override
  Widget build(BuildContext context) {
    final nowFrac = (now.hour + now.minute / 60) / 24;
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 18,
              width: w,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // 軌道
                  Positioned.fill(
                    child: Align(
                      alignment: Alignment.center,
                      child: Container(
                        height: 4,
                        decoration: BoxDecoration(
                          color: trackColor,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                  // 刻點（今日預計觸發；過去的淡）
                  for (final e in events)
                    for (final t in e.todayTimes)
                      Positioned(
                        left: ((t.hour + t.minute / 60) / 24) * w - 1,
                        top: 2,
                        child: Container(
                          width: 3,
                          height: 14,
                          decoration: BoxDecoration(
                            color: colorFor(
                              e.category,
                            ).withValues(alpha: t.isBefore(now) ? 0.35 : 1),
                            borderRadius: BorderRadius.circular(1.5),
                          ),
                        ),
                      ),
                  // 現在時刻游標（紅色細線）
                  Positioned(
                    left: nowFrac * w - 1,
                    top: 0,
                    child: Container(
                      width: 2,
                      height: 18,
                      decoration: BoxDecoration(
                        color: cursorColor,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                for (final h in const [0, 6, 12, 18, 24])
                  Expanded(
                    child: Text(
                      '$h',
                      textAlign: h == 0
                          ? TextAlign.left
                          : (h == 24 ? TextAlign.right : TextAlign.center),
                      style: labelStyle,
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}
