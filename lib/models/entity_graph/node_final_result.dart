// node_final_result.dart
// [12-09 刀A·結果即節點] 交付節點的「終態結果」資料模型——
// 任務跑完，output 節點本體就變成結果本身（文字/圖/網頁/檔案）。
//
// 設計（工單 .hermes/plans/20261209_canvas-result-wall-katanaA.md）：
// - 結果只存一處（同真相源）：params['_finalResult'] 這一個 map，
//   渲染端（node_widget）是讀取者，不自行推導。
// - 型別四選一：text / image / web / file。
// - 內部語法永不示人：renderPayload 才是給人讀的內容；
//   rawOutput 只是引擎鏈的原始交接，UI 不直接顯示。
// - 寧降級不假成功：fromParams 解析失敗 → null（渲染端走現行樣式），
//   絕不硬造一個「看似有結果」的物件。
//
// 持久化：走 CanvasProps.params['_finalResult']（既有存檔鏈——
// canvas_controller._persist → entityGraph.updateCanvasProps →
// CanvasStateStore/Sqlite props_json），不新開 store。

/// 終態結果的型別。
enum NodeResultKind { text, image, web, file }

/// 交付節點的終態結果。
///
/// 建構入口：`NodeFinalResult.writeToParams()`（回寫鏈用，純函數）。
/// 讀取入口：`NodeFinalResult.fromParams()`（渲染端用）。
class NodeFinalResult {
  const NodeFinalResult({
    required this.kind,
    required this.payload,
    this.imageUrl,
    this.imageB64,
    this.filePath,
    this.completedAt,
    this.rawOutput,
  })  : assert(payload.length <= 60000, '終態結果 payload 過大（>60K），拒寫');

  /// 結果型別（四選一）。
  final NodeResultKind kind;

  /// 給人讀的內容本體：
  /// - text → 報告/文字全文
  /// - web → HTML 全文
  /// - image → 圖說（若有）
  /// - file → 檔案描述
  /// 內部語法（JSON/路徑/狀態碼）不得進入此欄——由回寫端負責清理。
  final String payload;

  /// 圖片結果：URL（http 或本地路徑）。
  final String? imageUrl;

  /// 圖片結果：base64（與 imageUrl 二擇一，b64 優先渲染）。
  final String? imageB64;

  /// 檔案結果：本地路徑。
  final String? filePath;

  /// 完成時間（epoch ms）。持久化用 ISO8601 字串。
  final DateTime? completedAt;

  /// 引擎鏈原始輸出（不示人；除錯/後續節點取用）。
  final String? rawOutput;

  // ── 回寫（純函數，無副作用）────────────────────────────

  /// 回寫鏈用：把結果寫進 params map，回傳新 map（不動原 map）。
  ///
  /// 同真相源：整個結果就住在 params['_finalResult'] 一處。
  /// 失敗/進行中不呼叫本方法（維持現行狀態顯示，零回歸）。
  static Map<String, dynamic> writeToParams(
    Map<String, dynamic> params, {
    required NodeResultKind kind,
    required String payload,
    String? imageUrl,
    String? imageB64,
    String? filePath,
    String? rawOutput,
    DateTime? completedAt,
  }) {
    final m = Map<String, dynamic>.from(params);
    m['_finalResult'] = {
      'kind': kind.name,
      'payload': payload,
      if (imageUrl != null && imageUrl.isNotEmpty) 'imageUrl': imageUrl,
      if (imageB64 != null && imageB64.isNotEmpty) 'imageB64': imageB64,
      if (filePath != null && filePath.isNotEmpty) 'filePath': filePath,
      // ignore: use_null_aware_elements
      if (rawOutput != null) 'rawOutput': rawOutput,
      'completedAt':
          (completedAt ?? DateTime.now()).toIso8601String(),
    };
    return m;
  }

  /// 清除終態結果（新一輪執行前重置用）。回傳新 map。
  static Map<String, dynamic> clearFromParams(Map<String, dynamic> params) {
    final m = Map<String, dynamic>.from(params);
    m.remove('_finalResult');
    return m;
  }

  // ── 讀取（寧降級不假成功）──────────────────────────────

  /// 渲染端用：從 params 解析終態結果。
  ///
  /// 沒有結果、結構不完整、kind 不認得 → 一律 null（渲染端走現行樣式）。
  static NodeFinalResult? fromParams(Map<String, dynamic> params) {
    final raw = params['_finalResult'];
    if (raw is! Map) return null;
    final m = Map<String, dynamic>.from(raw);
    final kindName = m['kind']?.toString();
    if (kindName == null) return null;
    final NodeResultKind kind;
    try {
      kind = NodeResultKind.values.byName(kindName);
    } on ArgumentError {
      return null; // 未來新增的 kind 舊版不認得 → 降級
    }
    final payload = m['payload']?.toString() ?? '';
    if (payload.isEmpty &&
        (m['imageB64'] == null || m['imageB64'].toString().isEmpty) &&
        (m['imageUrl'] == null || m['imageUrl'].toString().isEmpty) &&
        (m['filePath'] == null || m['filePath'].toString().isEmpty)) {
      return null; // 空結果＝沒結果，不渲染假卡
    }
    DateTime? completedAt;
    final iso = m['completedAt']?.toString();
    if (iso != null) {
      try {
        completedAt = DateTime.parse(iso);
      } on FormatException {
        completedAt = null; // 時間壞了照樣給結果（寧降級）
      }
    }
    return NodeFinalResult(
      kind: kind,
      payload: payload,
      imageUrl: m['imageUrl']?.toString(),
      imageB64: m['imageB64']?.toString(),
      filePath: m['filePath']?.toString(),
      completedAt: completedAt,
      rawOutput: m['rawOutput']?.toString(),
    );
  }

  /// payload 給 inline 顯示的截斷版（超長截斷，點開靜讀彈窗看全文）。
  String get inlinePayload {
    if (payload.length <= 800) return payload;
    return '${payload.substring(0, 800)}\n…';
  }

  /// 完成時間的人話短標（「12-09 14:32」）。null → 空字串。
  String get completedLabel {
    if (completedAt == null) return '';
    final m = completedAt!;
    String pad2(int v) => v.toString().padLeft(2, '0');
    return '${pad2(m.month)}-${pad2(m.day)} ${pad2(m.hour)}:${pad2(m.minute)}';
  }

  /// 型別的中文短標。
  String get kindLabel => switch (kind) {
        NodeResultKind.text => '文字結果',
        NodeResultKind.image => '圖片結果',
        NodeResultKind.web => '網頁結果',
        NodeResultKind.file => '檔案結果',
      };

  /// 型別圖示（emoji，跟 node_widget 既有語彙一致）。
  String get kindIcon => switch (kind) {
        NodeResultKind.text => '📄',
        NodeResultKind.image => '🖼️',
        NodeResultKind.web => '🌐',
        NodeResultKind.file => '📦',
      };
}

/// [刀A·回寫判定] 從 NodeExecutionResult + 節點資料判定終態結果型別。
///
/// 這是「哪種結果用哪種型別」的單一真相源（回寫鏈呼叫）：
/// - 有圖（b64 或 URL）→ image
/// - output 落地路徑（引擎鏈會把生成檔存 bridge_media_store 並在
///   output 文字裡帶「路徑: /…」）→ file
/// - 純文字、且看起來像 HTML → web
/// - 其餘 → text
///
/// 失敗（success=false）→ null（不回寫，維持現行錯誤顯示）。
NodeFinalResult? nodeFinalResultFromExecution({
  required bool success,
  required String? output,
  String? imageUrl,
  String? imageB64,
  String? filePath,
}) {
  if (!success) return null;
  final text = output ?? '';

  // 圖：b64 或 http/本地路徑的直接圖引用
  final hasB64 = imageB64 != null && imageB64.isNotEmpty;
  final hasUrl = imageUrl != null && imageUrl.isNotEmpty;
  if (hasB64 || hasUrl) {
    return NodeFinalResult(
      kind: NodeResultKind.image,
      payload: text.length <= 60000 ? text : '',
      imageB64: hasB64 ? imageB64 : null,
      imageUrl: hasUrl ? imageUrl : null,
      completedAt: DateTime.now(),
      rawOutput: output,
    );
  }

  // 檔案：明確 filePath 參數優先
  if (filePath != null && filePath.isNotEmpty) {
    return NodeFinalResult(
      kind: NodeResultKind.file,
      payload: text.length <= 60000 ? text : '',
      filePath: filePath,
      completedAt: DateTime.now(),
      rawOutput: output,
    );
  }

  // 檔案：引擎鏈會把生成檔存檔並在 output 帶「路徑: /…」
  // （node_widget L1017 起的既有慣例）——抽出來當 filePath。
  final embeddedPath = extractPathFromOutput(text);
  if (embeddedPath != null) {
    return NodeFinalResult(
      kind: NodeResultKind.file,
      payload: text.length <= 60000 ? text : '',
      filePath: embeddedPath,
      completedAt: DateTime.now(),
      rawOutput: output,
    );
  }

  // 網頁：文字主體是 HTML（<!doctype / <html 開頭，或大量 <div）
  final t = text.trimLeft().toLowerCase();
  if (t.startsWith('<!doctype') || t.startsWith('<html') ||
      (text.length > 200 && RegExp(r'<(div|body|section|html)[\s>]')
          .allMatches(text.toLowerCase())
          .length >= 3)) {
    return NodeFinalResult(
      kind: NodeResultKind.web,
      payload: text.length <= 60000 ? text : '',
      completedAt: DateTime.now(),
      rawOutput: output,
    );
  }

  // 純文字（含空字串→fromParams 那關會擋掉空 payload 的組合）
  return NodeFinalResult(
    kind: NodeResultKind.text,
    payload: text.length <= 60000 ? text : '',
    completedAt: DateTime.now(),
    rawOutput: output,
  );
}

/// 從引擎鏈 output 文字抽「路徑: /…」格式的本地路徑。
/// 只認第一個「路徑: 」標記後面那行、以 / 開頭的值（與
/// node_widget outputFilePath 判定同規則）。抽不到 → null。
String? extractPathFromOutput(String output) {
  if (!output.contains('路徑: ')) return null;
  final idx = output.indexOf('路徑: ');
  final candidate = output
      .substring(idx + '路徑: '.length)
      .split('\n')
      .first
      .trim();
  if (candidate.startsWith('/') && candidate.length > 1) return candidate;
  return null;
}
