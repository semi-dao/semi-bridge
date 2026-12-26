// dgx_lite_kit_discrimination_test.dart
// [刀D 2026-12-26 dgx 全面功能] 回歸鎖（刀E）——配備面鑑別閘＋動作詞安全網
// ＋升級口正則。確定性 mock（debugQueryEmbedOverride 餵手造向量），
// 不依賴 EG2 活體——CI 可跑。
//
// 量測實據（真 EG2，2026-12-26，dgx_lite_kit_probe_test.dart）：
//   病例句「用終端機列出 ~/Downloads 最近修改的 5 個檔案」：
//     48 把全 ≥0.657（top1 desktop_files=0.789、run_terminal=0.757）→ 舊門檻
//     「≥0.50 連續」永不 break → kit＝全部 48 把（活體 78 把）
//   聊天句「今天心情不好」：top1=0.658、min=0.579 → 也 48 把（含 run_terminal）
//   → 任務 vs 聊天零鑑別；kit 描述 11,367 字灌進 lite prompt。
//
// 鎖四件事：
//   (1) 病例句 relativeBand 啟用 → run_terminal 必入 kit、kit ≤ 15 把
//   (2) 聊天句 relativeBand 啟用 → kit ≤ 3 把（弱訊號上限），不膨脹
//   (3) 動作詞安全網：動詞句帶內漏核心工具 → 補進（上限 3）；
//       純聊天句不觸發安全網
//   (4) relativeBand=null（預設）→ 舊語義原封不動（全部 ≥0.50 進 kit）
//   (5) _liteNeedsTool 新正則：誠實拒答句＝升級訊號；一般回答不誤觸

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_tools/tool_seek_tool.dart';
import 'package:bridge_app/services/brain_container/embedding/embedding_service.dart';
import 'package:bridge_app/services/bridge_action_executor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const caseMsg = '用終端機列出 ~/Downloads 最近修改的 5 個檔案，各標註修改時間';
  const chatMsg = '今天心情不好';

  /// 手造向量空間：query 與工具描述都映射到 4 維單位向量。
  /// 用「分量權重」控制 cosine——模擬真 EG2 的分佈形狀：
  ///   - 病例句：desktop_files/run_terminal 高分、其他接近但略低（全 ≥0.5）
  ///   - 聊天句：全部擠在 ~0.66 窄帶
  /// 這裡直接用「指定分數」建正交基底向量，讓 cosine 精確可控。
  ///
  /// 作法：query 向量 q=(1,0,0,0)。工具 t 的向量 = cos(θ)·e0 + sin(θ)·e1，
  /// cos(θ)=targetScore → cosine(q,t)=targetScore。各工具用不同 e1 分量
  /// 無所謂（與 q 正交）。4 維夠用：e0 給 cosine、e1/e2/e3 給變化。
  double _sqrt(double x) {
    var r = x;
    for (var i = 0; i < 40; i++) {
      r = 0.5 * (r + x / r);
    }
    return r;
  }

  List<double> vecFor(double targetCos, int salt) {
    final s = 1 - targetCos * targetCos <= 0
        ? 0.0
        : (1 - targetCos * targetCos);
    final sin = s <= 0 ? 0.0 : _sqrt(s);
    return [targetCos, sin, salt * 0.001, 0];
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    EmbeddingService.instance.resetEmbedQueryRunsForTest();
  });

  tearDown(() {
    EmbeddingService.debugQueryEmbedOverride = null;
    EmbeddingService.instance.resetEmbedQueryRunsForTest();
  });

  AgentToolRegistry buildRegistry() => AgentToolRegistry.withDefaults(
    bridgeActionExecutor: BridgeActionExecutor(),
    brainContainerService: null,
  );

  group('[刀D] topToolsFor 鑑別閘（relativeBand）', () {
    test('病例句：run_terminal 必入 kit、kit 收斂 ≤15（不再 48 把全進）', () async {
      // 真 EG2 量測形狀：desktop_files=0.789、run_terminal=0.757、其餘
      // 0.74~0.657 連續分佈（全部 ≥0.50 → 舊門檻全進）
      final targets = <String, double>{
        'desktop_files': 0.789,
        'run_terminal': 0.757,
        'intel_refute': 0.744,
        'memory_search': 0.726,
        'vault_search': 0.724,
        'sop_run': 0.722,
        'web_search': 0.722,
        'read_source_file': 0.722,
        'create_document': 0.717,
        'concept_extract': 0.712,
      };
      var salt = 1;
      EmbeddingService.debugQueryEmbedOverride = (q) async {
        if (q == caseMsg) return [1, 0, 0, 0];
        // 工具向量——從 q 字串抓工具名（warmup 嵌入的是「name：desc」）
        final name = q.split('：').first;
        final t = targets[name] ?? 0.70 - (salt++) * 0.001;
        return vecFor(t, salt);
      };

      final seek = CompassToolSeekTool(buildRegistry());
      await seek.warmup();
      final kit = await seek.topToolsFor(caseMsg, relativeBand: 0.05);
      final names = kit.map((t) => t.name).toList();
      expect(
        names,
        contains('run_terminal'),
        reason: '病例句配備必含 run_terminal（刀D 治本）',
      );
      expect(names, contains('desktop_files'));
      expect(
        kit.length,
        lessThanOrEqualTo(15),
        reason: '鑑別閘生效——kit 不得再是全部 48 把',
      );
    });

    test('純聊天句：弱訊號上限 3 把（kit 不膨脹）', () async {
      // 真 EG2 量測：top1=0.658、min=0.579 全擠窄帶
      var salt = 1;
      EmbeddingService.debugQueryEmbedOverride = (q) async {
        if (q == chatMsg) return [1, 0, 0, 0];
        final t = 0.658 - (salt++) * 0.002;
        return vecFor(t, salt);
      };
      final seek = CompassToolSeekTool(buildRegistry());
      await seek.warmup();
      final kit = await seek.topToolsFor(chatMsg, relativeBand: 0.05);
      expect(
        kit.length,
        lessThanOrEqualTo(3),
        reason: '純聊天句 top1<0.70 弱訊號 → kit 上限 3',
      );
      // 誠實邊界：EG2 對純聊天句無鑑別力（量測：48 把全擠 0.58~0.66），
      // top3 是誰不重要——重要的是 kit 不膨脹（lite prompt 不被 11K 字
      // 配備淹沒）。而且純聊天句實際走對話直通道，kit 根本不進 prompt。
    });

    test('relativeBand=null（預設）→ 舊語義原封不動（全部 ≥0.50 進 kit）', () async {
      var salt = 1;
      EmbeddingService.debugQueryEmbedOverride = (q) async {
        if (q == caseMsg) return [1, 0, 0, 0];
        final t = 0.789 - (salt++) * 0.003;
        return vecFor(t, salt);
      };
      final seek = CompassToolSeekTool(buildRegistry());
      await seek.warmup();
      final kit = await seek.topToolsFor(caseMsg);
      final legacyCount = buildRegistry().active.length - 1;
      expect(kit.length, legacyCount, reason: '不帶 relativeBand 的呼叫者（其他站）行為不變');
    });
  });

  group('[刀D] 動作詞安全網', () {
    test('動詞句帶內漏核心工具 → 補進（上限 3）', () async {
      // 模擬：query 與所有工具 cosine 低（語義短路）→ 帶內只有 top1
      var salt = 1;
      EmbeddingService.debugQueryEmbedOverride = (q) async {
        if (q == caseMsg) return [1, 0, 0, 0];
        final name = q.split('：').first;
        // 只有 memory_search 高分——動作工具全部低分落選
        final t = name == 'memory_search' ? 0.80 : 0.30 - (salt++) * 0.001;
        return vecFor(t, salt);
      };
      final seek = CompassToolSeekTool(buildRegistry());
      await seek.warmup();
      final kit = await seek.topToolsFor(caseMsg, relativeBand: 0.05);
      final names = kit.map((t) => t.name).toList();
      expect(
        names,
        contains('run_terminal'),
        reason: '安全網必補 run_terminal（動作動詞「用終端機列出」）',
      );
      expect(
        names,
        contains('read_source_file'),
        reason: '安全網補 read_source_file（動作核心）',
      );
      // 安全網上限 3＋帶內 1（memory_search）≤ 4
      expect(kit.length, lessThanOrEqualTo(4));
    });

    test('純聊天句不觸發安全網（無動作動詞）', () async {
      var salt = 1;
      EmbeddingService.debugQueryEmbedOverride = (q) async {
        if (q == chatMsg) return [1, 0, 0, 0];
        final t = 0.60 - (salt++) * 0.002;
        return vecFor(t, salt);
      };
      final seek = CompassToolSeekTool(buildRegistry());
      await seek.warmup();
      final kit = await seek.topToolsFor(chatMsg, relativeBand: 0.05);
      final names = kit.map((t) => t.name).toList();
      // 安全網不觸發＝kit 大小不因安全網膨脹。帶內 top 可能本身就有
      // 動作工具（EG2 無鑑別力），那不是安全網的作為——區分方式：
      // 安全網上限 3＋帶內 cap 3 → 若安全網觸發 kit 會 ≥4（除非帶內
      // 已含）。這裡用「無動詞 → 不補」直接驗：帶內 top1 是記憶類，
      // 若 kit 含 run_terminal 只能是安全網補的 → 必須不含。
      expect(kit.length, lessThanOrEqualTo(3));
      expect(names, isNot(contains('read_source_file')),
          reason: '純聊天句無動作動詞——安全網不得補 read_source_file');
    });
  });

  group('[刀D] _liteNeedsTool 升級口新正則', () {
    // 透過 AgentLoop 公開靜態測——正則本身是 private，用測試 hook。
    // AgentLoop 沒有暴露；改用 run 行為測太重。這裡直接複製正則測樣式，
    // 並在 agent_loop.dart 留 `@visibleForTesting static RegExp get
    // liteNeedsToolForTest`——見下方測試前置。
    final re = AgentLoop.liteNeedsToolForTest;

    test('誠實拒答句＝升級訊號', () {
      expect(re.hasMatch('我沒有辦法真的幫你跑終端機指令'), isTrue, reason: '病例 22:07 原句型');
      expect(re.hasMatch('我沒有權限直接執行終端機指令'), isTrue);
      expect(re.hasMatch('我做不到直接列出檔案'), isTrue);
      expect(re.hasMatch('我無法直接幫你跑這個指令'), isTrue);
      expect(re.hasMatch('我沒有權限替你操作終端機'), isTrue);
      expect(re.hasMatch('〔需要工具〕'), isTrue, reason: '舊暗號保留');
    });

    test('一般回答不誤觸', () {
      expect(re.hasMatch('今天天氣不錯'), isFalse);
      expect(re.hasMatch('我無法理解你的問題'), isFalse, reason: '「無法理解」是一般回答，不是工具拒答');
      expect(re.hasMatch('這個問題我沒辦法回答'), isFalse, reason: '沒有動作動詞的「沒辦法」不觸發');
      expect(re.hasMatch('已完成檔案列表'), isFalse);
    });
  });
}
