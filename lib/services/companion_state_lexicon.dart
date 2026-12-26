// [夥伴七狀態詞表 2026-12-22] 夥伴運行狀態的單一詞表真相源
//
// 借鑑 Freefall 的 BuddyState 語彙，但每個狀態都綁「我們自己的真實進程」——
// 沒有事件源的狀態只保留詞條、不硬造事件（誠實鐵則）。
//
// 七態：
//   idle      閒置    —— 無運行中進程（store 查無活動時的預設態，UI 派生，非寫入態）
//   listening 聆聽中  —— 語音全雙工進行中（VoiceEngine/VoiceLiveController 的
//                        listening 態；由持有語音活的 UI 週期性 heartbeat 進 store，
//                        見 voiceListeningBeat。語音引擎是 per-panel 實例、無全域
//                        單例可掛，故走短時效心跳而非長駐 stage，避免語音活結束後
//                        燈還亮著的幽靈態）
//   thinking  思考中  —— AgentLoop LLM 思考中（onStage 'thinking'，既有）
//   working   執行中  —— 工具執行中（onStage 'tool_start'/'tool_done'/'retry'/
//                        'intent_ack' 的歸類態；'paused' 由 Esc 安全機制寫入，既有）
//   paused    暫停中  —— Esc 暫停閘門生效中（escape_safety_service 既有寫入，勿重複造）
//   waiting   等待你  —— Agent 明確等使用者拍板：危險指令確認閘開啟中
//                        （confirm_countdown_service 為第一個真實事件源；
//                        待決策事項等其他來源日後接上同一態）
//   error     出錯了  —— onStage 'error'（既有；'timeout' 歸入此態顯示）
//
// 對映語彙（既有 stage 字串 → 七態）純邏輯在 stageToCompanionState()，
// 零 Flutter、單元測全覆蓋。UI 顯示面走 companionStateVisual()。
//
// ⚠️ 'paused' 的寫入端在 escape_safety_service.dart（'paused' 字串），
//    詞表改動兩邊要一起對齊。

import 'package:flutter/material.dart';

import 'conversation_activity_store.dart';
import '../theme/bridge_design_system.dart';
import '../theme/tier.dart';
import '../theme/tier_style.dart';

/// 夥伴七狀態
enum CompanionState {
  idle,
  listening,
  thinking,
  working,
  paused,
  waiting,
  error,
}

/// 既有 stage 字串 → 七態的對映（純 Dart，可單測）。
///
/// 未列於詞表的未知 stage（含 null）回 null，由呼叫端 fallback
/// （比照各 UI 既有 `else` 分支，不改寫未收編的語彙）。
CompanionState? stageToCompanionState(String? stage) {
  switch (stage) {
    case 'thinking':
      return CompanionState.thinking;
    case 'tool_start':
    case 'tool_done':
    case 'retry':
    case 'intent_ack':
      return CompanionState.working;
    case 'paused':
      return CompanionState.paused;
    case 'waiting':
      return CompanionState.waiting;
    case 'timeout':
    case 'error':
      return CompanionState.error;
    default:
      return null; // 未知語彙——不硬套七態，呼叫端走既有 fallback
  }
}

/// 某對話的七態查詢（UI 顯示面唯一入口，純邏輯可單測）：
/// 1. 該對話有 confirm 倒數掛著（pendingConfirmOf 非 null）→ waiting
///    （waiting 的真實事件源之一：危險指令確認閘開啟中）
/// 2. 有運行中活動 → stage 對映（未知 stage fallback working）
/// 3. listening 心跳未過期 → listening
/// 4. 其餘 → idle
///
/// confirmPendingProvider 為 Slice 2 的鬆耦合接縫（late wiring 不互 import），
/// 未注入時跳過步驟 1。
CompanionState? companionStateFor(
  String conversationId, {
  required ConversationActivityStore store,
  bool Function(String conversationId)? confirmPendingProvider,
}) {
  if (confirmPendingProvider != null &&
      confirmPendingProvider(conversationId)) {
    return CompanionState.waiting;
  }
  if (store.isRunning(conversationId)) {
    return stageToCompanionState(store.stageOf(conversationId)) ??
        CompanionState.working;
  }
  if (store.isVoiceListening(conversationId)) {
    return CompanionState.listening;
  }
  return CompanionState.idle;
}

/// 七態顯示視覺（label 走 Tier、顏色走 BridgeDSColors token——AGENTS.md 鐵則）。
///
/// 燈行為沿用既有語彙，不新造動畫系統：
///   idle      靜止灰點（無動畫）
///   listening 脈動藍點（BridgePulseDot）
///   thinking  脈動藍點（與現行運行燈同款）
///   working   脈動藍點（intent_ack 例外＝脈動黃燈，比照既有黃燈先例）
///   paused    靜止黃燈（暫停＝不動，色彩承載狀態，reduced-motion 友善）
///   waiting   呼吸紫點（BridgeBreathLine 語彙＋脈動點，「等待你」的柔性吸引）
///   error     靜止紅點（無動畫）
class CompanionStateVisual {
  final String label;
  final Color color;

  /// 燈型：pulse＝BridgePulseDot 脈動；static＝靜止圓點；breath＝呼吸。
  final String light;

  /// 是否配 spinner（比照現行 thinking/intent_ack 輪的進度環先例）。
  final bool spinner;

  const CompanionStateVisual({
    required this.label,
    required this.color,
    required this.light,
    this.spinner = false,
  });
}

/// 七態 → 視覺（顏色需 context 取 token，故為函式而非 const 表）。
CompanionStateVisual companionStateVisual(
  BuildContext context,
  CompanionState state, {
  String? rawStage,
}) {
  final ds = BridgeDSColors.of(context);
  switch (state) {
    case CompanionState.idle:
      return CompanionStateVisual(
        label: '閒置',
        color: ds.textMuted,
        light: 'static',
      );
    case CompanionState.listening:
      return CompanionStateVisual(
        label: '聆聽中',
        color: ds.accentBlue,
        light: 'pulse',
        spinner: true,
      );
    case CompanionState.thinking:
      return CompanionStateVisual(
        label: '思考中',
        color: ds.accentBlue,
        light: 'pulse',
        spinner: true,
      );
    case CompanionState.working:
      // intent_ack（宣告未行動自動續跑）維持既有黃燈語彙
      if (rawStage == 'intent_ack') {
        return CompanionStateVisual(
          label: '執行中',
          color: ds.accentYellow,
          light: 'pulse',
          spinner: true,
        );
      }
      return CompanionStateVisual(
        label: '執行中',
        color: ds.accentBlue,
        light: 'pulse',
      );
    case CompanionState.paused:
      return CompanionStateVisual(
        label: '暫停中',
        color: ds.accentYellow,
        light: 'static',
      );
    case CompanionState.waiting:
      return CompanionStateVisual(
        label: '等待你',
        color: ds.accentPurple,
        light: 'breath',
      );
    case CompanionState.error:
      return CompanionStateVisual(
        label: '出錯了',
        color: ds.accentRed,
        light: 'static',
      );
  }
}

/// 七態共用量規——狀態燈旁小字 label（10px，比照兩處側欄先例的
/// 「思考中/尚未執行」小字規格；label 字體底層走 Tier.cardBody）。
class CompanionStateLabel extends StatelessWidget {
  final CompanionStateVisual visual;

  const CompanionStateLabel({super.key, required this.visual});

  @override
  Widget build(BuildContext context) {
    return Text(
      visual.label,
      style: TierStyle.of(context, Tier.cardBody)
          .toTextStyle()
          .copyWith(color: visual.color, fontSize: 10),
    );
  }
}
