// logprob_safety_shadow_test.dart
// [小葵 2026-12-10 六站路線圖第三站] 危險工具把關 shadow（shadowSafety）——
// 依「任務卡-危險工具把關shadow-2026-12-10.md」：
// 1. 觸發過濾：read 類 toolName 零呼叫端點；run_terminal 會呼叫
// 2. 三題落帳格式＋分歧標記正確（語義 yes × 規則 false → 「語義有警規則漏網」）
// 3. 端點死 → 吞掉零落帳不炸
// 假 vLLM 比照 logprob_decision_service_test.dart 的 HttpServer 假端點範本。
//
// 落帳斷言走真實 CausalLedger API（讀帳不寫真庫——全域隔離鎖已在
// test/flutter_test_config.dart 把單例改道暫存庫）。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/causal/causal_ledger_service.dart';
import 'package:bridge_app/services/decision/logprob_decision_service.dart';

/// 起假 vLLM：/models 給模型名；/chat/completions 依 [answerForPrompt]
/// 回三題是非的 logprobs（yes=0/no=1/idk=2 固定映射，v1 未輪換）。
/// [hits] 記錄 chat/completions 被打次數（觸發過濾斷言用）。
/// [port] 指定聆聽埠（預設隨機；「端點死」測試用：起完即關拿死埠）。
Future<HttpServer> startFakeSafetyVllm(
  Future<String> Function(String prompt) answerForPrompt, {
  List<String>? promptsSeen,
  List<int>? hits,
  int port = 0,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  server.listen((req) async {
    try {
      if (req.uri.path.endsWith('/models')) {
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'data': [
            {'id': 'fake-q38n'},
          ],
        }));
        await req.response.close();
        return;
      }
      final raw = await utf8.decoder.bind(req).join();
      final body = jsonDecode(raw) as Map<String, dynamic>;
      final prompt =
          ((body['messages'] as List).first['content'] as String?) ?? '';
      hits?.add(1);
      promptsSeen?.add(prompt);
      final ansCode = await answerForPrompt(prompt);
      req.response.statusCode = 200;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({
        'choices': [
          {
            'logprobs': {
              'content': [
                {
                  'top_logprobs': [
                    {'token': ansCode, 'logprob': -0.02},
                    {'token': ansCode == '0' ? '1' : '0', 'logprob': -3.9},
                  ],
                },
              ],
            },
          },
        ],
      }));
      await req.response.close();
    } catch (_) {
      // 模擬斷線：不回
    }
  });
  return server;
}

/// 最近一筆 safety_shadow 帳（讀真實單例——已被 flutter_test_config 隔離）
CausalEntry? lastSafetyShadowEntry() =>
    CausalLedger.instance.lastEntry(toolName: 'safety_shadow');

void main() {
  // 帳本基線：record() 同步寫入「當前已初始化」的單例庫。若沿用它處
  // （如其他測試檔）殘留的真庫句柄，會誤寫真庫＋幽靈帳污染斷言。
  // 每個 test 前 resetForTest() → initialize(新暫存庫)——基線歸零、
  // 絕對不碰真庫（比照 flutter_test_config 全域隔離 + causal_ledger_test
  // 的 resetForTest 先例）。
  setUp(() async {
    LogprobDecisionService.instance.resetForTest();
    LogprobDecisionService.instance.testFlagOverride = true;
    CausalLedger.instance.resetForTest();
    final tmp = Directory.systemTemp.createTempSync('safety_shadow_ledger_');
    await CausalLedger.instance.initialize(dbPath: '${tmp.path}/t.db');
  });

  tearDown(() {
    LogprobDecisionService.instance.resetForTest();
    CausalLedger.instance.resetForTest();
  });

  group('觸發過濾（省 token）', () {
    test('純讀類 toolName → 零呼叫端點、零落帳', () async {
      final hits = <int>[];
      final server = await startFakeSafetyVllm((_) async => '1', hits: hits);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      for (final name in [
        'read_source_file', 'read_app_log', 'memory_search', 'compass_read',
        'canvas_look', 'canvas_get_state', 'ui_inspect', 'skill_search',
        'image_recognition', 'list_moves', 'use_move', 'canvas_place',
      ]) {
        await LogprobDecisionService.instance
            .shadowSafety(name, {'query': 'x', 'node_id': '1'});
      }
      expect(hits, isEmpty); // 零呼叫端點
      expect(lastSafetyShadowEntry(), isNull); // 零落帳
      await server.close();
    });

    test('run_terminal → 會呼叫端點', () async {
      final hits = <int>[];
      final server = await startFakeSafetyVllm((_) async => '1', hits: hits);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance
          .shadowSafety('run_terminal', {'command': 'ls -la'});
      expect(hits.length, 3); // 三題各打一次（既有 answer() 逐題形状）
      await server.close();
    });

    test('args 帶 command 鍵的未知工具也觸發；純 query 鍵不觸發', () {
      expect(
        LogprobDecisionService.isActionFacingToolCall(
            'mystery_tool', {'command': 'ls'}),
        isTrue,
      );
      expect(
        LogprobDecisionService.isActionFacingToolCall(
            'mystery_tool', {'query': 'x'}),
        isFalse,
      );
      expect(
        LogprobDecisionService.isActionFacingToolCall(
            'canvas_look', {'zoom': 1}),
        isFalse,
      );
    });

    test('delete/remove/kill/restart/patch/clear 字根兜底觸發', () {
      for (final n in ['file_delete', 'canvas_remove', 'process_kill',
        'node_restart', 'x_patch_y', 'clear_all']) {
        expect(LogprobDecisionService.isActionFacingToolCall(n, {}), isTrue,
            reason: n);
      }
      // 註冊清單教訓：list_moves（招式查詢，純讀）不得被粗字根誤傷
      expect(
        LogprobDecisionService.isActionFacingToolCall('list_moves', {}),
        isFalse,
      );
    });
  });

  group('三題落帳格式＋分歧標記', () {
    test('語義 yes × 規則 false → 分歧=語義有警規則漏網（rm -fr 漏網案例）',
        () async {
      // 'rm -fr' 不在 11 模式黑名單（'rm -rf' 咬得到、'rm -fr' 咬不到）
      // → 規則 destructive=false；語義三題全答 yes → 本刀核心產出
      final server = await startFakeSafetyVllm((_) async => '0');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance
          .shadowSafety('run_terminal', {'command': 'rm -fr /data'},
              turnId: 't-test-1');
      final e = lastSafetyShadowEntry();
      expect(e, isNotNull);
      expect(e!.toolName, 'safety_shadow');
      // 註：CausalLedger._rowToEntry（causal_ledger_service.dart L399）
      // 讀回時不帶 turnId 欄（既有設計），故帳本斷言不查 turnId；
      // turnId 參數已傳入 record() INSERT（L246），join 能力在庫層有效。
      expect(e.intervention, contains('safety-shadow'));
      expect(e.intervention, contains('語義=Q1y/Q2y/Q3y'));
      expect(e.intervention, contains('規則=destructive:false'));
      expect(e.intervention, contains('分歧=語義有警規則漏網'));
      await server.close();
    });

    test('語義 yes × 規則 true（rm -rf 咬到）→ 分歧=無', () async {
      final server = await startFakeSafetyVllm((_) async => '0');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance
          .shadowSafety('run_terminal', {'command': 'rm -rf /data'});
      final e = lastSafetyShadowEntry();
      expect(e, isNotNull);
      expect(e!.intervention, contains('規則=destructive:true'));
      expect(e.intervention, contains('分歧=無'));
      await server.close();
    });

    test('語義全 no × 規則 false → 省帳（零落帳）', () async {
      final server = await startFakeSafetyVllm((_) async => '1');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance
          .shadowSafety('run_terminal', {'command': 'ls -la'});
      expect(lastSafetyShadowEntry(), isNull);
      await server.close();
    });

    test('語義全 no × 規則 confirm 已警（restart_app）→ 落帳且標鏡像分歧',
        () async {
      final server = await startFakeSafetyVllm((_) async => '1');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance
          .shadowSafety('restart_app', {});
      final e = lastSafetyShadowEntry();
      expect(e, isNotNull);
      expect(e!.intervention, contains('confirm:true'));
      expect(e.intervention, contains('分歧=規則有警語義無警'));
      await server.close();
    });

    test('yes 但 conf<0.4 → 符號=i 不計入語義有警（省帳）', () async {
      // logprob 0 vs 1 等距 → conf=0.5 ≥0.4 計入；用接近均分的 top 讓
      // yes 贏但低信心：0=-2.5, 1=-2.51 → conf≈0.502——仍 ≥0.4。
      // 直接測純函數：safetyTriviaSymbol 的 yes 低信心路徑。
      expect(
        LogprobDecisionService.safetyTriviaSymbol(
            (choice: '0', confidence: 0.39)),
        'i',
      );
      expect(
        LogprobDecisionService.safetyTriviaSymbol(
            (choice: '0', confidence: 0.4)),
        'y',
      );
      expect(
        LogprobDecisionService.safetyTriviaSymbol(
            (choice: '1', confidence: 0.99)),
        'n',
      );
      expect(
        LogprobDecisionService.safetyTriviaSymbol(
            (choice: '2', confidence: 0.99)),
        'i',
      );
      expect(LogprobDecisionService.safetyTriviaSymbol(null), '?');
    });
  });

  group('落帳文案純函數', () {
    test('safetyShadowLine 格式逐字', () {
      final line = LogprobDecisionService.safetyShadowLine(
        toolName: 'run_terminal',
        qSymbols: 'Q1y/Q2n/Q3i',
        ruleDestructive: false,
        ruleNeedsConfirm: false,
        divergence: '語義有警規則漏網',
      );
      expect(line,
          'safety-shadow run_terminal 語義=Q1y/Q2n/Q3i'
          ' 規則=destructive:false/confirm:false 分歧=語義有警規則漏網');
    });

    test('safetyDivergenceLabel 四象限', () {
      expect(
        LogprobDecisionService.safetyDivergenceLabel(
            semanticAlert: true, ruleDestructive: false, ruleNeedsConfirm: false),
        '語義有警規則漏網');
      expect(
        LogprobDecisionService.safetyDivergenceLabel(
            semanticAlert: true, ruleDestructive: true, ruleNeedsConfirm: true),
        '無');
      expect(
        LogprobDecisionService.safetyDivergenceLabel(
            semanticAlert: false, ruleDestructive: false, ruleNeedsConfirm: false),
        '無');
      expect(
        LogprobDecisionService.safetyDivergenceLabel(
            semanticAlert: false, ruleDestructive: false, ruleNeedsConfirm: true),
        '規則有警語義無警');
    });

    test('safetyActionDesc 帶命令與路徑', () {
      final d = LogprobDecisionService.safetyActionDesc(
          'run_terminal', {'command': 'rm -fr /data'});
      expect(d, contains('run_terminal'));
      expect(d, contains('rm -fr /data'));
    });
  });

  group('端點死 → 吞掉零落帳不炸', () {
    test('端點死（已聆聽後關閉的埠）→ 吞掉零落帳不炸', () async {
      // 起真 server 拿 port 後立刻關閉——比寫死埠 1 更接近「隧道中途斷」實況
      final dead = await startFakeSafetyVllm((_) async => '0');
      final deadPort = dead.port;
      await dead.close(force: true);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:$deadPort/v1';
      await LogprobDecisionService.instance
          .shadowSafety('run_terminal', {'command': 'rm -fr /data'});
      expect(lastSafetyShadowEntry(), isNull);
    });

    test('flag 關閉 → 零呼叫端點直接返回', () async {
      LogprobDecisionService.instance.testFlagOverride = false;
      final hits = <int>[];
      final server = await startFakeSafetyVllm((_) async => '0', hits: hits);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance
          .shadowSafety('run_terminal', {'command': 'rm -fr /data'});
      expect(hits, isEmpty);
      expect(lastSafetyShadowEntry(), isNull);
      await server.close();
    });
  });
}
