/// [刀④ 群組化轉錄 2026-12-24] 轉錄降噪投影器（純前端，不動資料層）
///
/// 借鑑 OpenCode 的 grouping 語意（_recon/opencode partPath 規則）：
/// 相鄰、同類別的「工具執行指紋」訊息收成一行白話摘要列
/// （例「看了 5 個檔案」），點開可展開逐筆明細。
///
/// 指紋邊界（誠實聲明）：
/// - Message 模型沒有 role='tool'——工具執行在轉錄裡的可見指紋是
///   assistant 泡泡 metadata 的 `actionTrail`（chat_controller 寫入的
///   步驟清單：{'tool': 名稱, 'ok': 成敗, 'args': 摘要}），以及
///   內含 `<<<tool_call>>>{json}<<<tool_call_end>>>` 文字協議的訊息。
/// - 一般對話泡泡、user 訊息、靜默 metadata（silent / canvas_*、
///   companion_switch、loop_observation_chain 等已有專屬渲染的）
///   一律不進群組——單筆不動。
///
/// 分組規則（比照 OpenCode GroupKind 語意，對應自家工具名翻譯表）：
/// - exploration 探索類：讀檔/搜尋/瀏覽/截取觀察類工具
/// - modify 變更為類：edit/write/patch/放置連節點類工具
/// - execute 執行類：shell/重啟/執行工作流類工具
/// - delegate 代理類：delegate_subagent / delegate_batch
/// 同組相鄰 ≥ [kMinGroupSize] 筆才收攏成摘要列；湊不滿的群原樣散放。
library;

import '../../../models/conversation.dart';

/// 相鄰同組至少幾筆才收攏（刀④拍板：2）。
const int kMinGroupSize = 2;

/// 群組類別（對應 OpenCode 的 GroupKind 語意）。
enum ToolGroupKind { exploration, modify, execute, delegate }

/// 工具名 → 群組類別。名單來源：desktop_chat_panel 的工具名翻譯表
/// （_toolNameTranslations）＋ agent_tool 常見工具名。比對方式：
/// 小寫後「包含」匹配（未匹配到的工具名不進群組，保守不動）。
const Map<ToolGroupKind, Set<String>> kToolGroupKeywords = {
  ToolGroupKind.exploration: {
    'read',
    'read_source_file',
    'grep',
    'glob',
    'search',
    'browse',
    'webfetch',
    'websearch',
    'canvas_get_state',
    'canvas_get_annotations',
    'screen_capture',
    'vision',
    'local_vision_analyze',
    'document',
    'frame_extract',
    'audio_transcribe',
  },
  ToolGroupKind.modify: {
    'patch',
    'patch_source_file',
    'edit',
    'write',
    'canvas_place',
    'canvas_connect',
    'canvas_remove',
  },
  ToolGroupKind.execute: {
    'run_terminal',
    'terminal',
    'shell',
    'exec',
    'restart_app',
    'canvas_execute',
  },
  ToolGroupKind.delegate: {
    'delegate_subagent',
    'delegate_batch',
    'delegate',
  },
};

/// 各類別的白話摘要文案（「看了 5 個檔案」）。
final Map<ToolGroupKind, String Function(int)> kGroupSummaryLabel = {
  ToolGroupKind.exploration: (n) => '看了 $n 個檔案',
  ToolGroupKind.modify: (n) => '改了 $n 處',
  ToolGroupKind.execute: (n) => '執行了 $n 條指令',
  ToolGroupKind.delegate: (n) => '派出 $n 個子代理',
};

/// 各分組類別的圖示 icon（由 UI 層取用，projector 本身不 import flutter）。
const Map<ToolGroupKind, String> kGroupKindIconKey = {
  ToolGroupKind.exploration: 'eye',
  ToolGroupKind.modify: 'pencil',
  ToolGroupKind.execute: 'terminal',
  ToolGroupKind.delegate: 'agents',
};

/// 投影後的顯示列。
sealed class TranscriptRow {
  const TranscriptRow();
}

/// 原樣單筆（不参与收攏）。
class SingleRow extends TranscriptRow {
  final Message message;
  const SingleRow(this.message);
}

/// 收攏後的摘要列：一筆以上同組相鄰的工具執行訊息。
class ToolGroupRow extends TranscriptRow {
  final ToolGroupKind kind;
  final List<Message> members;

  /// 摘要列本身佔用的「第一筆」訊息（展開明細不含重複渲染的首筆由 UI 決定）。
  const ToolGroupRow(this.kind, this.members);

  String get summaryLabel => kGroupKindLabel(kind, members.length);

  /// 群組唯一 id（供 UI 記錄展開狀態）。
  String get groupId =>
      'tool-group:${kind.name}:${members.first.id}:${members.length}';
}

/// 依類別與筆數產生白話摘要。
String kGroupKindLabel(ToolGroupKind kind, int count) =>
    kGroupSummaryLabel[kind]!(count);

/// 一筆訊息的工具執行指紋判定。
///
/// 回傳 null = 不是工具執行訊息（或已有專屬渲染，不動）。
/// 偵測來源優先序：
/// 1. metadata['actionTrail']（List<Map>{'tool': name}）——一筆泡泡內含
///    多步驟時，以「第一個能歸組的工具」歸類；整筆算一筆。
/// 2. content 內嵌 `<<<tool_call>>>{"name":...}` 文字協議。
ToolGroupKind? classifyToolMessage(Message msg) {
  // 已有專屬渲染的 metadata kind 一律不動（思考鏈/系統條/開關等）。
  final meta = msg.metadata;
  if (meta != null) {
    final kind = meta['kind'];
    if (kind is String &&
        const {
          'loop_observation_chain',
          'companion_switch',
          'canvas_snapshot',
          'canvas_event',
          'voice_session_summary',
          'confirm_timeout_denied',
          'onboarding_welcome',
        }.contains(kind)) {
      return null;
    }
    if (meta['silent'] == true) return null;

    final trail = meta['actionTrail'];
    if (trail is List) {
      for (final step in trail) {
        if (step is Map && step['tool'] is String) {
          final g = classifyToolName(step['tool'] as String);
          if (g != null) return g;
        }
      }
    }
  }

  // 文字協議指紋：<<<tool_call>>>{"name":"xxx"...
  final content = msg.content;
  if (content.contains('<<<tool_call>>>') || content.contains('<tool_call')) {
    final nameMatch =
        RegExp(r'"name"\s*:\s*"([^"]+)"').firstMatch(content);
    if (nameMatch != null) {
      final g = classifyToolName(nameMatch.group(1)!);
      if (g != null) return g;
    }
    // 有工具協議但歸不出類別：保守當執行類（最泛用標籤）。
    return ToolGroupKind.execute;
  }
  return null;
}

/// 工具名 → 類別（小寫包含匹配；名越長優先，避免 'read' 吃掉 'readme'）。
ToolGroupKind? classifyToolName(String name) {
  final lower = name.toLowerCase();
  ToolGroupKind? best;
  int bestLen = 0;
  for (final entry in kToolGroupKeywords.entries) {
    for (final kw in entry.value) {
      if (lower.contains(kw.toLowerCase()) && kw.length > bestLen) {
        best = entry.key;
        bestLen = kw.length;
      }
    }
  }
  return best;
}

/// 主投影函數：List&lt;Message&gt; → 顯示列清單。
///
/// 規則（比照 OpenCode grouping）：
/// - 逐筆標類別；相鄰「工具指紋列」同類別湊足 [kMinGroupSize]（預設 2）筆
///   → 一個摘要列；
/// - 兩筆工具訊息之間若夾了「有可見輸出的 assistant 泡泡」（一般對話內容），
///   比照 OpenCode closesPrevious 語意斷群；user 訊息獨立成列，
///   不拆開相鄰工具的工作流；
/// - 類別不同 → 斷群，前群若不足門檻則原樣散放；
/// - 非工具訊息一律 SingleRow。
List<TranscriptRow> projectTranscript(
  List<Message> messages, {
  int minGroupSize = kMinGroupSize,
}) {
  final rows = <TranscriptRow>[];
  final pendingPairs = <MapEntry<Message, ToolGroupKind>>[];
  var visibleSinceLastTool = false; // 上一筆工具之後是否出現過佔列的非工具訊息

  void flushPending() {
    if (pendingPairs.isEmpty) return;
    final kind = pendingPairs.first.value;
    if (pendingPairs.length >= minGroupSize &&
        pendingPairs.every((e) => e.value == kind)) {
      rows.add(ToolGroupRow(kind, pendingPairs.map((e) => e.key).toList()));
    } else {
      for (final e in pendingPairs) {
        rows.add(SingleRow(e.key));
      }
    }
    pendingPairs.clear();
  }

  for (var i = 0; i < messages.length; i++) {
    final msg = messages[i];
    // 渲染器會吞掉（不佔轉錄列）的訊息不算插隊。
    final swallowed = msg.metadata?['silent'] == true;
    // 先算工具指紋：可見泡泡（非 silent、非工具）才「佔轉錄列」。
    final kind = classifyToolMessage(msg);
    final occupiesRow = !swallowed && kind == null;
    if (kind != null) {
      // 斷群檢查（比照 OpenCode closesPrevious 語意）：兩筆工具之間只要
      // 有任何佔轉錄列的訊息（assistant 泡泡或 user 提問）插隊，群就斷。
      if (pendingPairs.isNotEmpty && visibleSinceLastTool) {
        flushPending();
      }
      // 類別切換必斷群（同類相鄰才收攏）。
      if (pendingPairs.isNotEmpty && pendingPairs.last.value != kind) {
        flushPending();
      }
      visibleSinceLastTool = false;
      pendingPairs.add(MapEntry(msg, kind));
      continue;
    }
    // 非工具訊息：一律先收積壓群，再原樣單列。
    flushPending();
    if (!swallowed) rows.add(SingleRow(msg));
    if (occupiesRow) visibleSinceLastTool = true;
  }
  flushPending();
  return rows;
}
