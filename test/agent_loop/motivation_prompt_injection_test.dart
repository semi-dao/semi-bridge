// motivation_prompt_injection_test.dart
// [總體檢第三波 2026-11-25 Blue 拍板] 動機引擎回灌行為回歸鎖——
// 1) 動機狀態 → system prompt 含對應狀態感摘要
// 2) 引擎掛 → prompt 不變（fail-open）
// 3) 摘要行數硬上限（≤5 行）
// 4) 低動機/飢餓狀態語氣為「提示」非「命令」（丙2 防綁架）
// 跑法：flutter test test/agent_loop/motivation_prompt_injection_test.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_prompt_builder.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/agent_motivation_engine.dart';

AgentMotivationSnapshot snap({
  int accuracy = 76,
  int resonance = 76,
  int autonomy = 60,
  int driveLevel = 3,
  int correctionStreak = 0,
  int recoveryRouteCount = 0,
  String activeRecoveryRoute = '尚未形成通關路線',
  String lastSignal = '等待校準',
  String learningFocus = '延續高分線索，靠近使用者真正意圖。',
}) =>
    AgentMotivationSnapshot(
      agentName: '小葵',
      driveXp: driveLevel * 100,
      driveLevel: driveLevel,
      accuracyScore: accuracy,
      resonanceScore: resonance,
      autonomyScore: autonomy,
      usefulFeedbackCount: 4,
      correctionCount: 1,
      mutedCount: 0,
      recoveryRouteCount: recoveryRouteCount,
      correctionStreak: correctionStreak,
      learningFocus: learningFocus,
      lastSignal: lastSignal,
      activeRecoveryRoute: activeRecoveryRoute,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('動機摘要進 prompt 組裝鏈', () {
    test('動機狀態 → system prompt 含對應狀態感摘要', () {
      final section = AgentMotivationEngine.promptSectionFor(
        snap(accuracy: 84, lastSignal: '這筆洞察有用，之後可以更常引用相似線索。'),
      );
      final prompt = AgentLoopPromptBuilder.build(
        toolRegistry: AgentToolRegistry(),
        motivationSection: section,
      );
      expect(prompt, contains('# 你的狀態感（動機引擎・提示非命令）'));
      expect(prompt, contains('動力 Lv.3'));
      expect(prompt, contains('準確 84'));
      expect(prompt, contains('延續高分線索'));
    });

    test('motivationSection=null（引擎掛）→ prompt 完全不變，零殘跡', () {
      final withNull = AgentLoopPromptBuilder.build(
        toolRegistry: AgentToolRegistry(),
        motivationSection: null,
      );
      final baseline = AgentLoopPromptBuilder.build(
        toolRegistry: AgentToolRegistry(),
      );
      expect(withNull, baseline);
      expect(withNull, isNot(contains('你的狀態感')));
    });

    test('注入位置在聊天模式紀律之前（紀律段 endsWith 回歸鎖不動）', () async {
      // 紀律段（若注入）仍必須是 system prompt 最後一段——
      // 動機段插在其前，不推挤既有 chat_mode_injection 回歸鎖。
      final section = AgentMotivationEngine.promptSectionFor(snap());
      final prompt = AgentLoopPromptBuilder.build(
        toolRegistry: AgentToolRegistry(),
        motivationSection: section,
        chatModePrompt: '測試紀律內容',
      );
      expect(
        prompt.indexOf('# 你的狀態感') < prompt.indexOf('# 聊天模式紀律'),
        isTrue,
        reason: '動機段必須在紀律段之前',
      );
    });

    test('本地輕量路徑刻意不注入（4B 模型防綁架，context 4096 省額度）', () {
      final section = AgentMotivationEngine.promptSectionFor(snap());
      final prompt = AgentLoopPromptBuilder.build(
        toolRegistry: AgentToolRegistry(),
        isLocalProvider: true,
        // 本地路徑 build 不收 motivationSection——即便呼叫端誤傳也進不去
      );
      expect(prompt, isNot(contains('你的狀態感')));
      expect(section, isNotEmpty); // 摘要本身存在，只是本地路徑不吃
    });
  });

  group('防呆① 摘要行數硬上限', () {
    test('正常狀態摘要 ≤ 5 行', () {
      final lines = AgentMotivationEngine.promptSectionFor(
        snap(lastSignal: '這筆洞察有用。'),
      ).split('\n');
      expect(lines.length, lessThanOrEqualTo(5));
    });

    test('飢餓狀態（含備用路線）仍 ≤ 5 行', () {
      final lines = AgentMotivationEngine.promptSectionFor(
        snap(
          accuracy: 20,
          correctionStreak: 3,
          recoveryRouteCount: 2,
          activeRecoveryRoute: '下次遇到類似線索，先停下確認主線、卡點與能力缺口，'
              '再直接走已驗證的通關路線，絕不憑感覺硬猜。這是一段故意超長的路線說明文字'
              '用來驗證裁剪機制不會讓行數爆掉。',
        ),
      ).split('\n');
      expect(lines.length, lessThanOrEqualTo(5));
    });

    test('超長學習焦點被裁剪不撐行', () {
      final section = AgentMotivationEngine.promptSectionFor(
        snap(learningFocus: '很長的學習焦點' * 40),
      );
      final focusLine =
          section.split('\n').firstWhere((l) => l.contains('學習焦點'));
      expect(focusLine.length, lessThan(100));
    });
  });

  group('防呆② 低動機只提示不命令（丙2 防徽章綁架）', () {
    test('飢餓狀態摘要自帶「提示非命令」註記且無命令式動詞', () {
      final section = AgentMotivationEngine.promptSectionFor(
        snap(accuracy: 30, correctionStreak: 2),
      );
      expect(section, contains('提示非命令'));
      expect(section, contains('不是指令'));
      expect(section, contains('絕不為了讓這些數字好看而改變行為'));
      // 不出現命令式綁架語
      expect(section, isNot(contains('你必須')));
      expect(section, isNot(contains('不准')));
      expect(section, isNot(contains('立即')));
    });

    test('正常狀態摘要同樣以「提示非命令」標題', () {
      final section = AgentMotivationEngine.promptSectionFor(snap());
      expect(section, contains('提示非命令'));
    });
  });

  group('防呆③ fail-open 咽喉點', () {
    test('引擎掛（loader 拋異常）→ 回傳 null，prompt 照常組', () async {
      final section = await AgentMotivationEngine.promptSectionForAgent(
        '小葵',
        loader: () => throw Exception('prefs 壞了'),
      );
      expect(section, isNull);
      final prompt = AgentLoopPromptBuilder.build(
        toolRegistry: AgentToolRegistry(),
        motivationSection: section,
      );
      expect(prompt, contains('# 你的身份')); // prompt 照常組裝
      expect(prompt, isNot(contains('你的狀態感')));
    });

    test('正常 loader → 摘要進 prompt', () async {
      final section = await AgentMotivationEngine.promptSectionForAgent(
        '小葵',
        loader: () async => snap(accuracy: 68),
      );
      expect(section, isNotNull);
      final prompt = AgentLoopPromptBuilder.build(
        toolRegistry: AgentToolRegistry(),
        motivationSection: section,
      );
      expect(prompt, contains('準確 68'));
    });
  });
}
