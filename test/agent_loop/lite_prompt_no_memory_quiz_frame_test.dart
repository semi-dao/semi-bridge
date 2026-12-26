// lite_prompt_no_memory_quiz_frame_test.dart
// [刀B 2026-12-26] lite prompt 去「記憶題」框架——文案契約鎖
//
// 病歷（偵察定讞）：agent_loop._buildLiteSystemPrompt 把任務重新框架成
// 「回答記憶題」——規則 1-3 讓記憶卡變成答案邊界，且明寫「純記憶題／純
// 聊天不需要工具，直接回覆」→ 模型被框成不動手的問答機（51/68 輪零工具，
// 含使用者明確下執行指令的輪次）。
//
// 修法（保持 lite 初衷＝減 token，不換行為框架）：
//   · 標題「回答規則（記憶題）」→「回答規則」（拆掉框架本身）
//   · 規則 1：記憶卡是「參考資料，不是答案邊界」
//   · 規則 2：「記憶沒有」≠「任務不用做」
//   · 規則 4：升級口從「說〔需要工具〕」改為「配備內有可用工具就呼叫」
//   · 刪掉「純記憶題／純聊天不需要工具，直接回覆」
//
// 本測試鎖文案契約（字串斷言），不鎖行為——行為面要靠 live 驗證。
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';

/// 一次性 LLM client——本測不跑 run()，只要能建出 AgentLoop 實例。
class _NoopLlm implements AgentLoopLLMClient {
  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
      {List<Map<String, dynamic>>? tools}) async =>
      '';

  @override
  Map<String, dynamic> get lastRoute => const {};
}

void main() {
  late AgentLoop loop;

  setUp(() {
    loop = AgentLoop(
      toolRegistry: AgentToolRegistry(),
      llmClient: _NoopLlm(),
    );
  });

  const toolKit = '# 本次任務配備（精靈依任務挑選）\n'
      'read_app_log: 讀 App 日誌\n';

  group('[刀B] lite prompt 去「記憶題」框架', () {
    test('① 標題不再把任務框成「記憶題」', () {
      final p = loop.buildLiteSystemPromptForTest(toolKit);
      expect(p, isNot(contains('# 回答規則（記憶題）')),
          reason: '「記憶題」標題＝把執行任務重新框架成問答題的病根');
      expect(p, contains('# 回答規則'), reason: '規則段本身必須保留');
      expect(p, isNot(contains('記憶題')),
          reason: '「記憶題」三字整份 prompt 不得殘留（含規則與工具段）');
    });

    test('② 規則 1：記憶卡是參考資料，不是答案邊界', () {
      final p = loop.buildLiteSystemPromptForTest(toolKit);
      expect(p, contains('參考資料'), reason: '必須明寫「參考」語義');
      expect(p, contains('不是答案邊界'),
          reason: '必須明寫拆掉答案邊界（規則 1-3 的病根）');
      expect(p, isNot(contains('優先依它回答')),
          reason: '「優先依它回答」＝記憶卡變成答案邊界的舊措辭，必須拔除');
    });

    test('③ 規則 2：「記憶沒有」不等於「任務不用做」', () {
      final p = loop.buildLiteSystemPromptForTest(toolKit);
      expect(p, contains('記憶中沒有這個紀錄'),
          reason: '誠實語義保留——不編造不腦補是既有鐵則');
      expect(p, contains('不等於「任務不用做」'),
          reason: '必須明寫切開「記憶闕如」與「免動手」的錯誤連動');
      expect(p, contains('需要動手就呼叫工具'),
          reason: '規則 2 必須給出動作出口（查／呼叫工具）');
    });

    test('④ 規則 4 升級口：配備內有可用工具就呼叫（〔需要工具〕不再是第一順位）', () {
      final p = loop.buildLiteSystemPromptForTest(toolKit);
      final rule4 = p
          .split('\n')
          .firstWhere((l) => l.startsWith('4. '), orElse: () => '');
      expect(rule4, isNotEmpty, reason: '規則 4 必須存在');
      // 順序契約：呼叫工具的指令必須出現在升級口之前——先教動手，再教喊缺。
      expect(rule4.indexOf('就用工具呼叫格式直接呼叫'),
          lessThan(rule4.indexOf('〔需要工具〕')),
          reason: '規則 4 必須「先呼叫、後喊缺」；順序反過來＝模型學會先喊缺');
      expect(rule4, contains('配備清單裡有能完成任務的工具'),
          reason: '規則 4 的主語必須是「有工具就用」，不是「工具不足就喊」');
      expect(rule4, contains('系統會自動為你升級'),
          reason: '升級機制說明保留（既有行為，不是本刀要拆的）');
    });

    test('⑤ 病根句必須消失：「不需要工具，直接回覆」', () {
      final p = loop.buildLiteSystemPromptForTest(toolKit);
      expect(p, isNot(contains('不需要工具，直接回覆')),
          reason: '這句＝明確批准「不動手」，51/68 輪零工具的直接病根');
      expect(p, isNot(contains('純記憶題')),
          reason: '「純記憶題」分類＝把任務貼上免動手標籤');
      expect(p, isNot(contains('純聊天不需要工具')),
          reason: '同病根的變體寫法也要擋（防未來換句話寫回來）');
    });

    test('⑥ 新句必須在：執行指令輪不得改成文字描述', () {
      final p = loop.buildLiteSystemPromptForTest(toolKit);
      expect(p, contains('不得改成文字描述'),
          reason: '必須有明確的反文字描述鐵則');
      expect(p, contains('做／查／開／列／跑／改'),
          reason: '執行動詞清單必須在（讓小模型好辨認「這是執行輪」）');
    });

    test('⑦ lite 初衷不改：仍是替換式精簡 prompt（含工具呼叫格式＋配備）', () {
      final p = loop.buildLiteSystemPromptForTest(toolKit);
      // 減 token 不換行為框架——lite 的結構性元件一個都不能掉。
      expect(p, contains('# 你的身份'));
      expect(p, contains('# 工具呼叫格式（唯一正確方式）'));
      expect(p, contains('<<<tool_call>>>'),
          reason: 'lite 範例必須用正典三箭頭（與 parser _startMarker 同款）——'
              '兩箭頭變體是小模型學錯格式的來源');
      expect(p, contains('<<<tool_call_end>>>'));
      expect(p, isNot(contains('<<<tool_call>>{')),
          reason: '兩箭頭變體不得殘留（全庫其他 11 處皆三箭頭，lite 是唯一例外）');
      expect(p, contains(toolKit), reason: '配備清單必須原樣帶入');
      expect(p, contains('【白話鐵則】'), reason: '白話鐵則保留（非本刀標的）');
      // 精簡度契約：lite prompt 不得膨脹成全裝等級。
      expect(p.length, lessThan(2500),
          reason: 'lite prompt 必須維持精簡（q38n 指令遵循上限 ~1.5-2K chars）；'
              '超過＝本刀文案寫太長，吃掉 lite 初衷');
    });

    test('⑧ modeDiscipline 仍注入尾部（模式紀律不因改文案掉落）', () {
      const discipline = '# 聊天模式紀律（測試模式）\n\n測試紀律段。';
      final p = loop.buildLiteSystemPromptForTest(toolKit,
          modeDiscipline: discipline);
      expect(p, contains(discipline),
          reason: '模式紀律段必須保留（2026-12-04 DGX 工程模式對策的既有修法）');
      expect(p.indexOf(discipline), greaterThan(p.indexOf('<<<tool_call_end>>>')),
          reason: '模式段維持在尾部（離 user 訊息最近＝模型必讀位）');
    });

    test('⑨ 人格段仍注入（2026-12-03 lite 人格回歸不得被本刀破壞）', () {
      const persona = '你是小橋——溫暖、愛開玩笑。';
      final p = loop.buildLiteSystemPromptForTest(toolKit,
          companionPersona: persona);
      expect(p, contains('# 你的人格（覆蓋前述一切身份描述）'));
      expect(p, contains(persona));
    });
  });
}
