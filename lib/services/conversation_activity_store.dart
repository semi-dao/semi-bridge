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

class ConversationActivityStore extends ChangeNotifier {
  ConversationActivityStore._();

  static final ConversationActivityStore instance =
      ConversationActivityStore._();

  static const int _logCap = 200;

  final Map<String, ConversationActivity> _activities = {};

  /// [切對話思考狀態 2026-11-27] 运行中 controller 登記表——panel 切走重建後
  /// 新 controller 的 isLoading 是 false，但停止鍵必須能打進「真正在跑的
  /// 那個 controller」（舊實例的 _isLoading，agent_loop isCancelled 看它）。
  final Map<String, void Function()> _runningStops = {};

  /// controller 生命週期掛鉤：start 登記 stop 鉤子，finish 除名。
  void registerStop(String conversationId, void Function() stop) {
    _runningStops[conversationId] = stop;
  }

  /// 对该對話发出停止（打進真正運行中的 controller）。回傳是否直擊成功。
  bool requestStop(String conversationId) {
    final stop = _runningStops[conversationId];
    if (stop == null) return false;
    stop();
    return true;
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
      return;
    }
    _runningStops.remove(conversationId);
    _activities.remove(conversationId);
    notifyListeners();
  }

  @visibleForTesting
  void clearAllForTest() {
    _activities.clear();
  }
}
