// MCP Canvas Tools — Agent Loop 工具整合
// 把 BridgeMcpServer 的 12 個端點包裝成 AgentTool
// 直接走 callback，不走 HTTP（同進程，零延遲）
// [Phase 0 Track A 2026-07-17]

import 'dart:convert';

import 'agent_tool.dart';
import 'package:bridge_app/models/entity_graph/entity.dart' show WorkflowNodeType; // [畫圖本能 Phase 2]
import 'package:bridge_app/services/canvas/mermaid_parser.dart'; // [畫圖本能 Phase 2.3]
import 'package:bridge_app/services/slots/slot_registry.dart'; // [畫圖本能 Phase 2.2] mermview 渲染沿用
import 'package:bridge_app/services/slots/slot_web_bridge.dart'; // [畫圖本能 Phase 2.2] 單渲染引擎（slot_invoke 通道）
import 'package:bridge_app/services/vault/canvas_snapshot_service.dart';
import 'package:bridge_app/widgets/canvas/v2/canvas_controller.dart' show NodeTypePorts;
import 'package:bridge_app/widgets/canvas/v2/canvas_mcp_registry.dart';

/// MCP 畫布工具的執行器介面
///
/// 由 BridgeDesktopScreen 實作，直接呼叫 BridgeMcpServer 的 callback。
/// 不走 HTTP——同進程直接呼叫，零延遲、零序列化開銷。
abstract class McpCanvasExecutor {
  /// 取得畫布狀態
  Future<Map<String, dynamic>> getState();

  /// [教練 Agent 2026-08-21] 自律——工作流體檢（執行前品質檢查）
  Future<Map<String, dynamic>> inspectWorkflow();

  /// [教練 Agent 2026-07-24] 取得 CanvasSnapshot（人機共視核心）
  /// 回傳包含重疊檢測、可見性、viewport 的完整快照
  Future<Map<String, dynamic>> getSnapshot();

  /// [教練 Agent 2026-07-24] 移動節點
  Future<void> moveNode(String nodeId, double x, double y);
  Future<Map<String, dynamic>> autoLayout(); // [教練 Agent 2026-08-26] 一鍵排版

  /// 截取畫布畫面（base64 PNG）
  Future<String> screenshot();

  /// 取得使用者塗鴉標注
  List<Map<String, dynamic>> getAnnotations();

  /// 新增節點
  Future<String> addNode(String type, double x, double y);

  /// 連接節點
  Future<void> connect(
      String fromNodeId, String fromPort, String toNodeId, String toPort);

  /// 移除節點
  Future<void> removeNode(String nodeId);

  /// 執行工作流
  Future<void> execute();

  /// [教練 Agent 2026-08-22 使用者洞察·渲染層視網膜] 渲染層真實測量數據
  /// —ActualSizeCache（NodeWidget 佈局後回測 RenderBox.size）直讀。
  /// 這是「視網膜直接列印」的向量版：真實尺寸取代估算，
  /// 重疊偵測從此不會有 false negative。
  /// 回傳 {'nodeId': {'width': w, 'height': h, 'measured': bool}}
  Future<Map<String, dynamic>> getRenderLayerData();

  /// 切換到畫布 tab
  void navigateToCanvas();

  /// 在對話框發送訊息
  void sendChat(String message, {String? role});

  /// 列出所有畫布
  List<Map<String, dynamic>> listCanvases();

  /// 載入指定畫布
  void loadCanvas(String canvasId);

  /// [刀二 畫布開案紀律 2026-11-30 Blue 令] 開新畫布——CanvasStore.create
  /// 正宮路徑（同步落 canvases.json，根治「canvases.json 空陣列＝畫布未註冊」病）
  /// ＋前景切換。回傳 {'canvasId': ..., 'title': ...}。
  Future<Map<String, dynamic>> createCanvas(String title);

  /// [刀二] 存檔當前畫布——節點 pending 持久化 flush ＋ canvases.json
  /// 註冊（未註冊的現況畫布補登記）。回傳 {'canvasId': ..., 'title': ...}。
  Future<Map<String, dynamic>> saveCanvas();

  /// [教練 Agent 2026-08-16 使用者要求 3] 更新節點參數（merge 模式）
  Future<Map<String, dynamic>> updateNodeParams(
      String nodeId, Map<String, dynamic> params);

  /// [教練 Agent 2026-08-16 使用者要求 3] 取得節點參數
  Future<Map<String, dynamic>> getNodeParams(String nodeId);
}

// ═══════════════════════════════════════════════════
// 工具定義 — 每個 MCP 端點一個 AgentTool
// ═══════════════════════════════════════════════════

/// [時序刀① 2026-11-28 第九輪病例] canvas 寫入工具的 ready 等待閘——
/// 病例：App 重啟後畫布 tab 從未開啟時，CanvasMcpRegistry.controller=null
/// （只有 CanvasV2Workspace._startMcpServer 在 initState 注入，
/// canvas_v2_workspace.dart L376-378），寫入端 mcp.onAddNode 見
/// ctrl==null 直接 throw「Canvas not ready」（bridge_desktop_screen.dart
/// L1109）。讀取端 canvas_get_state 卻通過——mcp.onGetState 有持久層
/// fallback（同檔 L1053-1089）＝讀寫不對稱：讀通、寫死。
/// 修：寫入前先探 ready（getSnapshot 的 canvasConnected 旗標，
/// canvas_mcp_registry.dart getSnapshot 未接線時回 false——與
/// registry.isCanvasReady 同一個 controller null 訊號），未 ready 先
/// navigateToCanvas 喚醒掛載（workspace initState 會把 controller 進
/// registry），再輪詢（間 500ms，上限 30s），逾時才誠實報錯。
/// 已 ready＝零延遲直過，不拖慢正常路徑。
Future<bool> awaitCanvasReady(
  McpCanvasExecutor executor, {
  Duration timeout = const Duration(seconds: 30),
  Duration poll = const Duration(milliseconds: 500),
}) async {
  Future<bool> probe() async {
    try {
      final snap = await executor.getSnapshot();
      // 只有「明確未就緒」（canvasConnected:false）才算沒 ready——
      // 其他形狀（正常快照/測試 stub）視為就緒，交由後續寫入路徑自證。
      return snap['canvasConnected'] != false;
    } catch (_) {
      return false; // 探測本身炸掉＝未就緒，進輪詢
    }
  }
  if (await probe()) return true;
  // 喚醒畫布掛載（冪等：已在畫布 tab 時無副作用）
  try {
    executor.navigateToCanvas();
  } catch (_) {/* 喚醒失敗不縮短等待——輪詢照常到 timeout */}
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(poll);
    if (await probe()) return true;
  }
  return false;
}

/// [落地刀 2026-11-28 第九輪病例] 寫後讀驗證——寫入類工具回成功收據前，
/// 必須從「agent 之後會讀到的同一讀面」（executor.getState，含持久層
/// fallback）讀回節點本體自證。
/// 病例：canvas_add_diagram 收據宣稱「節點與碼已落地」，但隨後
/// canvas_get_state/canvas_look 讀回 0 節點（conv 1795751113331，
/// 2026-11-28 17:20；同日上午另一張 11 節點圖同樣收據說 stored 實際缺席）。
/// 舊行為只憑「addNode 回了非空 ID」就宣稱成功——寫入路徑與讀取面斷線
/// （殭屍 controller／畫布切換）時收據說謊＝假成功，違反行為憲法「寧紅字
/// 不假成功」。修：回讀缺席就回紅字「寫入未落地：畫布連線異常」，
/// 呼叫端負責 rollback，成功收據絕不出口的。
/// 回傳 null=驗證通過；非 null=失敗原因字串（紅字本體）。
Future<String?> verifyNodesLanded(
  McpCanvasExecutor executor,
  List<String> nodeIds, {
  int attempts = 3,
  Duration gap = const Duration(milliseconds: 300),
}) async {
  if (nodeIds.isEmpty) return null;
  String? reason;
  for (var i = 0; i < attempts; i++) {
    if (i > 0) await Future<void>.delayed(gap); // 留 persist/notify 的餘裕
    try {
      final state = await executor.getState();
      final ids = (state['nodes'] as List? ?? [])
          .map((n) => (n as Map)['id']?.toString())
          .whereType<String>()
          .toSet();
      final missing = nodeIds.where((id) => !ids.contains(id)).toList();
      if (missing.isEmpty) return null;
      reason = '回讀 ${state['source'] == 'persisted' ? '持久層' : '畫布'}，'
          '${missing.length} 個節點缺席（${missing.join('、')}）';
    } catch (e) {
      reason = '回讀本身失敗（$e）';
    }
  }
  return '寫入未落地：畫布連線異常——$reason';
}

/// ready 等待逾時的誠實錯誤文案（統一口徑，測試錨點）
String canvasNotReadyTimeoutMessage(Duration timeout) =>
    'Canvas not ready——已喚醒畫布 tab 並等待 ${timeout.inSeconds} 秒，'
    'canvas controller 仍未就緒（畫布頁可能無法開啟）。'
    '請手動打開畫布工作區後重試。';

// ── [刀一 案卷編號制 2026-11-30] Bundle ID 工具面 ──────────────────
// 規則：CASE-<MMDD>-<slug>；畫布標題已含案卷碼→沿用，否則開案自動補。
// projects 表 id 主鍵＝case id（既有表，器官兩層令：非新器官）。

final RegExp canvasCaseIdPattern =
    RegExp(r'CASE-\d{4}-[a-z0-9][a-z0-9-]*', caseSensitive: false);

/// 從標題抽取既有案卷碼（無→null）
String? extractCanvasCaseId(String title) =>
    canvasCaseIdPattern.firstMatch(title)?.group(0)?.toUpperCase();

/// 生成新案卷 id：CASE-<MMDD>-<slug>（slug=title 拉丁字元，全非拉丁走時間戳尾）
String makeCanvasCaseId(String title, {DateTime? now}) {
  final d = now ?? DateTime.now();
  final mmdd = '${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
  var slug = title
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (slug.length > 24) slug = slug.substring(0, 24);
  if (slug.isEmpty) slug = 'x${d.millisecondsSinceEpoch % 100000}';
  return 'CASE-$mmdd-$slug';
}

/// canvas_get_state — 取得畫布狀態
class CanvasGetStateTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasGetStateTool(this.executor);

  @override
  String get name => 'canvas_get_state';

  @override
  String get description => '取得當前畫布的所有節點、連線、參數狀態。操作畫布前應先呼叫此工具了解現狀。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final state = await executor.getState();
      final nodes = state['nodes'] as List? ?? [];
      final connections = state['connections'] as List? ?? [];
      return AgentToolResult.success(
        '畫布狀態：${nodes.length} 個節點，${connections.length} 條連線。\n'
        '節點列表：\n${_formatNodes(nodes)}\n'
        '連線列表：\n${_formatConnections(connections)}',
      );
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }

  // [端口讀取口 2026-11-30 Blue 令] 節點行附 ports＋params 摘要——
  // canvas_connect 需要 fromPort/toPort，原本格式化丟掉 ports＝逼 agent
  // 猜端口名（「很容易再造假成功」病例）。真相源本來就有，只是沒印出來。
  String _formatNodes(List nodes) {
    if (nodes.isEmpty) return '（無節點）';
    return nodes.map((n) {
      final m = n as Map<String, dynamic>;
      final pos = m['position'] as Map<String, dynamic>? ?? {};
      final ports = (m['ports'] as List? ?? [])
          .map((p) {
            final pm = p as Map<String, dynamic>;
            return '${pm['name']}(${pm['isOutput'] == true ? 'out' : 'in'}:${pm['dataType'] ?? '?'})';
          })
          .join(', ');
      final params = m['params'] as Map<String, dynamic>? ?? {};
      final paramBrief = params.isEmpty
          ? ''
          : ' params={' +
              params.entries
                  .map((e) => '${e.key}=${jsonEncode(e.value)}')
                  .take(6)
                  .join(', ') +
              (params.length > 6 ? ', …' : '') +
              '}';
      return '  - ${m['id']}: ${m['type']}'
          '${m['nodeType'] != null ? ' [${m['nodeType']}]' : ''}'
          ' @ (${pos['x']}, ${pos['y']})'
          '${m['title'] != null ? '「${m['title']}」' : ''}'
          '${ports.isEmpty ? '' : ' ports=[$ports]'}'
          '$paramBrief';
    }).join('\n');
  }

  // [連線真相 2026-11-30] snapshot 的 connections 是巢狀 {from:{nodeId,port},
  // to:{nodeId,port}}——舊格式化讀平面鍵 fromNodeId＝永遠 null:null（22:27
  // 病例：agent 忠實回報三條 null:null，其實連線資料一直在）。改讀巢狀。
  String _formatConnections(List conns) {
    if (conns.isEmpty) return '（無連線）';
    return conns.map((c) {
      final m = c as Map<String, dynamic>;
      final from = m['from'] as Map<String, dynamic>? ?? {};
      final to = m['to'] as Map<String, dynamic>? ?? {};
      final fromId = from['nodeId'] ?? m['fromNodeId'];
      final fromPort = from['port'] ?? m['fromPort'];
      final toId = to['nodeId'] ?? m['toNodeId'];
      final toPort = to['port'] ?? m['toPort'];
      return '  - $fromId:$fromPort → $toId:$toPort';
    }).join('\n');
  }
}

/// canvas_screenshot — 截取畫布畫面
class CanvasScreenshotTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasScreenshotTool(this.executor);

  @override
  String get name => 'canvas_screenshot';

  @override
  String get description => '截取當前畫布的畫面。用於視覺理解畫布佈局。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final base64Png = await executor.screenshot();
      // [2026-07-20] 防禦空截圖——不在畫布頁面時 screenshot() 回傳空字串
      // 空截圖如果回傳 success，會導致 AgentLoop 嵌入空 image_url →
      // vision API timeout → 無限循環浪費 token
      if (base64Png.isEmpty) {
        return AgentToolResult.failure(
          '畫布截圖為空——可能目前不在畫布頁面，或畫布上沒有內容。',
        );
      }
      return AgentToolResult(
        success: true,
        content: '畫布截圖已擷取（${base64Png.length} chars base64 PNG）。',
        mediaUrl: 'data:image/png;base64,$base64Png',
        metadata: {'imageSize': base64Png.length},
      );
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// canvas_get_annotations — 讀取使用者塗鴉標注
class CanvasGetAnnotationsTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasGetAnnotationsTool(this.executor);

  @override
  String get name => 'canvas_get_annotations';

  @override
  String get description => '取得使用者在畫布上的塗鴉標注（座標、bounds、顏色）。使用者畫了東西時呼叫此工具理解意圖。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final annotations = executor.getAnnotations();
      if (annotations.isEmpty) {
        return AgentToolResult.success('目前沒有使用者標注。');
      }
      final formatted = annotations.map((a) {
        return '  - 類型:${a['type'] ?? 'unknown'} '
            '座標:(${a['x'] ?? '?'}, ${a['y'] ?? '?'}) '
            '顏色:${a['color'] ?? '?'} '
            '${a['text'] != null ? '文字:「${a['text']}」' : ''}';
      }).join('\n');
      return AgentToolResult.success(
        '找到 ${annotations.length} 個標注：\n$formatted',
      );
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// canvas_add_node — 新增工作流節點
class CanvasAddNodeTool extends AgentTool {
  final McpCanvasExecutor executor;
  // [時序刀①] ready 等待參數（測試可縮短；預設 30s/500ms）
  final Duration readyTimeout;
  final Duration readyPoll;
  CanvasAddNodeTool(this.executor,
      {this.readyTimeout = const Duration(seconds: 30),
      this.readyPoll = const Duration(milliseconds: 500)});

  @override
  String get name => 'canvas_add_node';

  @override
  String get description =>
      '在畫布上新增工作流節點。【排程任務正門】使用者要「排程／提醒我／定時／'
      '每天幾點」→ type=schedule＋scheduleType(once/daily/weekly)＋'
      'scheduleTime(HH:mm)＋scheduleDate(once)＋scheduleDayOfWeek(weekly)。'
      '執行時參數會寫進節點 params（鍵=time/date/weekday，引擎 shouldFire 讀這組）。'
      '排程只走本工具（參數進節點 params，ScheduleSyncService 自動收進引擎）——別用 run_terminal 硬改檔案。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
    const AgentToolParamSpec(
      name: 'type',
      description: '節點類型：input/llm/tool/imageGen/videoGen/musicGen/tts/condition/merge/output/subWorkflow/schedule/diagram。'
          '【排程任務正門】使用者要「排程／提醒我／定時／每天幾點」→ type=schedule，'
          '並帶 scheduleType（once/daily/weekly）＋ scheduleTime（HH:mm）＋'
          ' scheduleDate（once 必填，YYYY-MM-DD）＋ scheduleDayOfWeek（weekly 必填 1-7）。'
          '再把 schedule 的 output 接到目標節點 input 的 trigger（canvas_connect）。'
          '注意：排程檔 schedule_jobs.json 是 daemon 的，**不是**給 agent 寫的——別用 run_terminal 硬改。'
          '[v213] input 也有 trigger 輸入接頭——排程(schedule)節點的 output 可接在 input 的 trigger 上，'
          '語意=排程到點時觸發 input 匯入。不傳 x/y 會自動排版（不疊節點）。'
          '[畫圖本能 Phase 2] 結構圖請優先直接用 canvas_add_diagram（建節點＋渲染一次完成）。',
      required: true,
    ),
    const AgentToolParamSpec(
      name: 'x',
      description: '世界座標 X（預設 300）',
      required: false,
      defaultValue: '300',
      type: 'number',
    ),
    const AgentToolParamSpec(
      name: 'y',
      description: '世界座標 Y（預設 200）',
      required: false,
      defaultValue: '200',
      type: 'number',
    ),
    // [教練 Agent 2026-08-21] 自律——生成型節點必帶 prompt（防盲裝）
    const AgentToolParamSpec(
      name: 'prompt',
      description: '生成型節點（imageGen/videoGen/musicGen/llm/tts）必填：'
          '這個節點要生成什麼。蓋節點與設定內容一次完成，不留空殼。',
      required: false,
    ),
    // [刀Sched-4 2026-12-28] 排程節點參數——鍵名對齊 AppScheduleEngine.shouldFire 真相源
    const AgentToolParamSpec(
      name: 'label',
      description: '節點顯示名稱（排程任務寫任務名，例「測試排程」）',
      required: false,
    ),
    const AgentToolParamSpec(
      name: 'scheduleType',
      description: '[type=schedule 必填] once/daily/weekly',
      required: false,
    ),
    const AgentToolParamSpec(
      name: 'scheduleTime',
      description: '[type=schedule 必填] 執行時間 HH:mm（例 09:00）',
      required: false,
    ),
    const AgentToolParamSpec(
      name: 'scheduleDate',
      description: '[scheduleType=once] 執行日期 YYYY-MM-DD',
      required: false,
    ),
    const AgentToolParamSpec(
      name: 'scheduleDayOfWeek',
      description: '[scheduleType=weekly] 星期幾 1-7（1=週一）',
      required: false,
    ),
  ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      // [時序刀① 2026-11-28 第九輪病例] 寫入前等 canvas ready——
      // 舊行為：canvas 未完成掛載就直接 executor.addNode →
      // mcp.onAddNode throw「Canvas not ready」（讀取端 get_state 有
      // 持久層 fallback 卻通過＝讀通寫死的時序病）。
      if (!await awaitCanvasReady(executor,
          timeout: readyTimeout, poll: readyPoll)) {
        return AgentToolResult.failure(
            canvasNotReadyTimeoutMessage(readyTimeout),
            toolName: name);
      }
      final type = args['type'] as String? ?? 'input';
      // [v213 Blue 抓包] 沒傳座標時全疊在 (300,200)——節點壓節點、線穿節點。
      // 改：沒傳座標 → 依畫布現有節點數自動排在空位（S 形排版，
      // 每個節點間隔 x+280 / 換行 y+220），Agent 不傳座標也不會疊。
      final state = await executor.getSnapshot();
      final existing = (state['nodes'] as List?)?.length ?? 0;
      final autoX = 200.0 + (existing % 4) * 280;
      final autoY = 150.0 + (existing ~/ 4) * 220;
      final x = (args['x'] as num?)?.toDouble() ?? autoX;
      final y = (args['y'] as num?)?.toDouble() ?? autoY;
      final prompt = args['prompt'] as String?;

      // [教練 Agent 2026-08-21] 自律——防盲裝閘
      // $33 事件的起點：agent 蓋了一堆預設值空殼節點然後執行。
      // 生成型節點沒帶 prompt = 盲裝，直接拒絕。
      const genTypes = ['imageGen', 'videoGen', 'musicGen', 'llm', 'tts'];
      if (genTypes.contains(type) &&
          (prompt == null || prompt.trim().length < 4)) {
        return AgentToolResult.failure(
          '自律規則：新增 $type 節點必須帶 prompt（這個節點要生成什麼）。'
          '不留預設值空殼——空殼工作流執行只會產出無意義內容浪費額度。'
          '請帶上 prompt 參數重試，例如：{"type": "imageGen", "prompt": "夕陽下的稻田水彩畫"}',
        );
      }

      // [教練 Agent 2026-08-21] 防重疊——舊行為：不帶座標全部落在預設 (300,200) 疊成一座山，
      // 而且從不檢查既有節點位置。修：與既有節點太近時自動找空位（網格螺旋展開）。
      var px = x;
      var py = y;
      var overlapFixed = false;
      try {
        final state = await executor.getState();
        final nodes = (state['nodes'] as List? ?? [])
            .map((n) => n as Map<String, dynamic>)
            .toList();
        const minDist = 220.0; // 節點寬約 200，220 = 不重疊的最小間距
        bool tooClose(double cx, double cy) => nodes.any((n) {
              final nx = (n['x'] as num?)?.toDouble() ?? 0;
              final ny = (n['y'] as num?)?.toDouble() ?? 0;
              final dx = nx - cx;
              final dy = ny - cy;
              return dx * dx + dy * dy < minDist * minDist;
            });
        if (tooClose(px, py)) {
          // 螺旋網格找最近空位
          outer:
          for (var ring = 1; ring <= 6; ring++) {
            for (var dx = -ring; dx <= ring; dx++) {
              for (var dy = -ring; dy <= ring; dy++) {
                if (dx.abs() != ring && dy.abs() != ring) continue; // 只走外圈
                final cx = px + dx * 260;
                final cy = py + dy * 260;
                if (!tooClose(cx, cy)) {
                  px = cx;
                  py = cy;
                  overlapFixed = true;
                  break outer;
                }
              }
            }
          }
        }
      } catch (_) {/* 防重疊失敗不擋新增 */}

      // [刀Sched-4 2026-12-28] schedule 節點：排程參數寫進 params
      // （AppScheduleEngine.shouldFire 讀 scheduleType/scheduleTime/...）
      final nodeId = await executor.addNode(type, px, py);
      // [刀Sched-4] schedule 節點：排程収數寫進 params
      // （AppScheduleEngine.shouldFire 讀 scheduleType/scheduleTime/...）
      final scheduleParams = <String, dynamic>{
        if (type == 'schedule') ...{
          if (args['label'] != null) 'label': args['label'],
          if (args['scheduleType'] != null) 'scheduleType': args['scheduleType'],
          if (args['scheduleTime'] != null) 'time': args['scheduleTime'],
          if (args['scheduleDate'] != null) 'date': args['scheduleDate'],
          if (args['scheduleDayOfWeek'] != null)
            'weekday': (args['scheduleDayOfWeek'] is num)
                ? args['scheduleDayOfWeek']
                : int.tryParse('${args['scheduleDayOfWeek']}'),
        },
      };
      if (scheduleParams.isNotEmpty) {
        try {
          await executor.updateNodeParams(nodeId, scheduleParams);
        } catch (_) {/* 更新失敗不擋節點，體檢會抓 */}
      }
      // 帶了 prompt 立即寫入（蓋艎與設定一次完成）
      if (prompt != null && prompt.trim().isNotEmpty) {
        try {
          await executor.updateNodeParams(nodeId, {'prompt': prompt});
        } catch (_) {/* 更新失敗不擋節點，體檢會抓 */}
      }
      // [落地刀 2026-11-28 第九輪病例] 寫後讀驗證——收據出口前回讀節點
      // 真的在讀面上，讀不回＝移除殘留並回紅字（寧紅字不假成功）。
      final landing = await verifyNodesLanded(executor, [nodeId]);
      if (landing != null) {
        String rollbackNote = '';
        try {
          await executor.removeNode(nodeId);
          rollbackNote = '（已自動移除未落地節點 $nodeId，畫布零殘留）';
        } catch (_) {
          rollbackNote = '（⚠️ 節點 $nodeId 移除失敗，請手動清理）';
        }
        return AgentToolResult.failure('$landing$rollbackNote',
            toolName: name);
      }
      return AgentToolResult.success(
        '已新增 $type 節點（ID: $nodeId）於座標 ($px, $py)'
        '${prompt != null ? '，prompt 已設定' : ''}'
        '${overlapFixed ? '（原座標與既有節點重疊，已自動移到空位）' : ''}。',
      );
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// [畫圖本能 Phase 2.2 2026-11-27] canvas_add_diagram — 建 diagram 節點＋渲染
/// 一次呼叫完成「建結構圖節點＋渲染」，取代 Phase 1 的兩步（產碼＋slot_invoke）。
/// 渲染引擎沿用 mermview 插槽（slot_invoke 通道，勿做雙引擎）。
/// 插槽沒開＝渲染降級（節點照建、碼照存、如實回報），絕不假裝渲染成功。
class CanvasAddDiagramTool extends AgentTool {
  final McpCanvasExecutor executor;

  /// 注入點（測試用）：渲染器回傳 PNG base64（null=渲染不可用/失敗）。
  /// 預設走 mermview 插槽軟通道。
  final Future<String?> Function(String mermaid)? renderer;

  // [時序刀① 2026-11-28 第九輪病例] ready 等待參數（測試可縮短；預設 30s/500ms）
  final Duration readyTimeout;
  final Duration readyPoll;

  CanvasAddDiagramTool(this.executor,
      {this.renderer,
      this.readyTimeout = const Duration(seconds: 30),
      this.readyPoll = const Duration(milliseconds: 500)});

  @override
  String get name => 'canvas_add_diagram';

  @override
  String get description =>
      '在畫布新增一個結構圖（diagram）節點並渲染——一次完成。'
      'mermaid=Mermaid 碼（graph/flowchart，碼是真相源）。'
      '渲染沿用 mermview 插槽；插槽沒開時節點照建、碼照存，如實回報降級。'
      '要讓人拖動/編輯圖裡每個節點，接著呼叫 canvas_auto_layout(expand_diagram: 節點ID)。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
        const AgentToolParamSpec(
          name: 'mermaid',
          description: 'Mermaid 碼本體（例：graph TD + 換行 + A[開始] --> B{判斷}）',
          required: true,
        ),
        const AgentToolParamSpec(
          name: 'title',
          description: '選填：節點標題（預設「🗺️ 結構圖」）',
          required: false,
        ),
        const AgentToolParamSpec(
          name: 'x',
          description: '世界座標 X（不傳自動排位）',
          required: false,
          type: 'number',
        ),
        const AgentToolParamSpec(
          name: 'y',
          description: '世界座標 Y（不傳自動排位）',
          required: false,
          type: 'number',
        ),
      ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final mermaid = args['mermaid']?.toString().trim() ?? '';
    if (mermaid.isEmpty) {
      return AgentToolResult.failure('mermaid 碼必填——碼是結構圖的真相源。');
    }
    // 先本地解析 Sanity：構不成圖（<2 節點或 0 條邊）的碼直接誠實拒絕
    // （比上畫布再失敗省事）。純散文行即使被當成 id 註冊，沒有邊也過不了這關。
    final graph = MermaidParser.parse(mermaid);
    if (!graph.isExpandable) {
      return AgentToolResult.failure(
          '這段 Mermaid 碼構不成圖（節點 ${graph.nodes.length}、邊 ${graph.edges.length}，'
          '需 ≥2 節點＋≥1 邊）——無法上畫布。'
          '未理解行：${graph.unparsedLines.take(5).join(' / ')}');
    }
    // [時序刀① 2026-11-28 第九輪病例] 寫入前等 canvas ready——
    // 病例：App 重啟後畫布頁未掛載時，本地 Mermaid 解析通過、但
    // executor.addNode 那側 throw「Canvas not ready」連續失敗 5 次
    // （get_state 走持久層 fallback 卻成功＝讀通寫死）。
    // 放在 Sanity 之後：垃圾碼不必白等 30s 就能誠實拒絕。
    if (!await awaitCanvasReady(executor,
        timeout: readyTimeout, poll: readyPoll)) {
      return AgentToolResult.failure(
          canvasNotReadyTimeoutMessage(readyTimeout), toolName: name);
    }
    try {
      // ① 建 diagram 節點（走 canvas_add_node 同一條 executor 正路）
      // [殘骸刀① 2026-11-28 第十輪病例] rollback——nodeId 一旦落地，
      // 之後任何一步炸（updateNodeParams 寫碼失敗等）都先把殘留節點移除再
      // 回報失敗：舊行為 catch 只回錯、半死節點留在畫布上＝殘骸來源
      // （第十輪畫布 60 節點裡 26+ 個早期失敗世代殘骸的成因之一）。
      final state = await executor.getSnapshot();
      final existing = (state['nodes'] as List?)?.length ?? 0;
      final autoX =
          (args['x'] as num?)?.toDouble() ?? 200.0 + (existing % 4) * 280;
      final autoY =
          (args['y'] as num?)?.toDouble() ?? 150.0 + (existing ~/ 4) * 220;
      final nodeId =
          await executor.addNode(WorkflowNodeType.diagram.name, autoX, autoY);
      if (nodeId.isEmpty) {
        return AgentToolResult.failure('畫布拒絕新增節點（executor 未接線？）。');
      }
      try {
        final title = args['title']?.toString().trim();
        await executor.updateNodeParams(nodeId, {
          'mermaid': mermaid,
          if (title != null && title.isNotEmpty) 'label': title,
        });

        // ② 渲染：沿用 mermview 插槽軟通道（單渲染引擎鐵則，不做第二套）
        final render = renderer ?? _renderViaMermviewSlot;
        String? pngB64;
        try {
          pngB64 = await render(mermaid);
        } catch (_) {
          pngB64 = null;
        }
        String renderNote;
        if (pngB64 != null && pngB64.isNotEmpty) {
          await executor
              .updateNodeParams(nodeId, {'_renderedB64': pngB64, '_renderFailed': false});
          renderNote = '渲染完成（mermview）。';
        } else {
          // 寧降級不假成功：渲染不可用如實標記，碼仍是真相源
          await executor.updateNodeParams(nodeId, {'_renderFailed': true});
          renderNote = '渲染降級：mermview 插槽未開或渲染失敗——'
              '節點與碼已落地，開插槽後可重試渲染。';
        }
        // [落地刀 2026-11-28 第九輪病例] 寫後讀驗證：收據出口前從
        // agent 讀得到的同一讀面回讀節點本體——讀不回＝寫入未落地，
        // 走 rollback 回紅字，絕不回假成功收據（寧紅字不假成功鐵則）。
        final landing = await verifyNodesLanded(executor, [nodeId]);
        if (landing != null) {
          throw Exception(landing);
        }
        return AgentToolResult.success(
            '已新增 diagram 節點（ID: $nodeId，圖含 ${graph.nodes.length} 節點'
            '、${graph.edges.length} 邊）。$renderNote');
      } catch (e) {
        // rollback：殘骸不留畫布（移除失敗也如實附註，不吞錯）
        String rollbackNote = '';
        try {
          await executor.removeNode(nodeId);
          rollbackNote = '（已自動移除半成品節點 $nodeId，畫布零殘留）';
        } catch (rmErr) {
          rollbackNote = '（⚠️ 半成品節點 $nodeId 移除失敗：$rmErr——請手動清理）';
        }
        return AgentToolResult.failure('$e$rollbackNote');
      }
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }

  /// mermview 插槽軟通道渲染（預設路徑）——找運行中的「畫圖表」插槽，
  /// dispatch Mermaid 碼後截圖。回傳 base64 PNG；不可用如實回 null。
  static Future<String?> _renderViaMermviewSlot(String mermaid) async {
    try {
      final reg = SlotRegistry.instance;
      await reg.ensureLoaded();
      final slot = reg.all
          .where((s) => s.isRunning && !s.sourceRepo.startsWith('skill://'))
          .where((s) =>
              s.userLabel.contains('畫圖表') ||
              s.userLabel.toLowerCase().contains('mermview') ||
              s.userLabel.toLowerCase().contains('mermaid'))
          .firstOrNull;
      if (slot == null) return null;
      // 注入碼（slot_invoke 同款軟通道協定）
      await SlotWebBridge.instance
          .dispatch(slot: slot, instruction: 'render $mermaid');
      final png = await SlotWebBridge.instance.captureScreenshot(slot.id);
      if (png == null || png.isEmpty) return null;
      return base64Encode(png);
    } catch (_) {
      return null; // 誠實：插槽沒開就是沒開
    }
  }
}

/// McpCanvasConnectTool — 連接兩個節點
class McpCanvasConnectTool extends AgentTool {
  final McpCanvasExecutor executor;
  McpCanvasConnectTool(this.executor);

  @override
  String get name => 'canvas_connect';

  @override
  String get description => '連接兩個節點的 port（output → input）。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
    const AgentToolParamSpec(name: 'fromNodeId', description: '來源節點 ID', required: true),
    const AgentToolParamSpec(name: 'fromPort', description: '來源節點的 output port 名稱', required: true),
    const AgentToolParamSpec(name: 'toNodeId', description: '目標節點 ID', required: true),
    const AgentToolParamSpec(name: 'toPort', description: '目標節點的 input port 名稱', required: true),
  ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final fromNodeId = args['fromNodeId'] as String?;
      final fromPort = args['fromPort'] as String?;
      final toNodeId = args['toNodeId'] as String?;
      final toPort = args['toPort'] as String?;
      if (fromNodeId == null || fromPort == null || toNodeId == null || toPort == null) {
        return AgentToolResult.failure('缺少必要參數：fromNodeId, fromPort, toNodeId, toPort');
      }
      await executor.connect(fromNodeId, fromPort, toNodeId, toPort);
      // [v216 Blue 抓包] 做完必驗證——回讀拓撲確認連線真的存在，
      // 杜絕「說接好了但畫布沒接」的盲宣稱。
      final state = await executor.getState();
      final conns = (state['connections'] as List?) ?? const [];
      final exists = conns.any((c) {
        final m = c as Map;
        final f = m['from'] as Map?;
        final t = m['to'] as Map?;
        return f?['nodeId']?.toString() == fromNodeId &&
            t?['nodeId']?.toString() == toNodeId;
      });
      if (!exists) {
        return AgentToolResult.failure(
          '連線聲稱成功但拓撲驗證失敗：$fromNodeId → $toNodeId 不存在。'
          '可能 port 名不對（input 的觸發接頭叫 trigger）。請用 canvas_get_state 查可用 port。',
        );
      }
      return AgentToolResult.success(
        '已連接並驗證 $fromNodeId:$fromPort → $toNodeId:$toPort ✓',
      );
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// McpCanvasRemoveTool — 移除節點
class McpCanvasRemoveTool extends AgentTool {
  final McpCanvasExecutor executor;
  McpCanvasRemoveTool(this.executor);

  @override
  String get name => 'canvas_remove_node';

  @override
  String get description => '移除畫布上的節點。⚠️ 破壞性操作——使用前應先確認。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
    const AgentToolParamSpec(name: 'nodeId', description: '要移除的節點 ID', required: true),
  ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final nodeId = args['nodeId'] as String?;
      if (nodeId == null) {
        return AgentToolResult.failure('缺少必要參數：nodeId');
      }
      await executor.removeNode(nodeId);
      return AgentToolResult.success('已移除節點 $nodeId。');
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// canvas_execute — 執行工作流
class CanvasExecuteTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasExecuteTool(this.executor);

  @override
  String get name => 'canvas_execute';

  @override
  String get description => '執行畫布上的工作流（DAG 拓撲排序 + 節點執行）。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      // [教練 Agent 2026-08-21] 自律——執行前體檢（$33 根治第三層）
      // 爛工作流不該被執行：未設定/重複/孤兒=盲裝鐵證，先修再跑。
      final inspection = await executor.inspectWorkflow();
      if (inspection['hasSevereWarnings'] == true) {
        final warnings = (inspection['warnings'] as List).join('\n• ');
        return AgentToolResult.failure(
          '工作流體檢未通過，已拒絕執行。這是自律規則：盲目裝配的工作流'
          '只會浪費額度產出垃圾。\n品質警告：\n• $warnings\n'
          '請先用 canvas_update_node 補上每個生成節點的 prompt、'
          '把孤兒節點接上消費者、或移除重複節點，然後再執行。',
        );
      }
      await executor.execute();
      return AgentToolResult.success(
        '${inspection['briefing']}\n執行完畢。'.replaceAll('將產出', '已產出'),
      );
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// canvas_navigate — 切換到畫布 tab
class CanvasNavigateTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasNavigateTool(this.executor);

  @override
  String get name => 'canvas_navigate';

  @override
  String get description => '切換到畫布 tab，讓使用者看到畫布。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    executor.navigateToCanvas();
    return AgentToolResult.success('已切換到畫布畫面。');
  }
}

/// canvas_send_chat — 在對話框發送訊息
class CanvasSendChatTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasSendChatTool(this.executor);

  @override
  String get name => 'canvas_send_chat';

  @override
  String get description => '在畫布對話框發送訊息給使用者。用於主動報告、解釋操作、提出建議。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
    const AgentToolParamSpec(name: 'message', description: '訊息內容', required: true),
    const AgentToolParamSpec(
      name: 'role',
      description: '角色：assistant（預設）或 system',
      required: false,
      defaultValue: 'assistant',
    ),
  ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final message = args['message'] as String?;
      if (message == null || message.isEmpty) {
        return AgentToolResult.failure('缺少必要參數：message');
      }
      final role = args['role'] as String? ?? 'assistant';
      executor.sendChat(message, role: role);
      return AgentToolResult.success('訊息已發送。');
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// canvas_list — 列出所有畫布
class CanvasListTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasListTool(this.executor);

  @override
  String get name => 'canvas_list';

  @override
  String get description => '列出所有可用畫布。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final canvases = executor.listCanvases();
      if (canvases.isEmpty) {
        return AgentToolResult.success('目前沒有畫布。');
      }
      final formatted = canvases.map((c) {
        return '  - ${c['id']}:「${c['title']}」';
      }).join('\n');
      return AgentToolResult.success('找到 ${canvases.length} 個畫布：\n$formatted');
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// canvas_load — 載入指定畫布
class CanvasLoadTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasLoadTool(this.executor);

  @override
  String get name => 'canvas_load';

  @override
  String get description => '載入指定畫布。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
    const AgentToolParamSpec(name: 'canvasId', description: '畫布 ID', required: true),
  ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final canvasId = args['canvasId'] as String?;
      if (canvasId == null) {
        return AgentToolResult.failure('缺少必要參數：canvasId');
      }
      executor.loadCanvas(canvasId);
      return AgentToolResult.success('已載入畫布 $canvasId。');
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// [刀二 畫布開案紀律 2026-11-30 Blue 令] canvas_create — 開新畫布
///
/// 病例（模擬真人測試 2026-11-30）：41 顆節點全擠在 canvas_id='default'
/// ——agent 沒有「開新案先開新畫布」的工具，所有案子的節點倒同一張畫布；
/// 且 canvases.json 空陣列（default 畫布從未經 CanvasStore 註冊）。
/// 接线走 CanvasStore.create 正宮路徑（bridge_mcp_server._handleCreateCanvas
/// 同一條：create→onReloadCanvases 刷新清單→onLoadCanvas 切前景），
/// 禁平行新系統（器官兩層令：這是「工具登記」，不是新建畫布系統）。
class CanvasCreateTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasCreateTool(this.executor);

  @override
  String get name => 'canvas_create';

  @override
  String get description =>
      '開一張新畫布並切換為前景（回傳 canvasId）。開始新案子的畫布工作前必用——'
      '禁止把新案節點畫進已有他案節點的畫布。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
    const AgentToolParamSpec(
      name: 'title',
      description: '畫布標題（案名），例：關係圖重构',
      required: false,
      defaultValue: '未命名畫布',
    ),
  ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final title = ((args['title'] as String?) ?? '').trim().isEmpty
          ? '未命名畫布'
          : (args['title'] as String).trim();
      final result = await executor.createCanvas(title);
      final canvasId = result['canvasId'] as String?;
      if (canvasId == null || canvasId.isEmpty) {
        return AgentToolResult.failure('新畫布建立失敗：未回傳 canvasId（$result）');
      }
      return AgentToolResult.success(
          '已開新畫布「${result['title'] ?? title}」（canvasId: $canvasId）'
          '並切換為前景。完成工作後記得 canvas_save。');
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// [刀二] canvas_save — 存檔/持久化當前畫布
///
/// 病例：agent 在畫布上做完工作從不存檔 → canvases.json 空陣列、
/// 重啟後畫布內容與註冊資料消失（「未存檔態」）。canvas_save 補上
/// 存檔的手：節點 pending 持久化 flush ＋ canvases.json 補登記。
class CanvasSaveTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasSaveTool(this.executor);

  @override
  String get name => 'canvas_save';

  @override
  String get description =>
      '存檔當前畫布（節點落地＋canvases.json 註冊）。畫布工作完成時必呼叫，'
      '沒存檔的工作＝未交付。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final result = await executor.saveCanvas();
      final canvasId = result['canvasId'] as String? ?? '';
      if (canvasId.isEmpty) {
        return AgentToolResult.failure('存檔失敗：找不到當前畫布（$result）');
      }
      return AgentToolResult.success(
          '已存檔畫布「${result['title'] ?? canvasId}」（canvasId: $canvasId）。');
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

// ═══════════════════════════════════════════════════
// [教練 Agent 2026-07-22] Phase C — Agent 畫布快捷工具
// 讓 Agent 在畫布裡「想做什麼就能做什麼」
// ═══════════════════════════════════════════════════

/// canvas_get_topology — 取得畫布拓撲分析
///
/// Agent 的「結構化視覺」——不用看圖就知道工作流從哪開始、到哪結束、哪裡斷了。
class CanvasGetTopologyTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasGetTopologyTool(this.executor);

  @override
  String get name => 'canvas_get_topology';

  @override
  String get description => '取得畫布的拓撲分析：入口節點、出口節點、工作流鏈、孤立節點、未連接的輸入端口。用於快速判斷畫布結構是否完整。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final snapshot = CanvasSnapshotService.instance.currentSnapshot;
      final topology = snapshot['topology'] as Map<String, dynamic>? ?? {};

      final parts = <String>[];
      final entryPoints = topology['entryPoints'] as List? ?? [];
      final exitPoints = topology['exitPoints'] as List? ?? [];
      final chains = topology['chains'] as List? ?? [];
      final orphans = topology['orphanNodes'] as List? ?? [];
      final disconnected = topology['disconnectedInputs'] as List? ?? [];

      if (entryPoints.isEmpty && exitPoints.isEmpty) {
        return AgentToolResult.success('畫布為空或沒有連線。');
      }

      parts.add('入口節點：${entryPoints.join(", ")}');
      parts.add('出口節點：${exitPoints.join(", ")}');

      if (chains.isNotEmpty) {
        parts.add('\n工作流鏈：');
        for (final c in chains.take(5)) {
          parts.add('  ${(c as List).join(" → ")}');
        }
      }

      if (orphans.isNotEmpty) {
        parts.add('\n⚠️ 孤立節點（未連接）：${orphans.join(", ")}');
      }

      if (disconnected.isNotEmpty) {
        parts.add('\n⚠️ 輸入端口未連接的節點：');
        for (final d in disconnected) {
          final m = d as Map<String, dynamic>;
          parts.add('  - ${m['label']} (${m['nodeId']})');
        }
      }

      if (orphans.isEmpty && disconnected.isEmpty) {
        parts.add('\n✅ 結構完整，無問題。');
      }

      return AgentToolResult.success(parts.join('\n'));
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// canvas_batch_connect — 批量建立連線
///
/// Agent 規劃完整工作流時，一次建立多條連線，不用一條條連。
class CanvasBatchConnectTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasBatchConnectTool(this.executor);

  @override
  String get name => 'canvas_batch_connect';

  @override
  String get description => '批量建立多條連線。用於一次連接整個工作流。參數 connections 是 JSON 陣列，每個元素包含 from_node, from_port, to_node, to_port。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
    const AgentToolParamSpec(
      name: 'connections',
      description: '連線陣列 JSON，例如：[{"from_node":"wf-001","from_port":"output","to_node":"wf-002","to_port":"input"}]',
      required: true,
    ),
  ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final connectionsArg = args['connections'];
      if (connectionsArg == null) {
        return AgentToolResult.failure('缺少必要參數：connections');
      }

      List<dynamic> connections;
      if (connectionsArg is String) {
        connections = jsonDecode(connectionsArg) as List;
      } else if (connectionsArg is List) {
        connections = connectionsArg;
      } else {
        return AgentToolResult.failure('connections 格式錯誤');
      }

      var success = 0;
      var failed = 0;
      for (final c in connections) {
        final m = c as Map<String, dynamic>;
        try {
          await executor.connect(
            m['from_node'] as String,
            m['from_port'] as String? ?? 'output',
            m['to_node'] as String,
            m['to_port'] as String? ?? 'input',
          );
          success++;
        } catch (e) {
          failed++;
        }
      }

      return AgentToolResult.success(
        '批量連線完成：$success 條成功${failed > 0 ? "，$failed 條失敗" : ""}。',
      );
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// canvas_load_template — 一鍵載入範本
///
/// Agent 說「載入 IG 範本」→ 系統一次建立完整工作流。
class CanvasLoadTemplateTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasLoadTemplateTool(this.executor);

  @override
  String get name => 'canvas_load_template';

  @override
  String get description => '一鍵載入預設工作流範本。可用範本：ig_post（IG 發文工作流）、knowledge_organize（知識整理）、memory_review（記憶回顧）、multi_model（多模型協作）。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
    const AgentToolParamSpec(
      name: 'template_name',
      description: '範本名稱：ig_post | knowledge_organize | memory_review | multi_model',
      required: true,
    ),
  ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final templateName = args['template_name'] as String?;
      if (templateName == null || templateName.isEmpty) {
        return AgentToolResult.failure('缺少必要參數：template_name');
      }

      // 透過 CanvasMcpRegistry 觸發範本載入
      final reg = CanvasMcpRegistry.instance;
      reg.loadTemplate(templateName);

      return AgentToolResult.success('已觸發載入範本「$templateName」。範本節點正在建立中。');
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// canvas_highlight_node — 高亮指定節點
///
/// Agent 在對話框說「看這個節點」→ 畫布上該節點閃爍。
class CanvasHighlightNodeTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasHighlightNodeTool(this.executor);

  @override
  String get name => 'canvas_highlight_node';

  @override
  String get description => '在畫布上高亮閃爍指定節點，引導使用者注意。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
    const AgentToolParamSpec(name: 'node_id', description: '要高亮的節點 ID', required: true),
  ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final nodeId = args['node_id'] as String?;
      if (nodeId == null) {
        return AgentToolResult.failure('缺少必要參數：node_id');
      }

      // 透過 CanvasMcpRegistry 觸發高亮
      final reg = CanvasMcpRegistry.instance;
      reg.highlightNode(nodeId);

      return AgentToolResult.success('已高亮節點 $nodeId。');
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// canvas_pan_to_node — 平移畫布到指定節點
///
/// Agent 說「我們來看這個」→ 畫布自動平移到該節點。
class CanvasPanToNodeTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasPanToNodeTool(this.executor);

  @override
  String get name => 'canvas_pan_to_node';

  @override
  String get description => '平移畫布視角到指定節點，讓使用者看到它。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
    const AgentToolParamSpec(name: 'node_id', description: '要平移到的節點 ID', required: true),
  ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final nodeId = args['node_id'] as String?;
      if (nodeId == null) {
        return AgentToolResult.failure('缺少必要參數：node_id');
      }

      final reg = CanvasMcpRegistry.instance;
      reg.panToNode(nodeId);

      return AgentToolResult.success('已平移到節點 $nodeId。');
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

// ═══════════════════════════════════════════════════
// [教練 Agent 2026-07-24] 人機共視工具 — CanvasSnapshot
// ═══════════════════════════════════════════════════

/// canvas_get_snapshot — 人機共視核心工具
///
/// 原生 Agent呼叫此工具後，會得到完整的畫布狀態報告：
/// - 每個節點的座標、尺寸、是否可見
/// - 哪些節點互相重疊
/// - Viewport 的 scale 和 offset
/// - 診斷結論（良好 / 有重疊 / 有節點在畫面外）
///
/// 這是讓原生 Agent「看到」使用者看到的畫布的唯一方式。
/// 不靠截圖，靠結構化 state。
class CanvasGetSnapshotTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasGetSnapshotTool(this.executor);

  @override
  String get name => 'canvas_get_snapshot';

  @override
  String get description =>
      '取得畫布完整快照（人機共視）。包含節點座標、尺寸、重疊檢測、可見性、viewport 狀態、診斷結論。'
      '當使用者說「節點重疊」「看不到」「位置不對」時，先呼叫此工具了解畫布現狀。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final snapshot = await executor.getSnapshot();
      final report = snapshot['report'] as String? ?? '';
      final overlapCount = snapshot['overlapCount'] ?? 0;
      final hiddenCount = snapshot['hiddenNodes'] ?? 0;
      final totalNodes = snapshot['totalNodes'] ?? 0;

      // 追蹤
      CanvasTrace.log('canvas_get_snapshot',
          '節點=$totalNodes 重疊=$overlapCount 隱藏=$hiddenCount');

      if (overlapCount > 0) {
        return AgentToolResult.success(
          '⚠️ 偵測到 $overlapCount 對節點重疊！\n\n$report',
          metadata: snapshot,
        );
      } else if (hiddenCount > 0) {
        return AgentToolResult.success(
          '⚠️ 有 $hiddenCount 個節點在畫面外！\n\n$report',
          metadata: snapshot,
        );
      } else {
        return AgentToolResult.success(
          '✅ 畫布狀態良好，所有節點可見且無重疊。\n\n$report',
          metadata: snapshot,
        );
      }
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// canvas_auto_layout — 一鍵自動排版（[教練 Agent 2026-08-26 使用者 基礎規則]）
///
/// 發現節點重疊/擠在一起時直接呼叫——依連線方向分層排開，
/// 不需要自己算每個節點座標。
class CanvasAutoLayoutTool extends AgentTool {
  final McpCanvasExecutor executor;

  // [殘骸刀① 2026-11-28 第十輪病例] expand 分支的 ready 等待參數（測試可縮短）
  final Duration readyTimeout;
  final Duration readyPoll;
  CanvasAutoLayoutTool(this.executor,
      {this.readyTimeout = const Duration(seconds: 30),
      this.readyPoll = const Duration(milliseconds: 500)});

  @override
  String get name => 'canvas_auto_layout';

  @override
  String get description => '一鍵自動排版：依連線拓撲分層排開所有節點，'
      '消除重疊與擠壓。發現節點疊在一起、連線打結、畫面混亂時直接呼叫，'
      '不需要逐節點 canvas_move_node。執行後回報每個節點的新位置。\n'
      '【畫圖本能 Phase 2.3】帶 expand_diagram=diagram 節點 ID（或 "all"）時，'
      '先把該結構圖節點內的 Mermaid 碼展開成畫布真節點＋連線（可拖可改），'
      '再順手排版。解析失敗如實回報，不假裝展開。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
    const AgentToolParamSpec(
      name: 'expand_diagram',
      description: '選填：要展開的 diagram 節點 ID；"all"=畫布上所有 diagram 節點。',
      required: false,
    ),
  ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      // ── [畫圖本能 Phase 2.3 2026-11-27] diagram→節點圖自動展開 ──
      // 複用 addNode/connect（不另開引擎）：Mermaid 碼的節點/邊直接映射成
      // 畫布真節點（input 型，label=節點名）＋連線，展開後人可拖可改。
      final expandTarget = args['expand_diagram']?.toString().trim() ?? '';
      var expandReport = '';
      if (expandTarget.isNotEmpty) {
        // [殘骸刀① 2026-11-28 第十輪病例] 展開前等 canvas ready——
        // 病例：canvas_add_diagram 因 not-ready 失敗時，同場 canvas_auto_layout
        // (expand_diagram:) 照跑：getState 走持久層 fallback 讀到舊 diagram 節點，
        // 但 executor.addNode 每次 throw「Canvas not ready」→ _expandDiagramNode
        // 回「建節點失敗——展開中止」，殘留一堆半死展開嘗試（第九輪 5 次失敗
        // 殘骸的來源之一）。expand 分支是寫入路徑，同受讀通寫死時序病威脅，
        // 補同閘：未 ready 先喚醒＋輪詢，逾時如實拒絕（純排版分支不受影響）。
        if (!await awaitCanvasReady(executor,
            timeout: readyTimeout, poll: readyPoll)) {
          return AgentToolResult.failure(
              'expand_diagram 需要畫布可寫入。${canvasNotReadyTimeoutMessage(readyTimeout)}',
              toolName: name);
        }
        final state = await executor.getState();
        final allNodes = (state['nodes'] as List? ?? [])
            .map((n) => n as Map<String, dynamic>)
            .toList();
        final diagramNodes = allNodes
            .where((n) => n['nodeType'] == WorkflowNodeType.diagram.name)
            .where((n) =>
                expandTarget == 'all' || n['id'] == expandTarget)
            .toList();
        if (diagramNodes.isEmpty) {
          return AgentToolResult.failure(
            '找不到要展開的 diagram 節點（expand_diagram="$expandTarget"）。'
            '畫布上的 diagram 節點：'
            '${allNodes.where((n) => n['nodeType'] == WorkflowNodeType.diagram.name).map((n) => n['id']).join('、')}',
          );
        }
        final parts = <String>[];
        for (final dn in diagramNodes) {
          final r = await _expandDiagramNode(dn['id'] as String);
          parts.add(r);
          // 寧降級不假成功：單節點展開失敗如實進報告，不中斷其他節點
        }
        expandReport = '\n展開結果：\n${parts.join('\n')}';
      }

      final result = await executor.autoLayout();
      final moved = result['moved'] as int? ?? 0;
      return AgentToolResult.success(
        '自動排版完成：調整了 $moved 個節點位置。'
        '請用 canvas_get_snapshot 確認效果。$expandReport');
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }

  /// 展開一個 diagram 節點 → 畫布真節點＋連線。
  /// 回傳給 agent 的誠實報告字串（成功/降級都如實）。
  Future<String> _expandDiagramNode(String diagramNodeId) async {
    Map<String, dynamic> params;
    try {
      params = await executor.getNodeParams(diagramNodeId);
    } catch (e) {
      return '  - $diagramNodeId：讀參數失敗（$e）——未展開';
    }
    final mermaid = params['mermaid']?.toString() ?? '';
    if (mermaid.trim().isEmpty) {
      return '  - $diagramNodeId：節點裡沒有 Mermaid 碼——未展開';
    }
    final graph = MermaidParser.parse(mermaid);
    if (!graph.isExpandable) {
      // 寧降級不假成功：解析不出一張可展開的圖就直說，附未解析行
      return '  - $diagramNodeId：解析失敗，未展開。'
          '無法理解的行：${graph.unparsedLines.take(5).join(' / ').isEmpty ? '(無可辨識語法)' : graph.unparsedLines.take(5).join(' / ')}'
          '（節點 ${graph.nodes.length}、邊 ${graph.edges.length}——不足以構成圖）';
    }
    // 落點：以原 diagram 節點為原點，S 形網格（後續 autoLayout 會再分層）
    final state = await executor.getState();
    final self = (state['nodes'] as List? ?? [])
        .map((n) => n as Map<String, dynamic>)
        .firstWhere((n) => n['id'] == diagramNodeId,
            orElse: () => {'position': {'x': 200, 'y': 200}});
    final ox = ((self['position'] as Map?)?['x'] as num?)?.toDouble() ?? 200;
    final oy = ((self['position'] as Map?)?['y'] as num?)?.toDouble() ?? 200;

    // [排版刀① 2026-11-27 第八輪閉環驗收] 落點由 S 形宣告序網格改為
    // 拓撲分層——舊法病例：「Agent Loop 依賴結構圖」展開後左側分支節點
    // （輸入/服務群/文字/記憶檢索/條件重試）垂直疊成一直條、右側有攤開
    // （S 形網格 x 只有 3 欄、分支全擠同欄；autoLayout 若在別的 controller
    // 上跑或跳過，殘留的就是這個落點）。
    // 新法：depth＝最長上游路徑（同 registry.autoLayout 的層定義），
    // 同層 x 對齊（欄步距 300），層內 y 以 rowStep 均分置中——
    // rowStep 240 ≥ 1.2×節點預設高 70，分支攤開互不重疊。
    // 展開後 registry.autoLayout 仍會再全域精排一輪（barycenter 少交叉）。
    final merDepth = <String, int>{};
    int depthOf(String id, Set<String> visiting) {
      if (merDepth.containsKey(id)) return merDepth[id]!;
      if (visiting.contains(id)) return 0; // 環保護（同 autoLayout 慣例）
      visiting.add(id);
      var d = 0;
      for (final e in graph.edges) {
        if (e.to == id && e.from != id) {
          final ud = depthOf(e.from, visiting);
          if (ud + 1 > d) d = ud + 1;
        }
      }
      visiting.remove(id);
      merDepth[id] = d;
      return d;
    }
    for (final mn in graph.nodes) {
      depthOf(mn.id, <String>{});
    }
    // 分層（層內維持 Mermaid 宣告序——確定性：同碼必產同座標）
    final byLayer = <int, List<int>>{};
    for (var i = 0; i < graph.nodes.length; i++) {
      byLayer
          .putIfAbsent(merDepth[graph.nodes[i].id] ?? 0, () => [])
          .add(i);
    }
    const colStep = 300.0;
    const rowStep = 240.0; // ≥ 1.2×節點預設高 70——垂直不重疊下限
    final idMap = <String, String>{}; // mermaid id → canvas node id
    for (final layer in (byLayer.keys.toList()..sort())) {
      final indices = byLayer[layer]!;
      // 錯開原 diagram 節點（右下偏移）；同層同一欄、層內垂直置中
      final x = ox + 260.0 + layer * colStep;
      final totalH = (indices.length - 1) * rowStep;
      final y0 = oy + 240.0 - totalH / 2;
      for (var ni = 0; ni < indices.length; ni++) {
        final mn = graph.nodes[indices[ni]];
        final y = y0 + ni * rowStep;
        final canvasId = await executor.addNode(
            WorkflowNodeType.input.name, x, y);
        if (canvasId.isEmpty) {
          return '  - $diagramNodeId：建節點失敗（addNode 回空 ID）——展開中止';
        }
        try {
          await executor.updateNodeParams(canvasId, {
            'label': mn.label,
            'content': mn.label,
          });
        } catch (_) {/* label 寫入失敗不擋展開——節點已在畫布 */}
        idMap[mn.id] = canvasId;
      }
    }
    // [落地刀 2026-11-28 第九輪病例] 寫後讀驗證：宣稱「展開 N 個節點」前
    // 從同一讀面回讀——缺席的從 idMap 剔除並如實進報告（不假稱展開成功，
    // 下游連線也不會再嘗試接向幽靈節點）。
    String? landingNote;
    if (idMap.isNotEmpty) {
      final landing = await verifyNodesLanded(executor, idMap.values.toList());
      if (landing != null) {
        final present = (await executor.getState())['nodes'] as List? ?? [];
        final presentIds = present.map((n) => (n as Map)['id']?.toString()).toSet();
        final dropped =
            idMap.values.where((id) => !presentIds.contains(id)).toList();
        idMap.removeWhere((_, id) => !presentIds.contains(id));
        landingNote = '（⚠️ ${dropped.length} 個節點寫入未落地：$landing）';
      }
    }
    var connected = 0;
    var failedEdges = 0;
    for (final e in graph.edges) {
      final from = idMap[e.from];
      final to = idMap[e.to];
      if (from == null || to == null) {
        failedEdges++;
        continue;
      }
      try {
        // input 節點埠：output(出) → trigger(入，v213 通用觸發埠)
        await executor.connect(from, 'output', to, 'trigger');
        connected++;
      } catch (_) {
        failedEdges++;
      }
    }
    final unparsed = graph.unparsedLines.isEmpty
        ? ''
        : '（${graph.unparsedLines.length} 行未理解，未展開：'
            '${graph.unparsedLines.take(3).join(' / ')}）';
    if (idMap.isEmpty && landingNote != null) {
      // 全數未落地＝展開根本沒成功——誠實失敗，不掛成功語意
      return '  - $diagramNodeId：展開失敗$landingNote';
    }
    return '  - $diagramNodeId：展開 ${idMap.length} 個節點、$connected 條連線'
        '${failedEdges > 0 ? '（$failedEdges 條邊接線失敗，如實回報）' : ''}$unparsed${landingNote ?? ''}';
  }
}

/// canvas_move_node — 移動節點到新位置
///
/// 原生 Agent偵測到重疊後，可以用此工具修正節點位置。
class CanvasMoveNodeTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasMoveNodeTool(this.executor);

  @override
  String get name => 'canvas_move_node';

  @override
  String get description =>
      '移動節點到新座標。用於修正重疊或調整位置。'
      '座標是世界座標（非螢幕座標）。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
    const AgentToolParamSpec(name: 'node_id', description: '要移動的節點 ID', required: true),
    const AgentToolParamSpec(name: 'x', description: '新的 x 座標', required: true, type: 'number'),
    const AgentToolParamSpec(name: 'y', description: '新的 y 座標', required: true, type: 'number'),
  ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final nodeId = args['node_id'] as String?;
      // [DGX 2026-12-01] vLLM qwen3_xml 習慣把數字參數字串化——
      // num? cast 對 "300" 直接 null。拆殼：字串數字轉 num。
      double? parseNum(dynamic v) {
        if (v is num) return v.toDouble();
        if (v is String) {
          final parsed = double.tryParse(v.trim());
          if (parsed != null) return parsed;
        }
        return null;
      }
      final x = parseNum(args['x']);
      final y = parseNum(args['y']);

      if (nodeId == null || x == null || y == null) {
        return AgentToolResult.failure('缺少必要參數：node_id, x, y');
      }

      await executor.moveNode(nodeId, x, y);

      CanvasTrace.log('canvas_move_node',
          '節點 $nodeId → ($x, $y)');

      return AgentToolResult.success('已移動節點 $nodeId 到 ($x, $y)。');
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// canvas_detect_crossings — 連線交叉檢測
///
/// 檢查連線是否互相交叉或穿過其他節點。
class CanvasDetectCrossingsTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasDetectCrossingsTool(this.executor);

  @override
  String get name => 'canvas_detect_crossings';

  @override
  String get description =>
      '檢查連線是否互相交叉或穿過其他節點。'
      '連線是工作流的血管——不能交叉（血栓），不能被擋住（堵塞）。'
      '當使用者說「連線不對」「線交錯」時呼叫此工具。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final snapshot = await executor.getSnapshot();
      final nodes = snapshot['nodes'] as List? ?? [];
      final connections = snapshot['connections'] as List? ?? [];

      // 線段相交檢測
      final crossings = <String>[];
      final nodeBlocks = <String>[];

      // 建立節點 Rect
      final nodeRects = <String, Map<String, double>>{};
      for (final n in nodes) {
        final m = n as Map<String, dynamic>;
        final id = m['id'] as String? ?? '';
        final x = (m['x'] as num?)?.toDouble() ?? 0;
        final y = (m['y'] as num?)?.toDouble() ?? 0;
        final w = (m['width'] as num?)?.toDouble() ?? 322;
        final h = (m['height'] as num?)?.toDouble() ?? 200;
        nodeRects[id] = {'l': x, 't': y, 'r': x + w, 'b': y + h};
      }

      // 建立連線端點（從節點中心到節點中心）
      final segments = <Map<String, dynamic>>[];
      for (final c in connections) {
        final m = c as Map<String, dynamic>;
        final fromId = m['fromNodeId'] as String? ?? '';
        final toId = m['toNodeId'] as String? ?? '';
        final fromRect = nodeRects[fromId];
        final toRect = nodeRects[toId];
        if (fromRect != null && toRect != null) {
          segments.add({
            'fromId': fromId,
            'toId': toId,
            'x1': (fromRect['l']! + fromRect['r']!) / 2,
            'y1': (fromRect['t']! + fromRect['b']!) / 2,
            'x2': (toRect['l']! + toRect['r']!) / 2,
            'y2': (toRect['t']! + toRect['b']!) / 2,
          });
        }
      }

      // 檢查線段兩兩相交
      for (var i = 0; i < segments.length; i++) {
        for (var j = i + 1; j < segments.length; j++) {
          final s1 = segments[i];
          final s2 = segments[j];
          if (_segmentsIntersect(
            s1['x1'] as double, s1['y1'] as double,
            s1['x2'] as double, s1['y2'] as double,
            s2['x1'] as double, s2['y1'] as double,
            s2['x2'] as double, s2['y2'] as double,
          )) {
            // 排除共享端點的線段
            final s1Ids = {s1['fromId'], s1['toId']};
            final s2Ids = {s2['fromId'], s2['toId']};
            if (s1Ids.intersection(s2Ids).isEmpty) {
              crossings.add(
                '連線 ${s1['fromId']}→${s1['toId']} 與 ${s2['fromId']}→${s2['toId']} 交叉');
            }
          }
        }
      }

      // 檢查連線是否穿過其他節點
      for (final seg in segments) {
        final fromId = seg['fromId'] as String;
        final toId = seg['toId'] as String;
        for (final entry in nodeRects.entries) {
          final nodeId = entry.key;
          if (nodeId == fromId || nodeId == toId) continue;
          final r = entry.value;
          if (_segmentIntersectsRect(
            seg['x1'] as double, seg['y1'] as double,
            seg['x2'] as double, seg['y2'] as double,
            r['l']!, r['t']!, r['r']!, r['b']!,
          )) {
            nodeBlocks.add('連線 $fromId→$toId 穿過節點 $nodeId');
          }
        }
      }

      CanvasTrace.log('canvas_detect_crossings',
          '交叉=${crossings.length} 被擋=${nodeBlocks.length}');

      final issues = <String>[...crossings, ...nodeBlocks];
      if (issues.isEmpty) {
        return AgentToolResult.success('✅ 連線路徑良好，無交叉、無阻擋。');
      } else {
        return AgentToolResult.success(
          '⚠️ 偵測到 ${issues.length} 個連線問題：\n'
          '${issues.map((s) => '  - $s').join('\n')}');
      }
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }

  /// 線段相交檢測（CCW 判定法）
  static bool _segmentsIntersect(
    double x1, double y1, double x2, double y2,
    double x3, double y3, double x4, double y4,
  ) {
    final d1 = _ccw(x3, y3, x4, y4, x1, y1);
    final d2 = _ccw(x3, y3, x4, y4, x2, y2);
    final d3 = _ccw(x1, y1, x2, y2, x3, y3);
    final d4 = _ccw(x1, y1, x2, y2, x4, y4);
    if (((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
        ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))) {
      return true;
    }
    return false;
  }

  static double _ccw(double ax, double ay, double bx, double by, double cx, double cy) {
    return (bx - ax) * (cy - ay) - (cx - ax) * (by - ay);
  }

  /// 線段是否穿過矩形
  static bool _segmentIntersectsRect(
    double x1, double y1, double x2, double y2,
    double left, double top, double right, double bottom,
  ) {
    // 檢查線段是否與矩形四邊相交
    if (_segmentsIntersect(x1, y1, x2, y2, left, top, right, top)) return true;
    if (_segmentsIntersect(x1, y1, x2, y2, right, top, right, bottom)) return true;
    if (_segmentsIntersect(x1, y1, x2, y2, right, bottom, left, bottom)) return true;
    if (_segmentsIntersect(x1, y1, x2, y2, left, bottom, left, top)) return true;
    // 檢查線段端點是否在矩形內
    if (x1 >= left && x1 <= right && y1 >= top && y1 <= bottom) return true;
    if (x2 >= left && x2 <= right && y2 >= top && y2 <= bottom) return true;
    return false;
  }
}

// ═══════════════════════════════════════════════════
// [教練 Agent 2026-07-24] Tracing — 追蹤每次診斷和操作
// ═══════════════════════════════════════════════════

/// 畫布操作追蹤記錄
class CanvasTrace {
  static final List<Map<String, dynamic>> _logs = [];
  static const int _maxLogs = 100;

  static void log(String action, String detail) {
    final entry = {
      'timestamp': DateTime.now().toIso8601String(),
      'action': action,
      'detail': detail,
    };
    _logs.add(entry);
    if (_logs.length > _maxLogs) {
      _logs.removeAt(0);
    }
  }

  static List<Map<String, dynamic>> getLogs() => List.unmodifiable(_logs);

  static String getReport() {
    if (_logs.isEmpty) return '（無追蹤記錄）';
    return _logs.map((e) =>
      '[${e['timestamp']}] ${e['action']}: ${e['detail']}').join('\n');
  }

  static void clear() => _logs.clear();
}

/// [教練 Agent 2026-08-16 使用者要求 3] canvas_update_node — 更新既有節點參數
///
/// 原生 Agent的畫布操盤核心工具之一：改 label/prompt/model/query 等任何參數，
/// merge 模式（只蓋傳入的鍵，其他保留）。白話指令→原生 Agent理解→改卡片內容。
class CanvasUpdateNodeTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasUpdateNodeTool(this.executor);

  @override
  String get name => 'canvas_update_node';

  @override
  String get description =>
      '更新既有節點的參數（merge 模式：只蓋傳入的鍵）。'
      '常用鍵：label（標題）、content/prompt/query（內容）、model、topK 等。'
      '先 canvas_get_node_params 看現值再改，最穩。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
        const AgentToolParamSpec(name: 'node_id', description: '目標節點 ID', required: true),
        const AgentToolParamSpec(
            name: 'params',
            description: '要更新的參數（JSON 物件），如 {"label": "判斷風格", "prompt": "分析這張圖"}',
            required: true),
      ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final nodeId = args['node_id'] as String?;
      // [DGX 2026-12-01] vLLM qwen3_xml 的 arguments 習慣把巢狀物件
      // 字串化（params 傳進來是 JSON 字串不是 Map）——拆殼再驗。
      // 病例 18:12 畫布考：params="{\"label\":...}" 連敗 10 次。
      var params = args['params'];
      if (params is String) {
        try {
          params = jsonDecode(params) as Map<String, dynamic>;
        } catch (_) {
          params = null;
        }
      }
      if (nodeId == null || params is! Map<String, dynamic>) {
        return AgentToolResult.failure('缺少必要參數：node_id, params（JSON 物件）');
      }
      final merged = await executor.updateNodeParams(nodeId, params);
      CanvasTrace.log('canvas_update_node', '節點 $nodeId ← ${params.keys.join(",")}');
      return AgentToolResult.success('已更新節點 $nodeId，合併後參數：$merged');
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// [教練 Agent 2026-08-16 使用者要求 3] canvas_get_node_params — 讀取節點參數
class CanvasGetNodeParamsTool extends AgentTool {
  final McpCanvasExecutor executor;
  CanvasGetNodeParamsTool(this.executor);

  @override
  String get name => 'canvas_get_node_params';

  @override
  String get description =>
      '讀取指定節點的完整參數（label、prompt、model、連線狀態等）。'
      '修改前先讀，確認鍵名與現值。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
        const AgentToolParamSpec(name: 'node_id', description: '目標節點 ID', required: true),
      ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final nodeId = args['node_id'] as String?;
      if (nodeId == null) return AgentToolResult.failure('缺少必要參數：node_id');
      final params = await executor.getNodeParams(nodeId);
      CanvasTrace.log('canvas_get_node_params', '節點 $nodeId → ${params.keys.join(",")}');
      return AgentToolResult.success('節點 $nodeId 參數：$params');
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}
