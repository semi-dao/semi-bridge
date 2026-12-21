// ═══════════════════════════════════════════════════════════════
// 此刻牆規則引擎（NowWallRules）——[2026-12-02 Blue 令]
//
// 「讓使用者在 App 對話裡用自然語言改此刻牆版面」的骨架：
//
//   使用者對小橋說「圖再大一點」
//     → 小橋呼叫 wall_rules 工具（action=patch, 參數=JSON）
//     → 本引擎寫盤（now_wall_rules.json，App Support 內）
//     → FileWatch 兩秒輪詢 mtime → notifyListeners()
//     → 此刻牆 AnimatedBuilder 重畫 ＝ 即時顯示變更
//
// 設計鐵則：
// - 規則檔是唯一真相源：引擎只讀這裡，不再散落硬編碼
// - 數值全部有硬界（clamp）：agent 寫錯數值不會白屏/爆版
// - 讀取失敗→靜默退回預設值（fail-open，牆永遠畫得出來）
// - 每次寫盤自動備份上一版（now_wall_rules.prev.json）可喊「回上一次」
//
// 自然語言→參數的翻譯由 agent（小橋）負責，本檔不 parse 自然語言；
// 這正是「給 agent 使用的框架」：能力面＝wall_rules 工具，語意面＝對話。
// ═══════════════════════════════════════════════════════════════
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// [2026-12-07 雜誌化 A 案·刀甲] 版位槽——「驚喜版位」骨架 DSL 的最小單位。
/// 每槽 = 這個專欄（門/鐘擺/…五環節）的出場規則：開關、出現頻率、落點。
/// 壞值防護（安全面四件套）：未知鍵忽略、everyPages clamp、area 只認枚舉、
/// 整槽壞值＝保留現值（fail-open，牆照畫）。
class NowWallSectionSlot {
  const NowWallSectionSlot({
    required this.enabled,
    required this.everyPages,
    required this.area,
  });

  /// 版位是否啟用
  final bool enabled;

  /// 每 N 面出現一次（1~6；1=每面）。0-indexed 面號 % everyPages == 0 時出場。
  final int everyPages;

  /// 落點（只認 'topRight'＝時鐘右欄第一位｜'topRightRight'＝夢境卡右側）。
  /// 未來主區版位在此擴枚舉，規則盤不用改結構。
  final String area;

  Map<String, dynamic> toJson() =>
      {'enabled': enabled, 'everyPages': everyPages, 'area': area};
}

class NowWallRules extends ChangeNotifier {
  NowWallRules._();
  static final NowWallRules instance = NowWallRules._();

  // ── 規則參數（預設值＝2026-12-02 細胞化 v2 拍板版）──

  /// 版面模式：bubble=隨機細胞文字圍圖（現行基線）｜paper=報紙 BSP 分形排版（12-08 Blue
  /// 報紙令：0.618 交替切分、無單幅大圖、大中小漸進）｜cell=大圖+小圖+扁條｜shelf=橫向層架（舊版）
  String layoutMode = 'bubble';

  /// 陀飛輪正方格邊長（佔牆寬比例，0.20~0.70）
  double tourbillonSizeRatio = 0.46;

  /// 大圖細胞寬度隨機範圍（佔牆寬，下限≥0.30 上限≤0.85）
  double bigImageWidthMin = 0.45;
  double bigImageWidthMax = 0.65;

  /// 主區小正方圖顆數（0~4）
  int smallImageCount = 2;

  /// 每頁保底圖片數（0~6，不足由全池決定性抽樣補）
  int minImagesPerPage = 3;

  /// 一格文字併幾檔（1~3；越大條越厚）
  int textFilesPerBarMax = 2;

  /// 一格文字條堆疊最多幾條（3~12）
  int maxTitleBarsPerStack = 8;

  /// 格子間隙 px（2~24）
  double gapPx = 8;

  /// 大圖格右下角檔名浮層（true/false）
  bool showImageNameOverlay = true;

  /// [2026-12-08 五環節版位落地·第0刀] 圖面積比（圖佔牆面積比例，
  /// 0.40~0.80）。拍板預設 0.50（圖50/文50）——Blue「文字區+50%」令。
  /// paper 模式讀此值反推各深度圖機率（比例↑圖機率↑）；實牆目檢後
  /// Blue 眼睛決定 0.50 或 0.40。熱調秒級生效（watcher 2 秒輪詢）。
  double imageAreaRatio = 0.50;

  /// 規則備忘（agent 自由文字：這一版在調什麼，給下一次對話的自己看）
  String memo = '細胞化 v2 基線：一大圖+兩小圖+扁標題條';

  // ── [2026-12-07 雜誌化 A 案·刀甲] 版位槽（sectionSlots）──
  // 預設值＝本刀落地行為：夢境欄（門）每面出、反思簡訊（鐘擺）每 2 面，
  // 都落頂排右欄。讀取走 applyJson 的四件套防護（忽略/clamp/自愈/fail-open）。
  Map<String, NowWallSectionSlot> sectionSlots = {
    'dream': const NowWallSectionSlot(
        enabled: true, everyPages: 1, area: 'topRight'),
    'reflection': const NowWallSectionSlot(
        enabled: true, everyPages: 2, area: 'topRightRight'),
    // [2026-12-08 五環節版位落地·刀一] 鐘擺簡訊——窄條走馬欄（每面牆
    // 2~4 條一行式；受保護版位：無資料不出條，不硬湊）。
    'pendulum': const NowWallSectionSlot(
        enabled: true, everyPages: 1, area: 'topRightRight'),
    // [2026-12-08 五環節版位落地·刀2] 心流驚喜位——每期恰好 1 格破格
    // 引文卡（引擎語意近鄰 × 90 天冷檔 top-1；everyPages=2 稀缺）。
    // 受保護版位：查無命中＝整格不出不留黑槽（fail-open 不硬湊）。
    'flow': const NowWallSectionSlot(
        enabled: true, everyPages: 2, area: 'topRightRight'),
    // [2026-12-08 五環節版位落地·刀5] 橋專訪——conversations.json 起承轉合
    // 偵測出的大字引文卡（一句人話問句＋一句金句答；每面≤1、一週≤3 篇
    // 稀缺閘在萃取器時間戳過濾）。無候選＝不出卡（fail-open 不留黑槽）。
    'bridge': const NowWallSectionSlot(
        enabled: true, everyPages: 2, area: 'topRightRight'),
  };

  // ── 預設值快照（reset 用）──
  static Map<String, dynamic> get defaults => {
        'layoutMode': 'bubble',
        'tourbillonSizeRatio': 0.46,
        'bigImageWidthMin': 0.45,
        'bigImageWidthMax': 0.65,
        'smallImageCount': 2,
        'minImagesPerPage': 3,
        'textFilesPerBarMax': 2,
        'maxTitleBarsPerStack': 8,
        'gapPx': 8,
        'showImageNameOverlay': true,
        'imageAreaRatio': 0.50,
        'sectionSlots': {
          'dream': {'enabled': true, 'everyPages': 1, 'area': 'topRight'},
          'reflection': {'enabled': true, 'everyPages': 2, 'area': 'topRightRight'},
          'pendulum': {'enabled': true, 'everyPages': 1, 'area': 'topRightRight'},
          'flow': {'enabled': true, 'everyPages': 2, 'area': 'topRightRight'},
          'bridge': {'enabled': true, 'everyPages': 2, 'area': 'topRightRight'},
        },
      };

  // ── 盤上位置 ──
  static File? _file;
  static File? _prevFile;
  static Timer? _watcher;
  static DateTime? _lastMtime;

  static Future<File> _ensureFile() async {
    if (_file != null) return _file!;
    final dir = await getApplicationSupportDirectory();
    await Directory(dir.path).create(recursive: true);
    _file = File('${dir.path}/now_wall_rules.json');
    _prevFile = File('${dir.path}/now_wall_rules.prev.json');
    return _file!;
  }

  /// 啟動時載入（main/panel init 呼叫，冪等）＋開啟檔案輪詢監看
  static Future<void> init() async {
    try {
      final f = await _ensureFile();
      if (await f.exists()) {
        instance.applyJson(jsonDecode(await f.readAsString()), notify: false);
        _lastMtime = await f.lastModified();
      }
      _startWatch();
    } catch (_) {
      // fail-open：讀不到檔＝預設值，牆照常畫
    }
  }

  static void _startWatch() {
    _watcher?.cancel();
    _watcher = Timer.periodic(const Duration(seconds: 2), (_) async {
      try {
        final f = _file;
        if (f == null || !await f.exists()) return;
        final m = await f.lastModified();
        // 首次看見檔案（init 時不存在，agent 外部寫入）也要套用
        if (_lastMtime == null || m.isAfter(_lastMtime!)) {
          _lastMtime = m;
          instance.applyJson(jsonDecode(await f.readAsString()));
        }
      } catch (_) {}
    });
  }

  /// 套用一組規則（只認认识的鍵；數值全部硬界 clamp）
  void applyJson(Map<String, dynamic> j, {bool notify = true}) {
    if (j['layoutMode'] is String) {
      final m = j['layoutMode'];
      if (m == 'cell' || m == 'shelf' || m == 'bubble' || m == 'paper' ||
          m == 'roomColumns' || m == 'magazine') {
        layoutMode = m;
      }
    }
    double dget(String k, double lo, double hi, double cur) {
      final v = double.tryParse('${j[k]}');
      return v == null ? cur : v.clamp(lo, hi);
    }

    int iget(String k, int lo, int hi, int cur) {
      final v = int.tryParse('${j[k]}');
      return v == null ? cur : v.clamp(lo, hi);
    }

    layoutMode = const {'cell', 'shelf', 'bubble', 'paper', 'roomColumns', 'magazine', 'newspaper'}.contains(j['layoutMode']) ? j['layoutMode'] : layoutMode;
    tourbillonSizeRatio = dget('tourbillonSizeRatio', 0.20, 0.70, tourbillonSizeRatio);
    bigImageWidthMin = dget('bigImageWidthMin', 0.30, 0.80, bigImageWidthMin);
    bigImageWidthMax = dget('bigImageWidthMax', 0.35, 0.85, bigImageWidthMax);
    if (bigImageWidthMax < bigImageWidthMin) {
      // 上下限顛倒→自動對調（agent 常犯的錯，不紅字、自愈）
      final t = bigImageWidthMin;
      bigImageWidthMin = bigImageWidthMax;
      bigImageWidthMax = t;
    }
    smallImageCount = iget('smallImageCount', 0, 4, smallImageCount);
    minImagesPerPage = iget('minImagesPerPage', 0, 6, minImagesPerPage);
    textFilesPerBarMax = iget('textFilesPerBarMax', 1, 3, textFilesPerBarMax);
    maxTitleBarsPerStack = iget('maxTitleBarsPerStack', 3, 12, maxTitleBarsPerStack);
    gapPx = dget('gapPx', 2, 24, gapPx);
    imageAreaRatio = dget('imageAreaRatio', 0.40, 0.80, imageAreaRatio);
    if (j['showImageNameOverlay'] is bool) {
      showImageNameOverlay = j['showImageNameOverlay'] as bool;
    }
    if (j['memo'] is String) memo = j['memo'] as String;
    _applySectionSlots(j['sectionSlots']);
    if (notify) notifyListeners();
  }

  /// [雜誌化·刀甲] sectionSlots 套用——只認已註冊的槽鍵
  /// （dream/reflection/pendulum/flow/bridge），
  /// 壞槽整個忽略（現值不動）；槽內：enabled 只認 bool、everyPages clamp
  /// 1~6、area 只認枚舉。部分壞鍵＝部分套用（壞的那項留原值）。
  void _applySectionSlots(dynamic raw) {
    if (raw is! Map) return; // 非法型別/缺鍵＝整槽不動（fail-open）
    for (final entry in raw.entries) {
      final key = entry.key as String? ?? '';
      final cur = sectionSlots[key];
      if (cur == null) continue; // 未知槽鍵＝忽略（DSL 擴槽前先註冊）
      final m = entry.value;
      if (m is! Map) continue; // 壞槽＝保留現值
      var enabled = cur.enabled;
      var everyPages = cur.everyPages;
      var area = cur.area;
      if (m['enabled'] is bool) enabled = m['enabled'] as bool;
      final ep = int.tryParse('${m['everyPages']}');
      if (ep != null) everyPages = ep.clamp(1, 6);
      final a = m['area'];
      if (a is String &&
          const {'topRight', 'topRightRight'}.contains(a)) {
        area = a;
      }
      sectionSlots[key] = NowWallSectionSlot(
          enabled: enabled, everyPages: everyPages, area: area);
    }
  }

  Map<String, dynamic> toJson() => {
        'layoutMode': layoutMode,
        'tourbillonSizeRatio': tourbillonSizeRatio,
        'bigImageWidthMin': bigImageWidthMin,
        'bigImageWidthMax': bigImageWidthMax,
        'smallImageCount': smallImageCount,
        'minImagesPerPage': minImagesPerPage,
        'textFilesPerBarMax': textFilesPerBarMax,
        'maxTitleBarsPerStack': maxTitleBarsPerStack,
        'gapPx': gapPx,
        'showImageNameOverlay': showImageNameOverlay,
        'imageAreaRatio': imageAreaRatio,
        'memo': memo,
        'sectionSlots': {
          for (final e in sectionSlots.entries) e.key: e.value.toJson(),
        },
      };

  /// 寫盤（agent 工具專用）：先備份現況 → 套用 → 落盤
  static Future<String> patchAndSave(Map<String, dynamic> patch) async {
    final f = await _ensureFile();
    if (await f.exists()) {
      try {
        await _prevFile?.writeAsString(await f.readAsString());
      } catch (_) {}
      instance.applyJson(jsonDecode(await f.readAsString()), notify: false);
    }
    _lastMtime = null; // 自家寫的不重複觸發 watcher
    instance.applyJson(patch);
    await f.writeAsString(
        const JsonEncoder.withIndent('  ').convert(instance.toJson()));
    _lastMtime = await f.lastModified();
    return '已套用並即時重畫此刻牆（下一輪輪詢 ≤2 秒內生效，通常已是瞬間）';
  }

  /// 回上一版（「回上一次」台詞用）
  static Future<String?> revertToPrev() async {
    final p = _prevFile;
    if (p == null || !await p.exists()) return null;
    final f = await _ensureFile();
    await f.writeAsString(await p.readAsString());
    instance.applyJson(jsonDecode(await p.readAsString()));
    _lastMtime = await f.lastModified();
    return '已回上一版規則';
  }

  static String get schemaDoc => '''
此刻牆規則參數（全部選填，只交要改的鍵）：
- layoutMode: "bubble"(隨機細胞文字圍圖·現行) | "paper"(報紙 BSP 分形排版·0.618 交替切分無單幅大圖) | "roomColumns"(六房欄位·每頁六欄一欄一房) | "magazine"(雜誌報紙版·左封面/右三段/六房頂欄·固定切點+需求微調) | "cell"(大圖+小圖+扁條) | "shelf"(橫向層架)
- tourbillonSizeRatio: 0.20~0.70 陀飛輪正方格佔牆寬比
- bigImageWidthMin/Max: 大圖寬隨機範圍（牆寬比，0.30~0.85，min<max）
- smallImageCount: 0~4 主區小正方圖顆數
- minImagesPerPage: 0~6 每頁保底圖片數
- textFilesPerBarMax: 1~3 一條文字併幾檔
- maxTitleBarsPerStack: 3~12 文字條堆疊上限
- gapPx: 2~24 格子間隙
- showImageNameOverlay: true/false 大圖右下檔名浮層
- imageAreaRatio: 0.40~0.80 圖面積比（paper 模式圖磚機率由此反推；預設 0.50=圖50/文50，Blue 12-08 拍板）
- memo: 自由文字（給下次的自己留話）
- sectionSlots: 版位槽（雜誌化專欄）——每槽 {enabled, everyPages(1~6), area}
  - dream: 夢境欄（門）——預設 topRight·每面
  - reflection: 反思簡訊（鐘擺）——預設 topRightRight·每 2 面
  - pendulum: 鐘擺簡訊條——預設 topRightRight·每面（2~4 條一行式窄條；無資料不出條）
  - flow: 心流驚喜位——預設 topRightRight·每 2 面（冷檔近鄰破格引文卡；查無命中不出卡）
  - bridge: 橋專訪——預設 topRightRight·每 2 面（對話起承轉合大字引文卡；一週≤3 篇稀缺、無候選不出卡）
  - area 枚舉: "topRight" | "topRightRight"（未知槽鍵/壞值忽略）''';
}
