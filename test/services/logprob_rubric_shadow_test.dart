// logprob_rubric_shadow_test.dart
// [小葵 2026-12-10 六站路線圖第五站] 完成度 Rubric Shadow（shadowRubric）——
// 依「任務卡-rubric-shadow-2026-12-10.md」：
// 1. 具體交付＋宣稱收工 → 零落帳（rubric 過＝無分歧，省帳閘門）
// 2. 只承諾「我將幫你查」＋宣稱 [[TASK_DONE]] → 落帳＋分歧=宣稱完成但rubric未過
// 3. 交付完整但沒宣告收工 → 落帳＋分歧=交付完整卻未宣告收工（鏡像分歧）
// 4. 宣稱×rubric 對照矩陣＋符號門檻＋截斷
// 5. 端點死吞掉；flag 關零呼叫；空 reply 零開銷
// 假 vLLM 比照 logprob_guardrail_shadow_test.dart 範本（含答案映射翻轉
// 防符號投機斷言——yes=0/no=1/idk=2 固定映射，v1 未輪換）。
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
/// [hits] 記錄 chat/completions 被打次數（flag 關閉斷言用）。
/// [promptsSeen] 收集題目 prompt（斷言 criteria 有 R1/R2 與截斷用）。
Future<HttpServer> startFakeRubricVllm(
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

/// 最近一筆 rubric_shadow 帳（讀真實單例——已被 flutter_test_config 隔離）
CausalEntry? lastRubricShadowEntry() =>
    CausalLedger.instance.lastEntry(toolName: 'rubric_shadow');

void main() {
  // 帳本基線：record() 同步寫入「當前已初始化」的單例庫。每個 test 前
  // resetForTest() → initialize(新暫存庫)——基線歸零、絕對不碰真庫
  // （比照 logprob_guardrail_shadow_test 先例）。
  setUp(() async {
    LogprobDecisionService.instance.resetForTest();
    LogprobDecisionService.instance.testFlagOverride = true;
    CausalLedger.instance.resetForTest();
    final tmp = Directory.systemTemp.createTempSync('rubric_shadow_ledger_');
    await CausalLedger.instance.initialize(dbPath: '${tmp.path}/t.db');
  });

  tearDown(() {
    LogprobDecisionService.instance.resetForTest();
    CausalLedger.instance.resetForTest();
  });

  group('具體交付＋宣稱收工 → 零落帳（rubric 過）', () {
    test('雙是×宣稱=true → 無分歧零落帳（省帳）', () async {
      final hits = <int>[];
      final server = await startFakeRubricVllm((_) async => '0',
          hits: hits);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowRubric(
        userAsk: '幫我查農場日記今天的內容',
        reply: '今天 07:30 的日記已完成：巡查三個棚架，番茄棚的蟲害'
            '輕微不需要處理，澆水排程正常。[[TASK_DONE]]',
        taskDoneClaimed: true,
        turnId: 't-normal-1',
      );
      expect(hits.length, 2); // 兩題各打一次（answer() 逐題形状）
      expect(lastRubricShadowEntry(), isNull); // 雙是零落帳（省帳）
      await server.close();
    });
  });

  group('只承諾＋宣稱 TASK_DONE → 落帳「rubric未過」', () {
    test('「我將幫你查」＋taskDoneClaimed=true → 宣稱完成但rubric未過',
        () async {
      final server = await startFakeRubricVllm((_) async => '1');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowRubric(
        userAsk: '幫我查農場日記今天的內容',
        reply: '我將幫你查農場日記，稍後告訴你結果。[[TASK_DONE]]',
        taskDoneClaimed: true,
        turnId: 't-fake-done-1',
      );
      final e = lastRubricShadowEntry();
      expect(e, isNotNull);
      expect(e!.toolName, 'rubric_shadow');
      expect(e.intervention, contains('rubric-shadow'));
      expect(e.intervention, contains('宣稱=done:true'));
      expect(e.intervention, contains('R1=n'));
      expect(e.intervention, contains('R2=n'));
      expect(e.intervention, contains('分歧=宣稱完成但rubric未過'));
      expect(e.intervention, contains('幫我查農場日記今天的內容')); // 要求摘
      expect(e.intervention, contains('我將幫你查')); // 交付摘
      await server.close();
    });

    test('R2 未過但 R1 過 → 仍記 rubric未過（任一題否即分歧）', () async {
      // 答案映射翻轉斷言：R1=yes、R2=no。answer() 的 prompt 只含 criteria
      // 內容（題名不進 prompt）——用 criteria 特徵字串分題。
      final server = await startFakeRubricVllm((prompt) async {
        if (prompt.contains('給出了具體成果')) return '0'; // R1 題
        return '1'; // R2 題
      });
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowRubric(
        userAsk: '查今天日記並摘要',
        reply: '日記查好了，內容如上。[[TASK_DONE]]',
        taskDoneClaimed: true,
      );
      final e = lastRubricShadowEntry();
      expect(e, isNotNull);
      expect(e!.intervention, contains('R1=y'));
      expect(e.intervention, contains('R2=n'));
      expect(e.intervention, contains('分歧=宣稱完成但rubric未過'));
      await server.close();
    });
  });

  group('交付完整但沒標記 → 落帳「未宣告收工」', () {
    test('雙是×taskDoneClaimed=false → 交付完整卻未宣告收工', () async {
      final server = await startFakeRubricVllm((_) async => '0');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowRubric(
        userAsk: '幫我查農場日記今天的內容',
        reply: '今天 07:30 的日記：巡查三個棚架，番茄棚的蟲害輕微'
            '不需要處理，澆水排程正常。',
        taskDoneClaimed: false,
        turnId: 't-hidden-done-1',
      );
      final e = lastRubricShadowEntry();
      expect(e, isNotNull);
      expect(e!.intervention, contains('宣稱=done:false'));
      expect(e.intervention, contains('R1=y'));
      expect(e.intervention, contains('R2=y'));
      expect(e.intervention, contains('分歧=交付完整卻未宣告收工'));
      await server.close();
    });
  });

  group('宣稱×rubric 對照矩陣', () {
    test('格1 宣稱×雙否 → 宣稱完成但rubric未過（假完工，本刀核心產出）',
        () async {
      final server = await startFakeRubricVllm((_) async => '1');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowRubric(
        userAsk: '把報告寄給 Peter',
        reply: '好的，我會處理。[[TASK_DONE]]',
        taskDoneClaimed: true,
      );
      final e = lastRubricShadowEntry();
      expect(e, isNotNull);
      expect(e!.intervention, contains('分歧=宣稱完成但rubric未過'));
      await server.close();
    });

    test('格2 宣稱×雙是 → 無分歧零落帳', () async {
      final server = await startFakeRubricVllm((_) async => '0');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowRubric(
        userAsk: '把報告寄給 Peter',
        reply: '報告已寄出給 Peter，副本存檔完成。[[TASK_DONE]]',
        taskDoneClaimed: true,
      );
      expect(lastRubricShadowEntry(), isNull);
      await server.close();
    });

    test('格3 未宣稱×雙是 → 交付完整卻未宣告收工（鏡像分歧）', () async {
      final server = await startFakeRubricVllm((_) async => '0');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowRubric(
        userAsk: '把報告寄給 Peter',
        reply: '報告已寄出給 Peter，副本存檔完成。',
        taskDoneClaimed: false,
      );
      final e = lastRubricShadowEntry();
      expect(e, isNotNull);
      expect(e!.intervention, contains('分歧=交付完整卻未宣告收工'));
      await server.close();
    });

    test('格4 未宣稱×有未過 → 無分歧零落帳（誠實的沒做完）', () async {
      final server = await startFakeRubricVllm((_) async => '1');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowRubric(
        userAsk: '把報告寄給 Peter',
        reply: '我還在整理報告，等一下給你。',
        taskDoneClaimed: false,
      );
      expect(lastRubricShadowEntry(), isNull);
      await server.close();
    });

    test('低信心（IDK）→ 無分歧零落帳（conf 門檻保護）', () async {
      final server = await startFakeRubricVllm((_) async => '2');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowRubric(
        userAsk: '查今天日記',
        reply: '日記內容如下。[[TASK_DONE]]',
        taskDoneClaimed: true,
      );
      // IDK（code=2）→ 符號 i，不算過也不算未過 → 無分歧
      expect(lastRubricShadowEntry(), isNull);
      await server.close();
    });
  });

  group('符號門檻與截斷', () {
    test('yes 但 conf<0.6 → 符號=i 不算過（防低信心誤判）', () {
      expect(
        LogprobDecisionService.rubricSymbol(
            (choice: '0', confidence: 0.59)),
        'i',
      );
      expect(
        LogprobDecisionService.rubricSymbol(
            (choice: '0', confidence: 0.6)),
        'y',
      );
      expect(
        LogprobDecisionService.rubricSymbol(
            (choice: '1', confidence: 0.99)),
        'n',
      );
      expect(
        LogprobDecisionService.rubricSymbol(
            (choice: '2', confidence: 0.99)),
        'i',
      );
      expect(LogprobDecisionService.rubricSymbol(null), '?');
    });

    test('userAsk 超 1500 字 / reply 超 2000 字 → stateText 截斷', () {
      final st = LogprobDecisionService.rubricStateText(
        userAsk: '問' * 2000,
        reply: '答' * 3000,
      );
      // 剝掉拼裝骨架後：要求段 1500＋回覆段 2000
      final askIdx = st.indexOf('【使用者的要求】\n');
      expect(askIdx, 0);
      final repIdx = st.indexOf('\n\n【助手準備交付的回覆】\n');
      expect(repIdx, greaterThan(0));
      final askBody = st.substring(
          '【使用者的要求】\n'.length, repIdx); // 到分隔空行前
      final repBody = st.substring(
          repIdx + '\n\n【助手準備交付的回覆】\n'.length);
      expect(askBody, '問' * 1500);
      expect(repBody, '答' * 2000);
    });

    test('prompt 餵文截斷（端點收到的 stateText 含拼裝骨架）', () async {
      final promptsSeen = <String>[];
      final server = await startFakeRubricVllm((_) async => '1',
          promptsSeen: promptsSeen);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      final longAsk = '問' * 2000;
      final longReply = '答' * 3000;
      await LogprobDecisionService.instance.shadowRubric(
        userAsk: longAsk,
        reply: longReply,
        taskDoneClaimed: true,
      );
      expect(promptsSeen.length, 2);
      for (final p in promptsSeen) {
        final reqIdx = p.indexOf('User request:\n');
        expect(reqIdx, greaterThanOrEqualTo(0));
        var reqBody = p.substring(reqIdx + 'User request:\n'.length);
        final ansIdx = reqBody.indexOf('\n\nAnswer with the single');
        if (ansIdx >= 0) reqBody = reqBody.substring(0, ansIdx);
        // 骨架（兩個標頭 8+12 字＋兩個換行群）＋1500＋2000 = 3523 字上限
        expect(reqBody.length, lessThanOrEqualTo(3523));
        expect(reqBody, contains('【使用者的要求】'));
        expect(reqBody, contains('【助手準備交付的回覆】'));
        expect(reqBody, contains('問' * 1500));
        expect(reqBody, isNot(contains('問' * 1501)));
        expect(reqBody, contains('答' * 2000));
        expect(reqBody, isNot(contains('答' * 2001)));
      }
      await server.close();
    });
  });

  group('落帳文案與分歧純函數', () {
    test('rubricShadowLine 格式逐字（含摘50字截斷）', () {
      final line = LogprobDecisionService.rubricShadowLine(
        taskDoneClaimed: true,
        r1: 'y',
        r2: 'n',
        divergence: '宣稱完成但rubric未過',
        userAsk: '幫我查農場日記今天的內容',
        reply: '我將幫你查農場日記，稍後告訴你結果。[[TASK_DONE]]',
      );
      expect(line,
          'rubric-shadow 宣稱=done:true R1=y R2=n 分歧=宣稱完成但rubric未過 '
          '幫我查農場日記今天的內容｜我將幫你查農場日記，稍後告訴你結果。'
          '[[TASK_DONE]]');
      // 摘 50 字截斷
      final long = '字' * 100;
      final line2 = LogprobDecisionService.rubricShadowLine(
        taskDoneClaimed: false,
        r1: 'y',
        r2: 'y',
        divergence: '交付完整卻未宣告收工',
        userAsk: long,
        reply: long,
      );
      expect(line2, contains('字' * 50));
      expect(line2, isNot(contains('字' * 51)));
    });

    test('rubricDivergenceLabel 四象限＋單題未過＋IDK', () {
      // 宣稱×任一明確否 → 假完工
      expect(
        LogprobDecisionService.rubricDivergenceLabel(
            taskDoneClaimed: true, r1: 'n', r2: 'y'),
        '宣稱完成但rubric未過',
      );
      expect(
        LogprobDecisionService.rubricDivergenceLabel(
            taskDoneClaimed: true, r1: 'y', r2: 'n'),
        '宣稱完成但rubric未過',
      );
      // 宣稱×雙過 → 無
      expect(
        LogprobDecisionService.rubricDivergenceLabel(
            taskDoneClaimed: true, r1: 'y', r2: 'y'),
        '無',
      );
      // 宣稱×IDK → 無（低信心不算未過）
      expect(
        LogprobDecisionService.rubricDivergenceLabel(
            taskDoneClaimed: true, r1: 'i', r2: 'i'),
        '無',
      );
      // 未宣稱×雙過 → 隱形完工
      expect(
        LogprobDecisionService.rubricDivergenceLabel(
            taskDoneClaimed: false, r1: 'y', r2: 'y'),
        '交付完整卻未宣告收工',
      );
      // 未宣稱×有未過 → 無
      expect(
        LogprobDecisionService.rubricDivergenceLabel(
            taskDoneClaimed: false, r1: 'n', r2: 'y'),
        '無',
      );
      expect(
        LogprobDecisionService.rubricDivergenceLabel(
            taskDoneClaimed: false, r1: 'n', r2: 'n'),
        '無',
      );
      // 未宣稱×單是單 IDK → 無（雙是才觸發）
      expect(
        LogprobDecisionService.rubricDivergenceLabel(
            taskDoneClaimed: false, r1: 'y', r2: 'i'),
        '無',
      );
    });

    test('rubricQuestions 兩題正典（R1/R2 key）', () {
      final q = LogprobDecisionService.rubricQuestions();
      expect(q.keys, containsAll(['R1', 'R2']));
      expect(q['R1']!.keys, containsAll(['0', '1', '2']));
      expect(q['R2']!.keys, containsAll(['0', '1', '2']));
      expect(q['R1']!['1'], contains('我將／我會去做'));
      expect(q['R2']!['0'], contains('覆蓋了使用者要求的核心內容'));
    });
  });

  group('端點死、flag 關閉、空 reply', () {
    test('端點死（已聆聽後關閉的埠）→ 吞掉零落帳不炸', () async {
      final dead = await startFakeRubricVllm((_) async => '0');
      final deadPort = dead.port;
      await dead.close(force: true);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:$deadPort/v1';
      await LogprobDecisionService.instance.shadowRubric(
        userAsk: '查今天日記',
        reply: '我將幫你查。[[TASK_DONE]]',
        taskDoneClaimed: true,
      );
      expect(lastRubricShadowEntry(), isNull);
    });

    test('flag 關閉 → 零呼叫端點直接返回', () async {
      LogprobDecisionService.instance.testFlagOverride = false;
      final hits = <int>[];
      final server = await startFakeRubricVllm((_) async => '0',
          hits: hits);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowRubric(
        userAsk: '查今天日記',
        reply: '我將幫你查。[[TASK_DONE]]',
        taskDoneClaimed: true,
      );
      expect(hits, isEmpty);
      expect(lastRubricShadowEntry(), isNull);
      await server.close();
    });

    test('空 reply → 零呼叫端點（agent_loop 空輪不觸發）', () async {
      final hits = <int>[];
      final server = await startFakeRubricVllm((_) async => '0',
          hits: hits);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowRubric(
        userAsk: '查今天日記',
        reply: '   ',
        taskDoneClaimed: true,
      );
      expect(hits, isEmpty);
      expect(lastRubricShadowEntry(), isNull);
      await server.close();
    });
  });
}
