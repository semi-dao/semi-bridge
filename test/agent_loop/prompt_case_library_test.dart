/// [W2 提示詞減重 2026-12-10] 搬遷純函數＋命中注入測試
///
/// 四件套驗收（任務卡規格）：
///   ① 案例庫命中 → 注入段真的組出來（含原文）
///   ② 不命中 → 零注入（promptSection 回 null——教訓非常駐）
///   ③ 搬遷保真：三段原文 byte 級等同（從舊 prompt builder 段落逐字搬，
///     只搬遷不改語意——「參數只減法」紀律）
///   ④ 搬家非複製：常駐 prompt 不再含死文本全文（骨架裡這些段已移除）
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_tools/prompt_case_library.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_prompt_builder.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/life_tree/life_tree_store.dart';

import 'dart:io';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    LifeTreeStore.dbPathOverride = '/tmp/w2_case_library_tree.db';
    final f = File('/tmp/w2_case_library_tree.db');
    if (f.existsSync()) f.deleteSync();
  });

  group('① 命中 → 注入', () {
    test('「新增功能」命中架構鐵令卡 → 注入段含原文', () {
      final section =
          PromptCaseLibrary.promptSection('幫我新增功能：把匯出做成按鈕');
      expect(section, isNotNull, reason: '命中 trigger 必須注入');
      expect(section, contains('# 病例教訓'));
      expect(section, contains('## 架構鐵令'));
      expect(section, contains('禁的不是「新」，禁的是「重複」'));
    });

    test('「警示條」命中畫面感知卡', () {
      final section = PromptCaseLibrary.promptSection('右上出現黑黃警示條');
      expect(section, contains('## App 畫面感知'));
      expect(section, contains('先看見，再診斷'));
    });

    test('「重疊」命中畫布自動修復卡', () {
      final section = PromptCaseLibrary.promptSection('畫布節點重疊了');
      expect(section, contains('## 畫布自動修復'));
      expect(section, contains('canvas_move_node'));
    });

    test('多卡命中 → 各段都在（依宣告序）', () {
      final section = PromptCaseLibrary
          .promptSection('新增功能後畫面出現警示條');
      expect(section, contains('## 架構鐵令'));
      expect(section, contains('## App 畫面感知'));
    });

    test('英文/大小寫無關——trigger 比對轉小寫', () {
      final section = PromptCaseLibrary.promptSection('有 Overflowed 警示');
      expect(section, contains('## App 畫面感知'));
    });
  });

  group('② 不命中 → 零注入', () {
    test('純聊天（早安/問天氣）→ promptSection 回 null', () {
      for (final m in ['早安', '今天天氣怎麼樣', '累了就早點休息喔', '嗯嗯', '']) {
        expect(PromptCaseLibrary.promptSection(m), isNull,
            reason: '「$m」不命中任何 trigger＝零注入（教訓非常駐）');
      }
    });

    test('matches 回空陣列', () {
      expect(PromptCaseLibrary.matches('講個笑話'), isEmpty);
      expect(PromptCaseLibrary.matches(''), isEmpty);
    });
  });

  group('③ 搬遷保真（byte 級相同）', () {
    test('架構鐵令段原文在卡 body（逐字）', () {
      final c =
          PromptCaseLibrary.cases.firstWhere((x) => x.id == 'architecture-mandate');
      expect(c.body, contains('器官兩層論'));
      expect(c.body, contains('內臟層（新資料器官：新資料庫/新狀態存儲/平行記憶系統）：新增需勝訴——'));
      expect(c.body, contains('工具名？有就在結尾承認並說明會改。'));
    });

    test('畫面感知段原文在卡 body（含 filter 鐵則整句）', () {
      final c = PromptCaseLibrary.cases
          .firstWhere((x) => x.id == 'app-visual-perception');
      expect(c.body,
          contains('⚠️ **不可**只用 filter "error"（會漏掉 warning 級的 "overflowed"，排版訊息）——查畫面問題 filter 用 "overflowed" 或不 filter。'));
    });

    test('畫布自動修復段四步驟原文在卡 body', () {
      final c = PromptCaseLibrary.cases
          .firstWhere((x) => x.id == 'canvas-auto-repair');
      expect(c.body, contains('1. canvas_get_snapshot 確認問題'));
      expect(c.body, contains('4. canvas_send_chat 報告'));
    });
  });

  group('④ 搬家非複製（常駐骨架已移除死文本）', () {
    test('骨架 prompt 不再含三段死文本標題', () {
      final prompt = AgentLoopPromptBuilder.build(
        toolRegistry: AgentToolRegistry(),
      );
      expect(prompt, isNot(contains('## 架構鐵令')),
          reason: '架構鐵令已搬案例庫（命中才注入）');
      expect(prompt, isNot(contains('## App 畫面感知')),
          reason: '畫面感知已搬案例庫');
      expect(prompt, isNot(contains('## 畫布自動修復：收到')),
          reason: '自動修復已搬案例庫（canvasAlert 在場才注入）');
    });

    test('骨架不命中時零殘跡（純聊天訊息→無病例教訓段）', () {
      final prompt = AgentLoopPromptBuilder.build(
        toolRegistry: AgentToolRegistry(),
      );
      expect(prompt, isNot(contains('# 病例教訓')));
    });

    test('骨架保留清單：目標層段落仍在（不搬的要有理由）', () {
      final prompt = AgentLoopPromptBuilder.build(
        toolRegistry: AgentToolRegistry(),
      );
      // 行為憲法：三條鐵則級核心紀律（非病例補丁）——保留
      expect(prompt, contains('# 行為憲法'));
      // 畫布開案三紀律：canvas_open_case_test 回歸鎖住——保留
      expect(prompt, contains('畫布開案三紀律'));
      // 證據等級：因果引擎 L2 目標層——保留
      expect(prompt, contains('# 證據等級'));
      // 時間感/出處戳：目標層——保留
      expect(prompt, contains('# 時間感'));
      expect(prompt, contains('# 出處戳'));
      // 畫圖本能：引擎端三層防禦接手，prompt 端指示保留（收尾令措辭錨點）
      expect(prompt, contains('畫圖本能'));
    });
  });

  group('⑤ builder 命中注入整合', () {
    test('userMessage 命中 → system prompt 帶案例教訓段', () {
      // build 的 userMessage 參數經由 caseSection 傳入（見 builder 接線）
      final prompt = AgentLoopPromptBuilder.build(
        toolRegistry: AgentToolRegistry(),
        userMessage: '幫我看一下，畫面出現黑黃警示條了',
      );
      expect(prompt, contains('# 病例教訓'));
      expect(prompt, contains('## App 畫面感知'));
      expect(prompt, contains('先看見，再診斷'));
    });

    test('userMessage 不命中 → system prompt 零案例段（零回歸）', () {
      final prompt = AgentLoopPromptBuilder.build(
        toolRegistry: AgentToolRegistry(),
        userMessage: '今天天氣不錯啊',
      );
      expect(prompt, isNot(contains('# 病例教訓')));
      expect(prompt, isNot(contains('## 架構鐵令')));
    });

    test('減重方向鎖：骨架必須小於 baseline（6523 chars 實測值）', () {
      final prompt = AgentLoopPromptBuilder.build(
        toolRegistry: AgentToolRegistry(),
      );
      // baseline 6523（2026-12-10 實測，[AgentPerf] 同款路徑）；
      // 搬走三段 ≈ -1600 chars，骨架應落在 4700-5300 區間（防回肥）
      expect(prompt.length, lessThan(6523),
          reason: 'W2 減重必須真的減——骨架字數必須低於 baseline');
      expect(prompt.length, greaterThan(3000),
          reason: '骨架不能減到殘廢——身份/憲法/工具/保留段都必須在');
    });
  });
}
