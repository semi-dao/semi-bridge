// sop_gate.dart
// [SOP.md 刀② 60分檔 2026-12-10] gate: human_signoff → DecisionCard 停車
//
// 案卷：作戰室/BRIDGE/SOPmd刀②執行層-開工令-v1.md §三
// 行為：
//   runner 跑到 gate unit → 停車 → 開拍板卡（DecisionCardStore 既有組件）
//   拍板通過 → 續跑；拒絕 → trail 記 '!' 停在該 unit（擱置語意）
//
// requireAuth 預設 false（開工令§三：SOP gate 卡＝拍板語意非敏感操作；
// gate: system_auth 留給 contract 未來擴充，本案不做）。
//
// 介面設計：卡片即決策載體（DecisionCardStore 案卷「卡片本身就是去重
// 真相源」）——SOP gate 卡用專屬 categoryKey（sop:<root>:<unitId>），
// 同一 gate 未結案時不重開（治重複開卡）。agent 端走既有
// decision_cards / decision_propose / decision_resolve 工具三件套，
// 零新 UI、零平行真相源。

import 'package:flutter/foundation.dart';

import '../compass/decision_card_store.dart';
import 'sop_contract.dart';

/// SOP gate 流程——把 runner 停車點變成一張拍板卡。
class SopGateFlow {
  final DecisionCardStore store;

  SopGateFlow({DecisionCardStore? store})
      : store = store ?? DecisionCardStore.instance;

  /// gate 卡的 categoryKey（去重錨點：同 SOP 同 unit 未結案不重開）。
  static String categoryKeyFor(SopContract contract, String unitId) =>
      'sop:${contract.name}:$unitId';

  /// 開拍板卡（runner 停車時呼叫）。
  ///
  /// 回傳 null＝開卡失敗或同 gate 已有未結案卡（冪等——不重開；
  /// 既有卡讓使用者繼續拍，不產生第二張）。成功＝新卡。
  DecisionCard? openGateCard(SopContract contract, SopUnit gateUnit) {
    // 同 gate 已有未結案卡 → 直接回那張（續跑重進不爆卡）
    final existing =
        store.unresolvedCardFor(categoryKeyFor(contract, gateUnit.id));
    if (existing != null) {
      debugPrint('[SopGate] gate ${gateUnit.id} 已有未結案卡 ${existing.id}'
          '——沿用不重開');
      return existing;
    }
    final card = store.tryOpenCard(
      title: 'SOP 拍板：${gateUnit.title}',
      body: _cardBody(contract, gateUnit),
      categoryKey: categoryKeyFor(contract, gateUnit.id),
      source: 'sop_runner', // 執行層開卡（區別 daytime_heartbeat/dream）
      // requireAuth 預設 false（開工令§三：簽核=拍板語意，非敏感操作）
    );
    if (card == null) {
      debugPrint('[SopGate] 開卡失敗（store 未初始化或 DB 異常）——誠實回 null');
    }
    return card;
  }

  /// 查某 gate 的未結案卡（外部輪詢/續跑判斷用）。
  DecisionCard? pendingCardFor(SopContract contract, String unitId) =>
      store.unresolvedCardFor(categoryKeyFor(contract, unitId));

  /// 拍板結果判定（卡片結案狀態 → runner 續跑/擱置）。
  ///
  /// - 卡還未結案（open/awaiting_decision/…）→ null＝還沒拍板（等）
  /// - closeReason resolved（chosen 拍板續跑）→ true＝通過
  /// - closeReason dismissed（先不處理）→ false＝拒絕擱置（trail '!'）
  bool? gateDecisionFor(SopContract contract, String unitId) {
    final card = _closedCardFor(contract, unitId);
    if (card == null) return null;
    return card.closeReason == 'resolved';
  }

  DecisionCard? _closedCardFor(SopContract contract, String unitId) {
    final key = categoryKeyFor(contract, unitId);
    // 未結案 → 還沒拍板
    if (store.unresolvedCardFor(key) != null) return null;
    // 已結案 → 從歷史卡找最近一張（cardsForGc 全量，倒序取第一）
    for (final c in store.cardsForGc()) {
      if (c.categoryKey == key) return c;
    }
    return null;
  }

  static String _cardBody(SopContract contract, SopUnit gateUnit) {
    final buf = StringBuffer();
    buf.writeln('SOP「${contract.name}」執行到 gate 單元，需要拍板：');
    buf.writeln('單元：${gateUnit.id} — ${gateUnit.title}');
    if (gateUnit.inputs.isNotEmpty) {
      buf.writeln('上游產物：${gateUnit.inputs.join('、')}');
    }
    if (gateUnit.outputs.isNotEmpty) {
      buf.writeln('拍板通過後產出：${gateUnit.outputs.join('、')}');
    }
    buf.writeln('通過＝續跑後續單元；先不處理＝擱置（trail 記「!」）。');
    return buf.toString();
  }
}
