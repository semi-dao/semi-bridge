import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

// [總檢2.0 2026-11-26 丙4真接線] 行為鎖測試——
// 體檢1 的教訓：當時只驗 import 編譯過（幽靈接線溜過 commit），
// 沒驗 prompt 組裝內容。本測試用原始碼鎖（_buildPerceptionPrompt 是
// private 無法直接呼叫）鎖死三件事：
// 1. M2/夢藥參數真的被 parts.add 消費（不是 import 裝飾）
// 2. 三機件的呼叫鏈存在（personaForCurrentRoute/activeLessons）
// 3. fail-open try-catch 包住（掛了照常組 prompt）

void main() {
  final src = File('lib/services/native_agent_loop.dart').readAsStringSync();

  group('丙4真接線：心跳軌人格 prompt（原始碼鎖）', () {
    test('M2 語氣層與夢藥參數被真消費（非幽靈 import）', () {
      expect(src, contains('if (m2Persona != null'));
      expect(src, contains('parts.add(m2Persona)'));
      expect(src, contains('if (dreamLessonsSection != null'));
      expect(src, contains('parts.add(dreamLessonsSection)'));
    });

    test('三機件呼叫鏈存在', () {
      expect(src, contains('M2PersonaService.instance.personaForCurrentRoute()'));
      expect(src, contains('LifeTreeStore.instance.activeLessons()'));
      expect(src, contains('SkillPromptInjector.buildSkillSection(')); // 補2：skills 也真接線
    });

    test('fail-open：兩機件各包 try-catch（掛了照常組 prompt）', () {
      // m2 與夢藥各有一個 catch (_) → null 的降級
      final m2FailOpen = src.contains('m2Persona = null; // fail-open');
      final dreamFailOpen = src.contains('dreamLessonsSection = null; // fail-open');
      expect(m2FailOpen, isTrue, reason: 'M2 語氣層缺 fail-open');
      expect(dreamFailOpen, isTrue, reason: '夢藥缺 fail-open');
    });

    test('夢藥裁剪上限存在（提神不灌爆）', () {
      expect(src, contains('_clipLessonLine'));
      expect(src, contains('c.length > 120'));
    });
  });
}
