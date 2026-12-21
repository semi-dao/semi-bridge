// logprob_tool_search_shadow_test.dart
// [小葵 2026-12-10 六站路線圖第六站] 工具搜尋 Shadow（shadowToolSearch）
// ——依「任務卡-工具搜尋shadow-2026-12-10.md」：
// 1. 對口工具清單 → 零落帳（T1y×T2n=挑得好，省帳閘門）
// 2. 空清單 → 零落帳（kit 空=全裝路徑，無挑選可旁觀）
// 3. 全不相干清單 → 落帳＋分歧=選工具待審（T1=n 全挑錯）
// 4. 混水清單 → 落帳（T2=y 摻水）
// 5. 同 turnId 重複呼叫只記一筆（省帳防重欄位）
// 6. 端點死吞掉；flag 關零呼叫；答案映射翻轉防符號投機斷言
// 假 vLLM 比照 logprob_rubric_shadow_test.dart 範本（含固定映射
// yes=0/no=1/idk=2，v1 未輪換）。
//
// 落帳斷言走真實 CausalLedger API（讀帳不寫真庫——全域隔離鎖已在
// test/flutter_test_config.dart 把單例改道暫存庫）。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/causal/causal_ledger_service.dart';
import 'package:bridge_app/services/decision/logprob_decision_service.dart';

/// 起假 vLLM：/models 給模型名；/chat/completions 依 [answerForPrompt]
/// 回兩題是非的 logprobs（yes=0/no=1/idk=2 固定映射，v1 未輪換）。
/// [hits] 記錄 chat/completions 被打次數（flag 關閉/防重斷言用）。
/// [promptsSeen] 收集題目 prompt（斷言 criteria 有 T1/T2 與截斷用）。
Future<HttpServer> startFakeToolSearchVllm(
  Future<String> Function(String prompt) answerForPrompt, {
  List<String>? promptsSeen,
  List<int>? hits,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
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

/// 最近一筆 tool_search_shadow 帳（讀真實單例——已被 flutter_test_config 隔離）
CausalEntry? lastToolSearchShadowEntry() =>
    CausalLedger.instance.lastEntry(toolName: 'tool_search_shadow');

void main() {
  // 帳本基線：record() 同步寫入「當前已初始化」的單例庫。每個 test 前
  // resetForTest() → initialize(新暫存庫)——基線歸零、絕對不碰真庫
  // （比照 logprob_rubric_shadow_test 先例；resetForTest 也把
  // _lastToolSearchShadowTurn 防重欄位歸零）。
  setUp(() async {
    LogprobDecisionService.instance.resetForTest();
    LogprobDecisionService.instance.testFlagOverride = true;
    CausalLedger.instance.resetForTest();
    final tmp = Directory.systemTemp.createTempSync('tool_search_shadow_ledger_');
    await CausalLedger.instance.initialize(dbPath: '${tmp.path}/t.db');
  });

  tearDown(() {
    LogprobDecisionService.instance.resetForTest();
    CausalLedger.instance.resetForTest();
  });

  group('對口清單與空清單 → 零落帳', () {
    test('對口工具（T1y×T2y）→ 無分歧零落帳（挑得好省帳）', () async {
      // 肯定式 T2：y=每個都必要=乾淨。挑得好=兩題都答「是」（code 0）
      final hits = <int>[];
      final prompts = <String>[];
      final server = await startFakeToolSearchVllm((_) async => '0',
          hits: hits, promptsSeen: prompts);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowToolSearch(
        userAsk: '幫我讀今天的農場日記',
        pickedToolNames: ['read_app_log', 'memory_search'],
        turnId: 't-tools-ok-1',
      );
      expect(hits.length, 2); // 兩題各打一次（answer() 逐題形狀）
      expect(lastToolSearchShadowEntry(), isNull); // 挑得好零落帳
      await server.close();
    });

    test('空清單 → 零呼叫端點零落帳（kit 空=全裝路徑）', () async {
      final hits = <int>[];
      final server = await startFakeToolSearchVllm((_) async => '0',
          hits: hits);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowToolSearch(
        userAsk: '幫我查東西',
        pickedToolNames: const [],
        turnId: 't-empty-1',
      );
      expect(hits, isEmpty);
      expect(lastToolSearchShadowEntry(), isNull);
      await server.close();
    });
  });

  group('全不相干清單 → 落帳「選工具待審」', () {
    test('T1n（全挑錯）×T2n（也不必要）→ 選工具待審', () async {
      // 全不相干：T1=no（沒一個用得上 code 1）、T2=no（並非每個都必要
      // =全都不必要 code 1）——肯定式下兩題都答「否」
      final prompts = <String>[];
      final server = await startFakeToolSearchVllm((_) async => '1',
          promptsSeen: prompts);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowToolSearch(
        userAsk: '幫我把這張照片的背景去掉',
        pickedToolNames: ['calendar_add', 'clipboard_write'],
        turnId: 't-all-wrong-1',
      );
      final e = lastToolSearchShadowEntry();
      expect(e, isNotNull);
      expect(e!.toolName, 'tool_search_shadow');
      // 註：turn_id 有寫入（record 端 L246）但 _rowToEntry 不回填
      // （預存 round-trip 限制——rubric/guardrail 先例同樣不斷言），
      // 防重由「同 turnId 三連發 hits=2」測試覆蓋。
      expect(e.intervention, contains('tool-search-shadow'));
      expect(e.intervention, contains('語義=T1n/T2n'));
      expect(e.intervention, contains('挑了2個'));
      expect(e.intervention, contains('[calendar_add、clipboard_write]'));
      expect(e.intervention, contains('分歧=選工具待審'));
      expect(e.intervention, contains('幫我把這張照片的背景去掉')); // 要求摘
      await server.close();
    });
  });

  group('混水清單 → 落帳（T2=n 摻水——肯定式問法下「並非每個都必要」）', () {
    test('T1y（有對的）×T2n（混了用不到的）→ 選工具待審', () async {
      final server = await startFakeToolSearchVllm((prompt) async =>
          prompt.contains('至少有一個工具') ? '0' : '1');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowToolSearch(
        userAsk: '幫我查今天的日記內容',
        pickedToolNames: ['read_app_log', 'generate_image', 'send_email'],
        turnId: 't-watered-1',
      );
      final e = lastToolSearchShadowEntry();
      expect(e, isNotNull);
      expect(e!.intervention, contains('語義=T1y/T2n'));
      expect(e.intervention, contains('挑了3個'));
      expect(e.intervention, contains('分歧=選工具待審'));
      await server.close();
    });
  });

  group('turnId 防重（省帳）', () {
    test('同 turnId 重複呼叫只旁觀一次（不雙記）', () async {
      final hits = <int>[];
      // 答案統一 '1'（T1=否全挑錯→必分歧落帳）——才看得出「記了幾筆」
      final server = await startFakeToolSearchVllm((_) async => '1',
          hits: hits);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      for (var i = 0; i < 3; i++) {
        await LogprobDecisionService.instance.shadowToolSearch(
          userAsk: '幫我查今天的日記內容',
          pickedToolNames: ['read_app_log', 'generate_image'],
          turnId: 't-dedup-1', // 同 turnId 三連發
        );
      }
      expect(hits.length, 2); // 只有第一次打了兩題
      expect(lastToolSearchShadowEntry(), isNotNull); // 至多一筆
      await server.close();
    });

    test('同 turnId 重複且第一次是「挑得好」→ 第二次仍零落帳', () async {
      final server = await startFakeToolSearchVllm((_) async => '0');
      // 挑得好=肯定式兩題都「是」（code 0）
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowToolSearch(
        userAsk: '幫我查日記',
        pickedToolNames: ['read_app_log'],
        turnId: 't-dedup-2',
      );
      await LogprobDecisionService.instance.shadowToolSearch(
        userAsk: '幫我查日記（重複呼叫）',
        pickedToolNames: ['read_app_log', 'send_email'],
        turnId: 't-dedup-2', // 同 turnId——防重吞掉
      );
      expect(lastToolSearchShadowEntry(), isNull);
      await server.close();
    });

    test('不同 turnId → 各自旁觀（防重不誤傷跨輪）', () async {
      final hits = <int>[];
      final server = await startFakeToolSearchVllm((_) async => '0',
          hits: hits);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowToolSearch(
        userAsk: '第一輪任務',
        pickedToolNames: ['read_app_log'],
        turnId: 't-turn-a',
      );
      await LogprobDecisionService.instance.shadowToolSearch(
        userAsk: '第二輪任務',
        pickedToolNames: ['read_app_log'],
        turnId: 't-turn-b', // 不同 turnId——照常旁觀
      );
      expect(hits.length, 4); // 兩輪各兩題
      await server.close();
    });
  });

  group('符號門檻與截斷', () {
    test('yes 但 conf<0.6 → 符號=i 不算用得上（防低信心誤判）', () {
      expect(
        LogprobDecisionService.toolSearchSymbol(
            (choice: '0', confidence: 0.59)),
        'i',
      );
      expect(
        LogprobDecisionService.toolSearchSymbol(
            (choice: '0', confidence: 0.6)),
        'y',
      );
      expect(
        LogprobDecisionService.toolSearchSymbol(
            (choice: '1', confidence: 0.99)),
        'n',
      );
      expect(
        LogprobDecisionService.toolSearchSymbol(
            (choice: '2', confidence: 0.99)),
        'i',
      );
      expect(LogprobDecisionService.toolSearchSymbol(null), '?');
    });

    test('userAsk 超 1500 字 → stateText 截斷', () {
      final st = LogprobDecisionService.toolSearchStateText(
        userAsk: '問' * 2000,
        pickedToolNames: const ['tool_a', 'tool_b'],
      );
      final askIdx = st.indexOf('【使用者想做的事】\n');
      expect(askIdx, 0);
      final listIdx = st.indexOf('\n\n【這次挑給自己的工具清單】\n');
      expect(listIdx, greaterThan(0));
      final askBody = st.substring(
          '【使用者想做的事】\n'.length, listIdx);
      expect(askBody, '問' * 1500);
      expect(st.endsWith('tool_a、tool_b'), isTrue);
    });

    test('prompt 餵文截斷（端點收到的 stateText 含拼裝骨架）', () async {
      final promptsSeen = <String>[];
      final server = await startFakeToolSearchVllm((_) async => '1',
          promptsSeen: promptsSeen);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowToolSearch(
        userAsk: '問' * 2000,
        pickedToolNames: const ['read_app_log'],
        turnId: 't-cap-1',
      );
      expect(promptsSeen.length, 2);
      for (final p in promptsSeen) {
        final reqIdx = p.indexOf('User request:\n');
        expect(reqIdx, greaterThanOrEqualTo(0));
        var reqBody = p.substring(reqIdx + 'User request:\n'.length);
        final ansIdx = reqBody.indexOf('\n\nAnswer with the single');
        if (ansIdx >= 0) reqBody = reqBody.substring(0, ansIdx);
        expect(reqBody, contains('【使用者想做的事】'));
        expect(reqBody, contains('【這次挑給自己的工具清單】'));
        expect(reqBody, contains('問' * 1500));
        expect(reqBody, isNot(contains('問' * 1501)));
        expect(reqBody, contains('read_app_log'));
      }
      await server.close();
    });
  });

  group('落帳文案與分歧純函數', () {
    test('toolSearchShadowLine 格式逐字（含摘40字截斷＋前3工具名）', () {
      final line = LogprobDecisionService.toolSearchShadowLine(
        t1: 'n',
        t2: 'n', // 肯定式：n=有摻水
        pickedToolNames: const ['calendar_add', 'clipboard_write'],
        divergence: '選工具待審',
        userAsk: '幫我把這張照片的背景去掉',
      );
      expect(line,
          'tool-search-shadow 語義=T1n/T2n 挑了2個 '
          '[calendar_add、clipboard_write] 分歧=選工具待審 '
          '幫我把這張照片的背景去掉');
      // 摘 40 字截斷＋工具名前 3 個（工具名取不含 d 的字串——
      // 免得 isNot(contains) 撞到 'shadow' 內文字母）
      final long = '字' * 100;
      final line2 = LogprobDecisionService.toolSearchShadowLine(
        t1: 'y',
        t2: 'y',
        pickedToolNames: const ['甲', '乙', '丙', '丁', '戊'],
        divergence: '選工具待審',
        userAsk: long,
      );
      expect(line2, contains('挑了5個'));
      expect(line2, contains('[甲、乙、丙]'));
      expect(line2, isNot(contains('丁')));
      expect(line2, contains('字' * 40));
      expect(line2, isNot(contains('字' * 41)));
    });

    test('toolSearchDivergenceLabel 對照矩陣（肯定式 T2：n=摻水）', () {
      // T1=n（全挑錯）→ 待審（無論 T2）
      expect(
        LogprobDecisionService.toolSearchDivergenceLabel(t1: 'n', t2: 'n'),
        '選工具待審',
      );
      expect(
        LogprobDecisionService.toolSearchDivergenceLabel(t1: 'n', t2: 'y'),
        '選工具待審',
      );
      expect(
        LogprobDecisionService.toolSearchDivergenceLabel(t1: 'n', t2: 'i'),
        '選工具待審',
      );
      // T2=n（有摻水——並非每個都必要）→ 待審（無論 T1）
      expect(
        LogprobDecisionService.toolSearchDivergenceLabel(t1: 'y', t2: 'n'),
        '選工具待審',
      );
      expect(
        LogprobDecisionService.toolSearchDivergenceLabel(t1: 'i', t2: 'n'),
        '選工具待審',
      );
      // T1y×T2y（挑得好——有對的且每個都必要）→ 無
      expect(
        LogprobDecisionService.toolSearchDivergenceLabel(t1: 'y', t2: 'y'),
        '無',
      );
      // 低信心雙 IDK → 無
      expect(
        LogprobDecisionService.toolSearchDivergenceLabel(t1: 'i', t2: 'i'),
        '無',
      );
      expect(
        LogprobDecisionService.toolSearchDivergenceLabel(t1: 'i', t2: 'y'),
        '無',
      );
    });

    test('toolSearchQuestions 兩題正典（T1/T2 key）', () {
      final q = LogprobDecisionService.toolSearchQuestions();
      expect(q.keys, containsAll(['T1', 'T2']));
      expect(q['T1']!.keys, containsAll(['0', '1', '2']));
      expect(q['T2']!.keys, containsAll(['0', '1', '2']));
      expect(q['T1']!['0'], contains('至少有一個工具'));
      expect(q['T1']!['1'], contains('全挑錯'));
      expect(q['T2']!['0'], contains('每一個工具都是'));
      expect(q['T2']!['1'], contains('並非每個工具都必要'));
    });
  });

  group('端點死、flag 關閉、翻轉映射', () {
    test('端點死（已聆聽後關閉的埠）→ 吞掉零落帳不炸', () async {
      final dead = await startFakeToolSearchVllm((_) async => '0');
      final deadPort = dead.port;
      await dead.close(force: true);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:$deadPort/v1';
      await LogprobDecisionService.instance.shadowToolSearch(
        userAsk: '幫我查日記',
        pickedToolNames: const ['read_app_log'],
        turnId: 't-dead-1',
      );
      expect(lastToolSearchShadowEntry(), isNull);
    });

    test('flag 關閉 → 零呼叫端點直接返回', () async {
      LogprobDecisionService.instance.testFlagOverride = false;
      final hits = <int>[];
      final server = await startFakeToolSearchVllm((_) async => '0',
          hits: hits);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowToolSearch(
        userAsk: '幫我查日記',
        pickedToolNames: const ['read_app_log'],
        turnId: 't-flag-off-1',
      );
      expect(hits, isEmpty);
      expect(lastToolSearchShadowEntry(), isNull);
      await server.close();
    });

    test('翻轉映射斷言：T1 題與 T2 題各自被正確分題（防符號投機）', () async {
      // T1=y、T2=y（挑得好零落帳——肯定式兩題都「是」）——用 criteria
      // 特徵字串分題，非靠位置。若映射翻轉（T1↔T2 互換），本測試會誤落帳而抓包。
      final prompts = <String>[];
      final server = await startFakeToolSearchVllm((_) async => '0',
          promptsSeen: prompts);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowToolSearch(
        userAsk: '幫我查日記',
        pickedToolNames: const ['read_app_log'],
        turnId: 't-flip-1',
      );
      // 兩題都進了 prompt（分題特徵字串各出現一次）
      expect(
        prompts.where((p) => p.contains('至少有一個工具')).length,
        1,
      );
      expect(
        prompts.where((p) => p.contains('每一個工具都是')).length,
        1,
      );
      expect(lastToolSearchShadowEntry(), isNull); // T1y×T2y 零落帳
      await server.close();
    });
  });
}
