// [DGX 驗證夜 2026-12-04] reasoning 洩漏偵測器回歸鎖——
// 病例實錄餵測（q38n 英文自言自語直出）＋雙向防誤殺。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';

void main() {
  group('reasoning 洩漏偵測（DGX 2026-12-04 病例實錄）', () {
    test('病例①：Commands: 開頭的英文自言自語 → 命中', () {
      const s = "Commands: 1. `cat -n /Users/alice/Developer/bridge_app/"
          "lib/widgets/desktop/desktop_domino_wall.dart | sed -n '1,99p'` — "
          "structure/head. 2. Hmm, `\$` in sed within JSON string fine. "
          "Or use wc -l first. Let me just do sed -n '220,480p'...";
      expect(AgentLoop.looksLikeLeakedReasoningForTest(s, 'zh'), isTrue);
    });

    test('病例②：hmm, the template shows... 開頭 → 命中', () {
      const s = "hmm, the template shows a specific marker. Let me copy it "
          "exactly. So it starts with that. I need to reproduce this format. "
          "Wait, no, I actually wrote something else. Looking at my previous "
          "message, I attempted a tool call.";
      expect(AgentLoop.looksLikeLeakedReasoningForTest(s, 'zh'), isTrue);
    });

    test('語言錯配：中文使用者收到長英文含指令字元 → 命中', () {
      const s = "I need to check the wall rules first. The command would be "
          "`grep -rn wall_rules lib/` to find the structure, then patch the "
          "layout parameters accordingly before rebuilding the widget.";
      expect(AgentLoop.looksLikeLeakedReasoningForTest(s, 'zh'), isTrue);
    });

    test('正常中文回覆 → 不命中（防誤殺）', () {
      const s = "找到了，而且有重大發現——2026-12-02 的 Blue 版面令已經建好了"
          "一套「自然語言改此刻牆」的機制：wall_rules 工具。這代表我不該直接"
          "動程式碼——該走既有接口，這正是它存在的目的。";
      expect(AgentLoop.looksLikeLeakedReasoningForTest(s, 'zh'), isFalse);
    });

    test('英文使用者的正常英文回覆 → 不命中（防誤殺雙向保險）', () {
      const s = "I found the wall_rules tool — it's the official interface "
          "for adjusting the wall layout. I'll read its parameters and apply "
          "the two-row layout you asked for.";
      expect(AgentLoop.looksLikeLeakedReasoningForTest(s, 'en'), isFalse);
    });

    test('短英文普通回覆無語言提示 → 不命中', () {
      const s = "Done. The layout is now two parallel rows as requested.";
      expect(AgentLoop.looksLikeLeakedReasoningForTest(s, null), isFalse);
    });
  });
}
