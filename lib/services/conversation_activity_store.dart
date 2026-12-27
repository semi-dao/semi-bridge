/// [切對話思考狀態 2026-11-27 Blue 抓包] 對話運行狀態真相源（controller 層）
///
/// 病例：跟 agent 講話他開始思考時，切到別的對話再切回來，完全沒有提示——
/// 根因：DesktopChatPanel 以 `ValueKey('chat-$_currentConversationId')` 掛載，
/// 切對話＝panel State 重建，思考狀態（isLoading/thinking stage/loop log）住在
/// 舊 panel 的欄位與舊 ChatController 實例裡，新 panel 看不見（isLoading=false）。
/// AgentLoop 本身在 controller 層背景跑（11-05 泡泡防斷流同款架構），訊息照樣
/// 落檔回舊對話——但「正在思考」的即時狀態沒有人接住。
///
/// 修法（11-05 同款思路：狀態真相源在 controller/services 層，不在 panel）：
/// 運行中的 ChatController 把「哪個對話在跑／現在哪個 stage／近況日誌」寫進
/// 本 store（單例、跨 panel 生命週期）；任何 UI（重建的 panel、桌面側欄）直接
/// 向 store 查詢顯示。切走＝對話不受影響，切回＝即夢接續顯示思考中＋近況。
///
/// 真值鐵則：只有在跑的 controller 會 start/finish，本 store 不做任何投機推斷
/// ——狀態燈一律反映真實 loop 生命週期，禁裝飾。
import 'package:flutter/foundation.dart';

class ConversationActivity {
  /// 即時階段：thinking / tool_start / tool_done / timeout / error（與
  /// AgentLoop onStage 同語彙）。
  String? stage;
  String? stageDetail;
  /// 近況日誌（💭/🔧 行，與 panel _pushLoopLog 同格式），上限 [_logCap] 條。
  final List<String> logs = [];
  /// 擁有本輪運行的 controller 實例——finish 認主銷帳，防止「切回後又發
  /// 新訊息」時舊 controller 的收尾誤熄新 loop 的燈（擁有權歸最後 start 者）。
  Object? owner;

  ConversationActivity({this.stage, this.stageDetail, this.owner});
}

/// [P2 多槽 stop hook 2026-12-27] stop 鉤子佇列條目：綁登記時的擁有者，
/// finish 認主時只出隊自己那一筆（同 id 重疊多輪不互刪）。
class _StopEntry {
  final Object? owner;
  final void Function() stop;
  const _StopEntry(this.owner, this.stop);
}

class ConversationActivityStore extends ChangeNotifier {
  ConversationActivityStore._();

  static final ConversationActivityStore instance =
      ConversationActivityStore._();

  static const int _logCap = 200;

  final Map<String, ConversationActivity> _activities = {};

  /// [切對話思考狀態 2026-11-27] 运行中 controller 登記表——panel 切走重建後
  /// 新 controller 的 isLoading 是 false，但停止鍵必須能打進「真正在跑的
  /// 那個 controller」（舊實例的 _isLoading，agent_loop isCancelled 看它）。
  ///
  /// [P2 多槽 stop hook 2026-12-27] 單槽 map 病例（docs/forensics/
  /// 2026-12-27_P0_前輪未收場吞訊息根因報告.md §1.3）：同一 conversationId
  /// 相繼起兩輪時，後輪 registerStop 覆蓋前輪；前輪 finish 把後輪的鉤子
  /// 一起刪掉 → abort/requestStop 對後輪永久失靈（12-26 requestStop 斷線
  /// 同族病）。修法：每個 id 一條 FIFO 佇列，registerStop 追加、finish 只
  /// 出隊「自己那一輪」的一筆、requestStop 全部發射。
  final Map<String, List<_StopEntry>> _runningStops = {};

  /// controller 生命週期掛鉤：start 登記 stop 鉤子，finish 除名。
  ///
  /// 冪等：同一支鉤子（`==` 相等——同 receiver 的實例方法 tear-off 在
  /// Dart 規範上相等）重複登記不累積，避免同輪多次 registerStop 膨脹。
  /// owner 省略時自動綁到當下 activity 的擁有者（呼叫協議：start 之後緊接
  /// registerStop，chat_controller._activityStart / native_agent_loop
  /// ._activityRegister 皆然），讓 finish 認主時能精確對到「自己那一輪」；
  /// 連 activity 都沒有時才記 null（相容舊單槽語意：任何人 finish 皆可出隊）。
  void registerStop(String conversationId, void Function() stop,
      {Object? owner}) {
    final queue = _runningStops.putIfAbsent(conversationId, () => []);
    if (queue.any((e) => e.stop == stop)) return;
    queue.add(_StopEntry(
        owner ?? _activities[conversationId]?.owner, stop));
  }

  /// 對該對話發出停止（打進真正運行中的 controller）。回傳是否直擊成功。
  ///
  /// 多槽：該 id 下所有在冊鉤子逐一發射（重疊多輪時每一輪都要被停到），
  /// **發射即出隊**——鉤子打過一次就不再在冊（停止鍵連按／Esc 後再 abort
  /// 不得重複觸發同一輪；且避免已發射的殘留條目污染後續 finish 的 FIFO
  /// 配對）。fail-open：單支拋錯不阻斷其餘（E3/K2 全 stop 語意不得因一支
  /// 壞掉而漏停其他輪）。複本迭代——鉤子內可能同步 finish 反過來改 queue。
  bool requestStop(String conversationId) {
    final queue = _runningStops[conversationId];
    if (queue == null || queue.isEmpty) return false;
    var hit = 0;
    for (final entry in List<_StopEntry>.of(queue)) {
      // 鉤子內可能已同步 finish 把自己出隊——只對仍在冊者發射。
      if (!queue.contains(entry)) continue;
      queue.remove(entry);
      try {
        entry.stop();
        hit++;
      } catch (_) {
        // fail-open：一支炸不影響其餘輪的中止。
      }
    }
    if (queue.isEmpty) _runningStops.remove(conversationId);
    return hit > 0;
  }

  /// [測試接縫] 某 id 在冊 stop 鉤子數（多槽行為斷言用）。
  @visibleForTesting
  int registeredStopCount(String conversationId) =>
      _runningStops[conversationId]?.length ?? 0;

  /// finish 出隊用：移除該對話下「屬於 owner 的最早一筆」鉤子（FIFO——
  /// 輪是依序起、依序收的，先 start 的先 finish）。owner=null 的條目視為
  /// 任何擁有者都可出隊（相容未帶 owner 的 registerStop 呼叫）。
  ///
  /// 誠實邊界：同 owner 兩輪「後輪先收場」時 FIFO 會錯配（後輪 finish 出掉
  /// 前輪那筆）。錯配後果有限：前輪鉤子殘留至前輪 finish 才清（鉤子本體
  /// 是冪等 stopThinking），後輪鉤子早一步失效（後輪已收場，本就該失效）。
  void _dequeueStopFor(String conversationId, Object? owner) {
    final queue = _runningStops[conversationId];
    if (queue == null || queue.isEmpty) return;
    final idx = queue.indexWhere(
        (e) => identical(e.owner, owner) || e.owner == null || owner == null);
    if (idx >= 0) queue.removeAt(idx);
    if (queue.isEmpty) _runningStops.remove(conversationId);
  }

  /// 某對話是否正在跑 loop（AgentLoop 生命週期真相）。
  bool isRunning(String conversationId) =>
      _activities.containsKey(conversationId);

  /// 目前所有運行中的對話 id（測試/除錯用）。
  List<String> get runningIds => _activities.keys.toList();

  String? stageOf(String conversationId) =>
      _activities[conversationId]?.stage;

  String? stageDetailOf(String conversationId) =>
      _activities[conversationId]?.stageDetail;

  // ── [夥伴七狀態詞表 2026-12-22] listening 心跳軌 ──────────────────
  // 語音全雙工是 per-panel 實例（VoiceEngine/VoiceLiveController 無全域單例），
  // 由持有語音活的 UI 打拍子（voiceListeningBeat，panel 的 VoiceEngine
  // 狀態回調驅動）。拍子有時效（_listeningBeatTtl）：語音活結束/panel
  // 銷毀後自動失效，不會留幽靈燈。這是 listening 態的真實事件源——
  // 無心跳＝不宣稱聆聽（誠實鐵則）。
  final Map<String, DateTime> _listeningBeats = {};

  static const Duration _listeningBeatTtl = Duration(seconds: 3);

  /// 語音全雙工進行中打拍子（panel 的 VoiceEngine 狀態回調呼叫）。
  /// loop 在跑的對話不宣稱 listening（thinking/working 優先，見 isVoiceListening）。
  void voiceListeningBeat(String conversationId) {
    _listeningBeats[conversationId] = DateTime.now();
    notifyListeners();
  }

  /// 明確結束聆聽態（語音活狀態變遷離開 listening 時呼叫；沒呼叫也會靠 TTL 失效）。
  void voiceListeningEnd(String conversationId) {
    if (_listeningBeats.remove(conversationId) != null) notifyListeners();
  }

  /// [測試接縫] 餵指定時間戳的心跳（測 TTL 過期邏輯，免真等 3 秒）。
  @visibleForTesting
  void seedListeningBeatForTest(String conversationId, DateTime at) {
    _listeningBeats[conversationId] = at;
  }

  /// 某對話是否處於 listening（心跳未過期；loop 在跑時 thinking/working 優先）。
  bool isVoiceListening(String conversationId) {
    final beat = _listeningBeats[conversationId];
    if (beat == null) return false;
    if (DateTime.now().difference(beat) > _listeningBeatTtl) return false;
    return !_activities.containsKey(conversationId);
  }

  /// 近況日誌唯讀視圖（切回對話時 panel 用它接續顯示）。
  List<String> logsOf(String conversationId) =>
      List.unmodifiable(_activities[conversationId]?.logs ?? const []);

  /// loop 開始（sendMessage / executeBridgeAction 起點呼叫）。
  /// 冪等但認主：已在跑又有人 start（例：切回對話後新 controller 又發訊息）
  /// → 擁有權轉給最後 start 者、日誌保留；舊 loop 的 finish 因認主失敗
  /// 不會誤熄新 loop 的燈（新 loop 收尾時才真正銷帳）。
  void start(String conversationId, Object owner) {
    final existing = _activities[conversationId];
    if (existing != null) {
      if (!identical(existing.owner, owner)) {
        existing.owner = owner;
        notifyListeners();
      }
      return;
    }
    _activities[conversationId] = ConversationActivity(owner: owner);
    notifyListeners();
  }

  /// 即時階段更新（controller onStage 轉發）。未 start 過的對話自動補 start
  /// （防 stage 先於 start 到達的時序）。
  void setStage(String conversationId, String? stage, {String? detail}) {
    final activity =
        _activities.putIfAbsent(conversationId, ConversationActivity.new);
    activity.stage = stage;
    activity.stageDetail = detail;
    notifyListeners();
  }

  /// 近況一行（💭 snippet / 🔧 工具完成）。
  void log(String conversationId, String line) {
    if (line.isEmpty) return;
    final activity =
        _activities.putIfAbsent(conversationId, ConversationActivity.new);
    activity.logs.add(line);
    if (activity.logs.length > _logCap) {
      activity.logs.removeRange(0, activity.logs.length - _logCap);
    }
    notifyListeners();
  }

  /// loop 結束（回覆落檔／stop／錯誤收尾呼叫）。認主銷帳：只有擁有者
  /// （或 owner=null 的純狀態收尾）才熄燈——舊 loop 誤熄新 loop 的防禦。
  void finish(String? conversationId, {Object? owner}) {
    if (conversationId == null) return;
    final activity = _activities[conversationId];
    if (activity == null) return;
    if (owner != null && !identical(activity.owner, owner)) {
      // 非擁有者收尾（例：切回後新 loop 已接手）——不熄燈，留給真擁有者。
      // [P2] 也不出隊 stop：後輪（新擁有者）的鉤子不得被前輪收尾刪掉。
      return;
    }
    _dequeueStopFor(conversationId, owner ?? activity.owner);
    _listeningBeats.remove(conversationId); // 七狀態詞表：銷帳一併清心跳
    _activities.remove(conversationId);
    notifyListeners();
  }

  /// 在冊條目快照（純讀、零 notify、零 side-effect）——[急救刀 E4 2026-12-25]
  /// GET /loop_vitals 診斷面用：快照不碰任何狀態。
  /// stage 現值＋owner 有無（start 必帶 owner；setStage 補 start 者 owner=null）。
  Map<String, ({String? stage, bool hasOwner})> snapshotEntries() => {
        for (final e in _activities.entries)
          e.key: (stage: e.value.stage, hasOwner: e.value.owner != null),
      };

  @visibleForTesting
  void clearAllForTest() {
    _activities.clear();
    _listeningBeats.clear();
    _runningStops.clear();
  }
}
