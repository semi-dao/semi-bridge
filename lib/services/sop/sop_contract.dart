// sop_contract.dart
// [SOP.md 渲染器 刀⓪ 2026-12-10] SOP.md 資料夾契約解析器（唯讀解碼器）
//
// 案卷：作戰室/BRIDGE/SOPmd渲染器-立案卷-v1.md（Blue 2026-12-07 拍板）
// 外部規格：github.com/hooosberg/SOP.md v0.3.2（相容子集，讀兼容）
//
// 支援兩種資料夾形態（誠實邊界見各 class doc）：
//   1. master 契約形：根目錄有 `*.sop.md`（master）——YAML frontmatter +
//      `### <unitId> — <title>` 段落，段內 `- inputs:` / `- outputs:` /
//      `- gate: human_signoff` / `- file: units/xxx.sop.md` 行
//   2. 退化形：根目錄只有一般 `*.md`，內含明確步驟標題（`## 步驟 X：` 或
//      `## N.` 等）＋同款 inputs/outputs/gate 行
//
// 附屬檔（同層讀取，缺檔不炸——寧降級不假成功）：
//   - trails.log：每行 `<timestamp> <unitId> <符號>`，符號 + - x ~ !
//   - run.yaml：極簡 `key: value` 行（3kB 續跑狀態總線）
//   - sop-workspace.yaml：`name:` / `triggers:` 等雜項鍵值
//
// 單一真相源鐵則（案卷紅線2）：本檔純解析，零狀態、零寫入、零快取。

import 'dart:io';

/// SOP 契約中的一個 unit（畫布節點的來源單元）。
class SopUnit {
  final String id;
  final String title;
  final String? file;

  /// 輸入產物名（上游 outputs 的名字——連線對位用）
  final List<String> inputs;

  /// 輸出產物名（下游 inputs 的名字）
  final List<String> outputs;

  /// null = 無閘門；'human_signoff' = 拍板芯片
  final String? gate;

  const SopUnit({
    required this.id,
    required this.title,
    this.file,
    this.inputs = const [],
    this.outputs = const [],
    this.gate,
  });

  bool get hasHumanSignoff => gate == 'human_signoff';

  @override
  String toString() => 'SopUnit($id "$title"${hasHumanSignoff ? ' [gate]' : ''})';
}

/// trails.log 一行足跡。
class SopTrailEntry {
  final DateTime? timestamp;
  final String unitId;
  final String symbol; // + - x ~ !

  const SopTrailEntry({this.timestamp, required this.unitId, required this.symbol});

  @override
  String toString() => 'SopTrailEntry($unitId $symbol)';
}

/// run.yaml 的極簡鍵值（3kB 續跑狀態總線——刀⓪ 只讀不渲染面板）。
class SopRunState {
  final Map<String, String> fields;

  const SopRunState(this.fields);

  String? operator [](String key) => fields[key];
}

/// 整個 SOP 資料夾的解析結果。
class SopContract {
  /// 資料夾絕對路徑（真相源）
  final String rootPath;

  /// master / 退化 .md 的檔名（顯示用）
  final String masterFileName;

  final String name;
  final List<SopUnit> units;
  final List<SopTrailEntry> trails;
  final SopRunState? runState;

  /// sop-workspace.yaml 的 triggers（100分觸發層原料，刀⓪ 只帶過）
  final List<String> triggers;

  /// 解析時的降級警告（寧紅字不假成功——宣稱附證據）
  final List<String> warnings;

  const SopContract({
    required this.rootPath,
    required this.masterFileName,
    required this.name,
    required this.units,
    required this.trails,
    this.runState,
    this.triggers = const [],
    this.warnings = const [],
  });

  /// unitId → 最新足跡符號（同 unit 多筆取最後一筆）。
  /// 語意（v0.3.2 相容）：+ 成功 / - 未過 / x 死路紅字 / ~ 冷卻 / ! 灰記
  Map<String, String> latestTrailByUnit() {
    final out = <String, String>{};
    for (final t in trails) {
      out[t.unitId] = t.symbol; // 後蓋前＝最新
    }
    return out;
  }

  @override
  String toString() =>
      'SopContract("$name", ${units.length} units, ${trails.length} trails)';
}

/// 解析失敗（資料夾不存在、找不到任何可解析 .md）。
class SopParseException implements Exception {
  final String message;
  SopParseException(this.message);
  @override
  String toString() => 'SopParseException: $message';
}

/// SOP.md 資料夾解析器（唯讀）。
class SopFolderParser {
  /// 解析資料夾。找不到可解析內容 throw [SopParseException]（呼叫端顯示）。
  static Future<SopContract> parse(String rootPath) async {
    final root = Directory(rootPath);
    if (!await root.exists()) {
      throw SopParseException('資料夾不存在：$rootPath');
    }

    final warnings = <String>[];
    final files = await _listFiles(root);

    // ── 1. master 契約：*.sop.md 優先 ─────────────────────────
    final masterFiles =
        files.where((f) => f.path.toLowerCase().endsWith('.sop.md')).toList();
    final plainMds = files
        .where((f) => f.path.toLowerCase().endsWith('.md'))
        .where((f) => !f.path.toLowerCase().endsWith('.sop.md'))
        .toList();

    String masterPath;
    bool degenerate;
    if (masterFiles.isNotEmpty) {
      // master 只認根目錄（units/ 子層的 .sop.md 是 unit 本體，不算 master）
      final rootMasters = masterFiles
          .where((f) => File(f.path).parent.path == root.path)
          .toList();
      if (rootMasters.isEmpty) {
        throw SopParseException(
            '根目錄無 .sop.md master（$rootPath 只有子目錄 unit 檔）');
      }
      if (rootMasters.length > 1) {
        warnings
            .add('根目錄有多個 .sop.md，取第一個（${_basename(rootMasters.first.path)}）');
      }
      masterPath = rootMasters.first.path;
      degenerate = false;
    } else if (plainMds.isNotEmpty) {
      // 退化形 master 同樣只認根目錄
      final rootMds = plainMds
          .where((f) => File(f.path).parent.path == root.path)
          .toList();
      if (rootMds.isEmpty) {
        throw SopParseException(
            '根目錄無 .md master（$rootPath 的 .md 都在子目錄）');
      }
      masterPath = rootMds.first.path;
      degenerate = true;
    } else {
      throw SopParseException('找不到任何 .md / .sop.md（$rootPath）');
    }

    final content = await File(masterPath).readAsString();
    final name = _frontmatterValue(content, 'name') ?? _basename(masterPath);

    // ── 2. units ──────────────────────────────────────────────
    final units = degenerate
        ? _parseDegenerateUnits(content, warnings)
        : _parseMasterUnits(content, warnings);

    if (units.isEmpty) {
      throw SopParseException(
          '${_basename(masterPath)} 內找不到任何 unit（需 ### <id> 段或 ## 步驟標題）');
    }

    // ── 3. trails.log ─────────────────────────────────────────
    final trails = <SopTrailEntry>[];
    final trailFile = files
        .where((f) => _basename(f.path) == 'trails.log')
        .firstOrNull;
    if (trailFile != null) {
      final lines = await trailFile.readAsLines();
      var lineNo = 0;
      for (final raw in lines) {
        lineNo++;
        final line = raw.trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        final entry = _parseTrailLine(line);
        if (entry == null) {
          warnings.add('trails.log L$lineNo 無法解析，略過：$line');
          continue;
        }
        trails.add(entry);
      }
    }

    // ── 4. run.yaml（極簡 key: value）─────────────────────────
    SopRunState? runState;
    final runFile = files.where((f) => _basename(f.path) == 'run.yaml').firstOrNull;
    if (runFile != null) {
      final fields = <String, String>{};
      for (final raw in await runFile.readAsLines()) {
        final line = raw.trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        final i = line.indexOf(':');
        if (i <= 0) continue;
        fields[line.substring(0, i).trim()] = line.substring(i + 1).trim();
      }
      runState = SopRunState(fields);
    }

    // ── 5. sop-workspace.yaml（triggers 等）──────────────────
    var triggers = <String>[];
    final wsFile = files
        .where((f) => _basename(f.path) == 'sop-workspace.yaml')
        .firstOrNull;
    if (wsFile != null) {
      final wsContent = await wsFile.readAsString();
      // triggers 行：YAML 縮排列表（  - "出貨"）或行內 JSON 陣列
      final m = RegExp(r'^triggers:\s*(\[.*\])?\s*$', multiLine: true)
          .firstMatch(wsContent);
      if (m != null) {
        if (m.group(1) != null) {
          triggers = _parseInlineList(m.group(1)!);
        } else {
          triggers = _parseIndentedList(wsContent, m.end);
        }
      }
    }

    return SopContract(
      rootPath: root.path,
      masterFileName: _basename(masterPath),
      name: name,
      units: units,
      trails: trails,
      runState: runState,
      triggers: triggers,
      warnings: warnings,
    );
  }

  // ═══════════════ 內部：檔案掃描 ═══════════════

  static Future<List<File>> _listFiles(Directory root) async {
    final out = <File>[];
    // 只掃根目錄一層＋units/ 子層（SOP 資料夾慣例深≤2；深掃媒體資料夾無意義）
    for (final e in root.listSync(followLinks: false)) {
      if (e is File) out.add(e);
    }
    // units/ 或任意一層子目錄的 .sop.md（master 引用的 file: 相對路徑用）
    for (final e in root.listSync(followLinks: false)) {
      if (e is Directory) {
        final d = e;
        final name = _basename(d.path).toLowerCase();
        if (name.startsWith('.') || name == 'media' || name == 'assets') continue;
        for (final f in d.listSync(followLinks: false)) {
          if (f is File && f.path.toLowerCase().endsWith('.md')) out.add(f);
        }
      }
    }
    return out;
  }

  // ═══════════════ 內部：unit 解析 ═══════════════

  /// master 形：`### <unitId> — <title>` 或 `### <unitId> - <title>` 段落。
  static List<SopUnit> _parseMasterUnits(String content, List<String> warnings) {
    final lines = content.split('\n');
    final units = <SopUnit>[];
    String? curId;
    String? curTitle;
    String? curFile;
    String? curGate;
    final curInputs = <String>[];
    final curOutputs = <String>[];

    void flush() {
      if (curId != null) {
        units.add(SopUnit(
          id: curId!,
          title: curTitle ?? curId!,
          file: curFile,
          inputs: List.of(curInputs),
          outputs: List.of(curOutputs),
          gate: curGate,
        ));
      }
      curId = null;
      curTitle = null;
      curFile = null;
      curGate = null;
      curInputs.clear();
      curOutputs.clear();
    }

    final headingRe = RegExp(r'^#{3,4}\s+(.+)$');
    for (final raw in lines) {
      final line = raw.trimRight();
      final h = headingRe.firstMatch(line);
      if (h != null) {
        flush();
        final head = h.group(1)!.trim();
        // `id — title`（全/半長破折號，id 與 title 之後都有內容）；
        // 純 `only-id` 這種連字號 id 不誤拆——只在破折號**前後都有空白**時視為分隔
        final m = RegExp(r'^([\w\-\.]+)\s+[—–]\s*(.+)$').firstMatch(head) ??
            RegExp(r'^([\w\-\.]+)\s+-\s+(.+)$').firstMatch(head);
        if (m != null) {
          curId = m.group(1)!.trim();
          curTitle = m.group(2)!.trim();
        } else {
          curId = head;
        }
        continue;
      }
      if (curId == null) continue;
      final t = line.trim();
      if (t.isEmpty) continue;

      final fileM = RegExp(r'^[-*]\s*file:\s*(.+)$').firstMatch(t);
      if (fileM != null) {
        curFile = fileM.group(1)!.trim();
        continue;
      }
      final gateM = RegExp(r'^[-*]\s*gate:\s*(.+)$').firstMatch(t);
      if (gateM != null) {
        curGate = gateM.group(1)!.trim();
        continue;
      }
      final inM = RegExp(r'^[-*]\s*inputs?:\s*(.*)$').firstMatch(t);
      if (inM != null) {
        curInputs.addAll(_parseInlineList(inM.group(1) ?? ''));
        continue;
      }
      final outM = RegExp(r'^[-*]\s*outputs?:\s*(.*)$').firstMatch(t);
      if (outM != null) {
        curOutputs.addAll(_parseInlineList(outM.group(1) ?? ''));
        continue;
      }
    }
    flush();
    return units;
  }

  /// 退化形：`## 步驟 1：xxx` / `## 1. xxx` / `## xxx` 標題段。
  static List<SopUnit> _parseDegenerateUnits(String content, List<String> warnings) {
    final lines = content.split('\n');
    final units = <SopUnit>[];
    String? curId;
    String? curTitle;
    String? curGate;
    final curInputs = <String>[];
    final curOutputs = <String>[];

    void flush() {
      if (curId != null) {
        units.add(SopUnit(
          id: curId!,
          title: curTitle ?? curId!,
          inputs: List.of(curInputs),
          outputs: List.of(curOutputs),
          gate: curGate,
        ));
      }
      curId = null;
      curTitle = null;
      curGate = null;
      curInputs.clear();
      curOutputs.clear();
    }

    final headingRe = RegExp(r'^##\s+(.+)$');
    var seq = 0;
    for (final raw in lines) {
      final line = raw.trimRight();
      final h = headingRe.firstMatch(line);
      if (h != null) {
        flush();
        seq++;
        final head = h.group(1)!.trim();
        // `步驟 1：確認圖案` / `1. 確認圖案` / `1、確認圖案` / 純標題
        final m = RegExp(
                r'^(?:步驟\s*)?(\d+)[\s.、:：）)\-]\s*(.*)$')
            .firstMatch(head);
        if (m != null) {
          curId = 'step-${m.group(1)}';
          curTitle = (m.group(2) ?? '').trim().isNotEmpty ? m.group(2)!.trim() : head;
        } else {
          curId = 'step-$seq';
          curTitle = head;
        }
        continue;
      }
      if (curId == null) continue;
      final t = line.trim();
      if (t.isEmpty) continue;

      final gateM = RegExp(r'^[-*]\s*gate:\s*(.+)$').firstMatch(t);
      if (gateM != null) {
        curGate = gateM.group(1)!.trim();
        continue;
      }
      final inM = RegExp(r'^[-*]\s*inputs?:\s*(.*)$').firstMatch(t);
      if (inM != null) {
        curInputs.addAll(_parseInlineList(inM.group(1) ?? ''));
        continue;
      }
      final outM = RegExp(r'^[-*]\s*outputs?:\s*(.*)$').firstMatch(t);
      if (outM != null) {
        curOutputs.addAll(_parseInlineList(outM.group(1) ?? ''));
        continue;
      }
    }
    flush();
    return units;
  }

  // ═══════════════ 內部：輔助 ═══════════════

  static SopTrailEntry? _parseTrailLine(String line) {
    // `<timestamp> <unitId> <symbol>`；timestamp 可缺（容錯：`unitId +`）
    final m = RegExp(
            r'^(?:([^\s]+)\s+)?([A-Za-z0-9_\-\u4e00-\u9fff]+)\s*([+\-x~!])$')
        .firstMatch(line);
    if (m == null) return null;
    DateTime? ts;
    if (m.group(1) != null) {
      ts = DateTime.tryParse(m.group(1)!);
      // 純日期（2026-12-01）也算，tryParse 收
    }
    return SopTrailEntry(timestamp: ts, unitId: m.group(2)!, symbol: m.group(3)!);
  }

  /// `[a, b]` 或 `a, b` 形內聯清單（YAML 行內子集）。
  static List<String> _parseInlineList(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return const [];
    if (s.startsWith('[') && s.endsWith(']')) {
      s = s.substring(1, s.length - 1);
    }
    return s
        .split(',')
        .map((e) => e.trim().replaceAll('"', '').replaceAll("'", ''))
        .where((e) => e.isNotEmpty)
        .toList();
  }

  /// YAML `triggers:` 之後的縮排 `- item` 列表。
  static List<String> _parseIndentedList(String content, int fromOffset) {
    final rest = content.substring(fromOffset);
    final out = <String>[];
    for (final raw in rest.split('\n')) {
      final t = raw.trim();
      if (t.isEmpty) continue;
      final m = RegExp(r'^[-*]\s*(.+)$').firstMatch(t);
      if (m != null) {
        out.add(m.group(1)!.trim().replaceAll('"', '').replaceAll("'", ''));
      } else {
        break; // 縮排列表結束（遇到下一個頂層鍵）
      }
    }
    return out;
  }

  static String? _frontmatterValue(String content, String key) {
    final m = RegExp(r'^---\s*\n(.*?\n)---', dotAll: true).firstMatch(content);
    if (m == null) return null;
    final kv = RegExp('^$key:\\s*(.+)\$', multiLine: true).firstMatch(m.group(1)!);
    return kv?.group(1)?.trim().replaceAll('"', '').replaceAll("'", '');
  }

  static String _basename(String path) =>
      path.split(RegExp(r'[/\\]+')).last;
}
