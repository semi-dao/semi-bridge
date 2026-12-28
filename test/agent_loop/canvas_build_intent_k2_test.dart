import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_tools/tool_seek_tool.dart';

/// [封頂刀 K2 2026-12-28] 配備安全網——正門工具真名＋畫布建節點意圖。
/// 病例 14:47「幫我在畫布上建一個文字節點」：canvas lite kit 沒 add_node →
/// 模型誠實拒答（誠實對了任務沒成）。刀Sched-3 補的 canvas_place 是已拔 stub。
void main() {
  final re = CompassToolSeekTool.canvasBuildIntentPattern;
  group('畫布建/加節點意圖', () {
    for (final q in [
      '幫我在畫布上建一個文字節點，標題寫「封頂測試」，建好跟我說一聲就好。',
      '幫我在畫布上加一個節點',
      '畫布上放一個文字節點',
      '新增一個節點叫測試',
      '加一個卡片',
      '在畫布新增一個節點',
    ]) {
      test(q, () => expect(re.hasMatch(q), isTrue));
    }
  });
  group('不誤觸', () {
    for (final q in [
      '看一下畫布',
      '畫布上有什麼',
      '幫我想一下畫布要怎麼排',
      '早安',
      '排程任務好了嗎',
    ]) {
      test(q, () => expect(re.hasMatch(q), isFalse));
    }
  });
}
