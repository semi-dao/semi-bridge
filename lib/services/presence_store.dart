// presence_store.dart
// [共視游標 Layer A · 小葵 2026-12-18] Agent 停駐狀態單一真相源。
//
// 案卷（Blue 2026-12-18 拍板）：共視游標系統 Layer A——Agent 游標 overlay
// 蓋全 App（IgnorePointer 零攔截）。觸發源本刀只做 8420 MCP 的
// app_tap（座標模式）/ app_look（target=app）：座標確定後呼叫
// parkAgent(name, x, y)，游標飛到該座標並停駐。
//
// 語義（借鑑 Editroom AgentPresence，MIT）：
// - parkAgent = 新動作：游標從目前停駐點以 300ms ease 移動到新座標，
//   然後停駐 bob（浮動由 overlay 渲染層負責，本 store 只管時序與座標）。
// - 12 秒無新動作 → overlay 端淡出 0.5s 後移除游標。
// - 每個 agent 一條记录：指紋章色 map（Agent 色 #E879A9 附近，日後
//   其他 agent 走各自色——Layer B/Blue 游標另案，本刀禁做）。
//
// ⚠️ 本 store 禁依賴 Flutter widget 層（純 ChangeNotifier 資料層），
//    MCP server（非 widget 進程路徑）與 overlay 共用同一單例。
import 'package:flutter/foundation.dart';

/// 時間源：產品碼走牆鐘 DateTime.now。測試環境由測試檔注入
/// binding.clock（fakeAsync 虛擬時鐘，pump(duration) 會推進它）。
DateTime presenceClock() => _presenceClock();
DateTime Function() _presenceClock = DateTime.now;

/// 測試專用注入點（正式碼禁呼）。
@visibleForTesting
set presenceClockProvider(DateTime Function() f) => _presenceClock = f;

/// 一個 agent 的停駐記錄（座標＝App 全域/local 座標，logical pixels）。
class AgentPresence {
  AgentPresence({
    required this.name,
    required this.x,
    required this.y,
    required this.parkedAt,
    this.phaseSeed,
  });

  final String name;
  final double x;
  final double y;

  /// 停駐（最後一次 parkAgent）時刻——overlay 依此判 12s 淡出。
  final DateTime parkedAt;

  /// bob 相位種子（每游標不同相位，避免整齊畫一）。null＝由名字 hash。
  final double? phaseSeed;

  AgentPresence copyWith({double? x, double? y, DateTime? parkedAt}) {
    return AgentPresence(
      name: name,
      x: x ?? this.x,
      y: y ?? this.y,
      parkedAt: parkedAt ?? this.parkedAt,
      phaseSeed: phaseSeed,
    );
  }
}

/// Agent 停駐單一真相源（ChangeNotifier 單例）。
class PresenceStore extends ChangeNotifier {
  PresenceStore._();

  static final PresenceStore instance = PresenceStore._();

  /// 停駐時效：12 秒無新動作 → overlay 淡出移除（Blue 拍板）。
  static const Duration presenceTtl = Duration(seconds: 12);

  /// 移動動畫：300ms ease（停駐語義：先移動、再停駐）。
  static const Duration moveDuration = Duration(milliseconds: 300);

  /// 指紋章色表：agent 名 → ARGB 主色。小葵＝粉紫（#E879A9 附近，Blue 拍板）。
  /// 日後其他 agent 各自登記（Blue 游標屬 Layer A 後續刀，本刀不做）。
  static const Map<String, int> agentAccentColors = {
    '小葵': 0xFFE879A9,
  };

  /// 未登記 agent 的fallback 色（與小葵同色系，保持共視家族感）。
  static const int defaultAccentColor = 0xFFE879A9;

  final Map<String, AgentPresence> _agents = {};

  /// 目前停駐中的 agent 清單（含已逾 TTL 的——由 overlay 淡出後 prune）。
  List<AgentPresence> get agents => List.unmodifiable(_agents.values);

  static int accentOf(String name) =>
      agentAccentColors[name] ?? defaultAccentColor;

  /// 新動作語義：游標從停駐點移動（300ms ease，動畫在 overlay 端）到新座標並停駐。
  /// fire-and-forget 設計：不 throw、不阻斷呼叫端（MCP 工具回傳絕不受影響）。
  void parkAgent(String name, double x, double y) {
    if (name.isEmpty || x.isNaN || y.isNaN) return;
    final prev = _agents[name];
    _agents[name] = AgentPresence(
      name: name,
      x: x,
      y: y,
      parkedAt: presenceClock(),
      // 第二次以後的動作帶相位偏移——同一游標 bob 不跳相位，
      // 不同游標（不同 name hash）天然不同相位。
      phaseSeed: (prev == null) ? null : prev.phaseSeed,
    );
    notifyListeners();
  }

  /// overlay 淡出完成後回收（避免幽靈記錄長駐）。
  void pruneExpired([DateTime? now]) {
    final t = now ?? presenceClock();
    final before = _agents.length;
    _agents.removeWhere((_, a) => t.difference(a.parkedAt) > presenceTtl);
    if (_agents.length != before) notifyListeners();
  }

  // ══════════ [共視游標 Layer B 2026-12-18] 動作語意 ══════════

  /// 操作中狀態（名牌狀態點：亮=正在操作、做完即滅——「狀態燈須真值」鐵則）。
  final Set<String> _activeAgents = {};

  /// 目前操作中的 agent 名單（唯讀）。
  List<String> get activeAgents => List.unmodifiable(_activeAgents);

  bool isActing(String name) => _activeAgents.contains(name);

  /// 操作開始：狀態點亮（overlay 游標按下發光 + 名牌點亮）。
  void beginAction(String name) {
    if (name.isEmpty) return;
    if (!_agents.containsKey(name)) return; // 無停駐記錄＝無游標可亮
    if (!_activeAgents.add(name)) return;
    notifyListeners();
  }

  /// 操作結束：狀態點滅（dispatch 完成/失敗都滅）。
  void endAction(String name) {
    if (!_activeAgents.remove(name)) return;
    notifyListeners();
  }

  /// 打字幽靈：名牌旁顯示正在輸入的文字（app_type）。
  /// 上限 30 字截斷＋2 秒淡出（overlay 端渲染，store 管時序）。
  void typeGhost(String name, String text) {
    if (name.isEmpty) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final clipped =
        trimmed.length <= 30 ? trimmed : trimmed.substring(0, 30);
    _typeGhosts[name] = TypeGhost(
      text: clipped,
      shownAt: presenceClock(),
    );
    notifyListeners();
  }

  final Map<String, TypeGhost> _typeGhosts = {};

  /// 目前幽靈文字（唯讀；overlay 依 shownAt 判 2s 淡出）。
  List<TypeGhostEntry> get typeGhosts => [
        for (final e in _typeGhosts.entries)
          TypeGhostEntry(name: e.key, ghost: e.value),
      ];

  /// 幽靈 2s 到期回收（overlay 淡出完成後呼叫，同 pruneExpired 慣例）。
  void pruneExpiredGhosts([DateTime? now]) {
    final t = now ?? presenceClock();
    final before = _typeGhosts.length;
    _typeGhosts.removeWhere(
        (_, g) => t.difference(g.shownAt) > typeGhostTtl);
    if (_typeGhosts.length != before) notifyListeners();
  }

  /// 打字幽靈顯示時長（2 秒後淡出——案卷「打完 2s 淡出」）。
  static const Duration typeGhostTtl = Duration(seconds: 2);

  /// 測試/除錯用：清空全部停駐。
  @visibleForTesting
  void resetForTest() {
    _agents.clear();
    _activeAgents.clear();
    _typeGhosts.clear();
  }
}

/// 一段打字幽靈文字（純值物件）。
class TypeGhost {
  const TypeGhost({required this.text, required this.shownAt});

  final String text;
  final DateTime shownAt;
}

/// name + ghost 對（overlay 渲染用唯讀條目）。
class TypeGhostEntry {
  const TypeGhostEntry({required this.name, required this.ghost});

  final String name;
  final TypeGhost ghost;
}
