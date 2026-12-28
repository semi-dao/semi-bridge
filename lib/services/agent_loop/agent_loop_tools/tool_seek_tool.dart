// tool_seek_tool.dart
// [小葵 2026-09-22 Blue 設計] 工具櫃檯——工具區從「型錄」變「櫃檯」。
//
// 舊設計：36 個工具一句話簡介全塞 prompt（8.5K chars/輪，靜態大戶）。
// 新設計（Blue 拍板 2026-09-22）：prompt 只留一行「要做事先問精靈」，
// Agent 把意圖告訴 compass_toolseek，本地向量大腦（EmbeddingGemma）
// 直接吐出最相關的工具＋完整用法（含參數）。零 API token、~100ms。
//
// 拿錯工具（不夠用）→ Agent 換意圖詞重問或 tool_help 查全部清單，
// 過程記入 causal_ledger（toolName=tool_seek）——迭代成長的經驗素材，
// 夢境回顧時會變成檢索調校的養分。
//
// 對齊：羅盤（compass）= 導航中樞；生命樹 = 經驗積累。工具遞送屬於
// 「導航」職責，掛 compass_ 前綴與 compass_read/compass_seek 同族。

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../agent_tool.dart';
import '../agent_tool_registry.dart';
import '../../brain_container/embedding/embedding_service.dart';
import '../../causal/causal_ledger_service.dart';

/// CompassToolSeekTool — 向量工具櫃檯
///
/// Agent 用自然語言描述「我要做什麼」，本工具用 embedding 餘弦相似度
/// 從註冊表 36+ 工具中即時檢索最相關的 top-K，回傳完整用法。
class CompassToolSeekTool extends AgentTool {
  final AgentToolRegistry registry;

  CompassToolSeekTool(this.registry);

  @override
  String get name => 'compass_toolseek';

  @override
  String get description =>
      '工具櫃檯：告訴精靈你要做什麼（如「改程式碼」「看畫布」「查記憶」），'
      '即時用向量大腦遞給你最相關的工具與完整用法。不確定該用哪個工具時先問這裡。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
    const AgentToolParamSpec(
      name: 'intent',
      description: '你想做的事（自然語言，如「重啟 App」「搜尋本地知識」）',
      required: true,
    ),
    const AgentToolParamSpec(
      name: 'top_k',
      description: '回傳工具數（預設 3）',
      required: false,
      defaultValue: '3',
    ),
  ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final intent = args['intent'] as String?;
    if (intent == null || intent.trim().isEmpty) {
      return AgentToolResult.failure('請提供 intent 參數（你想做什麼）');
    }
    final topK = int.tryParse(args['top_k']?.toString() ?? '3') ?? 3;

    // 本地向量檢索（零 token）——EmbeddingGemma，K1 同款管線
    final embedder = EmbeddingService.instance;
    List<double>? queryVec;
    try {
      queryVec = await embedder.embedQuery(intent);
    } catch (e) {
      // fail-open：embedding 不可用時退回關鍵字比對（desc/name 包含）
      debugPrint('[ToolSeek] embedding 失敗退關鍵字: $e');
    }

    final candidates = <MapEntry<AgentTool, double>>[];
    for (final tool in registry.active) {
      // [幽靈收編 2026-12-26] 只遞活躍工具——休眠群不進櫃台候選
      // （要拿休眠工具走 tool_help 點名喚醒）。
      if (tool.name == name) continue; // 不遞迴推薦自己
      double score = 0;
      if (queryVec != null) {
        final tv = _toolVector(tool);
        if (tv != null) score = _cosine(queryVec, tv);
      } else {
        final hay = '${tool.name} ${tool.description}'.toLowerCase();
        final hits = intent
            .toLowerCase()
            .split(RegExp(r'\s+'))
            .where((w) => w.length > 1)
            .where(hay.contains)
            .length;
        score = hits.toDouble();
      }
      candidates.add(MapEntry(tool, score));
    }
    candidates.sort((a, b) => b.value.compareTo(a.value));
    final top = candidates.take(topK).toList();

    // 記入因果帳本——「遞錯工具」回滾時這些記錄是調校素材（生命樹養分）
    try {
      CausalLedger.instance.record(
        CausalEntry(
          toolName: 'tool_seek',
          intervention:
              '意圖「$intent」→ 遞 ${top.map((t) => t.key.name).join(", ")}',
          contextDigest:
              'score=${top.map((t) => t.value.toStringAsFixed(2)).join(",")}',
          observedOutcome:
              'Agent 按收到的工具繼續任務；若回滾（工具不合用）'
              '此記錄即檢索調校素材',
          success: true,
          at: DateTime.now(),
        ),
      );
    } catch (_) {}

    final buf = StringBuffer();
    buf.writeln('精靈遞給你的工具（依相關度排序）：');
    for (final entry in top) {
      buf.writeln('\n${entry.key.toFullDescription()}');
      buf.writeln('（媒合度 ${(entry.value * 100).toStringAsFixed(0)}%）');
    }
    buf.writeln(
      '\n這些不夠用？換個說法再問一次，或用 tool_help 查全部工具清單。'
      '拿錯了沒關係——說出你真正要做的，精靈會記住這次教訓。',
    );
    return AgentToolResult.success(buf.toString());
  }

  // ── 工具向量快取（首次建、終身用；工具註冊表靜態）──
  static final Map<String, List<double>> _vecCache = {};

  Future<List<double>?> _toolVecFuture(String key, String text) async {
    if (_vecCache.containsKey(key)) return _vecCache[key];
    try {
      final v = await EmbeddingService.instance.embedQuery(text);
      _vecCache[key] = v;
      return v;
    } catch (_) {
      return null;
    }
  }

  List<double>? _toolVector(AgentTool tool) {
    // 同步版：讀快取（首次呼叫前需先 warm；見 warmup()）
    return _vecCache[tool.name];
  }

  /// 啟動時預熱——把所有活躍工具描述嵌入向量快取（一次 ~N 次 embed，本地免費）
  Future<void> warmup() async {
    for (final tool in registry.active) {
      if (tool.name == name) continue;
      await _toolVecFuture(tool.name, '${tool.name}：${tool.description}');
    }
    debugPrint('[ToolSeek] 工具向量快取預熱完成（${_vecCache.length} 工具）');
  }

  /// [小葵 2026-09-22 Blue 令] 任務配備——精靈全項向量搜索，動態配備：
  /// 需要一把給一把，需要三把給三把，需要全副武裝就全給。
  /// 判斷標準＝相關度門檻（cosine ≥ 0.50 至少保 top1）：
  /// 不是固定數量，是「這個任務真正需要的全部」。
  /// 給 agent loop 出發前配備——不先給三把再退回來換全副武裝。
  ///
  /// [幽靈收編 2026-12-26] [includeDormant]——默認只從活躍工具選（六組
  /// 零流量休眠群不搶名額）；〔需要工具〕重配備路徑傳 true 讓休眠工具
  /// 也有機會被選上（顯式喚醒路徑之一）。被選中的休眠工具順帶喚醒
  /// （不然配備清單寫了它、tool 卻呼叫不到＝新誤導）。
  /// [刀D 2026-12-26 dgx 全面功能] 動作詞安全網——確定性詞表（SpiritDiagramJudge
  /// 同款風格，不靠向量）。意圖含明確執行動詞時，動作類核心工具保證進 kit
  /// （最多補 [maxBackfill] 把，總 kit 仍精簡）。理由：EG2 cosine 對「動詞
  /// 強但語義短」的句（例：「跑一下 ls」「打開那個檔」）可能沒把握讓
  /// run_terminal/read_source_file 進帶——任務句配備不得漏核心動作工具。
  /// 只在 relativeBand 啟用時生效（與鑑別閘成對：閘收緊＋安全網兜底）。
  /// 詞表與工具名都放這裡集中維護——registry 改名時這裡同步。
  static final RegExp _actionVerbPattern = RegExp(
    r'(用終端機|終端機|跑一下|跑個|執行|列出|列一下|開啟|打開|建立|新建|'
    r'刪除|刪掉|移動|搬移|複製|貼上|重新命名|改名|讀取|讀一下|讀入|'
    r'寫入|寫入檔案|存成|匯出|下載|執行指令|下指令|終端|terminal|shell|'
    r'\bls\b|\bcat\b|\bgrep\b|\bfind\b|\bmkdir\b|\brm\b|\bmv\b|\bcp\b)',
  );

  /// [刀Sched-3 2026-12-27 Blue 全方位考卷] 排程意圖詞——「排／提醒／定時／
  /// 每天／每週／幾點」命中＝排程任務輪，安全網強制補 canvas_place +
  /// canvas_connect（排程正門＝schedule 畫布節點，見 canvas_place 描述）。
  /// 病例：lite 配備 kit 沒帶 canvas_place，模型「手上沒工具」誠實拒答。
  static final RegExp _scheduleIntentPattern = RegExp(
    r'(排程|排一個|排個|提醒我|定時|每天|每週|每月|幾點(?!了)|早上\s*\d|晚上\s*\d|'
    r'\d\s*點(?!頭|了)|cron|定時任務|自動執行)',
  );
  static RegExp get scheduleIntentPattern => _scheduleIntentPattern;
  /// 排程意圖命中等強制配備的畫布工具（排程正門）
  /// [封頂刀 K2 2026-12-28] 舊清單 canvas_place/canvas_connect 是已拔的 stub
  /// （刀Sched-1 同病）——補了等於沒補。正門＝canvas_add_node（刀Sched-4
  /// schedule 參數直寫 params）＋canvas_get_node_params（刀V1 驗證用）。
  static const List<String> _scheduleCoreTools = [
    'canvas_add_node',
    'canvas_get_node_params',
    'canvas_connect',
  ];
  /// [封頂刀 K2 2026-12-28] 畫布建/加節點意圖——「畫布…建／加／放一個節點」
  /// 病例 14:47「幫我在畫布上建一個文字節點」：canvas lite kit 只有
  /// look/list/load/save/create，沒 add_node → 模型誠實拒答「手上沒工具」
  /// （誠實對了，但任務沒完成）。安全網強制補 add_node。
  static final RegExp _canvasBuildIntentPattern = RegExp(
      r'(畫布.{0,8}(建|加|放|新增|插入)|((建|加|放|新增|插入).{0,8}節點)|文字節點|'
      r'新增一個|加一個(節點|卡片|方塊))');
  static RegExp get canvasBuildIntentPattern => _canvasBuildIntentPattern;
  static const List<String> _canvasBuildCoreTools = [
    'canvas_add_node',
    'canvas_get_node_params',
  ];
  /// [需求即最高指令 2026-12-26 Blue 令] 動作詞表對外單一真相源——
  /// agent_loop 分流閘（任務態勢升級）與本檔安全網共用同一把尺。
  static RegExp get actionVerbPattern => _actionVerbPattern;
  static const List<String> _actionCoreTools = [
    'run_terminal',
    'desktop_files',
    'read_source_file',
    'patch_source_file',
    'write_export_file',
  ];

  Future<List<AgentTool>> topToolsFor(
    String intent, {
    double threshold = 0.50,
    bool includeDormant = false,
    double? relativeBand,
    double weakTop1Floor = 0.70,
    int weakKitCap = 3,
  }) async {
    final pool = includeDormant ? registry.all : registry.active;
    List<double>? queryVec;
    try {
      queryVec = await EmbeddingService.instance.embedQuery(intent);
    } catch (_) {}
    final scored = <MapEntry<AgentTool, double>>[];
    for (final tool in pool) {
      if (tool.name == name) continue;
      double score = 0;
      var tv = _vecCache[tool.name];
      if (includeDormant && tv == null && queryVec != null) {
        // 休眠工具不在預熱快取——臨時嵌入一次（本地零 token）
        tv = await _toolVecFuture(
          tool.name,
          '${tool.name}：${tool.description}',
        );
      }
      if (queryVec != null && tv != null) {
        score = _cosine(queryVec, tv);
      } else {
        final hay = '${tool.name} ${tool.description}'.toLowerCase();
        final hits = intent
            .toLowerCase()
            .split(RegExp(r'\s+'))
            .where((w) => w.length > 1)
            .where(hay.contains)
            .length;
        score = hits.toDouble();
      }
      scored.add(MapEntry(tool, score));
    }
    scored.sort((a, b) => b.value.compareTo(a.value));
    if (scored.isEmpty) return [];
    // 動態配備：門檻以上的全要（至少 top1——它就是最相關的）。
    // 複雜任務多工具高相關 → 自然全副武裝；簡單任務只有一兩把過門檻。
    final kit = <AgentTool>[];
    // [刀D 2026-12-26 dgx 全面功能] 兩道閘——量測鐵證（真 EG2）：舊門檻
    // 「cosine ≥ 0.50 連續」對 EG2 零鑑別力（病例句 48 把全 ≥0.657 →
    // 連續永不 break → kit＝全部；聊天句也 48 把含 run_terminal）。78 把
    // 活體同病，kit 描述 11K 字灌進 lite prompt 把減重前提整個吃掉，
    // run_terminal 淹沒在雜訊中 → 模型誠實拒答。修：
    //   ① 相對帶：score ≥ top1 − relativeBand 才算相關（caller 明示才啟用）
    //   ② 弱訊號上限：top1 < weakTop1Floor（預設 0.70）＝純聊天訊號
    //      → kit 上限 weakKitCap（預設 3）
    // 量測值：病例句 top1=0.789 → 帶內 ~12 把含 run_terminal；聊天句
    // top1=0.658 → 上限 3 把。絕對門檻 0.50 保留（fallback 字串計分路
    // 不受影響）；relativeBand 預設 null＝舊語義原封不動。
    final top1 = scored.first.value;
    final bandFloor = relativeBand == null
        ? double.negativeInfinity
        : top1 - relativeBand;
    final kitCap = (relativeBand != null && top1 < weakTop1Floor)
        ? weakKitCap
        : 1 << 30;
    for (final e in scored) {
      if (kit.length >= kitCap) break;
      if (kit.isEmpty || (e.value >= threshold && e.value >= bandFloor)) {
        kit.add(e.key);
        if (registry.isDormant(e.key.name)) registry.wakeDormant(e.key.name);
      } else {
        break;
      }
    }
    // [刀D 2026-12-26] 動作詞安全網——帶內漏了核心動作工具就補（上限 3）。
    // 只在 relativeBand 啟用＋意圖含明確動作動詞時生效；純聊天句不觸發。
    // [刀Sched-3] 排程意圖安全網——排程/提醒/定時強制補畫布正門工具。
    if (relativeBand != null &&
        (_scheduleIntentPattern.hasMatch(intent) ||
            _canvasBuildIntentPattern.hasMatch(intent))) {
      final names = _scheduleIntentPattern.hasMatch(intent)
          ? _scheduleCoreTools
          : _canvasBuildCoreTools;
      final schedInKit = kit.map((t) => t.name).toSet();
      for (final name in names) {
        if (schedInKit.contains(name)) continue;
        final t = pool.where((x) => x.name == name).firstOrNull;
        if (t == null) continue;
        kit.add(t);
        if (registry.isDormant(t.name)) registry.wakeDormant(t.name);
      }
    }
    if (relativeBand != null && _actionVerbPattern.hasMatch(intent)) {
      final inKit = kit.map((t) => t.name).toSet();
      var backfilled = 0;
      for (final name in _actionCoreTools) {
        if (backfilled >= 3) break;
        if (inKit.contains(name)) continue;
        final t = pool.where((x) => x.name == name).firstOrNull;
        if (t == null) continue; // registry 沒這把（改名/未註冊）——跳過不硬編
        kit.add(t);
        if (registry.isDormant(t.name)) registry.wakeDormant(t.name);
        backfilled++;
      }
    }
    return kit;
  }

  double _cosine(List<double> a, List<double> b) {
    final len = a.length < b.length ? a.length : b.length;
    var dot = 0.0, na = 0.0, nb = 0.0;
    for (var i = 0; i < len; i++) {
      dot += a[i] * b[i];
      na += a[i] * a[i];
      nb += b[i] * b[i];
    }
    if (na == 0 || nb == 0) return 0;
    return dot / (math.sqrt(na) * math.sqrt(nb));
  }
}
