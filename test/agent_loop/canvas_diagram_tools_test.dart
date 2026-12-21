// [畫圖本能 Phase 2 2026-11-27] diagram 工具單元測試
// 覆蓋：MermaidParser 解析（含寧降級不假成功路徑）、
//       canvas_add_diagram（建節點＋渲染降級老實回報）、
//       canvas_auto_layout(expand_diagram:)（展開成畫布節點連線）。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/mcp_canvas_tools.dart';
import 'package:bridge_app/services/canvas/mermaid_parser.dart';

void main() {
  group('MermaidParser', () {
    test('基本 flowchart——節點/邊/方向', () {
      final g = MermaidParser.parse('''
graph TD
  A[開始] --> B{判斷}
  B -->|是| C[成功]
  B --> D[失敗]
''');
      expect(g.direction, 'TD');
      expect(g.nodes.map((n) => n.id), containsAll(['A', 'B', 'C', 'D']));
      expect(g.edges.length, 3);
      expect(g.isExpandable, isTrue);
      // label 抽取
      expect(g.nodes.firstWhere((n) => n.id == 'A').label, '開始');
      expect(g.nodes.firstWhere((n) => n.id == 'B').label, '判斷');
      // 邊標籤
      expect(g.edges.firstWhere((e) => e.to == 'C').label, '是');
    });

    test('註解與指令行跳過——不進 unparsed', () {
      final g = MermaidParser.parse('''
%% 這行是註解
graph LR
  A --> B
  subgraph 子圖
    B --> C
  end
  classDef x fill:#fff
''');
      expect(g.direction, 'LR');
      expect(g.unparsedLines, isEmpty);
      expect(g.nodes.map((n) => n.id), containsAll(['A', 'B', 'C']));
    });

    test('無法理解的行如實進 unparsedLines（不硬猜）', () {
      // 含空格的行不可能是 mermaid id（id 不許含空白，與真 mermaid 一致）
      final g = MermaidParser.parse('''
graph TD
  A --> B
  這 完全 不是 mermaid 語法
''');
      expect(g.unparsedLines.length, 1);
      expect(g.unparsedLines.first, contains('不是 mermaid'));
    });

    test('垃圾碼——isExpandable false，零展開', () {
      final g = MermaidParser.parse('完全不相關的散文文字');
      expect(g.isExpandable, isFalse);
    });

    test('中文 id 直接可用＋重複邊去重', () {
      final g = MermaidParser.parse('''
graph TD
  開始 --> 结束
  開始 --> 结束
''');
      expect(g.nodes.map((n) => n.id), containsAll(['開始', '结束']));
      expect(g.edges.length, 1); // 同向重複去重
    });
  });

  group('canvas_add_diagram', () {
    test('帶碼建節點＋渲染成功——存 mermaid 與 _renderedB64', () async {
      final exec = _FakeExec();
      final tool = CanvasAddDiagramTool(exec,
          renderer: (_) async => 'aGVsbG8='); // base64 "hello"
      final r = await tool.execute({
        'mermaid': 'graph TD\n  A[甲] --> B[乙]',
      });
      expect(r.success, isTrue);
      expect(r.content, contains('渲染完成'));
      expect(exec.paramsWritten, isNotEmpty);
      // 碼入 params（真相源）
      final allParams = exec.paramsWritten.expand((m) => m.values);
      expect(allParams.any((s) => s.contains('graph TD')), isTrue);
      expect(allParams.any((s) => s.contains('aGVsbG8=')), isTrue);
      expect(exec.addedTypes, contains('diagram'));
    });

    test('渲染不可用——節點照建但如實標記降級（寧降級不假成功）', () async {
      final exec = _FakeExec();
      final tool = CanvasAddDiagramTool(exec, renderer: (_) async => null);
      final r = await tool.execute({'mermaid': 'graph TD\n  A --> B'});
      expect(r.success, isTrue); // 節點落地＝成功，渲染降級如實回報
      expect(r.content, contains('渲染降級'));
      expect(exec.paramsWritten.any((m) => m['_renderFailed'] == true), isTrue);
    });

    test('垃圾碼直接誠實拒絕——不上畫布', () async {
      final exec = _FakeExec();
      final tool = CanvasAddDiagramTool(exec, renderer: (_) async => null);
      final r = await tool.execute({'mermaid': '這根本是散文不是圖'});
      expect(r.success, isFalse);
      expect(exec.addedTypes, isEmpty);
    });
  });

  // [時序刀① 2026-11-28 第九輪病例] canvas_add_diagram not-ready 時序回歸
  group('canvas_add_diagram ready 等待（時序刀①）', () {
    test('canvas 未 ready——等待至 ready 再執行（不直接拒絕）', () async {
      final exec = _FakeNotReady();
      // 3 次探測後就緒（模擬切 tab → workspace initState 注入 controller）
      final tool = CanvasAddDiagramTool(exec,
          renderer: (_) async => null,
          readyTimeout: const Duration(seconds: 5),
          readyPoll: const Duration(milliseconds: 5));
      final r = await tool.execute({'mermaid': 'graph TD\n  A --> B'});
      expect(r.success, isTrue, reason: '應等待 ready 後成功，非直接拒絕');
      expect(exec.navigateToCanvasCalls, greaterThan(0),
          reason: '未 ready 時應喚醒畫布 tab');
      expect(exec.addNodeCalls, 1);
    });

    test('canvas 已 ready——零等待直接執行（不喚 tab 不輪詢）', () async {
      final exec = _FakeNotReady(readyFromProbe: 0);
      final tool = CanvasAddDiagramTool(exec,
          renderer: (_) async => null,
          readyTimeout: const Duration(seconds: 5),
          readyPoll: const Duration(milliseconds: 500));
      final r = await tool.execute({'mermaid': 'graph TD\n  A --> B'});
      expect(r.success, isTrue);
      expect(exec.navigateToCanvasCalls, 0,
          reason: '已 ready 不該觸發切 tab（正常路徑零副作用）');
    });

    test('逾時仍不 ready——誠實報 Canvas not ready（附等待秒數）', () async {
      final exec = _FakeNotReady(readyFromProbe: 999999);
      final tool = CanvasAddDiagramTool(exec,
          renderer: (_) async => null,
          readyTimeout: const Duration(milliseconds: 60),
          readyPoll: const Duration(milliseconds: 10));
      final r = await tool.execute({'mermaid': 'graph TD\n  A --> B'});
      expect(r.success, isFalse);
      expect(r.content, contains('Canvas not ready'));
      expect(exec.addNodeCalls, 0, reason: '逾時不應硬寫入');
    });

    test('canvas_add_node 同閘——未 ready 等待後執行（讀寫判斷一致）',
        () async {
      final exec = _FakeNotReady();
      final tool = CanvasAddNodeTool(exec,
          readyTimeout: const Duration(seconds: 5),
          readyPoll: const Duration(milliseconds: 5));
      final r = await tool.execute({'type': 'input'});
      expect(r.success, isTrue);
      expect(exec.addNodeCalls, 1);
    });
  });

  group('canvas_auto_layout(expand_diagram:)', () {
    test('展開 diagram 節點→建 input 節點＋連線', () async {
      final exec = _FakeExec(
        nodes: [
          {
            'id': 'd1',
            'nodeType': 'diagram',
            'position': {'x': 100, 'y': 100},
          },
        ],
        diagramParams: {
          'd1': {'mermaid': 'graph TD\n  A[甲] --> B[乙]\n  B --> C[丙]'}
        },
      );
      final tool = CanvasAutoLayoutTool(exec);
      final r = await tool.execute({'expand_diagram': 'd1'});
      expect(r.success, isTrue);
      expect(r.content, contains('展開 3 個節點'));
      expect(r.content, contains('2 條連線'));
      // 建的節點是 input 型（可拖可改）
      expect(exec.addedTypes.every((t) => t == 'input'), isTrue);
      // 連線走 output→trigger
      expect(exec.connects.length, 2);
      expect(exec.connects.first[1], 'output');
      expect(exec.connects.first[3], 'trigger');
    });

    test('展開失敗的碼——報告如實說未展開', () async {
      final exec = _FakeExec(
        nodes: [
          {'id': 'd1', 'nodeType': 'diagram', 'position': {'x': 0, 'y': 0}},
        ],
        diagramParams: {
          'd1': {'mermaid': '這是一段沒有圖語法的文字'}
        },
      );
      final tool = CanvasAutoLayoutTool(exec);
      final r = await tool.execute({'expand_diagram': 'd1'});
      expect(r.content, contains('未展開'));
      expect(exec.addedTypes, isEmpty); // 假成功＝違反鐵則
    });

    test('展開落點——同層節點 y 互不重疊（左側分支攤開，排版刀①）', () async {
      // 第八輪病例的縮影：多條分支在 depth 0（左側同層）——舊 S 形網格
      // 把它們疊在同一欄同一 y 直條；拓撲分層後同層同 x、y 以 240 步距攤開。
      final exec = _FakeExec(
        nodes: [
          {
            'id': 'd1',
            'nodeType': 'diagram',
            'position': {'x': 100, 'y': 100},
          },
        ],
        diagramParams: {
          'd1': {'mermaid': '''
graph LR
  輸入 --> 規則注入
  服務群 --> LLM推論
  文字 --> LLM推論
  記憶檢索 --> LLM推論
  規則注入 --> LLM推論
  LLM推論 --> 格式解析
  格式解析 --> 條件重試
  LLM推論 --> 回覆
'''}
        },
      );
      final tool = CanvasAutoLayoutTool(exec);
      final r = await tool.execute({'expand_diagram': 'd1'});
      expect(r.success, isTrue);
      // 9 個 mermaid 節點（LLM推論重複出現算一顆）→ 9 個落點
      expect(exec.placed.length, 9);
      // depth 0（左側同層）：服務群/文字/記憶檢索＝3 顆（輸入也是 0）
      // ——共 4 顆排 x=100+260 欄；規則注入 depth 1（輸入是其上游）。
      // 垂直互不重疊：任兩顆 y 距離 ≥ 240（≥1.2×節點高 70）且同 x
      final depth0 = exec.placed
          .where((p) => (p[0] - (100 + 260)).abs() < 0.01)
          .toList();
      expect(depth0.length, 4, reason: '4 顆 depth-0 節點應排在同一欄（同 x 對齊）');
      for (var i = 0; i < depth0.length; i++) {
        for (var j = i + 1; j < depth0.length; j++) {
          expect(
            (depth0[i][1] - depth0[j][1]).abs(),
            greaterThanOrEqualTo(240.0),
            reason: '同層節點 y 必頇攤開不重疊（舊病例＝垂直疊成一直條）',
          );
        }
      }
    });

    test('展開落點——線性主鏈逐層右推（同層只一顆時不堆疊）', () async {
      final exec = _FakeExec(
        nodes: [
          {'id': 'd1', 'nodeType': 'diagram', 'position': {'x': 0, 'y': 0}},
        ],
        diagramParams: {
          'd1': {'mermaid': 'graph LR\n  A --> B\n  B --> C'}
        },
      );
      final tool = CanvasAutoLayoutTool(exec);
      await tool.execute({'expand_diagram': 'd1'});
      expect(exec.placed.length, 3);
      // 三顆各在不同欄（x 嚴格遞增）、同一 y（單節點層置中）
      final xs = exec.placed.map((p) => p[0]).toList();
      expect(xs[0], lessThan(xs[1]));
      expect(xs[1], lessThan(xs[2]));
      expect((xs[1] - xs[0]).round(), 300);
      expect((xs[2] - xs[1]).round(), 300);
      expect(exec.placed.every((p) => p[1] == exec.placed.first[1]), isTrue);
    });

    test('找不到目標 diagram 節點——誠實失敗', () async {
      final exec = _FakeExec(nodes: []);
      final tool = CanvasAutoLayoutTool(exec);
      final r = await tool.execute({'expand_diagram': 'nope'});
      expect(r.success, isFalse);
    });

    // [第十輪 2026-11-28 驗屍] label 映射回歸錨——攤開的 label 綁定走
    // mermaid id→canvasId 映射（idMap）非 index 序：拓撲分層會重排建立序，
    // 若 label 用 index 綁定就會錯位（第十輪懷疑的 bug，驗屍結論＝無此 bug，
    // 此測試當防呆錨：同層重排後每顆節點的 label 仍必須是它自己的）。
    test('展開 label 映射——拓撲分層重排後 label↔節點不錯位', () async {
      final exec = _FakeExec(
        nodes: [
          {'id': 'd1', 'nodeType': 'diagram', 'position': {'x': 0, 'y': 0}},
        ],
        // 宣告序與拓撲層序刻意不一致（甲/丙 depth0、乙 depth1）——
        // 若實作錯用「宣告 index→落點」綁 label，下游乙會排錯欄。
        diagramParams: {
          'd1': {'mermaid': 'graph LR\n  甲[第一層甲] --> 乙[下游乙]\n  丙[根層丙] --> 乙'}
        },
      );
      final tool = CanvasAutoLayoutTool(exec);
      await tool.execute({'expand_diagram': 'd1'});
      // updateNodeParams 的 label 集合＝mermaid 全部 label（無錯置無遺漏）
      final labels = exec.labelWritten.toSet();
      expect(labels, {'第一層甲', '下游乙', '根層丙'});
      // 且每個 label 與 addNode 一一配對（第 k 次寫 label 對應第 k 次建節點）
      expect(exec.labelWritten.length, 3);
      expect(exec.placed.length, 3);
      // 乙是唯一下游（depth1）：它的落點 x 必須右於根層兩顆（甲/丙）
      final yiIdx = exec.labelWritten.indexOf('下游乙');
      for (var i = 0; i < 3; i++) {
        if (i != yiIdx) {
          expect(exec.placed[yiIdx][0], greaterThan(exec.placed[i][0]),
              reason: '乙（唯一下游）必須排在根層右邊欄——拓撲分層×label 對齊');
        }
      }
    });
  });

  // [殘骸刀① 2026-11-28 第十輪病例] 寫入失敗不留殘骸
  group('殘骸刀①（寫入失敗零殘留）', () {
    test('canvas_add_diagram 寫碼失敗——rollback 移除半成品節點', () async {
      final exec = _FakeRollback();
      final tool = CanvasAddDiagramTool(exec, renderer: (_) async => null);
      final r = await tool.execute({'mermaid': 'graph TD\n  A[甲] --> B[乙]'});
      expect(r.success, isFalse);
      expect(exec.removed, ['node-1'],
          reason: 'nodeId 落地後炸——必須 removeNode rollback，畫布零殘留');
      expect(r.content, contains('已自動移除半成品節點'));
    });

    test('canvas_auto_layout expand 分支未 ready——等待後才展開（不硬寫）',
        () async {
      final exec = _FakeNotReady(readyFromProbe: 2);
      // getState 走持久層 fallback（讀通）——未 ready 時不應先建一半節點
      final tool = CanvasAutoLayoutTool(exec,
          readyTimeout: const Duration(seconds: 5),
          readyPoll: const Duration(milliseconds: 5));
      final r = await tool.execute({'expand_diagram': 'all'});
      // ready 後 getState 回空畫布（無 diagram 節點）→ 誠實失敗，
      // 重點是 ready 前 addNode 呼叫＝0（不再製造展開殘骸）
      expect(r.success, isFalse);
      expect(exec.addNodeCalls, 0,
          reason: 'not ready 前不應寫入任何節點（殘骸來源封死）');
      expect(exec.navigateToCanvasCalls, greaterThan(0),
          reason: '未 ready 時應喚醒畫布 tab');
    });
  });

  // [落地刀 2026-11-28 第九輪病例] 寫後讀驗證——斷線（寫面通、讀面死）
  // 時收據必須回紅字，不回假成功（conv 1795751113331 病例的直接回歸錨）
  group('落地刀（寫後讀：斷線回紅字不假成功）', () {
    test('canvas_add_diagram 寫面通讀面斷線——紅字「寫入未落地」＋rollback',
        () async {
      final exec = _FakeZombie();
      final tool = CanvasAddDiagramTool(exec, renderer: (_) async => null);
      final r = await tool.execute({'mermaid': 'graph TD\n  A[甲] --> B[乙]'});
      expect(r.success, isFalse,
          reason: '寫入收據讀不回＝假成功，寧紅字不假成功鐵則');
      expect(r.content, contains('寫入未落地'));
      expect(r.content, contains('畫布連線異常'));
      expect(exec.removed, ['node-1'],
          reason: '未落地節點須 rollback，畫布零殘留');
    });

    test('canvas_add_diagram 正常落地——寫後讀通過，成功收據照發', () async {
      final exec = _FakeExec();
      final tool = CanvasAddDiagramTool(exec, renderer: (_) async => null);
      final r = await tool.execute({'mermaid': 'graph TD\n  A --> B'});
      expect(r.success, isTrue);
      expect(r.content, isNot(contains('寫入未落地')));
      expect(exec.removed, isEmpty, reason: '落地成功不應 rollback');
    });

    test('canvas_add_node 斷線——紅字＋移除殘留', () async {
      final exec = _FakeZombie();
      final tool =
          CanvasAddNodeTool(exec, readyTimeout: const Duration(milliseconds: 60),
              readyPoll: const Duration(milliseconds: 5));
      final r = await tool.execute({'type': 'input'});
      expect(r.success, isFalse);
      expect(r.content, contains('寫入未落地'));
      expect(exec.removed, ['node-1']);
    });

    test('expand_diagram 展開全數未落地——報告說展開失敗，不掛成功語意',
        () async {
      final exec = _FakeZombie(nodes: [
        {'id': 'd1', 'nodeType': 'diagram', 'position': {'x': 0, 'y': 0}},
      ]);
      final tool = CanvasAutoLayoutTool(exec,
          readyTimeout: const Duration(milliseconds: 60),
          readyPoll: const Duration(milliseconds: 5));
      final r = await tool.execute({'expand_diagram': 'd1'});
      expect(r.content, contains('寫入未落地'),
          reason: '展開宣稱必須經回讀自證');
      expect(r.content, isNot(contains('展開 3 個節點')));
    });
  });
}

/// [落地刀] 模擬「寫面通、讀面斷線」的殭屍 executor——
/// addNode/updateNodeParams 正常回成功（收據來源），但 getState 讀面永遠
/// 讀不到寫入（第九輪病例的形狀：收據說 stored、canvas_get_state 回 0 節點）。
class _FakeZombie implements McpCanvasExecutor {
  final List<Map<String, dynamic>> nodes;
  final removed = <String>[];
  int _n = 0;

  _FakeZombie({this.nodes = const []});

  @override
  Future<String> addNode(String type, double x, double y) async =>
      'node-${++_n}';

  @override
  Future<Map<String, dynamic>> getState() async => {'nodes': nodes};

  @override
  Future<Map<String, dynamic>> getSnapshot() async =>
      {'nodes': nodes, 'canvasConnected': true};

  @override
  Future<Map<String, dynamic>> getNodeParams(String id) async =>
      id == 'd1'
          ? {'mermaid': 'graph TD\n  A[甲] --> B[乙]\n  B --> C[丙]'}
          : const {};

  @override
  Future<Map<String, dynamic>> updateNodeParams(
          String nodeId, Map<String, dynamic> params) async =>
      {'success': true};

  @override
  Future<void> removeNode(String nodeId) async => removed.add(nodeId);

  @override
  Future<Map<String, dynamic>> autoLayout() async => {'moved': 0};

  @override
  noSuchMethod(Invocation invocation) => null;
}

/// rollback 測試用——updateNodeParams 直接 throw（模擬寫碼撞 wall）
class _FakeRollback implements McpCanvasExecutor {
  final removed = <String>[];
  int _n = 0;

  @override
  Future<String> addNode(String type, double x, double y) async =>
      'node-${++_n}';

  @override
  Future<Map<String, dynamic>> getSnapshot() async =>
      {'nodes': <Map<String, dynamic>>[]};

  @override
  Future<Map<String, dynamic>> getNodeParams(String id) async => const {};

  @override
  Future<Map<String, dynamic>> updateNodeParams(
          String nodeId, Map<String, dynamic> params) async =>
      throw Exception('Canvas not ready');

  @override
  Future<void> removeNode(String nodeId) async => removed.add(nodeId);

  @override
  noSuchMethod(Invocation invocation) => null;
}

class _FakeExec implements McpCanvasExecutor {
  final List<Map<String, dynamic>> nodes;
  final Map<String, Map<String, dynamic>> diagramParams;
  final addedTypes = <String>[];
  final paramsWritten = <Map<String, dynamic>>[];
  final connects = <List<String>>[];
  // [殘骸刀①/第十輪驗屍] 寫入的 label 序列（與 addNode 呼叫序對齊）——
  // label↔節點映射斷言用
  final labelWritten = <String>[];
  // [排版刀①] addNode 落點記錄（x, y）——展開排版斷言用
  final placed = <List<double>>[];
  // [落地刀] removeNode 呼叫記錄——rollback 斷言用
  final removed = <String>[];
  int _n = 0;

  _FakeExec({this.nodes = const [], this.diagramParams = const {}});

  // [落地刀] addNode 建的節點進讀面——真實 controller 寫入後 getState
  // 立刻讀得到（live state），fake 必須同構，否則寫後讀驗證全紅。
  final _addedNodes = <Map<String, dynamic>>[];

  @override
  Future<String> addNode(String type, double x, double y) async {
    addedTypes.add(type);
    placed.add([x, y]);
    final id = 'node-${_n++}';
    _addedNodes.add({'id': id, 'type': type, 'x': x, 'y': y});
    return id;
  }

  @override
  Future<Map<String, dynamic>> getState() async => {
        'nodes': [...nodes, ..._addedNodes],
      };

  @override
  Future<Map<String, dynamic>> getSnapshot() async => {'nodes': nodes};

  @override
  Future<Map<String, dynamic>> getNodeParams(String id) async =>
      diagramParams[id] ?? const {};

  @override
  Future<Map<String, dynamic>> updateNodeParams(
      String nodeId, Map<String, dynamic> params) async {
    paramsWritten.add(params);
    final lbl = params['label'];
    if (lbl is String) labelWritten.add(lbl);
    return {'success': true};
  }

  @override
  Future<void> connect(from, fromPort, to, toPort) async {
    connects.add([from, fromPort, to, toPort]);
  }

  // [落地刀] rollback 斷言用——removeNode 記帳
  @override
  Future<void> removeNode(String nodeId) async => removed.add(nodeId);

  @override
  Future<Map<String, dynamic>> autoLayout() async => {'moved': 0};

  // 其餘介面成員不經過這些測試路徑——noSuchMethod 兜底（照 canvas_look_test 樣板）
  @override
  noSuchMethod(Invocation invocation) => null;
}

/// [時序刀①] 模擬「canvas 未掛載」的 executor——前 readyFromProbe 次
/// getSnapshot 探測回 canvasConnected:false（= registry controller==null
/// 時的真實形狀，canvas_mcp_registry.dart getSnapshot），之後轉為就緒。
class _FakeNotReady implements McpCanvasExecutor {
  /// 第幾次 getSnapshot 探測開始回 ready（0=一開始就 ready）
  final int readyFromProbe;
  int probeCount = 0;
  int navigateToCanvasCalls = 0;
  int addNodeCalls = 0;

  _FakeNotReady({this.readyFromProbe = 3});

  @override
  Future<Map<String, dynamic>> getSnapshot() async {
    final ready = probeCount >= readyFromProbe;
    probeCount++;
    return ready
        ? {'nodes': <Map<String, dynamic>>[], 'canvasConnected': true}
        : {'error': 'Canvas not ready', 'canvasConnected': false};
  }

  @override
  Future<Map<String, dynamic>> getState() async => {
        // [落地刀] 寫後讀同構：addNode 落的節點要能被 getState 讀回
        // （真實 controller live state 立即一致）
        'nodes': [
          for (var i = 1; i <= addNodeCalls; i++) {'id': 'node-$i'},
        ],
      };

  @override
  void navigateToCanvas() => navigateToCanvasCalls++;

  @override
  Future<String> addNode(String type, double x, double y) async {
    addNodeCalls++;
    return 'node-$addNodeCalls';
  }

  @override
  Future<Map<String, dynamic>> updateNodeParams(
          String nodeId, Map<String, dynamic> params) async =>
      {'success': true};

  // 其餘介面成員不經過這些測試路徑——noSuchMethod 兜底
  @override
  noSuchMethod(Invocation invocation) => null;
}
