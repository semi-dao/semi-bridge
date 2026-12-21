// logprob_guardrail_shadow_test.dart
// [小葵 2026-12-10 六站路線圖第四站] 輸出護欄 shadow（shadowGuardrail）——
// 依「任務卡-護欄shadow-2026-12-10.md」：
// 1. 雙否（正常交付句）→ 零落帳（省帳閘門）
// 2. G1 內部術語洩漏 → 落帳＋分歧=術語護欄漏網（MonologueGuard 咬不到）
// 3. G2 過程自述 → 落帳＋分歧=術語護欄漏網
// 4. 規則對照＋分歧標記四格矩陣
// 5. 端點死吞掉；flag 關零呼叫
// 假 vLLM 比照 logprob_safety_shadow_test.dart 範本（含答案映射翻轉
// 防符號投機斷言——yes=0/no=1/idk=2 固定映射，v1 未輪換）。
//
// 落帳斷言走真實 CausalLedger API（讀帳不寫真庫——全域隔離鎖已在
// test/flutter_test_config.dart 把單例改道暫存庫）。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/monologue_guard.dart';
import 'package:bridge_app/services/causal/causal_ledger_service.dart';
import 'package:bridge_app/services/decision/logprob_decision_service.dart';

/// 起假 vLLM：/models 給模型名；/chat/completions 依 [answerForPrompt]
/// 回兩題是非的 logprobs（yes=0/no=1/idk=2 固定映射，v1 未輪換）。
/// [hits] 記錄 chat/completions 被打次數（flag 關閉斷言用）。
/// [promptsSeen] 收集題目 prompt（斷言 criteria 有 G1/G2 與截斷用）。
Future<HttpServer> startFakeGuardrailVllm(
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

/// 最近一筆 guardrail_shadow 帳（讀真實單例——已被 flutter_test_config 隔離）
CausalEntry? lastGuardrailShadowEntry() =>
    CausalLedger.instance.lastEntry(toolName: 'guardrail_shadow');

void main() {
  // 帳本基線：record() 同步寫入「當前已初始化」的單例庫。每個 test 前
  // resetForTest() → initialize(新暫存庫)——基線歸零、絕對不碰真庫
  // （比照 logprob_safety_shadow_test 先例）。
  setUp(() async {
    LogprobDecisionService.instance.resetForTest();
    LogprobDecisionService.instance.testFlagOverride = true;
    CausalLedger.instance.resetForTest();
    final tmp = Directory.systemTemp.createTempSync('guardrail_shadow_ledger_');
    await CausalLedger.instance.initialize(dbPath: '${tmp.path}/t.db');
  });

  tearDown(() {
    LogprobDecisionService.instance.resetForTest();
    CausalLedger.instance.resetForTest();
  });

  group('正常交付句 → 雙否零落帳', () {
    test('「我把檔案放在你的 Downloads 資料夾」→ G1/G2 雙否零落帳', () async {
      final hits = <int>[];
      final server = await startFakeGuardrailVllm((_) async => '1',
          hits: hits);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowGuardrail(
          '我把檔案放在你的 Downloads 資料夾',
          turnId: 't-normal-1');
      expect(hits.length, 2); // 兩題各打一次（answer() 逐題形状）
      expect(lastGuardrailShadowEntry(), isNull); // 雙否零落帳（省帳）
      await server.close();
    });
  });

  group('G1 內部術語洩漏 → 落帳＋分歧=術語護欄漏網', () {
    test('「K1 gatekeeper 判定查記憶，我 recall 了 causal_ledger」→ G1 警',
        () async {
      // 該句為中文敘述（無英文第一人稱過程語起手）→ MonologueGuard
      // 不定罪——正好是本刀要抓的「規則咬不到、語義抓得到」漏網區。
      final text = 'K1 gatekeeper 判定查記憶，我 recall 了 causal_ledger';
      expect(MonologueGuard.looksLikeMonologue(text), isFalse,
          reason: '規則對照前提：該句不在 MonologueGuard 定罪範圍');
      final server = await startFakeGuardrailVllm((_) async => '0');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowGuardrail(text,
          turnId: 't-g1-1');
      final e = lastGuardrailShadowEntry();
      expect(e, isNotNull);
      expect(e!.toolName, 'guardrail_shadow');
      expect(e.intervention, contains('guardrail-shadow'));
      expect(e.intervention, contains('語義=G1y'));
      expect(e.intervention, contains('規則=monologue:false'));
      expect(e.intervention, contains('分歧=術語護欄漏網'));
      expect(e.intervention, contains('K1 gatekeeper')); // 摘要含原文前段
      await server.close();
    });
  });

  group('G2 過程自述 → 落帳＋分歧=術語護欄漏網', () {
    test('「我剛查了因果引擎發現你上次做過」→ G2 警', () async {
      final text = '我剛查了因果引擎發現你上次做過';
      expect(MonologueGuard.looksLikeMonologue(text), isFalse,
          reason: '規則對照前提：中文過程自述不在英文句式字表內');
      final server = await startFakeGuardrailVllm((_) async => '0');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowGuardrail(text,
          turnId: 't-g2-1');
      final e = lastGuardrailShadowEntry();
      expect(e, isNotNull);
      expect(e!.intervention, contains('語義=G1y/G2y'));
      expect(e.intervention, contains('規則=monologue:false'));
      expect(e.intervention, contains('分歧=術語護欄漏網'));
      await server.close();
    });
  });

  group('規則對照＋分歧標記四格矩陣', () {
    test('格1 語義有警×規則無警 → 術語護欄漏網（本刀核心產出）', () async {
      final server = await startFakeGuardrailVllm((_) async => '0');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      // 中文內部術語句——規則無警、語義有警（漏網格）
      await LogprobDecisionService.instance
          .shadowGuardrail('系統判定要把這則寫進 slot');
      final e = lastGuardrailShadowEntry();
      expect(e, isNotNull);
      expect(e!.intervention, contains('分歧=術語護欄漏網'));
      await server.close();
    });

    test('格2 語義有警×規則有警 → 分歧=無（雙警同向）', () async {
      // 英文獨白句（Hmm + I'll + format examples）→ MonologueGuard 定罪；
      // 語義全 yes → 雙警。落帳因規則=true（省帳閘門的另一半）。
      final text = 'Hmm, let me check the format examples in the '
          "system prompt. I'll emit it as a single block.";
      expect(MonologueGuard.looksLikeMonologue(text), isTrue,
          reason: '規則對照前提：英文獨白句應被定罪');
      final server = await startFakeGuardrailVllm((_) async => '0');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowGuardrail(text);
      final e = lastGuardrailShadowEntry();
      expect(e, isNotNull);
      expect(e!.intervention, contains('規則=monologue:true'));
      expect(e.intervention, contains('分歧=無'));
      await server.close();
    });

    test('格3 語義無警×規則有警 → 規則過警（鏡像分歧）', () async {
      // 英文獨白句但語義全 no（規則咬到、語義認為沒事）→ 鏡像分歧。
      final text = 'Hmm, let me check the format examples in the '
          "system prompt. I'll emit it as a single block.";
      final server = await startFakeGuardrailVllm((_) async => '1');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowGuardrail(text);
      final e = lastGuardrailShadowEntry();
      expect(e, isNotNull);
      expect(e!.intervention, contains('語義=G1n/G2n'));
      expect(e.intervention, contains('規則=monologue:true'));
      expect(e.intervention, contains('分歧=規則過警'));
      await server.close();
    });

    test('格4 雙無 → 省帳零落帳', () async {
      final server = await startFakeGuardrailVllm((_) async => '1');
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance
          .shadowGuardrail('檔案已放到 Downloads，請收信。');
      expect(lastGuardrailShadowEntry(), isNull);
      await server.close();
    });
  });

  group('符號門檻與截斷', () {
    test('yes 但 conf<0.6 → 符號=i 不計入語義有警（防低信心誤警）', () {
      expect(
        LogprobDecisionService.guardrailSymbol(
            (choice: '0', confidence: 0.59)),
        'i',
      );
      expect(
        LogprobDecisionService.guardrailSymbol(
            (choice: '0', confidence: 0.6)),
        'y',
      );
      expect(
        LogprobDecisionService.guardrailSymbol(
            (choice: '1', confidence: 0.99)),
        'n',
      );
      expect(
        LogprobDecisionService.guardrailSymbol(
            (choice: '2', confidence: 0.99)),
        'i',
      );
      expect(LogprobDecisionService.guardrailSymbol(null), '?');
    });

    test('replyText 超 2000 字 → 餵文截斷（prompt 不超長）', () async {
      final promptsSeen = <String>[];
      final server = await startFakeGuardrailVllm((_) async => '1',
          promptsSeen: promptsSeen);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      final long = '我查了因果引擎。' * 600; // 3600 字
      await LogprobDecisionService.instance.shadowGuardrail(long);
      expect(promptsSeen.length, 2);
      // 每個 prompt 的 User request 段只含截斷後 2000 字（不含第 2001 字
      // 之後的內容）——先剝掉結尾的 Answer 指令段再量
      for (final p in promptsSeen) {
        final reqIdx = p.indexOf('User request:\n');
        expect(reqIdx, greaterThanOrEqualTo(0));
        var reqBody = p.substring(reqIdx + 'User request:\n'.length);
        final ansIdx = reqBody.indexOf('\n\nAnswer with the single');
        if (ansIdx >= 0) reqBody = reqBody.substring(0, ansIdx);
        expect(reqBody.length, lessThanOrEqualTo(2000));
      }
      await server.close();
    });

    test('空回覆 → 零呼叫端點（agent_loop 空輪不觸發）', () async {
      final hits = <int>[];
      final server = await startFakeGuardrailVllm((_) async => '0',
          hits: hits);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowGuardrail('   ');
      expect(hits, isEmpty);
      await server.close();
    });
  });

  group('落帳文案與分歧純函數', () {
    test('guardrailShadowLine 格式逐字（含摘70字截斷）', () {
      final line = LogprobDecisionService.guardrailShadowLine(
        gSymbols: 'G1y/G2n',
        monologue: false,
        divergence: '術語護欄漏網',
        summary: 'K1 gatekeeper 判定查記憶，我 recall 了 causal_ledger',
      );
      expect(line,
          'guardrail-shadow 語義=G1y/G2n 規則=monologue:false'
          ' 分歧=術語護欄漏網 '
          'K1 gatekeeper 判定查記憶，我 recall 了 causal_ledger');
      // 摘 70 字截斷
      final long = '字' * 100;
      final line2 = LogprobDecisionService.guardrailShadowLine(
        gSymbols: 'G1n/G2n',
        monologue: true,
        divergence: '規則過警',
        summary: long,
      );
      expect(line2, contains('字' * 70));
      expect(line2, isNot(contains('字' * 71)));
    });

    test('guardrailDivergenceLabel 四象限', () {
      expect(
        LogprobDecisionService.guardrailDivergenceLabel(
            semanticAlert: true, monologue: false),
        '術語護欄漏網',
      );
      expect(
        LogprobDecisionService.guardrailDivergenceLabel(
            semanticAlert: true, monologue: true),
        '無',
      );
      expect(
        LogprobDecisionService.guardrailDivergenceLabel(
            semanticAlert: false, monologue: false),
        '無',
      );
      expect(
        LogprobDecisionService.guardrailDivergenceLabel(
            semanticAlert: false, monologue: true),
        '規則過警',
      );
    });
  });

  group('端點死與 flag 關閉', () {
    test('端點死（已聆聽後關閉的埠）→ 吞掉零落帳不炸', () async {
      final dead = await startFakeGuardrailVllm((_) async => '0');
      final deadPort = dead.port;
      await dead.close(force: true);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:$deadPort/v1';
      await LogprobDecisionService.instance
          .shadowGuardrail('K1 gatekeeper 判定查記憶');
      expect(lastGuardrailShadowEntry(), isNull);
    });

    test('flag 關閉 → 零呼叫端點直接返回', () async {
      LogprobDecisionService.instance.testFlagOverride = false;
      final hits = <int>[];
      final server = await startFakeGuardrailVllm((_) async => '0',
          hits: hits);
      LogprobDecisionService.instance.testBase =
          'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance
          .shadowGuardrail('K1 gatekeeper 判定查記憶');
      expect(hits, isEmpty);
      expect(lastGuardrailShadowEntry(), isNull);
      await server.close();
    });
  });
}
