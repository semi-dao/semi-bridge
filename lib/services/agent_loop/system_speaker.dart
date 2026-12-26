// system_speaker.dart
// [刀S 2026-12-26 指紋定律] 系統訊息身分——單一真相源。
//
// 病例（12-26 10:51 Blue 實測抓包）：看門狗咬合落盤的紅字
// 「這輪卡住了…我自動重發一次」在對話串顯示的署名是「AI」。
// 那則訊息不是夥伴講的、不是小橋講的，是 App 自體（controller）
// 落的系統語意訊息。指紋定律：每則訊息落地即簽名，誰說的必須
// 真話；「AI」這種無身分 fallback＝使用者混淆源。
//
// 修法：系統類訊息統一帶 speakerId=kSystemSpeakerId（資料層），
// UI 顯示名統一由此查（kSystemSpeakerName＝「系統」）。
// UI 層不得硬編碼——與 native-agent→「原生 Agent」同一套慣例。
//
// 純函數、零依賴：可單元測、可被 source 一致性守衛引用。
import '../../widgets/trust/agent_glyph.dart';

/// 系統訊息 speakerId（資料層身分——Message.speakerId 用）
const String kSystemSpeakerId = 'system';

/// 系統訊息 UI 顯示名
const String kSystemSpeakerName = '系統';

/// native-agent 系列（既有指紋定律 2026-10-16 先例）
const String kNativeAgentSpeakerId = 'native-agent';
const String kNativeAgentSpeakerName = '原生 Agent';

/// 由 speakerId 解出 UI 顯示名——純函數。
///
/// 查表順序：system → native-agent → 夥伴（companionNameOf 回呼）→
/// 「系統」終端 fallback（**永不回「AI」**——無身分顯示＝混淆源；
/// 未知來源歸「系統」是誠實的保守值：它至少不是某位夥伴說的）。
///
/// [companionNameOf] 由呼叫端注入（UI 層用 CompanionStore().getById），
/// 本檔不依賴 store——保持純函數可測。
String resolveSpeakerName(
  String? speakerId, {
  required String? Function(String speakerId) companionNameOf,
}) {
  if (speakerId == null || speakerId.isEmpty) return kSystemSpeakerName;
  if (speakerId == kSystemSpeakerId) return kSystemSpeakerName;
  if (speakerId == kNativeAgentSpeakerId) return kNativeAgentSpeakerName;
  return companionNameOf(speakerId) ?? kSystemSpeakerName;
}

/// 系統訊息的指紋章——AgentGlyph 用的 name（決定底色/形狀）。
/// 系統身分不是 native-agent（不搶品牌紫），由 seed 自成指紋。
String systemGlyphName(String? speakerId) =>
    resolveSpeakerName(speakerId, companionNameOf: (_) => null);

/// [指紋定律延伸] AgentGlyphSeed 的系統身分判定——與 isNative 同層。
extension AgentGlyphSeedSystem on AgentGlyphSeed {
  /// system 身分——灰藍中性色（App 自體，非人格）
  bool get isSystem => name == kSystemSpeakerName;
}
