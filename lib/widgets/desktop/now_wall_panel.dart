/// 桌面此刻牆面板（搬家清單延伸 2026-12-02：桌面右 2/3 版面比照手機端此刻牆）
///
/// Blue 設計令：桌面首頁大圖卡縮小一半集中左 1/3，右 2/3 全部比照手機端此刻牆
/// 呈現。本面板＝右側牆本體：纵向翻頁的 DominoWall（骨牌牆），內容組裝走共用層
/// now_wall.dart（與手機端同一套砖型/內容規則/敏感過濾/縮圖/夢磚/陀飛輪）。
///
/// 資料源＝桌面進程內 AssetIndexService（gateway 未啟動也活）：
///   池 = 安全圖片 + 安全文字檔（isSensitiveAssetForWall 攔敏感、isJunkFolder 跳垃圾、
///   文字 ≤256KB），modified 新→舊排序（§8.8b 最新優先）。
///   縮圖 = resizeToJpegForWall(720) 背景 Isolate，LRU 上限。
///   夢列 = now_content.pickRecentRealDreams（生命樹真夢，與手機時刻磚同源過濾）。
///   里程碑 = PairedDesktopStore 最新 pairedAt。
/// vaultChanged → 自動重掃（debounce 3s）；每 60s 刷新當前時刻格。
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../services/mobile/carousel/domino_engine.dart';
import '../../services/now/now_content.dart';
import '../../services/now/now_wall.dart';
import '../../services/now/now_wall_rules.dart';
import 'wall_paper/newspaper_wall.dart';
import 'wall_paper/calendar_slot_card.dart'; // [Blue 12-29 令] 03 鐘擺整欄＝行事曆（含 WallSectionLabel 殼）
import 'wall_paper/hero_card.dart';
import 'wall_paper/door_card.dart';
import 'wall_paper/clock_card.dart';
import 'wall_paper/mini_lists_card.dart';
import 'wall_paper/mind_card.dart';
import 'wall_paper/soul_card.dart';
import 'wall_paper/bridge_card.dart';
import 'package:bridge_app/services/life_tree/life_tree_store.dart';
import 'package:bridge_app/screens/bridge_desktop_screen.dart';
import 'wall_paper/quiet_read_dialog.dart';
import 'wall_paper/wall_paper_data.dart';
import 'wall_paper/wall_paper_data_feed.dart';
import '../../services/brain_container/brain_database.dart';
import '../../services/paired_desktop_store.dart';
import '../../services/vector_db/asset_index_service.dart';
import '../../services/vector_db/hybrid_search_service.dart';
import '../../services/vector_db/vector_sketch_service.dart';
import 'desktop_domino_wall.dart'; // [12-02 六規則] 桌面專用排版引擎
import '../../theme/bridge_design_system.dart';
import '../../theme/tier.dart';
import '../../theme/tier_style.dart';

class NowWallPanel extends StatefulWidget {
  const NowWallPanel({super.key});

  /// [測試掛鉤] 預熱靜讀快取——widget test 用假資料 pump 整個 panel，
  /// 驗「點殼→彈窗全文」活體鏈（不觸 DB、不碰產品路徑）。
  @visibleForTesting
  static void debugWarmPaper(WallPaperData data) {
    _NowWallPanelState._cachePaper = data;
    _NowWallPanelState._cacheWarmed = true;
  }

  @override
  State<NowWallPanel> createState() => _NowWallPanelState();
}

class _NowWallPanelState extends State<NowWallPanel> {
  // ═══ [12-11 卡頓刀·快取層] 跨掛載資料快取 ═══
  // 病根（Blue 抓包）：切頁＝整頁 unmount→回首頁 initState 全量重跑
  // （_rescan 過濾 14k 池＋feed 七槽重組＋vision 重發）＝每次回首頁都重載、
  // 時鐘跟著首繪卡頓。刀＝靜態快取：下次掛載首幀直接端舊資料（零卡），
  // 背後照跑 _rescan/_refreshPaperData 無感換新（資料新鮮度不降，
  // vaultChanged 推播鏈照舊）。純快取非第二真相源：寫入只來自真相源原路。
  static List<Map<String, dynamic>> _cachePool = const [];
  static WallPaperData _cachePaper = WallPaperData.empty();
  static List<Map<String, String>> _cacheDreams = const [];
  static List<Map<String, String>> _cacheDreamCards = const [];
  static List<Map<String, String>> _cacheReflCards = const [];
  static List<Map<String, String>> _cachePendulums = const [];
  static DateTime? _cachePairedAt;
  static bool _cacheWarmed = false; // 首次成功裝填過才啟用（冷啟不裝假資料）

  void _primeFromCache() {
    if (!_cacheWarmed) return;
    _pool = _cachePool;
    _paperData = _cachePaper;
    _dreams = _cacheDreams;
    _dreamCards = _cacheDreamCards;
    _reflCards = _cacheReflCards;
    _pendulumSignals = _cachePendulums;
    _pairedAt = _cachePairedAt;
    _loading = false; // 首幀即有牆——不再白牆等重載
  }

  void _warmCache() {
    _cachePool = _pool;
    _cachePaper = _paperData;
    _cacheDreams = _dreams;
    _cacheDreamCards = _dreamCards;
    _cacheReflCards = _reflCards;
    _cachePendulums = _pendulumSignals;
    _cachePairedAt = _pairedAt;
    _cacheWarmed = true;
  }

  static const _itemsPerPageFloor = 28; // [12-02 六規則] 素材量要夠排滿層架（保底）
  // [2026-12-07 Blue 放大令] 每頁素材量＝響應式：視窗越大每頁給越多素材
  // （BSP 細胞自然變小變多）。原寫死 28 → 視窗放大只是把細胞放大＝內容沒變多。
  // 座標系：面積密度（素材/千px²）×牆面積＝當頁素材量。
  //   900×700（現行測試基準）→ 28  |  1725×705（2560 窗右牆）→ 54
  //   1200×800 → 42              |  2160×705（3840 窗右牆）→ 67
  // 下限 28＝基準不縮水；上限 110＝單頁過厚翻頁體驗崩壞（大池分頁翻不完）。
  // 無窮尺寸防護：無界 parent（Row 直下無 SizedBox）會讓 biggest=∞，
  // infinity.round() 會 throw——退回視覺基準 900×700。
  static int _itemsPerPageFor(Size size) => size.isFinite
      ? (_kPerPageDensity * size.width * size.height / 1000000)
          .round()
          .clamp(_itemsPerPageFloor, 110)
      : _itemsPerPageFloor;
  static const _kPerPageDensity = 44.0;
  static const _imageCacheCap = 80;
  static const _thumbMaxPx = 1440; // [12-02 Blue 令] 永遠1080以上（大圖細胞 Retina 2x 實需）

  List<Map<String, dynamic>> _pool = const [];
  final Map<String, Uint8List> _imageCache = {}; // path → jpeg 縮圖
  final Map<String, String> _textCache = {}; // path → 全文
  final Map<String, String> _absPathOf = {}; // path → 解析出的絕對路徑
  /// [2026-12-08 圖磚三級 fallback] path → vision 判讀原文（照片視覺判讀線
  /// 產出＝asset_index.content_text；_rescan 掃描期一次批次預載，
  /// 渲染期零 IO——照 textCache 既有 pattern）。
  final Map<String, String> _visionCache = {};
  final Set<String> _inflight = {};
  List<Map<String, String>> _dreams = const [];
  // [12-07 雜誌化·刀乙/丙] 專欄卡素材（夢境欄＋反思簡訊）——panel 萃取
  // 一次、全牆共用（引擎純組裝零 IO；萃取走 now_content 真相源）
  List<Map<String, String>> _dreamCards = const [];
  List<Map<String, String>> _reflCards = const [];
  // [2026-12-08 五環節版位落地·刀一] 鐘擺簡訊條素材（腦庫 pendulums 房間
  // 近期 2~4 條）——panel 萃取一次、全牆共用；fail-open：不足 2 條＝
  // 空表（pickRecentPendulums 已擋），牆上整條不出。
  List<Map<String, String>> _pendulumSignals = const [];
  // [2026-12-08 五環節版位落地·刀2] 心流驚喜卡素材（panel 後台語意
  // 近鄰檢索 × 90 天冷檔過濾 top-1）。null＝查無/引擎掛＝整格不出
  // （fail-open 不留黑槽）。檢索走後台未來式（unawaited），牆先畫、
  // 命中到貨再 setState 補卡——不卡 UI 首繪。
  Map<String, String>? _flowCard;
  /// [刀2] 檢索去抖：同 key 不重查（_rescan 高頻重入防護）
  String _flowQueryKey = '';
  // [2026-12-08 五環節版位落地·刀5] 橋專訪素材（conversations.json 起承
  // 轉合偵測 → 一週≤3 篇稀缺閘）。空＝不出卡（fail-open：讀不到/壞 JSON/
  // 無候選＝空表，牆上整格不留黑槽）。panel 萃取一次、全牆共用（引擎
  // 純組裝零 IO——pickBridgeInterviews 純函數在 now_content 真相源）。
  List<Map<String, String>> _interviews = const [];
  DateTime? _pairedAt;
  late final ScrollController _scrollController;
  int _page = 0;
  bool _pageSyncing = false; // 程式定位捲動中不回寫 _page（防抖）
  bool _loading = true;
  late final PageController _pageController;
  Timer? _slotTimer;
  StreamSubscription? _vaultSub;

  /// [12-09 報紙化·工單E] 七槽真資料（WallPaperDataFeed.build 產物）。
  /// null/empty → 卡走 D1 降級（現行為）；_rescan 節奏重刷。
  WallPaperData _paperData = WallPaperData.empty();

  /// 當前時刻格（每分鐘刷新）——全牆共用同一 slot（比照手機端）。
  late DateTime _slotTick;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    // [12-07 四輪令·刀C] 連續滾動制：一條 SingleChildScrollView 串接所有
    // 頁面（頁高=viewport 高），ScrollNotification 依 offset/頁高換算
    // 當前頁——維持 _page 頁碼與 _prefetchFrom 預取邏輯完全不變。
    _scrollController = ScrollController();
    _scrollController.addListener(_onScrollChanged);
    _slotTick = DateTime.now();
    // [12-11 卡頓刀] 快取命中→首幀即有牆（背後 _init 照跑換新）
    _primeFromCache();
    // [自然語言排版框架] 規則檔載入＋輪詢監看（冪等，agent 寫盤即重畫）
    unawaited(NowWallRules.init());
    _init();
  }

  Future<void> _init() async {
    // 里程碑起算（fail-open：無配對記錄＝null，時刻磚不顯示里程碑標籤）
    unawaited(_loadPairedAt());
    await _rescan();
    // vault 變動 →  debounce 重掃（比照手機端推播自動刷新）
    _vaultSub = AssetIndexService().vaultChanged.listen((_) {
      _debounceRescan();
    });
    // 每分鐘刷新當前時刻格（骨牌韻律換格）
    _slotTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() => _slotTick = DateTime.now());
    });
  }

  Timer? _debounce;
  void _debounceRescan() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 3), () {
      if (mounted) _rescan();
    });
  }

  Future<void> _loadPairedAt() async {
    try {
      final all = await PairedDesktopStore.getAll();
      if (all.isEmpty) return;
      all.sort((a, b) => b.pairedAt.compareTo(a.pairedAt));
      if (mounted) setState(() => _pairedAt = all.first.pairedAt);
    } catch (_) {
      // fail-open：讀不到＝無里程碑（誠實不編相伴天數）
    }
  }

  /// 重掃素材池（比照 gateway vaultList forWall 過濾規則）＋預取前幾頁圖文。
  Future<void> _rescan() async {
    try {
      final svc = AssetIndexService();
      await svc.loadManifests();
      final files = svc.allFiles
          .where((mf) => !VectorSketchService.isJunkFolder(mf.path))
          .where((mf) {
        final p = mf.path.toLowerCase();
        // [2026-12-08 四刀·補刀] 備份檔永不牆上牆：.bak/.bak.日期/... 全是
        // 同一資料的舊副本（yingbenbu-today-tasks.json.bak.20261107journal
        // 洗版實錘）——生活歷史只收正本，備份歸備份區。
        if (RegExp(r'\.bak([^\w]|$)').hasMatch(p)) return false;
        if (isSensitiveAssetForWall(p)) return false; // 敏感攔（白名單制反過來）
        final ext = p.split('.').last;
        if (kWallImgExts.contains(ext)) return true;
        return kWallTextExts.contains(ext) && mf.size <= kWallMaxTextBytes;
      }).toList();
      files.sort((a, b) => b.modified.compareTo(a.modified)); // 新→舊
      // [2026-12-09 md5 鏡像池層去重·根治刀] 同內容鏡像副本（路徑不同、
      // file_hash 相同——備份目錄/工作區 sync 副本）在池層一次剔除：
      // 既有「標題群鑰＋內文指紋」去重只管文字，圖片與同檔名不同路徑的
      // 鏡像會逃脫；hash＝內容身份，進牆前就擋（任何磚型都吃得到）。
      // hash 來源＝asset_index.file_hash（內容 SHA256；3616/13922 筆有
      // 值），join 鍵＝相對路徑＋root/相對雙鍵（比照 _loadVisionDescriptions
      // 既有 pattern）。池項統一欄位名 'hash'：未命中＝null＝fail-open 不
      // 去重（hash 覆蓋率未滿，不能因缺指紋吞素材）。ManifestFile.toJson
      // 自帶的 'hash' 是 size_mtime 快指紋——非內容身份（同 size+mtime 的
      // 不同檔會誤殺），一律覆寫不用。
      final hashByKey = _fileHashIndex();
      // [2026-12-18 標籤驅動此刻牆·刀3] asset_index.tags 一次撈全 → join
      // 鍵表（雙鍵：相對路徑＋root/相對，比照 _fileHashIndex 既有 pattern）。
      // fail-open：DB 未開/查詢炸＝空表＝池項 tags 空＝牆退回路徑規則
      // （現行為不破壞）。手動歸屬/一鍵重貼後 vaultChanged 推播重掃即吃到。
      final tagsByKey = AssetIndexService().getAllTagsIndex();
      final pool = <Map<String, dynamic>>[];
      for (final mf in files) {
        final withTags = mf.tags.isEmpty
            ? (mf.copyWithTags(tagsByKey[mf.path] ??
                tagsByKey['${mf.folder}/${mf.path}'] ??
                const []))
            : mf;
        final j = withTags.toJson();
        j['kind'] =
            kWallImgExts.contains(mf.path.toLowerCase().split('.').last)
                ? 'image'
                : 'text';
        final jp = j['path'] as String? ?? '';
        j['hash'] = jp.isEmpty
            ? null
            : (hashByKey[jp] ??
                hashByKey['${j['folder'] as String? ?? ''}/$jp']);
        pool.add(j);
      }
      // 同 hash 只留池序第一筆（池已新→舊＝留最新，與既有「最新代表上
      // 牆」先到先得語意一致）；無/空 hash 一律保留（fail-open）。
      final deduped = wallHashDedup(pool);
      if (!mounted) return;
      setState(() {
        _pool = deduped;
        _loading = false;
      });
      _warmCache(); // [12-11 卡頓刀] 池裝進快取（下次掛載首幀即有牆）
      _loadVisionDescriptions(deduped);
      // 夢列（now_content 真夢過濾，全牆共用一份）＋反思列（深夢結論卡）
      // [2026-12-08 五環節·刀3 門輪播] 7 日輪播：池放大到 7 天一週份，
      // 「今日本命卡」= 以日序做種子在池中決定性選一（同一天重畫一致、
      // 隔天自動換下一張）——門專欄不再每面固定同一張。其餘卡照新→舊補位。
      final picked = pickRecentRealDreams(limit: 7);
      final fresh = [
        for (final d in picked)
          {
            'conclusion': d['conclusion'] as String? ?? '',
            'decision': d['decision'] as String? ?? '',
            'createdAt': d['createdAt'] as String? ?? '',
          },
      ];
      // [2026-12-08 五環節·刀3 門輪播收尾] 池已放大到 7 日份（上層 limit:7）。
      // 排序：最新在前（池本就新→舊）；「今日本命卡」由 domino 端
      // _cardIndexFor(seedKey,'dream') 在池中決定性選一——池變大=輪播真正
      // 有得輪（原 3 張池=每面固定同一張的病根）。此處不動順序＝誠實新→舊。
      final ordered = fresh;
      // [12-07 雜誌化·刀乙] 夢境專欄卡素材（topRight 版位＝時鐘右欄第一位）
      final List<Map<String, String>> dreamCards = [
        for (final d in ordered)
          <String, String>{
            'conclusion': d['conclusion'] as String,
            'decision': d['decision'] as String,
            'createdAt': d['createdAt'] as String,
          },
      ];
      // [12-07 雜誌化·刀丙] 反思簡訊卡素材（topRightRight 版位＝夢境卡右側；
      // 深夢結論卡＝「安靜時刻」反思真相源，dream_once_tool 落庫約定）。
      // 敏感攔紅線註記：資料直接來自 LifeTreeStore（不經 vault 檔路徑），
      // 比照手機版夢磚先例＝白名單內，不走 isSensitiveAssetForWall。
      final List<Map<String, String>> reflCards = [
        for (final r in pickRecentReflections(limit: 3))
          <String, String>{
            'conclusion': r['conclusion'] as String? ?? '',
            'decision': r['decision'] as String? ?? '',
            'createdAt': r['createdAt'] as String? ?? '',
          },
      ];
      if (fresh.isNotEmpty || _dreams.isEmpty) {
        if (mounted) setState(() => _dreams = fresh);
      }
      if (dreamCards.isNotEmpty || _dreamCards.isEmpty) {
        if (mounted) setState(() => _dreamCards = dreamCards);
      }
      if (reflCards.isNotEmpty || _reflCards.isEmpty) {
        if (mounted) setState(() => _reflCards = reflCards);
      }
      // [2026-12-08 五環節版位落地·刀一] 鐘擺簡訊條素材：腦庫 pendulums
      // 房間直讀近期 2~4 條（pickRecentPendulums 已擋不足 2 條＝空表）。
      // 敏感攔紅線註記：資料直接來自 BrainDatabase memories 表（不經
      // vault 檔路徑），比照手機版夢磚先例＝白名單內，不走
      // isSensitiveAssetForWall。
      final pendulums = [
        for (final p in pickRecentPendulums())
          <String, String>{
            'label': (p['label'] ?? '').toString(),
            'text': (p['text'] ?? '').toString(),
            'createdAtMs': (p['createdAtMs'] ?? '').toString(),
          },
      ];
      // fail-open 讓舊資下架：新掃描空 → 舊條收回（牆上不留過期擺錘）
      if (mounted) setState(() => _pendulumSignals = pendulums);
      // [2026-12-08 五環節版位落地·刀2] 心流驚喜位素材——後台檢索
      // （未來式不卡 UI）：query＝本期牆第一篇文字磚內容摘要（規格
      // 刀2），候選＝HybridSearchService 語意近鄰 → 90 天冷檔閘 ×
      // 相似度閘 → top-1。全 try-catch 包住：查無/引擎掛/DB 未開＝
      // 舊卡下架＋不出卡不留黑槽（fail-open 鐵則）。
      unawaited(_refreshFlowCard(pool));
      // [2026-12-08 五環節版位落地·刀5] 橋專訪素材——conversations.json
      // 直讀萃取（後台未來式不卡 UI；純函數萃取在 now_content 真相源）。
      unawaited(_refreshInterviews());
      // [12-09 報紙化·工單E] 七槽真資料重刷（後台未來式：每槽 try-catch
      // →null，feed 失敗＝沿用全 null D1 降級，永不炸牆）。與 _rescan 同
      // 節奏（vaultChanged debounce 也會走到這裡）。
      unawaited(_refreshPaperData());
      _warmCache(); // [12-11 卡頓刀] 夢/反思/鐘擺全場裝cache（覆寫上面池裝填，一次到位）
      _prefetchFrom(_page);
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// [工單E] WallPaperDataFeed.build → _paperData（mounted 才 setState）。
  Future<void> _refreshPaperData() async {
    try {
      final data = await WallPaperDataFeed.build();
      if (!mounted) return;
      setState(() => _paperData = data);
      _cachePaper = data; // [12-11 卡頓刀] 七槽到貨補裝快取
    } catch (_) {
      // fail-open：沿用舊值（empty＝全 null D1 降級）
    }
  }

  /// [刀5] 橋專訪素材萃取（IO 端）：bridge_state/conversations.json →
  /// pickBridgeInterviews 純函數（起承轉合偵測 × 7 天鮮度 × 一週≤3 篇
  /// 稀缺閘）。全 try-catch：檔不在/讀不到/壞 JSON＝空表＝舊卡下架不出
  /// 新卡（fail-open 不留黑槽不炸牆）。路徑比照 time_sense_service 同源
  /// （getApplicationSupportDirectory + bridge_state/conversations.json）。
  Future<void> _refreshInterviews() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File('${dir.path}/bridge_state/conversations.json');
      if (!await f.exists()) {
        if (mounted) setState(() => _interviews = const []);
        return;
      }
      final raw = await f.readAsString();
      final picked = pickBridgeInterviews(raw);
      if (!mounted) return;
      setState(() => _interviews = picked);
    } catch (_) {
      // fail-open：讀不到＝舊訪談卡收回不出（不留黑槽不炸牆）
      if (mounted) setState(() => _interviews = const []);
    }
  }

  /// [2026-12-08 五環節版位落地·刀2] 心流驚喜位素材萃取（後台執行，
  /// 未來式不卡 UI）：query＝本期牆第一篇文字磚內容摘要 →
  /// HybridSearchService 語意近鄰（memories＋agent_memories 兩路）→
  /// pickFlowSurpriseCard 純函數（90 天冷檔閘 × 相似度閘 → top-1）。
  /// 同 query 去抖不重查（_rescan 高頻重入防護）；mounted 才 setState。
  /// 全 try-catch：引擎掛/DB 未開/查無＝舊卡下架不出新卡（fail-open
  /// 不留黑槽）。
  Future<void> _refreshFlowCard(List<Map<String, dynamic>> pool) async {
    try {
      final query = _flowQueryFor(pool);
      if (query.isEmpty || query == _flowQueryKey) return;
      _flowQueryKey = query;
      final results = await HybridSearchService.instance.search(
        query: query,
        mode: SearchMode.semantic,
        limit: 12,
      );
      final card = pickFlowSurpriseCard(results.memoryHits);
      if (!mounted) return;
      setState(() => _flowCard = card);
    } catch (_) {
      // fail-open：引擎掛＝心流卡收回不出（不留黑槽不炸牆）
      if (mounted) setState(() => _flowCard = null);
    }
  }

  /// [刀2] 檢索語句＝本期牆第一篇文字磚內容摘要（pool 新→舊，第一個
  /// 文字項＝本期主題磚）。只取前 512 字（embedQuery 摘要夠用）；讀不到
  /// 檔＝空語句＝本期不出卡（誠實不硬湊）。同步快讀單檔，掃描期可承受。
  String _flowQueryFor(List<Map<String, dynamic>> pool) {
    for (final f in pool) {
      if (!wallIsTextFile(f)) continue;
      final p = f['path'] as String? ?? '';
      if (p.isEmpty) continue;
      final abs = _absPathOf[p] ?? _resolveAbs(f);
      if (abs.isEmpty) continue;
      try {
        final s = File(abs).readAsStringSync();
        if (s.trim().isEmpty) continue;
        _absPathOf[p] = abs;
        return s.length > 512 ? s.substring(0, 512) : s;
      } catch (_) {}
    }
    return '';
  }

  /// 池項目 → 絕對路徑解析（比照 gateway vaultFile：path 絕對 → folder/path 後備）。
  String _resolveAbs(Map<String, dynamic> f) {
    final path = f['path'] as String? ?? '';
    if (path.startsWith('/') && File(path).existsSync()) return path;
    final folder = f['folder'] as String? ?? '';
    if (folder.isNotEmpty) {
      final cand = '$folder/$path';
      if (File(cand).existsSync()) return cand;
    }
    return '';
  }

  /// 預取從 [from] 起連續 3 頁的圖縮圖＋文字全文（比照手機端 _prefetchFrom）。
  void _prefetchFrom(int from) {
    final end = (from + 3).clamp(0, _pageCount);
    for (var p = from; p < end; p++) {
      for (final f in _slice(p)) {
        final path = f['path'] as String? ?? '';
        if (path.isEmpty) continue;
        if (wallIsTextFile(f)) {
          _ensureText(path, f);
        } else {
          _ensureThumb(path, f);
        }
      }
    }
    // hero 保底：全池前 8 筆圖一律列入縮圖請求（池已新→舊排序＝最新優先）
    var budget = 8;
    for (final f in _pool) {
      if (budget <= 0) break;
      if (wallIsTextFile(f)) continue;
      final path = f['path'] as String? ?? '';
      if (path.isNotEmpty && !_imageCache.containsKey(path)) {
        budget--;
        _ensureThumb(path, f);
      }
    }
  }

  Future<void> _ensureThumb(String path, Map<String, dynamic> f) async {
    if (_imageCache.containsKey(path) || _inflight.contains(path)) return;
    _inflight.add(path);
    try {
      final abs = _absPathOf[path] ?? _resolveAbs(f);
      if (abs.isNotEmpty) {
        _absPathOf[path] = abs;
        final bytes = await File(abs).readAsBytes();
        final thumb = await resizeToJpegForWall(bytes, _thumbMaxPx);
        if (thumb != null && mounted) {
          setState(() => _imageCachePut(path, thumb));
        }
      }
    } catch (_) {
      // fail-open：讀不到圖＝磚顯示圖示佔位（誠實不造假）
    } finally {
      _inflight.remove(path);
    }
  }

  Future<void> _ensureText(String path, Map<String, dynamic> f) async {
    if (_textCache.containsKey(path) || _inflight.contains(path)) return;
    _inflight.add(path);
    try {
      final abs = _absPathOf[path] ?? _resolveAbs(f);
      if (abs.isNotEmpty) {
        _absPathOf[path] = abs;
        final txt = await File(abs).readAsString();
        if (mounted) setState(() => _textCache[path] = txt);
      }
    } catch (_) {
      // fail-open：讀不到全文＝磚顯檔名（誠實）
    } finally {
      _inflight.remove(path);
    }
  }

  void _imageCachePut(String path, Uint8List bytes) {
    _imageCache.remove(path);
    _imageCache[path] = bytes;
    while (_imageCache.length > _imageCacheCap) {
      _imageCache.remove(_imageCache.keys.first);
    }
  }

  /// [2026-12-09 md5 鏡像池層去重] asset_index.file_hash（內容 SHA256）
  /// 一次撈全 → join 鍵表。雙鍵：相對路徑（file_path 原值）＋
  /// `folder_root/file_path` 組合鍵——比照 _loadVisionDescriptions 的
  /// 既有 join pattern（同一 DB、同樣的鍵形，路徑絕對/相對兩態都吃得到）。
  /// fail-open：腦庫未開/舊 schema 無欄/查詢炸＝空表（全池 hash=null，
  /// wallHashDedup 不去重——牆照畫，永不因 DB 狀態炸牆）。
  Map<String, String> _fileHashIndex() {
    final db = BrainDatabase.instance.tryDb;
    if (db == null) return const {};
    try {
      final rows = db.select(
        "SELECT file_path, folder_root, file_hash FROM asset_index "
        "WHERE COALESCE(file_hash,'') != ''",
      );
      final byKey = <String, String>{};
      for (final r in rows) {
        final fp = r['file_path'] as String? ?? '';
        final h = (r['file_hash'] as String? ?? '').trim();
        if (fp.isEmpty || h.isEmpty) continue;
        byKey[fp] = h;
        final root = r['folder_root'] as String? ?? '';
        if (root.isNotEmpty && !fp.startsWith('/')) {
          byKey['$root/$fp'] = h;
        }
      }
      return byKey;
    } catch (_) {
      // fail-open：舊 schema 無 file_hash 欄＝去重靜默關閉（誠實降級）
      return const {};
    }
  }

  /// [2026-12-08 圖磚三級 fallback ①] vision 判讀批次預載。
  /// 讀取路徑＝現成 asset_index 表（VisionEmbeddingPipeline 落的
  /// content_text／embed_source='content'），腦庫未開＝fail-open 空 Map
  /// （圖磚走白話日期 fallback，永不炸牆）。掃描期一次、渲染期零 IO。
  void _loadVisionDescriptions(List<Map<String, dynamic>> pool) {
    _visionCache.clear();
    if (pool.isEmpty) return;
    final db = BrainDatabase.instance.tryDb;
    if (db == null) return;
    try {
      final rows = db.select(
        "SELECT file_path, folder_root, content_text FROM asset_index "
        "WHERE COALESCE(embed_source,'') IN ('content','vision','identity') "
        "AND LOWER(COALESCE(file_ext,'')) IN "
        "('.jpg','.jpeg','.png','.gif','.webp','.heic','.heif','.mp4','.mov') "
        "AND COALESCE(content_text,'') != ''",
      );
      if (rows.isEmpty) return;
      final byKey = <String, String>{};
      for (final r in rows) {
        final fp = r['file_path'] as String? ?? '';
        final txt = (r['content_text'] as String? ?? '').trim();
        if (fp.isEmpty || txt.isEmpty) continue;
        byKey[fp] = txt;
        final root = r['folder_root'] as String? ?? '';
        if (root.isNotEmpty && !fp.startsWith('/')) {
          byKey['$root/$fp'] = txt;
        }
      }
      for (final f in pool) {
        final p = f['path'] as String? ?? '';
        if (p.isEmpty || _visionCache.containsKey(p)) continue;
        final t = byKey[p] ?? byKey['${f['folder'] ?? ''}/$p'];
        if (t != null) _visionCache[p] = t;
      }
    } catch (_) {
      // fail-open：讀不到判讀＝走白話日期，永不炸牆
    }
  }

  Size _wallSize = Size.zero; // [2026-12-07] build 捕獲牆面尺寸 → 每頁素材量
  int get _perPage => _itemsPerPageFor(
      _wallSize == Size.zero ? const Size(900, 700) : _wallSize);

  int get _pageCount => wallPageCount(_pool, perPage: _perPage);
  /// [2026-12-02 Blue 細胞化令] 每頁保底 3 張圖（1大＋2小細胞）。
  /// 池近期全是文字檔時，用決定性抽樣（頁號做種子偏移）把全池較新的圖
  /// 換入頁尾文字位——同一頁每次結果相同（不閃跳），相鄰頁自動錯開取圖。
  List<Map<String, dynamic>> _slice(int p) {
    final out = _dedupPage(
        _pool.skip(p * _perPage).take(_perPage).toList(), _pool, p);
    final imgCount = out.where((f) => !wallIsTextFile(f)).length;
    if (imgCount >= 3) return out;
    // 只在已預取的範圍抽（hero 保底＝池內最新 8 張已列入縮圖請求）
    final allImages = _pool.where((f) => !wallIsTextFile(f)).take(8).toList();
    if (allImages.isEmpty) return out;
    for (var k = imgCount; k < 3; k++) {
      final pick = allImages[(p * 3 + k * 7 + 3) % allImages.length];
      final pk = pick['path'] as String?;
      if (pk == null || out.any((f) => f['path'] == pk)) continue;
      final lastText = out.lastIndexWhere((f) => wallIsTextFile(f));
      if (lastText < out.length ~/ 2) break; // 頁內文字太少就不硬換
      out.removeAt(lastText);
      out.add(pick);
    }
    return out;
  }

  /// [2026-12-08 五環節版位落地·刀一] 選題去重公式（純函數）——同來源群
  /// （同父目錄＋檔名去日期後綴主幹）一面牆最多 2 筆。超額不丟棄：順延
  /// 至後頁（池序新→舊不變），後頁 _slice 重跑配額＝自然接手。
  /// 純邏輯抽在 top-level `wallDedupGroupKey`/`wallDedupPage`（可測試），
  /// 本方法只是轉接（保持 _slice 呼叫點零語感變化）。
  List<Map<String, dynamic>> _dedupPage(
      List<Map<String, dynamic>> pageItems,
      List<Map<String, dynamic>> pool,
      int pageIndex) {
    // [12-08 洗版刀] 群鑰升級＝標題優先：同文案不同檔（例：真相源每日條目
    // ×N 檔）=同群，一面牆限額 2。文字未預取時 fallback 路徑鑰（行為不退回）。
    return wallDedupPage(pageItems, pool,
        backfillFrom: pageIndex * pageItems.length,
        priorPages: pageIndex == 0
            ? const []
            : _pool.take(pageIndex * _perPage).toList(),
        titleOf: (f) {
          final p = f['path'] as String? ?? '';
          return plainFileTitle(_textCache[p], p.split('/').last);
        });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _slotTimer?.cancel();
    _vaultSub?.cancel();
    _scrollController.removeListener(_onScrollChanged);
    _scrollController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  /// [12-07 四輪令·刀C] 滾動位置 → 當前頁換算（scrollOffset / 頁高）。
  /// 頁碼變了才 setState＋預取（_prefetchFrom 邏輯照舊）。
  void _onScrollChanged() {
    if (_pageSyncing || !_scrollController.hasClients) return;
    final vh = _scrollController.position.viewportDimension;
    if (vh <= 0) return;
    final p = (_scrollController.offset / vh).floor().clamp(0, _pageCount - 1);
    if (p != _page && mounted) {
      setState(() => _page = p);
      _prefetchFrom(p);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    final now = _slotTick;
    // 當前時刻格（engine 既有公開 slotForTime＋planForDay，比照 currentSlot 組法）
    final kNow = DominoEngine.slotForTime(now);
    final slot = DominoEngine.planForDay(now).firstWhere((s) => s.k == kNow);
    return Column(
      children: [
        // 牆頭：頁碼指示（比照手機端「載入中 · N 則」）
        // [12-09 報紙化] newspaper 制＝單頁七卡、報頭自帶期數，
        // 舊牆頭（池計數/頁碼）與報頭重複訊息 → 收掉（同頁訊息不重疊）。
        if (NowWallRules.instance.layoutMode != 'newspaper')
        // [2026-12-07 五輪令·縫對齊刀] 定高 20（原 Padding bottom:8 隨字形
        // 浮動＝不定高）。對齊帳：NowWallPanel 頂＝帶頂 T（Row stretch 保證
        // 與左 Wrap 同頂）→ 牆 chrome＝20(本列)+2(頁 padding)=22 →
        // 時鐘磚高 346 → 時鐘底＝T+368＝左卡第二行底（縫頂邊）＝縫貫穿。
        // cardCaption 12pt/w400 實高≤14 → 20pt 容器零溢出（測試鎖）。
        SizedBox(
          height: 20, // 定高（cardCaption 12pt + 8pt 餘量，取代原 bottom:8）
          child: Row(children: [
            Icon(Icons.apps_outlined, size: 15, color: colors.textTertiary),
            const SizedBox(width: 6),
            Text(
              _loading ? '載入中' : '此刻牆 · ${_pool.length} 則',
              style: TierStyle.of(context, Tier.cardCaption)
                  .toTextStyle()
                  .copyWith(color: colors.textTertiary),
            ),
            const Spacer(),
            Text(
              '第 ${_page + 1}/$_pageCount 面',
              style: TierStyle.of(context, Tier.cardCaption)
                  .toTextStyle()
                  .copyWith(color: colors.textTertiary),
            ),
          ]),
        ),
        Expanded(
          // [2026-12-02 自然語言排版框架] 規則盤變動→整牆重畫（小橋改一參數即見）
          // [2026-12-07 放大令] LayoutBuilder 捕獲牆面尺寸→每頁素材量響應式：
          // 視窗變大＝每頁給更多素材（更多細胞），不是把細胞放大。
          child: LayoutBuilder(
            builder: (context, wallBox) {
              if (_wallSize != wallBox.biggest) {
                // 僅尺寸真變時 setState（post-frame 防 build 內同步 setState）
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _wallSize != wallBox.biggest) {
                    setState(() {
                      _wallSize = wallBox.biggest;
                      // 每頁量變大→總頁數變少，當前頁可能越界（頁碼超總頁）→夾回
                      if (_page >= _pageCount) _page = _pageCount - 1;
                    });
                    // [刀C] 頁高變了→把滾動位置重錨到當前頁頂
                    // （程式定位捲動中 _pageSyncing 防抖：不回寫 _page）
                    if (_scrollController.hasClients) {
                      _pageSyncing = true;
                      _scrollController.jumpTo(
                          _page * _scrollController.position.viewportDimension);
                      _pageSyncing = false;
                    }
                    _prefetchFrom(_page);
                  }
                });
              }
              return ListenableBuilder(
            listenable: NowWallRules.instance,
            builder: (context, _) => NowWallRules.instance.layoutMode ==
                    'newspaper'
                // [12-09 報紙化] 七卡定製外殼（盲選設計 1:1）：單頁制、
                // 不吃分頁/頁碼（七卡資料直填，槽空=D1 程序化降級）。
                // 舊版面（bubble/paper/magazine…）完全不受影響，旗標可回切。
                // ⚠️ 七卡血肉必顯式掛上（外殼 default=素色骨架佔位非卡本體；
                // 整牆渲染測試有內容＝教訓，12-09 實牆空框病根）。
                ? NewspaperWall(
                    // [12-09 工單E] 七槽真資料接上（_paperData 各槽 null
                    // → 卡內部 D1 降級＝現行為）。
                    data: _paperData,
                    // [12-09 工單F] 點選任一格，展開靜讀（頁尾承諾落地）。
                    onSlotTap: _openQuietRead,
                    hero: HeroCard(slot: _paperData.hero, date: DateTime.now()),
                    door: DoorCard(slot: _paperData.door),
                    // [Blue 12-29 令] 03 鐘擺整欄＝行事曆（真相源 schedule_store
                    // ＋畫布 schedule 節點；ClockCard 退役不再塞牆）。
                    clock: const CalendarSlotCard(),
                    // [Blue 12-29 令] 04 心腦主體＝夢境列表＋安靜時刻（整欄）。
                    // MindCard（深談卡）長期無內容→退役；資料仍走 _paperData.mini。
                    mind: MiniListsCard(slot: _paperData.mini, expanded: true),
                    soul: SoulCard(data: _paperData.soul),
                    bridge: BridgeCard(data: _paperData.bridge),
                  )
                : _pageCount <= 0
                ? _emptyWall(colors)
                // [12-07 四輪令·刀C] PageView 翻頁吸住 → 連續順滑滾動：
                // SingleChildScrollView + Column 依序串接各頁
                // DesktopDominoWall（每頁高＝viewport 高）。頁碼由
                // _onScrollChanged（offset/頁高）維持，_prefetchFrom 預取
                // 邏輯零改動。mouseWheel 滾輪一格約 53px＝小步長連續流。
                : NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      if (n.depth == 0) _onScrollChanged();
                      return false;
                    },
                    child: _pageCount == 1
                        // [刀C] 單頁牆：不需滾動，直接鋪（滾動制需非空內容）
                        ? SizedBox(
                            height: wallBox.biggest.height,
                            child: _buildWallPage(0, slot, colors))
                        // [2026-12-07 六輪令·lag刀] Column 一次建全部 311 頁
                        // （非 lazy）＝滾動/換頁 setState 全牆 BSP 重排＝lag。
                        // 改 ListView.builder：只建視窗內＋cacheExtent 頁。
                        // 連續順滑性不變（ListView 天生連續流），頁碼換算
                        // （_onScrollChanged offset/vh）與 _prefetchFrom 零改。
                        // RepaintBoundary 隔頁＝滾動重繪不牽動鐘面 ticker 層。
                        : ListView.builder(
                            controller: _scrollController,
                            itemCount: _pageCount,
                            cacheExtent: wallBox.biggest.height,
                            itemBuilder: (context, p) => RepaintBoundary(
                              child: SizedBox(
                                height: wallBox.biggest.height,
                                child: _buildWallPage(p, slot, colors),
                              ),
                            ),
                          ),
                  ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// [刀C] 單一頁面磚牆（頁高＝viewport 高，內容同舊 itemBuilder）
  Widget _buildWallPage(int p, DominoSlot slot, BridgeDSColors colors) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      // ClipRect：sub-pixel 尾差不顯示黃黑警示條
      child: ClipRect(
        child: DesktopDominoWall(
          files: _slice(p),
          imageCache: _imageCache,
          textCache: _textCache,
          visionCache: _visionCache,
          seedKey: '${slot.startAt.year}${slot.startAt.month}${slot.startAt.day}|$p',
          withTourbillon: false, // [12-09 Blue 令] 牆上時鐘撤位——位置留給新排版，時鐘移左卡群右上角
          onImageTap: _openImage,
          onTextTap: _openText,
          // [12-07 雜誌化·刀乙/丙] 專欄卡素材——引擎純組裝，panel 餵資料
          dreams: _dreamCards,
          reflections: _reflCards,
          onDreamTap: _openDreams,
          onReflectionTap: _openReflections,
          // [2026-12-08 五環節版位落地·刀一] 鐘擺簡訊條——素材＋點擊詳情
          pendulums: _pendulumSignals,
          onPendulumTap: _openPendulums,
          // [2026-12-08 五環節版位落地·刀2] 心流驚喜卡——素材＋點擊詳情
          flowCard: _flowCard,
          onFlowTap: _openFlowCard,
          // [2026-12-08 五環節版位落地·刀5] 橋專訪——素材＋點擊詳情
          interviews: _interviews,
          onInterviewTap: _openInterviews,
        ),
      ),
    );
  }

  /// [12-07 雜誌化·刀乙] 夢境卡點擊→現成詳情（比照手機版 _openDreams
  /// bottom sheet 精神：最近的夢全文列表；桌面用 Dialog＝_openText 同款）
  void _openDreams(List<Map<String, String>> dreams) {
    _openSectionSheet(title: '夢境欄', items: dreams);
  }

  /// [12-07 雜誌化·刀丙] 反思卡點擊→現成詳情（同夢境卡）
  void _openReflections(List<Map<String, String>> reflections) {
    _openSectionSheet(title: '安靜時刻', items: reflections);
  }

  /// [2026-12-08 五環節版位落地·刀一] 鐘擺簡訊條點擊→現成詳情（同夢境/
  /// 反思卡 Dialog 模式：擺錘全文列表）。fail-open：空列表永不觸發
  /// （呼叫端 pendulums 空時整條不出）。
  void _openPendulums(List<Map<String, String>> pendulums) {
    if (pendulums.isEmpty) return; // 空防禦：不出空壳彈窗
    _openSectionSheet(title: '鐘擺訊號', items: pendulums);
  }

  /// [2026-12-08 五環節版位落地·刀5] 橋專訪卡點擊→現成詳情（比照
  /// 鐘擺/夢境卡 Dialog 模式）：本期訪談候選列表——問句大字＋金句答＋
  /// 對話標題/日期/輪數。fail-open：空列表永不觸發（呼叫端 interviews
  /// 空時整格不出）。
  void _openInterviews(List<Map<String, String>> interviews) {
    if (interviews.isEmpty) return; // 空防禦：不出空壳彈窗
    final colors = BridgeDSColors.of(context);
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(40),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('橋專訪',
                        style: TierStyle.of(ctx, Tier.cardTitle)
                            .toTextStyle()
                            .copyWith(color: colors.accentNavy)),
                  ),
                  IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx)),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.builder(
                  itemCount: interviews.length,
                  itemBuilder: (lctx, i) {
                    final it = interviews[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectableText(
                            it['question'] ?? '',
                            style: TierStyle.of(lctx, Tier.cardTitle)
                                .toTextStyle(),
                          ),
                          const SizedBox(height: 4),
                          SelectableText(
                            '「${it['answer'] ?? ''}」',
                            style: TierStyle.of(lctx, Tier.cardBody)
                                .toTextStyle(),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            [
                              if ((it['title'] ?? '').isNotEmpty)
                                '對話「${it['title']}」',
                              if ((it['createdAt'] ?? '').isNotEmpty)
                                dreamDateShort(it['createdAt'] ?? ''),
                              if ((it['rounds'] ?? '').isNotEmpty)
                                '${it['rounds']} 輪',
                            ].join(' · '),
                            style: TierStyle.of(lctx, Tier.cardCaption)
                                .toTextStyle()
                                .copyWith(color: colors.textTertiary),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// [2026-12-08 五環節版位落地·刀2] 心流驚喜卡點擊→現成詳情（比照
  /// 鐘擺/夢境卡 Dialog 模式）：破格引子＋引文全文＋冷檔日期＋誰的記憶。
  /// null 空防禦：不出空壳彈窗。
  void _openFlowCard(Map<String, String>? card) {
    final c = card;
    if (c == null) return;
    final colors = BridgeDSColors.of(context);
    final ms = int.tryParse(c['createdAtMs'] ?? '');
    final dt = ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
    final dateText = dt == null
        ? (c['createdAtLabel'] ?? '')
        : '${dt.year}/${dt.month}/${dt.day}';
    final speaker = c['speakerName'] ?? '';
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(40),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560),
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('咦？其實⋯⋯',
                        style: TierStyle.of(ctx, Tier.cardTitle)
                            .toTextStyle()
                            .copyWith(color: colors.accentPurple)),
                  ),
                  IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx)),
                ],
              ),
              if (speaker.isNotEmpty || dateText.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  [
                    if (speaker.isNotEmpty) '來自 $speaker',
                    if (dateText.isNotEmpty) dateText,
                  ].join(' · '),
                  style: TierStyle.of(ctx, Tier.cardCaption)
                      .toTextStyle()
                      .copyWith(color: colors.textTertiary),
                ),
              ],
              const SizedBox(height: 12),
              SelectableText(
                c['content'] ?? '',
                style: TierStyle.of(ctx, Tier.cardBody).toTextStyle(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// [12-09 工單F] 報紙牆靜讀：點選任一格 → 展開該室全文彈窗。
  /// 全文真相源=_paperData.fullTexts（feed 同源伴行，不上磚面）；
  /// 程序化槽（clock/bridge）＝卡內資料放大版，不掛假連結。
  void _openQuietRead(String slotKey) {
    final d = _paperData;
    final full = d.fullTexts[slotKey];
    switch (slotKey) {
      case 'hero':
        showDialog(
            context: context,
            builder: (ctx) => QuietReadDialog(
                kicker: '01 水流／生活流水帳',
                title: d.hero?.title,
                sections: full == null
                    ? const []
                    : [QuietReadSection(label: '今日日記全文', text: full)],
                placeholder: '（今天的日記還沒寫）'));
      case 'door':
        showDialog(
            context: context,
            builder: (ctx) => QuietReadDialog(
                kicker: '02 門／計畫與行動',
                title: d.door?.planName,
                sections: [
                  if (full != null)
                    QuietReadSection(label: '進行中的待辦', text: full),
                ],
                placeholder: '（尚無進行中的計畫）'));
      case 'clock':
        // 放大版：大字倒數＋帶時刻待辦（卡內資料，非全文通道）。
        showDialog(
            context: context,
            builder: (ctx) => QuietReadDialog(
                kicker: '03 鐘擺／提醒與時間',
                title: d.clock?.countdownDays != null
                    ? clockCountdownText(d.clock!.countdownDays)
                    : null,
                sections: [
                  if (d.clock?.countdownLabel != null)
                    QuietReadSection(
                        label: '最近的期限',
                        text: d.clock!.countdownLabel!),
                  if (d.clock?.timedTodoTime != null)
                    QuietReadSection(
                        label: '今天的時刻',
                        text: '${d.clock!.timedTodoTime} '
                            '${d.clock?.timedTodoLabel ?? ''}'),
                ],
                placeholder: '（今天沒有掛在心上的日期）'));
      case 'mini':
        showDialog(
            context: context,
            builder: (ctx) => QuietReadDialog(
                kicker: '枕邊索引／夢境與安靜時刻',
                sections: full == null
                    ? const []
                    : [QuietReadSection(text: full)],
                placeholder: '（枕邊還是空的）'));
      case 'mind':
        // [刀1 Blue 12-30 三刀令] 乒乓球第一拍——每條夢境/反思帶「回應」入口。
        // 送出＝adjudicateAndRemember（刀2：樹的帳＋L5 記憶層）＋
        // sendDirectMessage（Agent 當輪就看見）。刀3 在 agent_loop 每輪注入。
        final mini = d.mini;
        final sections = <QuietReadSection>[];
        final dIds = mini?.dreamIds ?? const [];
        final dFull = mini?.dreamConclusions ?? const [];
        for (var k = 0; k < dFull.length; k++) {
          sections.add(QuietReadSection(
            label: '【夢境】${k + 1}',
            text: dFull[k].isEmpty ? '（無全文）' : dFull[k],
            replyId: (k < dIds.length && dIds[k] > 0) ? dIds[k] : null,
          ));
        }
        final qIds = mini?.quietIds ?? const [];
        final qFull = mini?.quietConclusions ?? const [];
        for (var k = 0; k < qFull.length; k++) {
          sections.add(QuietReadSection(
            label: '【安靜時刻】${k + 1}',
            text: qFull[k].isEmpty ? '（無全文）' : qFull[k],
            replyId: (k < qIds.length && qIds[k] > 0) ? qIds[k] : null,
          ));
        }
        showDialog(
            context: context,
            builder: (ctx) => QuietReadDialog(
                kicker: '04 心腦／夢境列表與安靜時刻',
                sections: sections,
                placeholder: '（枕邊還是空的）',
                onReply: (id, text) async {
                  // 議題全文帶入記憶（刀2 寫「議題／裁決」對）
                  String issue = '';
                  for (var k = 0; k < dIds.length; k++) {
                    if (dIds[k] == id && k < dFull.length) issue = dFull[k];
                  }
                  for (var k = 0; k < qIds.length; k++) {
                    if (qIds[k] == id && k < qFull.length) issue = qFull[k];
                  }
                  final ok = await LifeTreeStore.instance
                      .adjudicateAndRemember(id, text, issueConclusion: issue);
                  if (ok) {
                    final chat = BridgeDesktopScreen.activeChatController.value;
                    final msg = '主人剛在 04 心腦回應了你的'
                        '${issue.isEmpty ? '' : '「${dreamHeadline(issue)}」'}：$text';
                    if (chat != null) {
                      chat.sendDirectMessage(msg);
                    }
                    _refreshPaperData(); // 牆面同步（已裁決卡不再洗版）
                  }
                  return ok;
                }));
      case 'soul':
        showDialog(
            context: context,
            builder: (ctx) => QuietReadDialog(
                kicker: '05 靈魂／內在流水',
                title: d.soul?.title,
                sections: full == null
                    ? const []
                    : [QuietReadSection(label: '夢境全文', text: full)],
                placeholder: '（今夜的夢還沉在海底）'));
      default:
        // bridge/未知＝老實程序化，不掛假連結。
        showDialog(
            context: context,
            builder: (ctx) => const QuietReadDialog(
                kicker: '06 橋／書籍與收藏',
                placeholder: '（書架還空著——讀過的書會一條條住進來）'));
    }
  }

  void _openSectionSheet(
      {required String title, required List<Map<String, String>> items}) {
    final colors = BridgeDSColors.of(context);
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(40),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(title,
                        style: TierStyle.of(ctx, Tier.cardTitle)
                            .toTextStyle()
                            .copyWith(color: colors.textPrimary)),
                  ),
                  IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx)),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: items.isEmpty
                    ? Text('（尚無內容）',
                        style: TierStyle.of(ctx, Tier.cardCaption).toTextStyle())
                    : ListView.builder(
                        itemCount: items.length,
                        itemBuilder: (lctx, i) {
                          final it = items[i];
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  dreamDateShort(it['createdAt'] ?? ''),
                                  style: TierStyle.of(lctx, Tier.cardCaption)
                                      .toTextStyle()
                                      .copyWith(color: colors.textTertiary),
                                ),
                                const SizedBox(height: 4),
                                SelectableText(
                                  it['conclusion'] ?? '',
                                  style: TierStyle.of(lctx, Tier.cardBody)
                                      .toTextStyle(),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _emptyWall(BridgeDSColors colors) {
    return Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: colors.surfaceElevated,
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.photo_library_outlined,
              size: 32, color: colors.textTertiary),
          const SizedBox(height: 10),
          Text(
            _loading ? '正在讀取素材池…' : '素材池尚無可顯示的內容',
            style: TierStyle.of(context, Tier.cardCaption)
                .toTextStyle()
                .copyWith(color: colors.textSecondary),
          ),
        ],
      ),
    );
  }

  void _openImage(String path) {
    // [2026-12-02 Blue 桌面版令·三] 圖片點選＝開獨立系統視窗（Preview），
    // 不在 App 內預覽——系統檢視器直接吃原檔，解析度零壓縮。
    // 失敗（路徑不存在等）退回 App 內對話框（原邏輯，不空手）。
    Process.run('open', [path]).then((res) {
      if (res.exitCode != 0 && mounted) _openImageFallback(path);
    }).catchError((_) {
      if (mounted) _openImageFallback(path);
    });
  }

  void _openImageFallback(String path) {
    final bytes = _imageCache[path];
    final name = path.split('/').last;
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(40),
        child: Stack(
          children: [
            Center(
              child: bytes == null
                  ? Text('縮圖尚未就緒',
                      style: TextStyle(color: Colors.white70))
                  : InteractiveViewer(
                      child: Image.memory(bytes, fit: BoxFit.contain)),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton(
                icon: const Icon(Icons.close, color: Colors.white),
                onPressed: () => Navigator.pop(ctx),
              ),
            ),
            Positioned(
              left: 12,
              bottom: 10,
              child: Text(name,
                  style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  void _openText(String path) {
    final text = _textCache[path] ?? '';
    final name = path.split('/').last;
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(40),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 640),
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TierStyle.of(ctx, Tier.cardTitle).toTextStyle()),
                  ),
                  IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx)),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: SingleChildScrollView(
                  child: SelectableText(
                    text.isEmpty ? '（無內容或讀取中）' : text,
                    style: TierStyle.of(ctx, Tier.cardBody).toTextStyle(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// [2026-12-09 md5 鏡像池層去重·根治刀] 池層內容鏡像去重（純函數）：
/// 同 file_hash（內容身份）只留池序第一筆，其餘剔除。
///
/// 語意（與牆既有去重先到先得一致）：
/// - 池序＝新→舊（_rescan 排序保證）→ 同 hash「鏡像群」留最新那筆
///   上牆，其餘（備份目錄/工作區 sync 副本等舊鏡像）全剔除。
/// - fail-open 鐵則：無 'hash' 欄 / hash null / hash 空字串的項**一律
///   保留**——hash 覆蓋率未滿（asset_index 僅部分筆數有值），缺指紋
///   ≠重複，不能吞素材。
/// - 圖片與同檔名不同路徑的鏡像同樣吃這刀（既有標題群鑰＋內容指紋
///   去重只覆蓋文字磚——這正是洗版逃逸面）。
/// - 決定性：零隨機源，同輸入恆同輸出；保序（輸出順序＝輸入順序的
///   子序列，池序新→舊不變）。
List<Map<String, dynamic>> wallHashDedup(List<Map<String, dynamic>> pool) {
  final seen = <String>{};
  final out = <Map<String, dynamic>>[];
  for (final f in pool) {
    // fail-open：無 'hash' 欄 / null / 空字串 / 非 String 型別（測試或
    // 未來呼叫端傳髒值）→ 一律視為「無指紋」保留，絕不炸。
    final raw = f['hash'];
    final key = raw is String ? raw.trim() : '';
    if (key.isEmpty) {
      out.add(f);
      continue;
    }
    if (seen.contains(key)) continue; // 同內容鏡像：後到者剔除
    seen.add(key);
    out.add(f);
  }
  return out;
}
