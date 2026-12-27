import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

/// [刀N1 2026-12-27] 結構性續跑前正文保留——病例：純腦力任務（解釋/列點/
/// 寫函數）第 1 輪已給完整正文但沒 [[TASK_DONE]]，被續跑 nudge 後第 2 輪
/// 只回「剛剛那句就是完整答案」→最終只取最後一輪→正文蒸發。
void main() {
  final src =
      File('lib/services/agent_loop/agent_loop.dart').readAsStringSync();

  group('[刀N1] 正文保留接線鎖', () {
    test('快取宣告存在', () {
      expect(src.contains('String? preNudgeSubstantiveText;'), isTrue);
    });
    test('續跑閘內快取正文（零工具進展＋≥40 字）', () {
      expect(src.contains('preNudgeSubstantiveText = substantive;'), isTrue);
      expect(src.contains('substantive.length >= 40 && toolProgress == 0'),
          isTrue);
    });
    test('終局救援條件：零工具＋縮水（+30 字且 <60%）', () {
      expect(
        src.contains(
            'reply.trim().length + 30 < preNudge.length &&'),
        isTrue);
      expect(src.contains('reply.trim().length < preNudge.length * 0.6'),
          isTrue);
    });
    test('救援只在零工具輪生效（有工具進展不介入）', () {
      expect(
        src.contains(
            "turns.where((t) => t.toolResult != null).isEmpty &&"),
        isTrue);
    });
  });
}
