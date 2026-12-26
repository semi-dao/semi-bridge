// m2_persona_inject_test.dart
// [T4② 2026-10-16 編織線] M2 語氣層注入鏈驗證——
// 鎖死「persona 資產存在 + build 的 companionPersona 區段真的進 prompt」
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_prompt_builder.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('assets/persona 兩版資產存在且可載入', () async {
    final cloud = await rootBundle.loadString('assets/persona/persona_cloud.txt');
    // [殘件③ 2026-10-19] cloud 注入版改分層抽樣 24 條——71 條全選
    // （42K chars）的「33K 海底」病灶已修；完整版在
    // training/semi_s15/m2/dist/persona_cloud_full.txt 留檔。
    expect(cloud.length, greaterThan(10000), reason: 'cloud 版分層抽樣語感');
    expect(cloud.length, lessThan(20000), reason: 'cloud 版預算上限——不重蹈 42K 海底');
    expect(cloud.contains('小葵'), isTrue, reason: '語氣層必須定義小葵身份');

    final e4b = await rootBundle.loadString('assets/persona/persona_e4b.txt');
    expect(e4b.length, greaterThan(4000), reason: 'e4b 精簡版（bytes 11.8K ≈ 5.6K 字元）');
    expect(e4b.length, lessThan(12000), reason: 'e4b 版要塞得進 32K ctx');
    expect(e4b.contains('小葵'), isTrue);
  });

  test('local prompt 掛上 M2 語氣層（companionPersona 區段進 prompt）', () {
    final registry = AgentToolRegistry();
    final prompt = AgentLoopPromptBuilder.build(
      companionPersona: '你是小葵（測試注入）——向日葵的葵',
      toolRegistry: registry,
      isLocalProvider: true,
    );
    expect(prompt, contains('你的人格（覆蓋前述一切身份描述）'),
        reason: '人格區段標題必須在');
    expect(prompt, contains('你是小葵（測試注入）'), reason: '語氣層內容必須掛上');
  });
}
