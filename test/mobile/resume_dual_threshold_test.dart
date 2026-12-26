// resume_dual_threshold_test.dart
// [2026-12-26 斷線刀②] 回前台雙閾值單測
//
// 借鑑：OpenCode 2.0 machine.rs:297-320——App 回前台時依「離場時長」分級：
//   gap <  3s    → 什麼都不做（連線多半還活著，別擾動）
//   3s ≤ gap < 20s → 先 probe（1.5s），probe 失敗才砍流重連
//   gap ≥ 20s    → 直接砍流重連（NAT 表早過期，probe 也省了）
//
// 對位我們現有「resume 後 5s 仍離線才盲打 bootstrap」——改為「先驗再砍」，
// 省 5 秒且不殺健康線。
//
// 邊界值驗收（任務明指定）：2.9 / 3 / 19 / 20 / 21 秒。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/mobile/connection/resume_dual_threshold.dart';

void main() {
  group('classifyResumeGap', () {
    test('2.9s（< 3s）→ none：什麼都不做', () {
      final a = classifyResumeGap(const Duration(milliseconds: 2900));
      expect(a, const ResumeAction.none());
    });

    test('剛好 3s（≥ 3s 下界含）→ probe', () {
      final a = classifyResumeGap(const Duration(seconds: 3));
      expect(a, const ResumeAction.probe());
    });

    test('19s（3–20s 帶內）→ probe', () {
      final a = classifyResumeGap(const Duration(seconds: 19));
      expect(a, const ResumeAction.probe());
    });

    test('剛好 20s（≥ 20s 上界含）→ reconnect：直接砍流', () {
      final a = classifyResumeGap(const Duration(seconds: 20));
      expect(a, const ResumeAction.reconnect());
    });

    test('21s（> 20s）→ reconnect', () {
      final a = classifyResumeGap(const Duration(seconds: 21));
      expect(a, const ResumeAction.reconnect());
    });

    test('0s / 負值（時鐘回撥）→ none（保守不擾動）', () {
      expect(classifyResumeGap(Duration.zero), const ResumeAction.none());
      expect(classifyResumeGap(const Duration(seconds: -5)),
          const ResumeAction.none());
    });

    test('離場 10 分鐘（鎖屏放口袋）→ reconnect', () {
      expect(classifyResumeGap(const Duration(minutes: 10)),
          const ResumeAction.reconnect());
    });
  });

  group('decideAfterResumeProbe', () {
    test('probe 帶：探得通 → none（保留健康線，不 bootstrap）', () {
      expect(
        decideAfterResumeProbe(const ResumeAction.probe(), probeAlive: true),
        const ResumeAction.none(),
      );
    });

    test('probe 帶：探不通 → reconnect', () {
      expect(
        decideAfterResumeProbe(const ResumeAction.probe(), probeAlive: false),
        const ResumeAction.reconnect(),
      );
    });

    test('reconnect 帶：不管 probe 結果都 reconnect（本來就不該 probe）', () {
      expect(
        decideAfterResumeProbe(const ResumeAction.reconnect(), probeAlive: true),
        const ResumeAction.reconnect(),
      );
      expect(
        decideAfterResumeProbe(const ResumeAction.reconnect(), probeAlive: false),
        const ResumeAction.reconnect(),
      );
    });

    test('none 帶：不 probe 也不重連', () {
      expect(
        decideAfterResumeProbe(const ResumeAction.none(), probeAlive: false),
        const ResumeAction.none(),
      );
    });
  });

  group('shouldProbeBeforeResume', () {
    test('只有 probe 帶需要 probe', () {
      expect(
          shouldProbeBeforeResume(classifyResumeGap(const Duration(seconds: 4))),
          isTrue);
      expect(
          shouldProbeBeforeResume(classifyResumeGap(const Duration(seconds: 2))),
          isFalse);
      expect(
          shouldProbeBeforeResume(classifyResumeGap(const Duration(seconds: 30))),
          isFalse);
    });
  });
}
