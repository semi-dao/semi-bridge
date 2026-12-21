// [RSI-B+ 2026-12-10] 遞迴全接通三切片回歸鎖：
// 切片1 教訓回灌通道（入冊→注入可見／效期出注入／查重冪等／總量上限閘）
// 切片2 使用者回饋通道（回饋事件入帳語義，UI 掛點零改動＝組件渲染鎖）
// 切片3 慢迴路拍板閘（停滯偵測純函數＋提議卡去重＋執行端 UnimplementedError）
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:bridge_app/models/conversation.dart';
import 'package:bridge_app/screens/chat/widgets/message_extras.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_prompt_builder.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/growth/growth_engine.dart';
import 'package:bridge_app/services/growth/growth_ledger.dart';
import 'package:bridge_app/services/life_tree/life_tree_store.dart';
import 'package:bridge_app/theme/bridge_design_system.dart';
import 'package:bridge_app/theme/tier_registry.dart';
import 'package:bridge_app/theme/tier_style.dart';

import '../../mobile/test_manifest_string.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('rsi_b_plus');
    LifeTreeStore.dbPathOverride = '${tmp.path}/tree.db';
    GrowthLedger.dbPathOverride = '${tmp.path}/ledger.db';
    LifeTreeStore.instance.dispose();
    GrowthLedger.instance.resetForTest();
    GrowthLedger.instance.initialize();
    GrowthEngine.stallDaysReader = null;
    GrowthEngine.slowLoopCardOpener = null;
    AgentLoopPromptBuilder.lessonInjectCeiling = 5;
  });
  tearDown(() {
    LifeTreeStore.instance.dispose();
    GrowthLedger.instance.resetForTest();
    LifeTreeStore.dbPathOverride = null;
    GrowthLedger.dbPathOverride = null;
    AgentLoopPromptBuilder.lessonInjectCeiling = 5;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  // 直接把 growth_ledger 某 kind 全部往回推 N 天（7 天回看路的時間機器，
  // growth_ledger_test 同款手法——WAL 同檔短開短關）
  void backdate(String kind, int days) {
    final db = sqlite3.open('${tmp.path}/ledger.db');
    db.execute(
        'UPDATE growth_ledger SET created_at = ? WHERE kind = ?',
        [
          DateTime.now().subtract(Duration(days: days)).toIso8601String(),
          kind
        ]);
    db.close();
  }

  // ═══════════ 切片1：教訓回灌通道 ═══════════

  group('切片1 教訓回灌通道', () {
    int seedDream(String conclusion,
        {DateTime? at, String branchType = 'agent_draft'}) {
      return LifeTreeStore.instance.addDream(LifeTreeDream(
        branchType: branchType,
        conclusion: conclusion,
        decision: 'propose', // 未裁決 propose：本身不在注入讀徑
        createdAt: at ?? DateTime.now(),
      ));
    }

    test('入冊→注入可見：有 👎 外部訊號的夢結論 → 回灌進 activeLessons+prompt',
        () {
      final dreamId = seedDream('回灌測試甲：對話收尾前要先確認使用者要的是哪一個');
      // 外部訊號：一輪 👎（切片2 的 user_feedback 負筆）
      GrowthLedger.instance.emit(
        sourceOrgan: 'answer_feedback_bar',
        sourceRef: 'msg_x',
        kind: 'user_feedback',
        payload: {'verdict': 'inaccurate', 'polarity': 'negative'},
      );
      // 進料＋消化（digestTick 內含 enqueue＋reflow）
      GrowthEngine.instance.digestTick();
      // 斷言1：入冊可见——activeLessons 讀得到
      final active = LifeTreeStore.instance.activeLessons(days: 7, limit: 30);
      expect(
          active.any((d) =>
              d.conclusion.startsWith('回灌測試甲')),
          isTrue,
          reason: '過證據閘的夢結論必須出現在注入讀徑');
      // 斷言2：prompt 真的注入（注入點与小橋同源＝同一條讀徑）
      final prompt = AgentLoopPromptBuilder.build(
          toolRegistry: AgentToolRegistry());
      expect(prompt.contains('回灌測試甲'), isTrue,
          reason: '回灌教訓要看得見——走的是夢的藥同一段');
      // 斷言3：佇列已銷帳（冪等——再跑一轮不重複長卡）
      GrowthEngine.instance.digestTick();
      final dupCount = LifeTreeStore.instance
          .recentDreams(limit: 50)
          .where((d) => d.conclusion.startsWith('回灌測試甲'))
          .length;
      expect(dupCount, 2, reason: '原 propose 卡＋回灌 maintain 卡各一張，不三連發');
      expect(dreamId, greaterThan(0));
    });

    test('效期到自動出注入：回灌卡滿 7 天 → activeLessons 不再帶', () {
      // 直接入冊一張回灌卡（模拟 7.5 天前入冊）
      LifeTreeStore.instance.addDream(LifeTreeDream(
        branchType: 'agent_consensus',
        conclusion: '回灌測試乙：過期教訓會變迷信',
        decision: 'maintain',
        createdAt: DateTime.now().subtract(const Duration(days: 7, hours: 12)),
      ));
      final active = LifeTreeStore.instance.activeLessons(days: 7, limit: 30);
      expect(active.any((d) => d.conclusion.startsWith('回灌測試乙')), isFalse,
          reason: '7 天效期是既有入冊鏈的現成正則——回灌卡同樣受管');
    });

    test('查重冪等：讀徑已有同教訓 → 回灌只銷帳不重複長卡', () {
      final conclusion = '回灌測試丙：同教訓不重複入冊（前缀40字口徑）';
      // 讀徑已有一張（例：digest② 長過的 maintain 卡）
      LifeTreeStore.instance.addDream(LifeTreeDream(
        branchType: 'agent_draft',
        conclusion: conclusion,
        decision: 'maintain',
        createdAt: DateTime.now().subtract(const Duration(days: 1)),
      ));
      // 另一張 propose 卡（同結論、未進讀徑）進候選佇列
      seedDream(conclusion);
      GrowthLedger.instance.emit(
        sourceOrgan: 'answer_feedback_bar',
        sourceRef: 'msg_y',
        kind: 'user_feedback',
        payload: {'verdict': 'muted', 'polarity': 'negative'},
      );
      GrowthEngine.instance.digestTick();
      final n = LifeTreeStore.instance
          .recentDreams(limit: 50)
          .where((d) => d.conclusion == conclusion)
          .length;
      expect(n, 2, reason: '查重命中：原兩張（maintain＋propose），回灌不長第三張');
      expect(GrowthLedger.instance.undigested(kind: 'lesson_reflow').length, 0,
          reason: '查重命中也要銷帳（佇列不膨脹，消化⑤同款語意）');
    });

    test('無證據defer：沒引用沒回饋的夢卡 → 留佇列不入冊', () {
      seedDream('回灌測試丁：單張新夢卡零證據，還輪不到入冊');
      GrowthEngine.instance.digestTick();
      final active = LifeTreeStore.instance.activeLessons(days: 7, limit: 30);
      expect(active.any((d) => d.conclusion.startsWith('回灌測試丁')), isFalse,
          reason: 'R²Flow defer——證據太薄只擱置觀察，不直接否決');
      expect(GrowthLedger.instance.undigested(kind: 'lesson_reflow').length, 1,
          reason: '佇列續等（下輪有證據自然過閘）');
    });

    test('總量上限閘：注入教訓設頂，超了按權重擠掉最弱的', () {
      // 造 6 張過閘候選（5 新 draft ＋ 1 老 consensus），上限閘設 3
      AgentLoopPromptBuilder.lessonInjectCeiling = 3;
      for (var i = 0; i < 5; i++) {
        LifeTreeStore.instance.addDream(LifeTreeDream(
          branchType: 'agent_draft',
          conclusion: '膨脹教訓 $i：話癆測試——超頂必擠（第 $i 號最弱候補）',
          decision: 'maintain',
          createdAt:
              DateTime.now().subtract(Duration(days: 1, hours: i)),
        ));
      }
      LifeTreeStore.instance.addDream(LifeTreeDream(
        branchType: 'agent_consensus',
        conclusion: '膨脹教訓老升級：升級卡權重壓過新鮮草稿',
        decision: 'maintain',
        createdAt: DateTime.now().subtract(const Duration(days: 5)),
      ));
      final pool = LifeTreeStore.instance.activeLessons(days: 7, limit: 30);
      expect(pool.length, greaterThan(3), reason: '閘前池子确实超頂');
      final kept = AgentLoopPromptBuilder.sortLessonsByWeight(pool)
          .take(AgentLoopPromptBuilder.lessonInjectCeiling)
          .toList();
      expect(kept.length, 3, reason: '閘後張數設頂');
      expect(kept.first.conclusion.startsWith('膨脹教訓老升級'), isTrue,
          reason: '權重序：升級卡（老但硬）壓過新鮮草稿——擠掉的是最弱的');
      // 端到端：prompt 夢的藥段不超頂
      final prompt =
          AgentLoopPromptBuilder.build(toolRegistry: AgentToolRegistry());
      final dreamSectionHits =
          '膨脹教訓'.allMatches(prompt).length;
      expect(dreamSectionHits, lessThanOrEqualTo(3),
          reason: '話癆閘端到端生效（夢的藥段 ≤ 上限）');
    });

    test('純函數：reflowEvidenceScore——👎旁失敗=證據量+1（Reflexion 外部訊號）',
        () {
      final t = DateTime.now();
      final fbAt = t;
      GrowthRow rowAt(DateTime at) => GrowthRow(
          id: 1,
          sourceOrgan: 'x',
          kind: 'user_feedback',
          payload: const {},
          createdAt: at);
      // 無任何訊號 → 0 分（defer）
      expect(
          GrowthEngine.reflowEvidenceScore(
              dreamCreatedAt: t,
              citedBeforeNow: false,
              negativeFeedback: const [],
              failures: const []),
          0);
      // 只有 👎 → 1 分（外部負訊號本身算一分）
      expect(
          GrowthEngine.reflowEvidenceScore(
              dreamCreatedAt: t,
              citedBeforeNow: false,
              negativeFeedback: [rowAt(fbAt)],
              failures: const []),
          1);
      // 👎 旁有失敗（30 分鐘內）→ 對齊 +1 = 2 分
      expect(
          GrowthEngine.reflowEvidenceScore(
              dreamCreatedAt: t,
              citedBeforeNow: false,
              negativeFeedback: [rowAt(fbAt)],
              failures: [rowAt(fbAt.add(const Duration(minutes: 10)))]),
          2);
      // 👎 遠距離失敗（超過對齊窗）→ 不對齊，仍 1 分
      expect(
          GrowthEngine.reflowEvidenceScore(
              dreamCreatedAt: t,
              citedBeforeNow: false,
              negativeFeedback: [rowAt(fbAt)],
              failures: [rowAt(fbAt.add(const Duration(hours: 5)))]),
          1);
      // 引用複驗命中 → +2（「用了」是最硬證據）
      expect(
          GrowthEngine.reflowEvidenceScore(
              dreamCreatedAt: t,
              citedBeforeNow: true,
              negativeFeedback: const [],
              failures: const []),
          2);
    });
  });

  // ═══════════ 切片2：使用者回饋通道 ═══════════

  group('切片2 使用者回饋通道', () {
    test('帳本詞彙：user_feedback 筆 listSince 可讀、polarity 分流', () {
      GrowthLedger.instance.emit(
        sourceOrgan: 'answer_feedback_bar',
        sourceRef: 'm1',
        kind: 'user_feedback',
        payload: {'verdict': 'accurate', 'polarity': 'positive'},
      );
      GrowthLedger.instance.emit(
        sourceOrgan: 'answer_feedback_bar',
        sourceRef: 'm2',
        kind: 'user_feedback',
        payload: {'verdict': 'inaccurate', 'polarity': 'negative'},
      );
      final rows =
          GrowthLedger.instance.listSince(kind: 'user_feedback', days: 7);
      expect(rows.length, 2);
      expect(rows.where((r) => r.payload['polarity'] == 'negative').length, 1,
          reason: 'Blue 的 👎 = 強訊號，做夢端按 polarity 取用');
      expect(rows.first.origin, 'real',
          reason: '回饋是真實互動資料（資料主權 _origin 分流）');
    });

    testWidgets('UI 零新入口：回饋掛點=既有 AnswerFeedbackBar（渲染鎖，零改 widget）',
        (tester) async {
      // 回饋動作掛在既有三 chip 列（準確/不準確/先別採用）——本測為渲染鎖：
      // AnswerFeedbackBar 仍在訊息氣泡組件樹中（改壞即紅）。
      final msg = Message(
        id: 'm-render',
        role: 'assistant',
        content: '這是一段測試回覆，下面應該出現回饋列。',
        timestamp: DateTime.now(),
      );
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          extensions: [
            BridgeDSColors.dark,
            TierTheme.fromManifest(
                TierRegistry.fromManifestString(TestManifestString.bridgeDefault)),
          ],
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: AnswerFeedbackBar(
              msg: msg,
              onFeedback: (_, __) {},
            ),
          ),
        ),
      ));
      expect(find.text('準確'), findsOne);
      expect(find.text('不準確'), findsOne);
      expect(find.text('先別採用'), findsOne);
      await tester.tap(find.text('不準確'));
      await tester.pump();
    });

    test('emit fail-open：未 initialize 時回饋記帳靜默 no-op 不炸', () {
      GrowthLedger.instance.resetForTest(); // 模拟未啟動
      expect(
          () => GrowthLedger.instance.emit(
                sourceOrgan: 'answer_feedback_bar',
                kind: 'user_feedback',
                payload: const {'polarity': 'negative'},
              ),
          returnsNormally);
    });
  });

  // ═══════════ 切片3：慢迴路拍板閘 ═══════════

  group('切片3 慢迴路拍板閘', () {
    test('停滯偵測純函數：動作後零引用=空轉家族；有引用=閉嘴', () {
      final now = DateTime.now();
      final old = now.subtract(const Duration(days: 10));
      final stagnant = GrowthEngine.stagnantLessonFamilies(
        actionFirstSeen: {
          'rsi:toolfail:20261130': old,
          'rsi:reflow:20261130': old,
          'rsi:toolfailx:20261130': old, // 純銷帳家族不參展
          'rsi:fresh:20261209': now.subtract(const Duration(days: 1)),
        },
        citedTimeline: const [],
        now: now,
      );
      expect(stagnant, ['reflow', 'toolfail'],
          reason: '滿 7 天且無引用的行為家族都被點名（排序穩定）');
      // 同樣資料但引用軸有動作後筆 → 全部閉嘴（寧可不開卡不可誤開）
      final quiet = GrowthEngine.stagnantLessonFamilies(
        actionFirstSeen: {'rsi:toolfail:20261130': old},
        citedTimeline: [now.subtract(const Duration(days: 1))],
        now: now,
      );
      expect(quiet, isEmpty);
    });

    test('slowLoopTick：停滯→提議卡（未注入開卡器=只記帳，誠實不假開）', () {
      final now = DateTime.now();
      GrowthLedger.instance.emit(
        sourceOrgan: 'growth_engine',
        kind: 'action_metric',
        payload: const {'tree.new_branch': 0},
        actionId: 'rsi:toolfail:20261130',
      );
      backdate('action_metric', 10); // 時間機器：動作落地推Old 10 天
      GrowthEngine.instance.slowLoopTick(now);
      final rows = GrowthLedger.instance
          .listSince(kind: 'slowloop_proposed', days: 30);
      expect(rows.length, 1, reason: '偵測到空轉→觀測留痕入帳（card 未注入=誠實零開卡）');
      expect(rows.first.payload['family'], 'toolfail');
      // 冪等：同輪再跑，帳本已有未結案提議（未注入開卡器時靠同一偵測）——
      // 純單測環境無 DecisionCard 去重，所以帳本層不重複發（每 tick 可重複
      // 留痕由 tryOpenCard 在真環境去重；此測鎖「不炸、有痕」）
      expect(
          () => GrowthEngine.instance.slowLoopTick(now), returnsNormally);
    });

    test('人類拍板才改規則：執行端刻意 UnimplementedError（DGM 鐵律）', () {
      expect(
          () => GrowthEngine.instance.applyRuleEvolution('toolfail', 'A'),
          throwsA(isA<UnimplementedError>()));
    });
  });
}
