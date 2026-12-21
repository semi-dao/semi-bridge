// [M1-2 病例 2026-11-28 21:52] 截斷放棄分支的獨白閘重現測試
// 病例：中文對話（replyLanguage=zh）中連續截斷→放棄→回傳的倖存文字
// 是英文過程獨白（"Hmm — params guess {...}..."）直送 UI。
// 期望：該分支命中獨白→剝除（剝光→誠實話術），不直送原文。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/monologue_guard.dart';

void main() {
  group('截斷放棄分支獨白閘（11-28 21:52 病例原文）', () {
    test('病例原文英文獨白＝定罪', () {
      const case1 =
          'Hmm — params guess {"prompt": ...}. If wrong, error teaches. 免查快捷 means '
          "I'm trusted to call it directly; prompt is the obvious param.\n\n"
          'Wait — hmm, actually, should I ALSO queue the place step?';
      expect(MonologueGuard.looksLikeMonologue(case1), isTrue);
    });
    test('病例獨白剝除後不含 "Hmm — params guess"（可剝或剝光）', () {
      const case2 =
          "Hmm — I'll emit the call now. Let me check the format examples "
          'and the system prompt first. Wait, the instructions say... OK, so I '
          'need to be careful about the tool_call format.';
      final stripped = MonologueGuard.stripMonologue(case2);
      expect(stripped.contains('Hmm'), isFalse);
      expect(stripped.contains('tool_call format'), isFalse);
    });
    test('正常中文交付句不誤殺', () {
      const ok = '畫布上目前沒有任何圖片。我先環顧確認，快照也證實了。下一張圖我來造。';
      expect(MonologueGuard.looksLikeMonologue(ok), isFalse);
    });
    test('中文對話線索本地化：英文獨白抽出的線索仍是中文', () {
      const m =
          'Let me check the format examples in the system prompt first.';
      expect(MonologueGuard.extractClue(m, language: 'zh'), isNotNull);
      expect(MonologueGuard.extractClue(m, language: 'zh'), contains('正在'));
    });
  });
}
