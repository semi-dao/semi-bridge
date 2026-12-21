// two_rod_task_tool.dart
// [兩棒制引擎常駐化 2026-12-18 Blue 立案] 案卷：
// /data/農場資料庫/Blue資料區/作戰室/BRIDGE/兩棒制引擎常駐化-立案-v0.md
//
// 把「兩棒制」（偵察棒→實作棒→驗收官打回重做）從小葵層的派工 SOP
// 降級為引擎常駐的一個 graph 節點（AgentTool）。任何任務都能走
// 「偵察出地圖→實作帶地圖→驗收打回」的固定圈，不靠模型自己「想到」派工。
//
// 流程（固定三棒，上限 3 輪驗收）：
// 1. 偵察棒（scout）：派 subagent 只讀不寫，產出地圖
//    （檔案座標/依賴/風險）。prompt 明寫「禁止修改任何檔案」。
// 2. 實作棒（builder）：subagent 帶地圖執行，context 注入
//    地圖＋「禁重複偵察」條款。
// 3. 驗收官（acceptor）：本工具層用「固定檢核」逐項執行 spec 的
//    驗收指令（白名單指令/grep/檔案檢查），不靠 LLM 自評。
//    不過 → 帶失敗證據回實作棒（打回迴圈），最多 3 輪。
// 4. 三輪全敗 → 紅字回報（寧紅字鐵則：明確回傳失敗原因，禁假成功）。
//
// 建立在 delegate_subagent_tool 基座上（複用 provider 解析＋
// createSovereigntyDio() 主權攔截＋ SSE streaming＋60s timeout 模式）。
//
// 硬約束（案卷 §遵守）：
// - 不動 agent_loop.dart 主循環結構（本檔自帶圈，loop 只看最終回報）
// - 不動 chat_controller.dart（凍結法）
// - 對外流量過 DataPathGate（text/delegate）——與 delegate 系同款
//
// 套用 docs/WEAVE_HANDOFF_SPEC.md（STE-80%）概念：
// 偵察棒產出＝任務卡（【任務】【步驟】【驗收】【證據】【邊界】）；
// 打回時附「上一輪失敗證據 handle」；回傳結構含各輪摘要＋證據。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../api_service.dart';
import '../../storage_service.dart';
import '../agent_provider_profile.dart';
import '../agent_profile_store.dart';
import '../agent_tool.dart';
import '../eval/behavior_trace_hook.dart';
import '../../sovereignty/data_path_gate.dart';
import '../../sovereignty/data_path_interceptor.dart';
import 'delegate_subagent_tool.dart' as delegate_subagent_tool;

/// 專案根目錄（與 read_source_file_tool / run_terminal_tool 同款邊界）
final String _kProjectRoot = Platform.environment['BRIDGE_APP_HOME'] ??
    '${Platform.environment['HOME'] ?? ''}/Developer/bridge_app';

/// [資料主權 P0-b 2026-09-14] 兩棒流量過 DataPathGate（text/delegate）——
/// 複用 delegate_subagent_tool 的主權 Dio 組裝（同款攔截器＋timeout）。
Dio _createSovereigntyDio() {
  final dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 30),
    receiveTimeout: const Duration(seconds: 120),
    sendTimeout: const Duration(seconds: 30),
    headers: {'Content-Type': 'application/json'},
  ));
  dio.interceptors.add(SovereigntyInterceptor(
    dataClass: DataPathClass.text,
    purpose: DataPathPurpose.delegate,
  ));
  return dio;
}

/// 各 provider 的雲端 base URL（與 delegate_subagent_tool 同表）
String _providerBaseUrl(String provider) {
  switch (provider) {
    case 'glm':
      return 'https://open.bigmodel.cn/api/paas/v4';
    case 'openai':
      return 'https://api.openai.com/v1';
    case 'kimi':
      return 'https://api.moonshot.cn/v1';
    case 'claude':
      return 'https://api.anthropic.com/v1';
    case 'gemini':
      return 'https://generativelanguage.googleapis.com/v1beta/openai';
    default:
      return 'https://open.bigmodel.cn/api/paas/v4';
  }
}

/// 統一處理 base URL（移除尾部斜線，已有版本路徑則不重複加 /v1）
String _resolveBaseUrl(String baseUrl) {
  var url = baseUrl.trim();
  while (url.endsWith('/')) {
    url = url.substring(0, url.length - 1);
  }
  if (RegExp(r'/v\d+$').hasMatch(url)) {
    return url;
  }
  return '$url/v1';
}

/// 支援的 provider（與 delegate_subagent_tool 共用同一張表）
const Set<String> _kSupportedProviders = {
  'glm',
  'openai',
  'kimi',
  'claude',
  'gemini',
};

/// 驗收輪上限（案卷規格 v1：上限 3 輪）
const int _kMaxAcceptRounds = 3;

/// 偵察棒 system prompt——只讀不寫鐵則
const String _kScoutSystemPrompt =
    '你是一個偵察子代理（偵察棒）。你的唯一任務是「產出地圖」，不是執行任務。'
    '地圖包含：①檔案座標（相關檔案的相對路徑與關鍵行號）②依賴（import/呼叫鏈）'
    '③風險（可能踩到的地雷）。'
    '【禁止修改任何檔案】——偵察棒只讀不寫，任何寫入動作都是違規。'
    '用繁體中文回答，輸出簡潔的結構化地圖。';

/// 實作棒 system prompt——帶地圖執行
const String _kBuilderSystemPrompt =
    '你是一個實作子代理（實作棒）。你會收到偵察棒產出的地圖（檔案座標/依賴/風險）。'
    '【禁重複偵察】——地圖已經給你，直接照地圖執行，不要再花時間重新偵察。'
    '依【步驟】逐步執行，完成後回報每步的【證據】（做了什麼、改了哪個檔案哪一段）。'
    '用繁體中文回答。';

/// 單一輪的執行紀錄（結構化結果用）
class TwoRodRoundRecord {
  final int round; // 1-based 驗收輪
  final bool passed; // 該輪驗收是否通過
  final String builderSummary; // 實作棒該輪回報（截斷版）
  final List<String> failures; // 該輪驗收失敗項（含證據）

  const TwoRodRoundRecord({
    required this.round,
    required this.passed,
    required this.builderSummary,
    required this.failures,
  });

  Map<String, dynamic> toJson() => {
        'round': round,
        'passed': passed,
        'builder_summary': builderSummary,
        'failures': failures,
      };
}

/// two_rod_task AgentTool——兩棒制引擎常駐 graph 節點
class TwoRodTaskTool extends AgentTool {
  final Dio _dio;

  /// [dio] — 可注入 Dio 實例（測試用；預設走主權攔截 Dio）
  TwoRodTaskTool({Dio? dio}) : _dio = dio ?? _createSovereigntyDio();

  /// [測試用] 驗收官檢核接縫——覆寫後不跑真實終端指令（單測注入用）。
  /// 簽名：輸入驗收指令字串，回傳 (exitCode, stdoutTail)。
  /// null = 走預設（真實 Process.run 白名單指令）。
  @visibleForTesting
  Future<(int, String)> Function(String command)? acceptorRunnerOverride;

  @override
  String get name => 'two_rod_task';

  @override
  String get description =>
      '兩棒制任務引擎：偵察棒（subagent 只讀不寫，產出檔案座標/依賴/風險地圖）→'
      ' 實作棒（subagent 帶地圖執行，禁重複偵察）→ 驗收官（本工具用固定檢核逐項'
      '執行驗收指令，不靠 LLM 自評）。驗收不過帶失敗證據打回實作棒，最多 3 輪；'
      '三輪全敗回傳明確紅字失敗報告（寧紅字不假成功）。'
      '適合需要「先偵察再動手、做完必驗收」的程式修改/文件產出任務。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
        AgentToolParamSpec(
          name: 'goal',
          description: '任務描述（一句話目標，≤20字佳）。'
              '例如：在 two_rod_task_tool 加單元測試。',
          required: true,
        ),
        AgentToolParamSpec(
          name: 'spec',
          description: '目標檔案/規格＝驗收條件。JSON 物件：{\n'
              '- "target_files": [檔案相對路徑陣列]（實作棒的邊界，禁碰清單外檔案）\n'
              '- "accept_commands": [驗收指令陣列]（白名單內：grep/rg/dart/flutter/'
              'wc/git diff 等；每道指令 exit 0＝過，非 0＝失敗並附輸出證據）\n'
              '範例：{"target_files":["lib/x.dart"],'
              '"accept_commands":["grep -c "class X" lib/x.dart"]}',
          required: true,
        ),
        AgentToolParamSpec(
          name: 'provider',
          description: '偵察棒與實作棒共用的 LLM provider'
              '（glm/openai/kimi/claude/gemini）。不指定則用當前主大腦 provider。',
        ),
      ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final goal = args['goal']?.toString().trim();
    if (goal == null || goal.isEmpty) {
      return AgentToolResult.failure('goal 為必填參數', toolName: name);
    }

    // ── 解析 spec（目標檔案＋驗收指令）──
    final spec = _parseSpec(args['spec']);
    if (spec == null) {
      return AgentToolResult.failure(
        'spec 格式錯誤：需要 JSON 物件，含 target_files（陣列）與 '
        'accept_commands（陣列）。收到：${args['spec']?.runtimeType}',
        toolName: name,
      );
    }
    if (spec.acceptCommands.isEmpty) {
      return AgentToolResult.failure(
        'spec.accept_commands 不可為空——沒有驗收指令，驗收官無從檢核（寧紅字鐵則）。',
        toolName: name,
      );
    }

    final requestedProvider = args['provider']?.toString().trim();
    if (requestedProvider != null &&
        requestedProvider.isNotEmpty &&
        !_kSupportedProviders.contains(requestedProvider)) {
      return AgentToolResult.failure(
        '不支援的 provider「$requestedProvider」。'
        '支援的 provider：${_kSupportedProviders.join('、')}',
        toolName: name,
      );
    }

    // [教練 Agent 2026-08-07] 使用者鎖定 provider——與 delegate 系共用同一把鎖
    final lockedProvider = delegate_subagent_tool.getSubagentLockedProvider();
    if (lockedProvider != null && lockedProvider.isNotEmpty) {
      final effective = (requestedProvider != null && requestedProvider.isNotEmpty)
          ? requestedProvider
          : (await StorageService.getProvider() ?? '');
      if (effective != lockedProvider) {
        return AgentToolResult.failure(
          '使用者已鎖定 provider「$lockedProvider」，不允許兩棒制任務用「$effective」。',
          toolName: name,
        );
      }
    }

    // [OPTIMIZE W1 刀7] 跨 run 錄製——兩棒任務發起（引數只記鍵名）
    BehaviorTraceHook.instance.noteHandoffSpawn(name, args.keys);

    try {
      return await _runTwoRodLoop(
        goal: goal,
        spec: spec,
        provider: (requestedProvider != null && requestedProvider.isNotEmpty)
            ? requestedProvider
            : null,
      );
    } finally {
      // [OPTIMIZE W1 刀7] 完成回報（outcome 只記 ok/fail，在 finally 保證必達）
      // —— 成功/失敗在 _runTwoRodLoop 的回傳 result 判定後記。
    }
  }

  /// spec 解析結果
  _TwoRodSpec? _parseSpec(dynamic specArg) {
    Map<String, dynamic>? map;
    if (specArg is String) {
      try {
        final decoded = jsonDecode(specArg);
        if (decoded is Map<String, dynamic>) map = decoded;
      } catch (_) {
        return null;
      }
    } else if (specArg is Map) {
      map = Map<String, dynamic>.from(specArg);
    }
    if (map == null) return null;

    final files = (map['target_files'] as List? ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final cmds = (map['accept_commands'] as List? ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return _TwoRodSpec(targetFiles: files, acceptCommands: cmds);
  }

  /// 兩棒主圈：偵察棒（一次）→ [實作棒 → 驗收官 → (不過)打回] × 3 輪
  Future<AgentToolResult> _runTwoRodLoop({
    required String goal,
    required _TwoRodSpec spec,
    required String? provider,
  }) async {
    // ── 第 1 棒：偵察棒（只跑一次，地圖全程複用）──
    final scoutPrompt = _buildScoutPrompt(goal: goal, spec: spec);
    final scoutResult = await _callSubagent(
      systemPrompt: _kScoutSystemPrompt,
      userContent: scoutPrompt,
      provider: provider,
      timeoutSeconds: 90,
    );
    if (!scoutResult.ok) {
      BehaviorTraceHook.instance
          .noteHandoffReturn(name, errored: true, taskKey: 'scout');
      return AgentToolResult.failure(
        '偵察棒失敗，兩棒任務中止（寧紅字不假成功）：\n${scoutResult.text}',
        toolName: name,
      );
    }
    final map = scoutResult.text;
    BehaviorTraceHook.instance
        .noteHandoffReturn(name, errored: false, taskKey: 'scout');
    debugPrint('[TwoRodTask] 偵察棒完成，地圖 ${map.length} 字元');

    // ── 第 2 棒＋第 3 棒：實作棒 × 驗收官（打回迴圈，上限 _kMaxAcceptRounds）──
    final rounds = <TwoRodRoundRecord>[];
    String? lastBuilderSummary;
    List<String> lastFailures = const [];

    for (var round = 1; round <= _kMaxAcceptRounds; round++) {
      // 實作棒 prompt：第 2 輪起注入上一輪失敗證據（打回條款）
      final builderPrompt = _buildBuilderPrompt(
        goal: goal,
        spec: spec,
        map: map,
        round: round,
        previousFailures: round > 1 ? lastFailures : null,
        previousBuilderSummary: round > 1 ? lastBuilderSummary : null,
      );
      final buildResult = await _callSubagent(
        systemPrompt: _kBuilderSystemPrompt,
        userContent: builderPrompt,
        provider: provider,
        timeoutSeconds: 300,
      );
      if (!buildResult.ok) {
        // 實作棒本身失敗（逾時/斷線）＝該輪直接敗，證據入列續跑下一輪
        lastBuilderSummary = '[實作棒執行失敗] ${buildResult.text}';
        lastFailures = ['實作棒該輪執行失敗：${buildResult.text}'];
        rounds.add(TwoRodRoundRecord(
          round: round,
          passed: false,
          builderSummary: _truncate(lastBuilderSummary, 300),
          failures: lastFailures,
        ));
        BehaviorTraceHook.instance
            .noteHandoffReturn(name, errored: true, taskKey: 'round_$round');
        continue;
      }
      lastBuilderSummary = buildResult.text;

      // 驗收官：固定檢核（不靠 LLM 自評）——逐項跑驗收指令
      final failures = await _runAcceptor(spec.acceptCommands);
      final passed = failures.isEmpty;
      rounds.add(TwoRodRoundRecord(
        round: round,
        passed: passed,
        builderSummary: _truncate(lastBuilderSummary, 300),
        failures: failures,
      ));
      BehaviorTraceHook.instance.noteHandoffReturn(name,
          errored: !passed, taskKey: 'round_$round');

      if (passed) {
        // ✅ 驗收通過——成功收工
        return AgentToolResult.success(
          _buildReport(goal: goal, passed: true, map: map, rounds: rounds),
          metadata: {
            'status': 'passed',
            'rounds': rounds.length,
            'round_records': rounds.map((r) => r.toJson()).toList(),
            'provider': provider ?? 'current',
          },
        );
      }
      lastFailures = failures;
      debugPrint(
          '[TwoRodTask] 第 $round 輪驗收未過（${failures.length} 項失敗），'
          '${round < _kMaxAcceptRounds ? '帶證據打回實作棒' : '三振出局'}');
    }

    // ⛔ 三輪全敗——紅字回報（寧紅字不假成功）
    BehaviorTraceHook.instance
        .noteHandoffReturn(name, errored: true, taskKey: 'final');
    return AgentToolResult.failure(
      '三振出局（$_kMaxAcceptRounds 輪驗收全敗，寧紅字不假成功）。\n'
      '${_buildReport(goal: goal, passed: false, map: map, rounds: rounds)}',
      toolName: name,
    );
  }

  // ─────────────────────────────────────────────
  // 偵察棒 / 實作棒 prompt 組裝（WEAVE 任務卡骨架）
  // ─────────────────────────────────────────────

  /// 偵察棒 prompt——WEAVE 任務卡（【任務】【邊界】【產出】）
  String _buildScoutPrompt({
    required String goal,
    required _TwoRodSpec spec,
  }) {
    final buf = StringBuffer();
    buf.writeln('【任務】$goal');
    buf.writeln('【邊界】只讀不寫。${_filesLine(spec)}');
    buf.writeln('【產出】地圖，含三節：');
    buf.writeln('1. 檔案座標：每個相關檔案的相對路徑＋關鍵行號');
    buf.writeln('2. 依賴：import/呼叫鏈（誰引用誰）');
    buf.writeln('3. 風險：這個任務可能踩到的地雷（凍結檔案/同名衝突/…）');
    buf.writeln('【驗收（給下一棒看，你不用執行）】');
    for (final cmd in spec.acceptCommands) {
      buf.writeln('- $cmd');
    }
    return buf.toString();
  }

  /// 實作棒 prompt——帶地圖＋打回證據（WEAVE：上下文=上一棒做到哪＋證據 handle）
  String _buildBuilderPrompt({
    required String goal,
    required _TwoRodSpec spec,
    required String map,
    required int round,
    List<String>? previousFailures,
    String? previousBuilderSummary,
  }) {
    final buf = StringBuffer();
    buf.writeln('【任務】$goal');
    buf.writeln();
    buf.writeln('【偵察地圖（偵察棒產出，禁重複偵察——直接用）】');
    buf.writeln(map);
    buf.writeln();
    buf.writeln('【邊界】${_filesLine(spec)}（清單外檔案禁碰）');
    if (round > 1 && previousFailures != null) {
      buf.writeln();
      buf.writeln('【上一輪打回（第 ${round - 1} 輪驗收失敗證據——逐項修復）】');
      for (var i = 0; i < previousFailures.length; i++) {
        buf.writeln('${i + 1}. ${previousFailures[i]}');
      }
      if (previousBuilderSummary != null) {
        buf.writeln('（上一輪你回報：${_truncate(previousBuilderSummary, 200)}）');
      }
      buf.writeln('【禁重複偵察】地圖已在上方，不要重新偵察，直接修復失敗項。');
    }
    buf.writeln();
    buf.writeln('【驗收條件（完成後驗收官將逐項執行，exit 0 才算過）】');
    for (final cmd in spec.acceptCommands) {
      buf.writeln('- $cmd');
    }
    buf.writeln();
    buf.writeln('【證據】回報你做了什麼：改了哪些檔案哪一段、為何驗收會過。');
    return buf.toString();
  }

  String _filesLine(_TwoRodSpec spec) => spec.targetFiles.isEmpty
      ? '目標檔案未指定（自行判斷最小改動範圍）。'
      : '目標檔案：${spec.targetFiles.join('、')}';

  // ─────────────────────────────────────────────
  // 驗收官：固定檢核（白名單指令，逐項執行）
  // ─────────────────────────────────────────────

  /// 逐項跑驗收指令。回傳失敗清單（空＝全過）。
  /// 每項失敗都附證據（指令 + exit code + 輸出節錄）。
  Future<List<String>> _runAcceptor(List<String> commands) async {
    final failures = <String>[];
    for (final cmd in commands) {
      if (!_isAllowedAcceptorCommand(cmd)) {
        failures.add('指令不在白名單（無法驗收）：$cmd');
        continue;
      }
      final (exitCode, output) = await _runCommand(cmd);
      if (exitCode != 0) {
        failures.add(
          '驗收指令失敗（exit $exitCode）：$cmd\n輸出節錄：$output',
        );
      }
    }
    return failures;
  }

  /// 驗收官指令白名單——與 run_terminal_tool 同款前綴表
  /// （只開「查證型」指令：grep/rg/dart analyze/flutter test/git diff 等）
  static const List<String> _kAcceptorWhitelist = [
    'grep',
    'rg',
    'dart',
    'flutter',
    'wc',
    'cat',
    'head',
    'tail',
    'ls',
    'find',
    'git diff',
    'git status',
    'git log',
  ];

  bool _isAllowedAcceptorCommand(String cmd) {
    final trimmed = cmd.trim();
    return _kAcceptorWhitelist.any((prefix) => trimmed.startsWith(prefix));
  }

  /// 執行單一指令（專案根目錄下）。回傳 (exitCode, 輸出節錄)。
  /// [acceptorRunnerOverride] 可注入（單測用）。
  Future<(int, String)> _runCommand(String cmd) async {
    final override = acceptorRunnerOverride;
    if (override != null) return override(cmd);
    try {
      final result = await Process.run(
        '/bin/sh',
        ['-c', cmd],
        workingDirectory: _kProjectRoot,
      ).timeout(const Duration(seconds: 300));
      final out =
          '${result.stdout}\n${result.stderr}'.trim();
      return (result.exitCode, _truncate(out, 500));
    } on TimeoutException {
      return (-1, '指令逾時（300 秒）：$cmd');
    } catch (e) {
      return (-1, '指令執行失敗：$e');
    }
  }

  // ─────────────────────────────────────────────
  // 結果報告組裝（各輪摘要＋最終狀態＋證據）
  // ─────────────────────────────────────────────

  String _buildReport({
    required String goal,
    required bool passed,
    required String map,
    required List<TwoRodRoundRecord> rounds,
  }) {
    final buf = StringBuffer();
    buf.writeln(passed ? '✅ 兩棒制任務驗收通過' : '❌ 兩棒制任務失敗');
    buf.writeln('【任務】$goal');
    buf.writeln('【最終狀態】${passed ? "第 ${rounds.length} 輪驗收通過" : "$_kMaxAcceptRounds 輪全敗（三振）"}');
    buf.writeln();
    buf.writeln('【偵察地圖（節錄）】${_truncate(map, 400)}');
    buf.writeln();
    buf.writeln('【各輪摘要】');
    for (final r in rounds) {
      buf.writeln(
        '第 ${r.round} 輪：${r.passed ? "✅ 通過" : "❌ 未過（${r.failures.length} 項失敗）"}');
      if (!r.passed) {
        for (final f in r.failures) {
          buf.writeln('  失敗：${_truncate(f, 300)}');
        }
      }
      buf.writeln('  實作棒回報：${_truncate(r.builderSummary, 200)}');
    }
    return buf.toString();
  }

  String _truncate(String s, int max) =>
      s.length <= max ? s : '${s.substring(0, max)}…（截斷，共 ${s.length} 字元）';

  // ─────────────────────────────────────────────
  // subagent 呼叫（delegate_subagent_tool 同款技術迴路）
  // ─────────────────────────────────────────────

  Future<({bool ok, String text})> _callSubagent({
    required String systemPrompt,
    required String userContent,
    required String? provider,
    required int timeoutSeconds,
  }) async {
    try {
      final AgentToolResult result;
      if (provider == null || provider.isEmpty) {
        result = await _completeWithCurrentProvider(
          systemPrompt: systemPrompt,
          userContent: userContent,
        ).timeout(Duration(seconds: timeoutSeconds));
      } else {
        result = await _completeWithSpecifiedProvider(
          systemPrompt: systemPrompt,
          userContent: userContent,
          provider: provider,
        ).timeout(Duration(seconds: timeoutSeconds));
      }
      if (result.success && result.content.trim().isNotEmpty) {
        return (ok: true, text: result.content.trim());
      }
      return (ok: false, text: result.content);
    } on TimeoutException {
      return (ok: false, text: '子代理執行逾時（$timeoutSeconds 秒）');
    } catch (e) {
      return (ok: false, text: '子代理執行失敗：$e');
    }
  }

  /// 用當前主大腦 provider 呼叫（與 delegate_subagent_tool 同款）
  Future<AgentToolResult> _completeWithCurrentProvider({
    required String systemPrompt,
    required String userContent,
  }) async {
    final provider = await StorageService.getProvider() ?? 'glm';
    final messages = <Map<String, dynamic>>[
      {'role': 'system', 'content': systemPrompt},
      {'role': 'user', 'content': userContent},
    ];
    final result = await ApiService.completeWithMessages(messages: messages);
    if (result.trim().isEmpty) {
      return AgentToolResult.failure('子代理（provider=$provider）回傳空內容');
    }
    return AgentToolResult.success(result.trim(),
        metadata: {'provider': provider});
  }

  /// 用指定 provider 呼叫（SSE streaming，與 delegate_subagent_tool 同款）
  Future<AgentToolResult> _completeWithSpecifiedProvider({
    required String systemPrompt,
    required String userContent,
    required String provider,
  }) async {
    final token = await StorageService.getToken(provider: provider);
    if (token == null || token.trim().isEmpty) {
      return AgentToolResult.failure('Provider「$provider」未設定 API Token');
    }

    final resolvedUrl = _resolveBaseUrl(_providerBaseUrl(provider));
    final model = ApiService.defaultModelFor(provider);
    final profile =
        await ProviderProfileStore.instance.getProfile(provider, model);

    final apiData = <String, dynamic>{
      'model': model,
      'messages': [
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': userContent},
      ],
      'stream': true,
    };
    apiData.addAll(profile.apiParams);

    final content = await _streamChatCompletion(
      resolvedUrl: resolvedUrl,
      token: token,
      apiData: apiData,
      profile: profile,
    );
    if (content.trim().isEmpty) {
      return AgentToolResult.failure(
          '子代理（provider=$provider, model=$model）回傳空內容');
    }
    return AgentToolResult.success(content.trim(), metadata: {
      'provider': provider,
      'model': model,
    });
  }

  /// Streaming SSE——與 delegate_subagent_tool._streamChatCompletion 相同邏輯
  Future<String> _streamChatCompletion({
    required String resolvedUrl,
    required String token,
    required Map<String, dynamic> apiData,
    required ProviderProfile profile,
  }) async {
    final response = await _dio.post(
      '$resolvedUrl/chat/completions',
      options: Options(
        headers: {'Authorization': 'Bearer $token'},
        responseType: ResponseType.stream,
      ),
      data: apiData,
    );

    final stream = response.data.stream as Stream<List<int>>;
    final contentBuf = StringBuffer();
    final reasoningBuf = StringBuffer();
    final lineBuf = StringBuffer();

    final decodedStream = stream.cast<List<int>>().transform(utf8.decoder);

    await for (final decoded
        in decodedStream.timeout(const Duration(seconds: 90))) {
      lineBuf.write(decoded);
      final raw = lineBuf.toString();
      final events = raw.split('\n\n');
      lineBuf.clear();
      if (!raw.endsWith('\n\n')) {
        lineBuf.write(events.removeLast());
      }

      for (final event in events) {
        for (final line in event.split('\n')) {
          if (!line.startsWith('data:')) continue;
          final payload = line.substring(5).trim();
          if (payload == '[DONE]') continue;
          if (payload.isEmpty) continue;

          try {
            final json = jsonDecode(payload) as Map<String, dynamic>;
            final choices = json['choices'] as List?;
            if (choices == null || choices.isEmpty) continue;
            final delta =
                (choices[0] as Map<String, dynamic>)['delta']
                    as Map<String, dynamic>?;
            if (delta == null) continue;

            final contentDelta = delta['content'] as String?;
            if (contentDelta != null && contentDelta.isNotEmpty) {
              contentBuf.write(contentDelta);
            }
            final reasoningDelta = delta['reasoning_content'] as String?;
            if (reasoningDelta != null && reasoningDelta.isNotEmpty) {
              reasoningBuf.write(reasoningDelta);
            }
          } catch (e) {
            debugPrint('[TwoRodTask] SSE parse skip: $e');
          }
        }
      }
    }

    final content = contentBuf.toString();
    if (content.isNotEmpty) return content;
    if (profile.supportsReasoningContent) {
      final reasoning = reasoningBuf.toString();
      if (reasoning.isNotEmpty) return reasoning;
    }
    return '';
  }
}

/// spec 內部表示
class _TwoRodSpec {
  final List<String> targetFiles;
  final List<String> acceptCommands;
  const _TwoRodSpec({required this.targetFiles, required this.acceptCommands});
}
