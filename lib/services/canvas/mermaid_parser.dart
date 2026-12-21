// mermaid_parser.dart
// 極簡 Mermaid 解析器——【畫圖本能 Phase 2.3 2026-11-27】
//
// 用途：把 diagram 節點內的 Mermaid 碼解析成（節點, 邊）結構，供
// canvas_auto_layout(expand_diagram:) 展開成畫布真節點連線——
// 「一張結構圖」變成「可拖可改的畫布圖」。
//
// 鐵則（寧降級不假成功）：
// - 只實裝 flowchart/graph 的子集（節點宣告＋有向邊）。解析不了的行
//   進 unparsedLines 如實回報，不硬猜、不假裝全解。
// - 呼叫端規則：unparsedLines 非空且佔比過高 → 不展開，如實回報。
// - 節點 id 直接沿用 Mermaid 碼裡的 id（確定性：同碼必產同 id 集合，
//   借鑑 graphify 防雙胞胎教訓）。
//
// 支援語法（實測子集）：
//   graph TD / LR / BT / RL、flowchart TD …
//   A --> B、A --- B（無箭頭也當邊）、A -->|標籤| B、A -- 標籤 --> B
//   節點內嵌形狀：A[方框]、A(圓角)、A{菱形}、A((圓))、A([stadium])
//   subgraph 標題行 / end → 跳過不展開（子圖_membership 不建模）
//   %% 註解

/// 一個 Mermaid 節點（id 沿用碼內 id，label 取形狀括號內文字）。
class MermaidNode {
  final String id;
  final String label;
  const MermaidNode({required this.id, required this.label});

  @override
  String toString() => 'MermaidNode($id, "$label")';
}

/// 一條有向邊（A --> B：from=A, to=B）。
class MermaidEdge {
  final String from;
  final String to;
  final String? label;
  const MermaidEdge({required this.from, required this.to, this.label});

  @override
  String toString() => 'MermaidEdge($from → $to${label != null ? ' ["$label"]' : ''})';
}

/// 解析結果。ok=false 時 error 說明原因（呼叫端如實降級，不假裝展開）。
class MermaidGraph {
  /// 語法方向（TD/LR/…）；解析不到預設 TD
  final String direction;
  final List<MermaidNode> nodes;
  final List<MermaidEdge> edges;

  /// 無法理解的行（如實回報，不硬猜）
  final List<String> unparsedLines;

  /// 是否成功解析出至少一條邊或兩個節點（可展開的最小條件）
  bool get isExpandable => nodes.length >= 2 && edges.isNotEmpty;

  const MermaidGraph({
    this.direction = 'TD',
    required this.nodes,
    required this.edges,
    required this.unparsedLines,
  });

  Map<String, dynamic> toJson() => {
        'direction': direction,
        'nodes': nodes
            .map((n) => {'id': n.id, 'label': n.label})
            .toList(),
        'edges': edges
            .map((e) => {
                  'from': e.from,
                  'to': e.to,
                  if (e.label != null && e.label!.isNotEmpty) 'label': e.label,
                })
            .toList(),
        'unparsedLines': unparsedLines,
        'expandable': isExpandable,
      };
}

class MermaidParser {
  MermaidParser._();

  // 節點形狀後綴（id 可掛 [x]/(x)/{x}/(["x"])——邊兩端都可帶）
  static const _shapePat =
      r'(?:\["[^"]*"\]|\[[^\]]*\]|\("[^"]*"\)|\([^"]*?\)|\{[^}]*\})?';
  static const _idPat =
      r'[A-Za-z0-9_\u4e00-\u9fff\u3400-\u4dbf][A-Za-z0-9_\u4e00-\u9fff\u3400-\u4dbf."]*';

  // 邊運算子：-->、---、-.->、==>（前後可夾 |標籤|）
  // from/to 群＝id+選填形狀（一次捕獲，label 才不會在邊行遺失——
  // _idPat 字元類不含 [ ] { ( )，與相鄰 shape 群天然不搶字元）
  static final _edgeRe = RegExp(
      r'^\s*((' + _idPat + _shapePat + r')\s*)'
      r'(?:\|([^|]*)\|--\s*[^>]+?-->|-->\s*\|([^|]*)\||-->|---|-\.->|==>)\s*'
      r'(' + _idPat + _shapePat + r')\s*$');

  // 單獨節點宣告行：A[label] / A(label) / A{label}（必帶形狀，否則走純 id 路）
  static final _nodeDeclRe = RegExp(
      r'^\s*(' + _idPat + r')'
      r'(\["[^"]*"\]|\[[^\]]*\]|\("[^"]*"\)|\([^"]*?\)|\{[^}]*\})\s*$');

  // id＋選填形狀（抽正規 id）
  static final _idShapeRe = RegExp('^(' + _idPat + ')' + _shapePat + r'$');

  static final _headerRe =
      RegExp(r'^\s*(graph|flowchart)\s+(TD|TB|BT|LR|RL)\s*$', caseSensitive: false);
  static final _skipRe = RegExp(
      r'^\s*(subgraph|end|classDef|class |linkStyle|style |direction|click)\b',
      caseSensitive: false);

  /// 解析 Mermaid 碼。回傳永不 null——失敗資訊在 unparsedLines/isExpandable。
  static MermaidGraph parse(String source) {
    var direction = 'TD';
    final nodes = <String, MermaidNode>{}; // id 去重（Map 保序）
    final edges = <MermaidEdge>[];
    final unparsed = <String>[];

    final lines = source
        .split('\n')
        .map((l) => l.replaceFirst(RegExp(r'%%.*$'), '').trim()) // 去註解
        .where((l) => l.isNotEmpty)
        .toList();

    for (final line in lines) {
      final h = _headerRe.firstMatch(line);
      if (h != null) {
        direction = h.group(2)!.toUpperCase();
        continue;
      }
      if (_skipRe.hasMatch(line)) continue; // subgraph/end/樣式指令：跳過

      final e = _edgeRe.firstMatch(line);
      if (e != null) {
        // 群號：(1)from整群 (2)from id+形狀 (3)(4)邊標籤 (5)to id+形狀
        final rawFrom = e.group(2)!;
        final rawTo = e.group(5)!;
        final label = (e.group(3) ?? e.group(4) ?? '').trim();
        final from = _register(rawFrom, nodes);
        final to = _register(rawTo, nodes);
        edges.add(MermaidEdge(from: from, to: to, label: label.isEmpty ? null : label));
        continue;
      }
      final n = _nodeDeclRe.firstMatch(line);
      if (n != null) {
        // group(1)=id group(2)=形狀（含內容）——原樣進 _register 抽 label
        _register('${n.group(1)}${n.group(2)}', nodes);
        continue;
      }
      // 純 id 行（只提名字沒形狀）
      final bare = RegExp(r'^([A-Za-z0-9_\u4e00-\u9fff\u3400-\u4dbf"]+)$').firstMatch(line);
      if (bare != null) {
        _register(bare.group(1)!, nodes);
        continue;
      }
      unparsed.add(line);
    }

    // 去重邊（同向重複只留一條）
    final seen = <String>{};
    final deduped = <MermaidEdge>[];
    for (final e in edges) {
      final k = '${e.from}>${e.to}';
      if (seen.add(k)) deduped.add(e);
    }

    return MermaidGraph(
      direction: direction,
      nodes: nodes.values.toList(),
      edges: deduped,
      unparsedLines: unparsed,
    );
  }

  /// 註冊 id（含內嵌形狀 label 抽取），回傳正規 id。
  static String _register(String raw, Map<String, MermaidNode> nodes) {
    final m = _idShapeRe.firstMatch(raw);
    final id = (m?.group(1) ?? raw).replaceAll('"', '').trim();
    if (id.isEmpty) return raw;
    if (!nodes.containsKey(id)) {
      // label：raw 有形狀括號內容就取它，否則 id 本身
      // （順序：先精确形狀再泛括號——\([^"]*?\) 也會吞 [x]，必須放最後當備援）
      final lm = RegExp(
              r'(?:\["([^"]*)"\]|\[([^\]]*)\]|\["?([^"]*?)"?\)|\{([^}]*)\})')
          .firstMatch(raw);
      final label = lm != null
          ? (lm.group(1) ?? lm.group(2) ?? lm.group(3) ?? lm.group(4) ?? id)
              .trim()
          : id;
      nodes[id] = MermaidNode(id: id, label: label.isEmpty ? id : label);
    }
    return id;
  }
}
