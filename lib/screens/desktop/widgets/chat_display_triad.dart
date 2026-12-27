// [刀②③⑥ 顯示三件套 2026-12-24] 桌面主 chat 渲染層的純函數面。
//
// 三刀各自獨立開關（bool const，坏一刀不拖全家）；本檔零 Flutter import，
// 全部純函數＋純資料，單元測試不需 widget 環境。
//
// 借鑑語意來源（只讀偵察 _recon/opencode-20261224）：
// - 刀②：packages/core/src/session/message-updater.ts:421-429
//   （session.retry.scheduled → draft.retry = {attempt, at, error}——
//   重試資訊掛在訊息上的語意。我們 controller 未暴露 retry 欄位
//   （查證見下），故做 UI 層自建重試可見性最小版。）
// - 刀③：packages/tui/src/context/thinking.ts reasoningSummary()
//   （title/body 拆分）＋ message-parts.tsx 摺疊列語意
//   （跑動中恒占一行、完成收攏「Thought: 標題 · 用時」、點擊展開）。
// - 刀⑥：packages/tui/src/routes/session/rows.ts:65-68（過濾出「尚未被
//   任何 message part 认领的 sent request」＝排隊中）＋ index.tsx dock。
//   我們 AgentLoop 的插嘴 queue 是 private Queue<String>（查證見下），
//   UI 不可讀→做「送出即本地鏡像」最小版。
//
// ── 查證證據（2026-12-24，盤上真相）──────────────────────────
// 【刀② retry】grep chat_controller：
//   - `_retryCount`（:445）private、無 getter；`_turnStartRetryCount`（:275）
//     同 private。重試路徑（:9345、:9361、:397 watchdog）都是「onShowError
//     弹SnackBar＋delay 2s＋遞迴 sendMessage」——重試狀態活不過一次回調，
//     沒有暴露到 UI 可讀面（無 attempt/at 欄位、無 ValueNotifier）。
//   - api_service.dart 有 jitteredBackoff（llm_retry_utils.dart），但同樣
//     只在服務層內部迴圈，UI 讀不到。
//   → 判定：controller 未暴露 retry 欄位 → 走「UI 層自建重試可見性」：
//     渲染層偵測「error 態泡泡（含『連線失敗/發生錯誤/卡住了』指紋）」出現
//     → 顯示倒數列（自動重試視窗 2s，比照 controller delay 語意）。
//     並開單「controller 暴露 retry 欄位」（docs/PENDING-tickets-knife236.md）。
// 【刀③ thinking】grep panel 渲染路徑：reasoning_content 只在 api_service
//   的 stream 迴圈裡被消費（:1327），完成後整體當回覆或走 fallback——
//   盤上從不以獨立 thinking 區塊鋪全文。唯一「思考過程」可见面是
//   loop_observation_chain 泡泡（metadata.kind，:1255 已有收合條渲染）
//   ＋ metadata.reasoning（現行無任何寫入者，保守預留）。
//   → 刀③對 both surfaces 提供單行摺疊投影（runLabel/completedLabel）。
// 【刀⑥ queue】grep chat_controller queue/pending：
//   - 回應中送＝插嘴路徑（:8027）：訊息立即進對話（kind:'interrupt' 泡泡）
//     ＋agentLoop.injectUserMessage 進 AgentLoop._userMessageQueue
//     （agent_loop.dart:220 private Queue<String>，無 getter）。
//   - controller 層無 queue 陣列 getter（pending* 皆為其他語意）。
//   → 判定：queue 不可讀 → 走「送出即本地鏡像」最小版＋開單。
//
// 設計鐵則對應：UI 新元素顏色一律 BridgeDSColors token（widget 層）、
// 本檔不碰顏色（純邏輯）。
library;

import '../../../models/conversation.dart';

// ═══ 三刀獨立開關 ═══════════════════════════════════════════

/// 刀② retry 倒數列顯示開關。
const bool kKnife2RetryCountdownEnabled = true;

/// 刀③ thinking 單行摺疊開關。
const bool kKnife3ThinkingFoldEnabled = true;

/// 刀⑥ queued dock 開關。
const bool kKnife6QueuedDockEnabled = true;

final _replyPrefix = RegExp(
  r'^(?:\[(?:自動重發|系統通知|系統|notice)\](?![([])\s*)+',
);

String replyDisplayText(String text) {
  final visible = text.trim().replaceFirst(_replyPrefix, '');
  return visible.isEmpty ? '（這輪沒有產生文字回覆）' : visible;
}

// ═══ 刀② retry 倒數列 ═══════════════════════════════════════

/// 自動重試視窗秒數——比照 chat_controller 重試路徑的
/// `Future.delayed(2s)`（:9347、:9363）與 SnackBar 3s 的語意。
const int kRetryCountdownWindowSec = 3;

/// 訊息是否自帶重試倒數資料（比照 OpenCode draft.retry {attempt, at}
/// 語意的「欄位存在即真相」軌道——現行 controller 不寫此欄位，
/// 留作開單落地後的正式接面，UI 層鏡像為過渡版）。
///
/// 期望格式：metadata['retry'] = {'attempt': int, 'retryAtMs': int}
bool hasRetryMetadata(Message msg) {
  final r = msg.metadata?['retry'];
  if (r is! Map) return false;
  return r['attempt'] is int && r['retryAtMs'] is int;
}

/// error 態泡泡指紋（controller 錯誤收場文案的確定性指紋——
/// `_appendSystemError`/`appendLocalSystemMessage` 寫入的固定前綴：
/// 「連線失敗:」「發生錯誤:」「這輪卡住了：」「這輪卡住了（看門狗判定）」）。
/// 只認 role=assistant 的一般泡泡（user/系統卡不誤報）。
bool isRetryCandidateErrorMessage(Message msg) {
  if (msg.role != 'assistant') return false;
  // 已有專屬渲染的 metadata kind 不動（比照刀④保守界線）。
  final kind = msg.metadata?['kind'];
  if (kind is String &&
      const {
        'loop_observation_chain',
        'companion_switch',
        'canvas_snapshot',
        'canvas_event',
        'digital_asset_result',
        'project_door_fork',
        'tutorial',
      }.contains(kind)) {
    return false;
  }
  final c = msg.content;
  return c.startsWith('連線失敗') ||
      c.startsWith('發生錯誤') ||
      c.startsWith('這輪卡住了');
}

/// 重試倒數列的渲染投影（純函數、clock 注入可測）。
///
/// [now] 由呼叫端注入（渲染層用 DateTime.now()，測試傳固定鐘）。
/// 回傳 null = 不顯示倒數列。
/// - metadata.retry 欄位在 → 以 retryAtMs 為準（正式接面）；
/// - 否則 error 指紋泡泡在視窗內 → 「重試中，N 秒後再來」（鏡像過渡版）。
String? retryCountdownLabel(
  Message msg, {
  required DateTime now,
  int windowSec = kRetryCountdownWindowSec,
}) {
  // 軌道一：欄位真相（開單落地後走這條）。
  final r = msg.metadata?['retry'];
  if (r is Map) {
    final attempt = r['attempt'];
    final atMs = r['retryAtMs'];
    if (attempt is int && atMs is int) {
      final at = DateTime.fromMillisecondsSinceEpoch(atMs);
      final remain = at.difference(now).inSeconds;
      if (remain <= 0) return '重試中，第 $attempt 次，正在送出…';
      return '重試中，第 $attempt 次，$remain 秒後再來';
    }
  }
  // 軌道二：UI 層鏡像（error 泡泡＋自動重試視窗內）。
  if (!isRetryCandidateErrorMessage(msg)) return null;
  final elapsed = now.difference(msg.timestamp);
  if (elapsed.isNegative) return null;
  // 線性倒數：剩餘時間本身向上取整（剩 0.5s 顯示「1 秒後再來」，
  // 絕不出現「0 秒後再來」；歸零即退場）。
  final remainMs =
      Duration(seconds: windowSec).inMilliseconds - elapsed.inMilliseconds;
  if (remainMs <= 0) return null; // 視窗期已過，倒數列退場
  final remainSec = (remainMs / 1000.0).ceil();
  return '重試中，$remainSec 秒後再來';
}

// ═══ 刀③ thinking 單行摺疊 ══════════════════════════════════

/// thinking 單行摺疊的跑動中恆占一行文案（比照 OpenCode thinking.ts：
/// spinner 由 widget 層負責，這裡只給文案；零版面位移靠單行約束）。
const String kThinkingRunningLabel = '正在思考…';

/// 抽取 thinking 內容的首句標題——比照 OpenCode reasoningSummary() 的
/// 「bolded title / 首塊」語意，落地為：
/// 1. `**粗體標題**` 開頭 → 取粗體內容（OpenCode 同款首塊規則）；
/// 2. 否则取首句（以句末標點 。！？；\n 截斷），超長截斷加省略號。
/// 空內容 → 降級通用標題「思考過程」。
String extractThoughtTitle(String content, {int maxLen = 40}) {
  final trimmed = content.trim();
  if (trimmed.isEmpty) return '思考過程';
  final bold = RegExp(r'^\*\*([^*\n]+)\*\*').firstMatch(trimmed);
  if (bold != null) return _truncateTitle(bold.group(1)!.trim(), maxLen);
  // 首句：第一個句末標點前。
  final firstSentence =
      trimmed.split(RegExp(r'[。！？；\n]')).firstOrNull?.trim() ?? trimmed;
  return _truncateTitle(
      firstSentence.isEmpty ? trimmed : firstSentence, maxLen);
}

String _truncateTitle(String s, int maxLen) {
  if (maxLen <= 0) return s;
  if (s.length <= maxLen) return s;
  return '${s.substring(0, maxLen)}…';
}

/// 完成態收攏標籤——比照 OpenCode「Thought for Ns」＋「標題」語意，
/// 白話化為繁中（比照 Tier 語意 token 風格）。用時 <1s 顯示「1秒」。
String thoughtCompletedLabel(String content, Duration elapsed,
    {int maxLen = 40}) {
  final secs = elapsed.inSeconds < 1 ? 1 : elapsed.inSeconds;
  return '想了 $secs秒：${extractThoughtTitle(content, maxLen: maxLen)}';
}

/// 泡泡是否承載「思考內容本體」（刀③的作用對象）。
///
/// 現行盤上真相：
/// - metadata.kind == 'loop_observation_chain'：思考鏈泡泡（panel 已有
///   收合條先例，刀③在此升級為「首句標題 · 用時」單行）。
/// - metadata.reasoning（String）：預留接面——現行無寫入者（查證：grep
///   全庫無 'reasoning': 寫進 message metadata），開單見案卷。
bool isThinkingBearingMessage(Message msg) {
  final meta = msg.metadata;
  if (meta == null) return false;
  if (meta['kind'] == 'loop_observation_chain') return true;
  return meta['reasoning'] is String &&
      (meta['reasoning'] as String).trim().isNotEmpty;
}

/// 取得思考全文（泡泡本體 or reasoning 欄位）。
String thinkingBodyOf(Message msg) {
  final r = msg.metadata?['reasoning'];
  if (r is String && r.trim().isNotEmpty) return r;
  return msg.content;
}

// ═══ 刀⑥ queued dock ════════════════════════════════════════

/// 排隊鏡像單筆（UI 層自建，controller queue 不可讀的過渡版）。
class QueuedMirrorEntry {
  final String id;
  final String text;
  final DateTime enqueuedAt;

  /// 已被對話收編（落盤事件到達）——保留旗位供除錯視圖，dock 即刻移出。
  final bool absorbed;

  const QueuedMirrorEntry({
    required this.id,
    required this.text,
    required this.enqueuedAt,
    this.absorbed = false,
  });

  QueuedMirrorEntry copyWith({bool? absorbed}) => QueuedMirrorEntry(
        id: id,
        text: text,
        enqueuedAt: enqueuedAt,
        absorbed: absorbed ?? this.absorbed,
      );
}

/// dock chip 內容截斷（比照 OpenCode dock 一行列語意）。
String queuedChipLabel(String text, {int maxLen = 24}) {
  final flat = text.replaceAll('\n', ' ').trim();
  if (flat.length <= maxLen) return flat;
  return '${flat.substring(0, maxLen)}…';
}

/// 鏡像列表的純函數操作（render 層只持有 List，全部變換走這裡，可測）。

/// 新增鏡像（同文本去重：同文字已在列上未收編 → 不重複入列）。
List<QueuedMirrorEntry> queuedMirrorAdd(
  List<QueuedMirrorEntry> current,
  QueuedMirrorEntry entry,
) {
  final dup = current.any(
      (e) => !e.absorbed && e.text.trim() == entry.text.trim());
  if (dup) return current;
  return [...current, entry];
}

/// 撤回（X 鈕）——純移除，回傳新列表。
List<QueuedMirrorEntry> queuedMirrorRemove(
  List<QueuedMirrorEntry> current,
  String id,
) =>
    current.where((e) => e.id != id).toList();

/// 落盤收編：文字已出現在對話消息中（user 泡泡可讀面）→ 標記 absorbed
/// 並即刻移出 dock（比照 OpenCode rows.ts「被 part 認領即出 dock」）。
List<QueuedMirrorEntry> queuedMirrorAbsorb(
  List<QueuedMirrorEntry> current,
  List<Message> messages,
) {
  final userTexts = messages
      .where((m) => m.role == 'user')
      .map((m) => m.content.trim())
      .toSet();
  return current
      .where((e) => !userTexts.contains(e.text.trim()))
      .toList();
}

/// 殭屍保險：unabsorbed 超過 [ttl] → 移出（插嘴路徑訊息一定落盤，
/// 收編不到＝鏡像失主，寧可消失不可幽靈）。
List<QueuedMirrorEntry> queuedMirrorPrune(
  List<QueuedMirrorEntry> current, {
  required DateTime now,
  Duration ttl = const Duration(minutes: 5),
}) =>
    current.where((e) => now.difference(e.enqueuedAt) < ttl).toList();
