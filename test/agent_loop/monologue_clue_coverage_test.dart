// [線索覆蓋補滿 2026-11-29 驗證任務] _clueEn 本地化表覆蓋測試
//
// 背景：_clueEn 原本只有 6 條（對應 _extractClueZh 舊六規則）。
// 本次把攔截場景常見英文獨白關鍵詞補滿：_extractClueZh 新增規則 7-14
// （重試/查詢/錯誤/等使用者/調整做法/最終交付/參數/重寫），_clueEn 同步
// 補 8 條 en 映射。本檔鎖三件事：
// ① 每條新線索：英文獨白樣本 → extractClue 抽出對應中文線索
// ② 每條新線索：language:'en' 時回英文（查表命中，非 fail-open 殘留中文）
// ③ 既有 6 條 + 新 8 條 = 14 條全表：localizeClue(zh,'en') 不回原文
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/monologue_guard.dart';

/// (英文獨白樣本, 中文線索, 英文線索)——樣本刻意避開規則 1-6 的關鍵詞，
/// 確保走的是新增規則 7-14（否則舊規則先吃掉，測不到新分支）。
const _newCases = <(String, String, String)>[
  // 7. 重試（retry / once more）
  ('Let me try that once more.', '正在重試工具呼叫', 'Retrying the tool call'),
  ("I'll retry now.", '正在重試工具呼叫', 'Retrying the tool call'),
  // 8. 查詢（search）
  ("Now I'm searching the archive.", '正在查詢相關資料',
      'Searching the relevant data'),
  // 9. 錯誤處理（failed / error）
  ('Hmm, that failed — processing the error now.', '正在處理工具錯誤',
      'Handling the tool error'),
  // 10. 等使用者（ask the user）
  ('I need to ask the user before continuing.', '正在等待使用者回應',
      'Waiting for the user reply'),
  // 11. 調整做法（different approach / do it differently）
  ("Let's use a different approach here.", '正在調整執行做法',
      'Adjusting the approach'),
  ('I will do it differently.', '正在調整執行做法', 'Adjusting the approach'),
  // 12. 最終交付（wrapping up / final answer）
  ('Okay, wrapping up the final answer now.', '正在準備最終交付',
      'Preparing the final delivery'),
  // 13. 核對參數（params——引擎詞彙）
  ('Hmm, the params look off here.', '正在核對工具參數',
      'Checking the tool parameters'),
  // 14. 重寫提示（rewrite）
  ("I'll rewrite the wording of this part.", '正在重寫提示內容',
      'Rewriting the prompt'),
];

/// 全表 14 條（舊 6 + 新 8）——zh→en 必須查表命中（fail-open 會漏中文出站）。
const _fullTable = <String, String>{
  '正在核對回覆格式': 'Checking the reply format',
  '正在規劃下一步動作': 'Planning the next step',
  '在組織回覆內容': 'Composing the reply',
  '正在查看手邊的資料': 'Reviewing the data at hand',
  '正在等工具結果': 'Waiting for tool results',
  '正在整理下一步': 'Sorting out the next step',
  '正在重試工具呼叫': 'Retrying the tool call',
  '正在查詢相關資料': 'Searching the relevant data',
  '正在處理工具錯誤': 'Handling the tool error',
  '正在等待使用者回應': 'Waiting for the user reply',
  '正在調整執行做法': 'Adjusting the approach',
  '正在準備最終交付': 'Preparing the final delivery',
  '正在核對工具參數': 'Checking the tool parameters',
  '正在重寫提示內容': 'Rewriting the prompt',
};

void main() {
  group('新線索（規則 7-14）抽取＋本地化', () {
    for (final (sample, zh, en) in _newCases) {
      test('「$zh」←「$sample」', () {
        // ① zh（預設/不傳）：抽出中文線索
        expect(MonologueGuard.extractClue(sample, language: 'zh'), zh);
        expect(MonologueGuard.extractClue(sample), zh,
            reason: '不傳 language＝零回歸舊呼叫簽，仍回中文');
        // ② en：查表出英文，不得 fail-open 殘留中文
        final enClue = MonologueGuard.extractClue(sample, language: 'en');
        expect(enClue, en);
        expect(RegExp(r'[\u4e00-\u9fff]', unicode: true).hasMatch(enClue!),
            isFalse,
            reason: 'en 線索不得殘留中文字（查表漏鍵的 fail-open 症狀）');
      });
    }
  });

  group('全表 14 條 zh→en 查表覆蓋', () {
    for (final e in _fullTable.entries) {
      test('${e.key} → ${e.value}', () {
        expect(MonologueGuard.localizeClue(e.key, 'en'), e.value,
            reason: '_clueEn 缺鍵＝fail-open 回中文原文（本測試鎖死）');
      });
    }
    test('zh／null language 原樣回傳（零回歸）', () {
      for (final k in _fullTable.keys) {
        expect(MonologueGuard.localizeClue(k, 'zh'), k);
        expect(MonologueGuard.localizeClue(k, null), k);
      }
    });
    test('未入表線索 fail-open 維持原文（呼叫端不硬凹）', () {
      expect(MonologueGuard.localizeClue('正在做別的事', 'en'), '正在做別的事');
    });
  });

  group('回歸：舊六規則優先序不動', () {
    test('規則 1-6 關鍵詞仍先於 7-14（零回歸）', () {
      // 含 tool_call 的句子歸規則 2（不是 7 的 retry——雖然字面上沒有 retry）
      expect(
          MonologueGuard.extractClue("I'll make a tool_call to slot_invoke."),
          '正在規劃下一步動作');
      // 含 format 的句子歸規則 1（就算同時有 error）
      expect(
          MonologueGuard.extractClue(
              'Let me check the format examples again — the last one failed.'),
          '正在核對回覆格式');
      // Wait 起手仍規則 5（不是 10）
      expect(MonologueGuard.extractClue('Wait, still waiting for the tool.'),
          '正在等工具結果');
    });
    test('正常交付句仍回 null（新規則不误食白話句）', () {
      expect(
          MonologueGuard.extractClue(
              "I'll send you the summary file now. The memory system reads "
              'the compass cards and writes results back.'),
          isNull);
      expect(
          MonologueGuard.extractClue('記憶系統和羅盤是互相依賴的。'),
          isNull);
    });
  });
}
