// [小葵 2026-09-21] R5 夢境沉思回歸鎖
// 夢境寫生命樹——用 dbPathOverride 注入暫存 DB（R4 教訓：測試絕不碰真庫）
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/compass/compass_self_gauge.dart';
import 'package:bridge_app/services/life_tree/dream_service.dart';
import 'package:bridge_app/services/life_tree/intention_fulfillment.dart'; // [A7] 議程5
import 'package:bridge_app/services/life_tree/life_tree_store.dart';
import 'package:bridge_app/services/routines/system_routine_recorder.dart';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('dream_test');
    LifeTreeStore.dbPathOverride = '${tmp.path}/causal_ledger.db';
  });

  tearDown(() {
    LifeTreeStore.instance.dispose();
    LifeTreeStore.dbPathOverride = null;
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  CompassSelfMetrics metrics({
    int judgments = 0,
    int need = 0,
    int escalated = 0,
    int heals = 0,
    int pending = 0,
    int cognitive = 0,
  }) =>
      CompassSelfMetrics(
        k1Judgments: judgments,
        k1Need: need,
        k1Escalated: escalated,
        k1EscalateRate: judgments > 0 ? escalated / judgments : 0,
        k1RuleShare: 0,
        selfHeals: heals,
        pendingWounds: pending,
        cognitiveWounds: cognitive,
        medicines: 78,
        pitfalls: 40,
        coverage: 1.0,
        dreams: 0,
        unrevisited: 0,
        computedAt: DateTime(2026, 9, 21, 23, 0),
      );

  test('有紅燈有遺憾的夢：結論卡入生命樹＋白話摘要', () {
    // 先種一條遺憾
    final store = LifeTreeStore.instance;
    final rid = store.addThoughtBranch(LifeTreeThoughtBranch(
      ledgerId: 1,
      thought: '當時想過先寫測試再動手，但時間壓力選了先衝',
      createdAt: DateTime(2026, 9, 20),
    ));
    expect(rid, greaterThan(0));

    final result = DreamService.instance.runDream(
      redFlags: ['未結案傷口 5 筆堆積——同工具反覆撞牆沒長出藥'],
      metrics: metrics(judgments: 20, need: 12, escalated: 3),
      regrets: store.unrevisitedBranches(),
      dreamers: ['semiwasabi'],
    );

    expect(result.conclusions, greaterThanOrEqualTo(3),
        reason: '紅燈 1 + K1 統計 1 + 遺憾 1');
    expect(result.summary.any((s) => s.contains('撞牆')), isTrue);
    expect(result.summary.any((s) => s.contains('守門員')), isTrue,
        reason: '20 次判斷 escalate 15% → 健康維持');

    // 夢境主幹真的有卡
    final dreams = store.recentDreams();
    expect(dreams.length, result.conclusions);
    expect(dreams.every((d) => d.branchType == 'agent_draft'), isTrue,
        reason: 'MVP 草稿卡——不冒充共識');
    expect(dreams.any((d) => d.decision == 'propose'), isTrue);
    expect(dreams.any((d) => d.decision == 'escalate_to_user'), isTrue);
    expect(dreams.first.dreamSessionId, result.sessionId);
  });

  test('無事可夢：安睡卡也要留痕（迴路活著的證明）', () {
    final result = DreamService.instance.runDream(
      redFlags: [],
      metrics: metrics(judgments: 3), // 不足 10 → 不出統計卡
      regrets: [],
    );
    expect(result.conclusions, 1);
    final dreams = LifeTreeStore.instance.recentDreams();
    expect(dreams.single.conclusion, contains('安睡'));
    expect(dreams.single.decision, 'maintain');
  });

  test('K1 escalate 率過高 → propose 卡（回饋閾值的線索）', () {
    DreamService.instance.runDream(
      redFlags: [],
      metrics: metrics(judgments: 12, escalated: 9), // 75% 過高
      regrets: [],
    );
    final dreams = LifeTreeStore.instance.recentDreams();
    expect(dreams.single.decision, 'propose');
    expect(dreams.single.conclusion, contains('重新訓練'));
  });

  test('夢境收尾：痊癒的舊傷口自動銷案＋結論卡說清楚 [Blue 2026-09-21 拍板]', () {
    final closed = <int>[];
    final result = DreamService.instance.runDream(
      redFlags: [],
      metrics: metrics(judgments: 3),
      regrets: [],
      pendingWounds: [
        const PendingWound(
          pitfallId: 38,
          toolName: 'compass_read',
          text: '【pending·傷口立案】compass_read 失敗：器官 agent.mind 不存在於羅盤',
        ),
      ],
      woundHealer: (w) {
        closed.add(w.pitfallId);
        return true; // agent.mind 現在存在 → 痊癒
      },
    );

    expect(closed, [38], reason: '傷口驗證器有被叫');
    expect(result.summary.any((s) => s.contains('銷案')), isTrue);
    final dreams = LifeTreeStore.instance.recentDreams();
    final healCard = dreams.firstWhere((d) =>
        d.conclusion.contains('痊癒') || d.conclusion.contains('銷案'));
    expect(healCard.sourceClues.first, contains('#38'));
    expect(healCard.decision, 'maintain');
  });

  test('夢境收尾：未痊癒的傷口只觀察、不銷案、不產結論卡', () {
    final result = DreamService.instance.runDream(
      redFlags: [],
      metrics: metrics(judgments: 3),
      regrets: [],
      pendingWounds: [
        const PendingWound(
          pitfallId: 99,
          toolName: 'run_terminal',
          text: '【pending·傷口立案】run_terminal 失敗：指令不在白名單內',
        ),
      ],
      woundHealer: (w) => false, // 還沒好
    );
    expect(result.summary.any((s) => s.contains('還沒好')), isTrue);
    // 不產銷案卡——只有安睡卡（無紅燈無遺憾無統計）
    final dreams = LifeTreeStore.instance.recentDreams();
    expect(dreams.where((d) => d.conclusion.contains('銷案')), isEmpty);
  });

  group('A4 議程 4：招式體檢 [2026-12-09 Blue 拍板②]', () {
    test('diverged 招式 → 出結論卡（帶 divergedSteps 與 top diff）', () {
      final result = DreamService.instance.runDream(
        redFlags: [],
        metrics: metrics(judgments: 3), // 不出統計卡
        regrets: [],
        routinesForCheckup: [
          RoutineCheckupSubject(
            routineId: 'sr_123',
            name: '開啟筆記',
            events: [
              SystemRoutineEvent(
                  seq: 0, t: 1000.0, action: 'click', app: 'Pages'),
            ],
          ),
        ],
        // 注假體檢器——diverged 報告（真實版=shadowCompare 純函數）
        shadowCompare: (events) => {
          'verdict': 'diverged',
          'totalSteps': 5,
          'divergedSteps': 2,
          'diffs': [
            {'seq': 1, 'new': 'eo_open_app 前置'},
            {'seq': 3, 'new': 'type_bg text 注入'},
          ],
        },
      );

      expect(result.conclusions, 1, reason: 'diverged 招式出卡');
      expect(result.summary.single, contains('開啟筆記'));
      expect(result.summary.single, contains('2 步對不上'));

      final dreams = LifeTreeStore.instance.recentDreams();
      final checkupCard = dreams.firstWhere(
          (d) => d.conclusion.contains('開啟筆記'),
          orElse: () => throw StateError('找不到體檢結論卡'));
      expect(checkupCard.decision, 'propose');
      expect(checkupCard.branchType, 'agent_draft');
      // verdict 帶 divergedSteps 數與 top diff
      expect(checkupCard.conclusion, contains('2'));
      expect(checkupCard.conclusion, contains('第 1 步'));
      expect(checkupCard.conclusion, contains('eo_open_app'));
      expect(checkupCard.sourceClues.any((c) => c.contains('sr_123')), isTrue);
      expect(
          checkupCard.sourceClues
              .any((c) => c.contains('2/5 步路線漂移')),
          isTrue);
    });

    test('identical 招式 → 零卡不噪音化', () {
      final result = DreamService.instance.runDream(
        redFlags: [],
        metrics: metrics(judgments: 3),
        regrets: [],
        routinesForCheckup: [
          const RoutineCheckupSubject(
            routineId: 'sr_456',
            name: '存檔',
            events: [],
          ),
        ],
        shadowCompare: (events) => {
          'verdict': 'identical',
          'totalSteps': 3,
          'divergedSteps': 0,
          'diffs': <Map<String, dynamic>>[],
        },
      );

      // identical 不產卡——只有安睡卡（夢境留痕）
      final dreams = LifeTreeStore.instance.recentDreams();
      expect(dreams.where((d) => d.conclusion.contains('存檔')), isEmpty,
          reason: 'identical 不噪音化');
      expect(dreams.single.conclusion, contains('安睡'));
      expect(result.summary.any((s) => s.contains('存檔')), isFalse);
    });

    test('空招式庫 → 零卡不炸（體檢安靜跳過）', () {
      final result = DreamService.instance.runDream(
        redFlags: [],
        metrics: metrics(judgments: 3),
        regrets: [],
        routinesForCheckup: const [],
      );

      expect(result.conclusions, 1, reason: '只有安睡卡');
      expect(
          LifeTreeStore.instance.recentDreams().single.conclusion,
          contains('安睡'));
    });

    test('真實 shadowCompare 接線：預設體檢器=回放器純函數（乾跑）', () {
      // 不注 shadowCompare → dream_service 直接吃
      // SystemRoutinePlayer.instance.shadowCompare——
      // 僅座標 click 的舊式招式必 diverged（開場開 App 是新行為漂移點）
      final result = DreamService.instance.runDream(
        redFlags: [],
        metrics: metrics(judgments: 3),
        regrets: [],
        routinesForCheckup: [
          RoutineCheckupSubject(
            routineId: 'sr_789',
            name: '座標直點舊招',
            events: [
              SystemRoutineEvent(
                seq: 0,
                t: 1000.0,
                action: 'click',
                app: 'Pages',
                x: 10,
                y: 10,
              ),
            ],
          ),
        ],
      );

      expect(result.summary.single, contains('座標直點舊招'));
      final dreams = LifeTreeStore.instance.recentDreams();
      expect(dreams.firstWhere((d) => d.conclusion.contains('座標直點舊招'))
          .sourceClues
          .first,
          contains('shadow 對帳 diverged'));
    });
  });

  group('A7 議程 5：意圖兌現巡檢 [2026-12-10 Blue 批准]', () {
    final d1 = DateTime(2026, 12, 8, 10);
    final d2 = DateTime(2026, 12, 9, 10);
    final d3 = DateTime(2026, 12, 10, 2);

    ConversationLogEntry log(String id, DateTime at, String content) =>
        ConversationLogEntry(id: id, content: content, createdAt: at);

    test('未兌現意圖 → 巡檢結論卡（propose，帶宣稱原文+日期+對象）', () {
      final result = DreamService.instance.runDream(
        redFlags: [],
        metrics: metrics(judgments: 3), // 不出統計卡
        regrets: [],
        conversationLog: [
          log('s1', d1,
              'Blue: 幫我弄議程5\n小葵: 我接下來會去註冊 dream_service 議程5'),
          log('s2', d2, '小葵: 還在想\n小葵: 今天先做別的'),
          log('s3', d3, '小葵: 好\n小葵: 我先看看現況'),
        ],
      );

      expect(result.conclusions, 1, reason: '意圖巡檢出卡（非安睡卡）');
      expect(result.summary.single, contains('dream_service'));
      expect(result.summary.single, contains('核對'));

      final dreams = LifeTreeStore.instance.recentDreams();
      final card = dreams.firstWhere(
          (d) => d.conclusion.contains('口頭支票'),
          orElse: () => throw StateError('找不到意圖巡檢結論卡'));
      expect(card.decision, 'propose');
      expect(card.branchType, 'agent_draft');
      // 列 case：宣稱原文 + 日期 + 無後續證據
      expect(card.conclusion, contains('議程5')); // 宣稱原文關鍵詞
      expect(card.conclusion, contains('dream_service')); // 對象詞
      expect(card.sourceClues.first, contains('2026-12-08 宣稱')); // 日期
      expect(
          card.sourceClues.any((c) => c.contains('意圖兌現巡檢')), isTrue);
      expect(
          card.sourceClues.any((c) => c.contains('寧漏勿誤')), isTrue);
    });

    test('全兌現 → 靜默零打擾（該區不出現，只有安睡卡）', () {
      final result = DreamService.instance.runDream(
        redFlags: [],
        metrics: metrics(judgments: 3),
        regrets: [],
        conversationLog: [
          log('s1', d1, '小葵: 我接下來會去註冊 dream_service 議程5'),
          log('s2', d2, '小葵: dream_service 的議程5已註冊完成\n小葵: 測試也補好了'),
          log('s3', d3, '小葵: 繼續推進\n小葵: 收工'),
        ],
      );

      expect(result.conclusions, 1, reason: '只有安睡卡');
      final dreams = LifeTreeStore.instance.recentDreams();
      expect(dreams.single.conclusion, contains('安睡'),
          reason: '兌現=靜默，不出意圖巡檢卡');
      expect(result.summary.any((s) => s.contains('核對')), isFalse);
    });

    test('空對話源 → 議程 5 安靜跳過（不炸不洗版安睡卡文案）', () {
      final result = DreamService.instance.runDream(
        redFlags: [],
        metrics: metrics(judgments: 3),
        regrets: [],
        conversationLog: const [],
      );

      expect(result.conclusions, 1, reason: '只有安睡卡');
      expect(LifeTreeStore.instance.recentDreams().single.conclusion,
          contains('安睡'));
      expect(result.summary.single, contains('一切平靜'));
    });

    test('註冊斷言：runDream 簽名含 conversationLog 參數（注入式接線鎖）', () {
      // 議程註冊的結構證據：dream_service 公開參數存在且預設空表
      // （未注＝議程 5 靜默——不打擾既有 17 條 dream 卷的行為）。
      // 這條鎖住「參數被拔掉=測試紅」，防未來重構悄悄斷線。
      // 字串級鎖（比 reflection 可靠——Dart 無 runtime signature introspection）。
      final src = File('lib/services/life_tree/dream_service.dart')
          .readAsStringSync();
      expect(src.contains('List<ConversationLogEntry> conversationLog'), isTrue,
          reason: 'runDream 參數被拔=議程5斷線');
      expect(src.contains('議程 5：意圖兌現巡檢'), isTrue,
          reason: '議程5執行區塊被刪=斷線');
      expect(src.contains('detectUnfulfilledIntentions'), isTrue,
          reason: '純函數接線被刪=斷線');
    });
  });

  group('A8 十字路口回溯補記 [2026-12-10 Blue 批 A 路]', () {
    final d1 = DateTime(2026, 12, 8, 10);
    final d2 = DateTime(2026, 12, 9, 10);
    final d3 = DateTime(2026, 12, 10, 2);

    ConversationLogEntry log(String id, DateTime at, String content) =>
        ConversationLogEntry(id: id, content: content, createdAt: at);

    test('十字路口 → 補記寫入生命樹（whyNotTaken=null＋來源標記＋ledgerId=0）', () {
      final result = DreamService.instance.runDream(
        redFlags: [],
        metrics: metrics(judgments: 3), // 不出統計卡
        regrets: [],
        conversationLog: [
          log('s1', d1,
              'Blue: 怎麼弄\n小葵: 方案A：先寫測試再動刀，方案B：直接改'
              'chat_controller\n小葵: 兩個都可行'),
          log('s2', d2, '小葵: 我決定先走方案A，穩一點'),
          log('s3', d3, '小葵: 好，收工'),
        ],
      );

      // 補記不是結論卡——conclusions 維持只有安睡卡
      expect(result.conclusions, 1, reason: '純寫入側不出結論卡');
      expect(result.backfilled, 1, reason: '補記 1 筆');
      expect(result.summary.any((s) => s.contains('岔路口')), isTrue,
          reason: '摘要帶一行統計');

      // 落庫驗屍：unrevisitedBranches 讀得回、欄位值正確
      final store = LifeTreeStore.instance;
      final pending = store.unrevisitedBranches();
      final branch = pending.firstWhere(
          (b) => b.thought.contains('先寫測試再動刀'),
          orElse: () => throw StateError('找不到補記分支'));
      expect(branch.whyNotTaken, isNull, reason: '誠實留空——補記者不知道');
      expect(branch.source, 'dream_scan_backfill', reason: '來源標記');
      expect(branch.ledgerId, 0, reason: '非帳本源標記');
      expect(branch.createdAt, d1, reason: '時間=列選項的行時間');
      // 即時立案（無 source）的舊分支不受影響——見下條
    });

    test('來源標記雙軌：即時立案（無 source）與補記（有 source）共存', () {
      final store = LifeTreeStore.instance;
      // 先種一筆「即時立案」（比照 agent_loop 認知傷口接線）
      store.addThoughtBranch(LifeTreeThoughtBranch(
        ledgerId: 1498,
        thought: '當時想過改用 Qwen-RLCD 當底座，但選了 EmbeddingGemma',
        whyNotTaken: 'benchmark 未跑',
        createdAt: DateTime(2026, 12, 1),
      ));

      DreamService.instance.runDream(
        redFlags: [],
        metrics: metrics(judgments: 3),
        regrets: [],
        conversationLog: [
          log('s1', d1, '小葵: 要嘛先寫測試，要嘛先衝功能'),
          log('s2', d2, '小葵: 我選前者'),
          log('s3', d3, '小葵: 收工'),
        ],
      );

      final pending = store.unrevisitedBranches();
      final immediate = pending.firstWhere(
          (b) => b.thought.contains('Qwen-RLCD'));
      expect(immediate.source, isNull, reason: '即時立案無來源標記（預設）');
      expect(immediate.whyNotTaken, isNotNull, reason: '即時立案有 whyNotTaken');
      final backfill = pending.firstWhere(
          (b) => b.thought.contains('先寫測試'));
      expect(backfill.source, 'dream_scan_backfill');
      expect(backfill.whyNotTaken, isNull);
    });

    test('上限閘：8 個十字路口 → 只補 5 筆（防掃描器灌水）', () {
      final result = DreamService.instance.runDream(
        redFlags: [],
        metrics: metrics(judgments: 3),
        regrets: [],
        conversationLog: [
          for (var i = 0; i < 8; i++)
            log('s$i', DateTime(2026, 12, 1 + i),
                '小葵: 方案A：做法甲$i 號，方案B：做法乙$i 號'),
          log('s9', DateTime(2026, 12, 10), '小葵: 我選方案A'),
        ],
      );
      expect(result.backfilled, 5, reason: '一次做夢補記上限 5 筆');
      expect(LifeTreeStore.instance.unrevisitedBranches(),
          hasLength(5));
    });

    test('冪等：同一批對話第二天再夢 → 零重複補記', () {
      final conv = [
        log('s1', d1, '小葵: 方案A：先寫測試，方案B：直接改'),
        log('s2', d2, '小葵: 我決定走方案A'),
        log('s3', d3, '小葵: 收工'),
      ];
      final r1 = DreamService.instance.runDream(
        redFlags: [], metrics: metrics(judgments: 3), regrets: [],
        conversationLog: conv,
      );
      expect(r1.backfilled, 1);
      // 第二場夢：同對話再掃
      final r2 = DreamService.instance.runDream(
        redFlags: [], metrics: metrics(judgments: 3), regrets: [],
        conversationLog: conv,
      );
      expect(r2.backfilled, 0, reason: '同 thought 前綴已補記過=跳過');
      expect(LifeTreeStore.instance.unrevisitedBranches(), hasLength(1));
    });

    test('靜默路徑：無十字路口 → 零寫入、dream 既有輸出不變（回歸鎖）', () {
      final result = DreamService.instance.runDream(
        redFlags: [],
        metrics: metrics(judgments: 3),
        regrets: [],
        conversationLog: [
          log('s1', d1, 'Blue: 幫我弄議程5\n小葵: 我接下來會去註冊 dream_service'),
          log('s2', d2, '小葵: 還在想\n小葵: 今天先做別的'),
          log('s3', d3, '小葵: 好\n小葵: 我先看看現況'),
        ],
      );
      expect(result.backfilled, 0);
      // 這批對話有意圖未兌現（A7 既有行為）——結論卡照舊出，
      // 補記側靜默不干擾。
      expect(result.conclusions, 1, reason: 'A7 卡照舊');
      expect(result.summary.any((s) => s.contains('岔路口')), isFalse);
      expect(
          LifeTreeStore.instance.unrevisitedBranches(), isEmpty,
          reason: '歷史主幹零寫入');
    });

    test('空對話源 → 補記安靜跳過', () {
      final result = DreamService.instance.runDream(
        redFlags: [],
        metrics: metrics(judgments: 3),
        regrets: [],
        conversationLog: const [],
      );
      expect(result.backfilled, 0);
      expect(LifeTreeStore.instance.recentDreams().single.conclusion,
          contains('安睡'));
    });

    test('註冊斷言：dream_service 接線鎖（參數被拔/區塊被刪=測試紅）', () {
      final src = File('lib/services/life_tree/dream_service.dart')
          .readAsStringSync();
      expect(src.contains('CrossroadBackfill.detectCrossroads'), isTrue,
          reason: '純函數接線被刪=補記斷線');
      expect(src.contains('kSourceMark'), isTrue,
          reason: '來源標記接線被刪=補記失去來源');
      expect(src.contains('backfilled'), isTrue,
          reason: 'DreamResult.backfilled 欄位被拔=斷線');
      expect(src.contains('議程 5 副產物區'), isTrue,
          reason: '副產物區塊被刪=斷線');
    });
  });
}
