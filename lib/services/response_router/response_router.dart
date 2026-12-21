// [W3 A案 第一刀 2026-11-25] 回應路由器骨架——「誰回」決策層（零模型）
//
// 藍本：/tmp/w3_recon/report.md §二接縫圖＋§四最小刀。設計藍圖同 OpenMausBot
// docs/decision-model.md：fail-open to lead ＋ 連續 20 次自動降級（降級動作
// v2 接，本刀只埋計數器）。
//
// 決策鏈（純函式規則鏈，A 案零 LLM）：
//   1. @mention 直指：訊息含「@成員名」（大小寫不拘）→ 該成員
//      （多名同時被 @ → 不猜，回退 lead——多名→lead 是拍板規則）
//   2. [Classifier 縫] ResponseClassifier 介面已預留；A 案=null 實作
//      ＝永久走 lead（v2 換 decision_head 型 softmax 頭，K1 同款形態）
//   3. fail-open：以上皆無匹配→leadId。**絕不回 null 卡死**（membership
//      存在時 respondent 必非 null）。
//
// 治理語義：每次決策帶 source（mention / classifier / fallback_lead），
// 落地時可標記進路由來源；連續 fallback 計數器（getFallbackStreak）
// 是模型時代的降級伏筆——streak≥20（[degradeThreshold]）v2 觸發自動降級
// ＋對話內插系統提示。
//
// 指紋定律相容（report §一事實2）：輸出 respondent＝companionId，直接餵
// 既有 Message.speakerId，UI 顯示層零改動。
//
// 本檔零 DB／零 flutter import（除 debugPrint 免）、可直接單測。

import 'group_membership.dart';

/// 決策來源標記（落地/自檢用；v2 只是把 fallback_lead 換成 classifier）。
enum ResponderSource {
  /// @mention 直指命中
  mention,

  /// 分類器判定（A 案永不出現——classifier=null）
  classifier,

  /// fail-open 回退 lead（含無匹配、壞輸入、多名 @）
  fallbackLead,

  /// 該對話無 membership 紀錄（非群組對話）——不表態，呼叫端沿用原 companion
  noMembership,
}

/// 一條路由決策。
class RouteDecision {
  /// 誰回。membership 存在時**永不為 null**（fail-open 契約）；
  /// 僅 [ResponderSource.noMembership]（查無群組）時為 null＝不表態語義。
  final String? respondent;
  final ResponderSource source;

  /// 決策當下的連續 fallback streak（自檢/告警快照用）
  final int fallbackStreak;

  const RouteDecision({
    required this.respondent,
    required this.source,
    required this.fallbackStreak,
  });

  @override
  String toString() =>
      'RouteDecision(respondent: $respondent, source: ${source.name}, '
      'streak: $fallbackStreak)';
}

/// [Classifier 縫] 分類器介面——A 案先 null 實作（欄位恆 null＝永久走 lead）。
///
/// v2 實作方向（report §二第三條路）：K1 同款純 Dart softmax 決策頭
/// （標籤從二元起步：lead vs 指定夥伴），confidence 不足才 escalate。
/// 同步介面刻意向——微秒級矩乘不需要 async。
abstract class ResponseClassifier {
  /// 回傳選定 companionId；null＝無意見（fail-open 續走 lead 鏈）。
  String? classify(String message, GroupMembership membership);
}

/// 回應路由器（單例；比照 BehaviorTraceHook 一行級 hook pattern）。
class ResponseRouter {
  ResponseRouter._();
  static final ResponseRouter instance = ResponseRouter._();

  /// 總開關（比照 W1 BehaviorTraceHook：`enabled=false` 預設關＝零行為變化零開銷）。
  /// 本刀接縫尚未落地（誠實申報見測試檔尾註），旗標先就位。
  bool enabled = false;

  /// 連續多少次 fail-open 觸發自動降級（改良條款：OpenMausBot 原版 20）。
  /// 本刀只埋計數與閾值判定，降級動作（停路由＋系統提示＋回報）v2 接。
  static const int degradeThreshold = 20;

  /// 分類器（A 案＝null＝永久走 lead）。v2 注入 decision_head 型實作。
  ResponseClassifier? classifier;

  /// groupId → 連續 fail-open 計數器（純記憶體，重啟歸零可接受：
  /// 降級是軟告警不是狀態機）。
  final Map<String, int> _fallbackStreaks = {};

  /// 核心決策：這個群組收到 [message] 該誰回？
  ///
  /// - membership 查無 → [ResponderSource.noMembership]，respondent=null
  ///   （不表態；呼叫端沿用對話原 companion，語義＝行為不變）。
  /// - membership 存在 → respondent **永不為 null**：
  ///   @mention 單命中→該成員；多名@/無@/classifier 無意見→leadId。
  RouteDecision decideResponder(String? groupId, String message) {
    final membership = GroupMembershipStore.instance.find(groupId);
    if (membership == null) {
      // 非群組對話（groupId null 或尚未建 membership）——不表態
      return const RouteDecision(
          respondent: null,
          source: ResponderSource.noMembership,
          fallbackStreak: 0);
    }

    // (1) @mention 直指（大小寫不拘）。多名同時被 @ → 不猜，回退 lead。
    final mentioned = _mentionedMember(message, membership);
    if (mentioned != null) {
      _fallbackStreaks[membership.groupId] = 0; // 直指命中＝降級鏈中斷
      return RouteDecision(
        respondent: mentioned,
        source: ResponderSource.mention,
        fallbackStreak: getFallbackStreak(membership.groupId),
      );
    }

    // (2) [Classifier 縫] A 案 classifier=null → 跳過，直落 fail-open
    final classified = classifier?.classify(message, membership);
    if (classified != null && membership.contains(classified)) {
      _fallbackStreaks[membership.groupId] = 0;
      return RouteDecision(
        respondent: classified,
        source: ResponderSource.classifier,
        fallbackStreak: getFallbackStreak(membership.groupId),
      );
    }

    // (3) fail-open → leadId（永遠回傳 lead，絕不卡死）
    _fallbackStreaks[membership.groupId] =
        (_fallbackStreaks[membership.groupId] ?? 0) + 1;
    return RouteDecision(
      respondent: membership.leadId,
      source: ResponderSource.fallbackLead,
      fallbackStreak: getFallbackStreak(membership.groupId),
    );
  }

  /// 連號 fail-open 計數讀取（v2 降級動作的輸入）。
  int getFallbackStreak(String groupId) => _fallbackStreaks[groupId] ?? 0;

  /// 是否已達降級閾值（本刀只判定，動作 v2 接）。
  bool isDegradeTriggered(String groupId) =>
      getFallbackStreak(groupId) >= degradeThreshold;

  /// 測試/重置用：清計數器。
  void debugResetStreaks() => _fallbackStreaks.clear();

  // ── 內部 ──

  /// 回被 @ 的單一成員 id；0 名或 ≥2 名 → null（多名→lead 拍板規則）。
  /// 比對集合＝登記名（memberNames）＋ id 字面，大小寫不拘。
  static String? _mentionedMember(String message, GroupMembership m) {
    final lower = message.toLowerCase();
    String? hit;
    var multi = false;
    for (final id in m.memberIds) {
      final names = {id, m.memberNames[id] ?? ''}
          .where((n) => n.isNotEmpty)
          .map((n) => n.toLowerCase())
          .toSet();
      final matchedHere =
          names.any((n) => lower.contains('@$n') && _isWordBounded(lower, '@$n'));
      if (matchedHere) {
        if (hit != null && hit != id) multi = true;
        hit ??= id;
      }
    }
    return multi ? null : hit;
  }

  /// 簡易詞界：@name 後必須非 [字母數字]（或字串尾），防 @abc 誤命中 @ab。
  static bool _isWordBounded(String lower, String target) {
    var idx = lower.indexOf(target);
    while (idx >= 0) {
      final end = idx + target.length;
      final ok = end >= lower.length || !_isAlnum(lower.codeUnitAt(end));
      if (ok) return true;
      idx = lower.indexOf(target, idx + 1);
    }
    return false;
  }

  static bool _isAlnum(int r) => (r >= 0x30 && r <= 0x39) ||
      (r >= 0x41 && r <= 0x5a) ||
      (r >= 0x61 && r <= 0x7a);
}
