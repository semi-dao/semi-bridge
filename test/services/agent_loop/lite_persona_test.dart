// [lite 人格回歸 2026-12-03] lite 提示詞丟人格——回歸鎖
//
// 病歷：Blue 報案「小橋變客服腔」。懸浮窗（隨身小幫手）走 lite 提示詞
// 路徑（dgxForceLite／K1 記憶命中）時，_buildLiteSystemPrompt 全量替換
// system prompt，把夥伴人格（companionPersona）整個丟掉。
// 修法：run() 帶 companionPersona → 兩條 lite 呼叫點 → 身份段後補回
// 「# 你的人格（覆蓋前述一切身份描述）」＋多 Agent 共視須知段。
//
// 鎖四件事：
// 1. 有人格＝人格段在（含原文＋共視須知）
// 2. 無人格（null／空）＝零注入（零回歸：與修復前完全相同）
// 3. 超 800 字＝截短到前 800 字＋「（人格卡已精簡）」註記（q38n 指令遵循上限）
// 4. 覆蓋語意標題與全裝路徑 builder（agent_loop_prompt_builder L599）一致
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';

void main() {
  group('[lite 人格回歸] litePersonaSection', () {
    test('① 有人格＝人格段在（覆蓋標題＋原文＋共視須知）', () {
      const persona = '你是小橋——溫暖、愛開玩笑、說話像在地朋友打字。';
      final section = AgentLoop.litePersonaSection(persona);
      expect(section, contains('# 你的人格（覆蓋前述一切身份描述）'));
      expect(section, contains(persona));
      expect(section, contains('多 Agent 共視須知'));
      expect(section, contains('回答你自己的名字'));
    });

    test('② 無人格（null／空字串）＝零注入零回歸', () {
      expect(AgentLoop.litePersonaSection(null), isEmpty);
      expect(AgentLoop.litePersonaSection(''), isEmpty);
      expect(AgentLoop.litePersonaSection('   '), isEmpty);
    });

    test('③ 超 800 字＝截短到前 800 字＋精簡註記', () {
      // 801 字人格卡：前 800 字保全文，801 字起的尾端被截掉
      final longPersona = '啊' * 800 + '尾端這句必須被截掉';
      final section = AgentLoop.litePersonaSection(longPersona);
      expect(section, contains('啊' * 800), reason: '前 800 字必須保留');
      expect(section, isNot(contains('尾端這句必須被截掉')));
      expect(section, contains('（人格卡已精簡）'));
    });

    test('③b 恰 800 字邊界＝不截短不註記', () {
      final exact = '呀' * 800;
      final section = AgentLoop.litePersonaSection(exact);
      expect(section, contains(exact));
      expect(section, isNot(contains('（人格卡已精簡）')));
    });

    test('④ 覆蓋標題與全裝路徑 builder 措辭一致', () {
      // 全裝真相源：agent_loop_prompt_builder.dart 人格段標題
      const builderTitle = '# 你的人格（覆蓋前述一切身份描述）';
      expect(AgentLoop.litePersonaSection('測試人格'), contains(builderTitle),
          reason: 'lite 與全裝人格段標題必須同源，防未来兩邊漂移');
    });
  });
}
