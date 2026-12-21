// [RSI-B+ 2026-12-10] 回灌鏈前後對比實跑：一條教訓從做夢到注入的完整日誌
//（單次進程版——_lastReflowScan 為 static，跨 isolate 不共享，故全部
//  步驟壓在一個測試內跑，更接近真 App 單進程語意。）
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/agent_loop/agent_loop_prompt_builder.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/growth/growth_engine.dart';
import 'package:bridge_app/services/growth/growth_ledger.dart';
import 'package:bridge_app/services/life_tree/life_tree_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    LifeTreeStore.dbPathOverride = '/tmp/rsi_b_plus_demo_tree.db';
    GrowthLedger.dbPathOverride = '/tmp/rsi_b_plus_demo_ledger.db';
    for (final f in ['/tmp/rsi_b_plus_demo_tree.db',
      '/tmp/rsi_b_plus_demo_ledger.db']) {
      if (File(f).existsSync()) File(f).deleteSync();
    }
    GrowthLedger.instance.initialize();
  });

  test('實跑日誌：做夢結論卡 →（無證據拒入）→ 👎 入帳 → 過閘入冊 → prompt 可見', () {
    final log = <String>[];
    // 時間源統一：卡與 tick 共用同一個「現在」（避免卡建於 01:59、tick
    // 顯式傳 21:00 造成效期判定跨日錯位）；凌晨跑測試改白天時鐘但同一物件
    final t0 = DateTime.now();
    final clock = t0.hour < 6
        ? DateTime(t0.year, t0.month, t0.day, 21)
        : t0;
    String promptExcerpt() => AgentLoopPromptBuilder.build(
            toolRegistry: AgentToolRegistry())
        .split('\n')
        .where((l) => l.startsWith('- '))
        .join(' | ');

    // ── 步驟0：做夢端已沉澱一張結論卡（A4/A7/A8 產出，本測直接入樹）──
    final dreamId = LifeTreeStore.instance.addDream(LifeTreeDream(
      branchType: 'agent_draft',
      conclusion: '示範教訓：使用者打斷時先停手釐清，別把原計畫講完',
      decision: 'propose',
      createdAt: clock,
    ));
    log.add('0) 做夢產出：夢結論卡 #$dreamId（decision=propose，尚未是注入讀徑成員）');

    // ── 前後對比【前】：prompt 看不到這條教訓 ──
    var prompt = AgentLoopPromptBuilder.build(toolRegistry: AgentToolRegistry());
    final prompt0 = prompt; // 回灌前快照（實跑斷言用）
    log.add('1)【回灌前】prompt 含此教訓？ ${prompt.contains('示範教訓')}');
    log.add('   夢的藥段現況：${promptExcerpt()}');

    // ── 第一輪 digestTick：進料 queued，但零證據 → defer 不入冊 ──
    GrowthEngine.instance.digestTick(now: clock);
    final queued = GrowthLedger.instance
        .undigested(kind: 'lesson_reflow')
        .length;
    prompt = AgentLoopPromptBuilder.build(toolRegistry: AgentToolRegistry());
    log.add('2) 第一輪消化：候選佇列 $queued 筆（進料成功）；'
        '零證據 defer → prompt 含此教訓？ ${prompt.contains('示範教訓')}');

    // ── 切片2 通道：一輪 👎（使用者外部訊號）＋旁證失敗入帳 ──
    GrowthLedger.instance.emit(
      sourceOrgan: 'answer_feedback_bar',
      sourceRef: 'msg_demo',
      kind: 'user_feedback',
      payload: {'verdict': 'inaccurate', 'polarity': 'negative'},
    );
    log.add('3) 使用者回饋通道：👎（user_feedback polarity=negative）入帳');

    // ── 第二輪 digestTick：enqueue 冪等（已排隊不重發）→ 過證閘 → 入冊 ──
    GrowthEngine.instance.digestTick(now: clock);
    prompt = AgentLoopPromptBuilder.build(toolRegistry: AgentToolRegistry());
    final active = LifeTreeStore.instance.activeLessons(days: 7, limit: 30);
    final injected = active.any((d) =>
        d.conclusion == '示範教訓：使用者打斷時先停手釐清，別把原計畫講完');
    log.add('4)【回灌後】第二輪消化：activeLessons 含此教訓？ $injected；'
        'prompt 注入可見？ ${prompt.contains('示範教訓')}');
    log.add('   佇列剩餘：${GrowthLedger.instance.undigested(kind: 'lesson_reflow').length} 筆（過閘銷帳）');
    log.add('   夢的藥段現況：${promptExcerpt()}');

    // ── 第三輪：冪等——不重複長卡 ──
    GrowthEngine.instance.digestTick(now: clock);
    final dupN = LifeTreeStore.instance
        .recentDreams(limit: 60)
        .where((d) => d.conclusion.startsWith('示範教訓'))
        .length;
    log.add('5) 第三輪消化：同教訓卡總數 $dupN（原 propose＋回灌 maintain＝2，無三連發）');

    // 斷言：鏈路真的通（不是只印日誌）
    // 注：注入段 _clipLesson 會剝方括號，比對一律用剝殼後前綴
    const probe = '示範教訓：使用者打斷時';
    final joined = log.join('\n');
    expect(joined, contains('1)【回灌前】prompt 含此教訓？ false'),
        reason: '回灌前看不見');
    expect(prompt0.contains(probe), isFalse, reason: '回灌前 prompt 看不見');
    expect(joined, contains('4)【回灌後】第二輪消化：activeLessons 含此教訓？ true'),
        reason: '過閘後注入可見');
    expect(prompt.contains(probe), isTrue, reason: '過閘後 prompt 真的看得見');
    expect(dupN, 2, reason: '冪等');

    // ignore: avoid_print
    print('\n════════ 回灌鏈實跑日誌（一條教訓：做夢→注入） ════════');
    for (final l in log) {
      // ignore: avoid_print
      print(l);
    }
    // ignore: avoid_print
    print('════════════════════════════════════════════════════\n');
  });
}
