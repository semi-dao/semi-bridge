// logprob_decision_service_test.dart
// [小葵 2026-12-09 任務卡] Logprob 決策腦測試——
// 假 vLLM 三情境（合法 logprobs / 400 / 直接 close）＋ parse 純函數。
//
// 服務層測試用 testBase 注入，不碰真實端點 fallback 階梯。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/decision/logprob_decision_service.dart';

/// 起假 vLLM HTTP server，行為由 [handler] 決定。
Future<HttpServer> startFakeVllm(
  Future<String> Function(HttpRequest req) handler,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    try {
      final body = await handler(req);
      req.response.statusCode = 200;
      req.response.headers.contentType = ContentType.json;
      req.response.write(body);
      await req.response.close();
    } catch (_) {
      // handler 自己決定不回（模擬斷線）
    }
  });
  return server;
}

void main() {
  setUp(() {
    LogprobDecisionService.instance.resetForTest();
  });

  tearDown(() {
    LogprobDecisionService.instance.resetForTest();
  });

  group('parseTopLogprobs 純函數', () {
    test('合法 logprobs → argmax + 正規化 confidence', () {
      // 兩個命中選項：0 (logprob -0.1)、3 (logprob -2.0)
      // p0 = exp(-0.1) ≈ 0.9048、p3 = exp(-2.0) ≈ 0.1353
      // 正規化：p0/(p0+p3) ≈ 0.8701
      final body = jsonEncode({
        'choices': [
          {
            'message': {'role': 'assistant', 'content': '0'},
            'logprobs': {
              'content': [
                {
                  'top_logprobs': [
                    {'token': '0', 'logprob': -0.1},
                    {'token': '3', 'logprob': -2.0},
                    {'token': '1', 'logprob': -9.0},
                  ],
                },
              ],
            },
          },
        ],
      });
      final r = LogprobDecisionService.parseTopLogprobs(
        body,
        tokenKeys: {'0', '1', '2', '3', '4', '5', '6', '7'},
      );
      expect(r, isNotNull);
      expect(r!.choice, '0');
      expect(r.confidence, closeTo(0.8701, 0.001));
    });

    test('首 token 是換行 → 跳過再找（實證病）', () {
      // 首位 token 換行（logprob -0.05），真答案 3 在後面
      final body = jsonEncode({
        'choices': [
          {
            'message': {'role': 'assistant', 'content': '\n\n3'},
            'logprobs': {
              'content': [
                {
                  'top_logprobs': [
                    {'token': '\n\n', 'logprob': -0.05},
                    {'token': '3', 'logprob': -3.0},
                    {'token': '6', 'logprob': -4.0},
                  ],
                },
                {
                  'top_logprobs': [
                    {'token': '3', 'logprob': -0.5},
                    {'token': '6', 'logprob': -1.5},
                  ],
                },
              ],
            },
          },
        ],
      });
      final r = LogprobDecisionService.parseTopLogprobs(
        body,
        tokenKeys: {'0', '1', '2', '3', '4', '5', '6', '7'},
      );
      // 跨 step 取每個代碼最大 logprob：3 → -0.5、6 → -1.5
      // p3 = exp(-0.5) ≈ 0.6065、p6 = exp(-1.5) ≈ 0.2231
      // 正規化：0.6065/0.8296 ≈ 0.7311
      expect(r, isNotNull);
      expect(r!.choice, '3');
      expect(r.confidence, closeTo(0.7311, 0.001));
    });

    test('同一代碼跨 step 出現 → 取最大 logprob', () {
      final body = jsonEncode({
        'choices': [
          {
            'logprobs': {
              'content': [
                {
                  'top_logprobs': [
                    {'token': '2', 'logprob': -5.0},
                    {'token': '4', 'logprob': -0.2},
                  ],
                },
                {
                  'top_logprobs': [
                    {'token': '2', 'logprob': -0.3},
                    {'token': '4', 'logprob': -6.0},
                  ],
                },
              ],
            },
          },
        ],
      });
      final r = LogprobDecisionService.parseTopLogprobs(
        body,
        tokenKeys: {'0', '1', '2', '3', '4', '5', '6', '7'},
      );
      // 2 → -0.3、4 → -0.2：p4 > p2
      expect(r, isNotNull);
      expect(r!.choice, '4');
      // p2 = exp(-0.3) ≈ 0.7408、p4 = exp(-0.2) ≈ 0.8187
      // conf = 0.8187/(0.7408+0.8187) ≈ 0.5249
      expect(r.confidence, closeTo(0.5249, 0.001));
    });

    test('無命中選項 → null', () {
      final body = jsonEncode({
        'choices': [
          {
            'logprobs': {
              'content': [
                {
                  'top_logprobs': [
                    {'token': 'A', 'logprob': -0.1},
                    {'token': 'B', 'logprob': -0.5},
                  ],
                },
              ],
            },
          },
        ],
      });
      final r = LogprobDecisionService.parseTopLogprobs(
        body,
        tokenKeys: {'0', '1', '2', '3', '4', '5', '6', '7'},
      );
      expect(r, isNull);
    });

    test('結構不對（缺 choices/logprobs/content）→ null', () {
      for (final body in [
        '{}',
        jsonEncode({'choices': []}),
        jsonEncode({
          'choices': [{'message': {}}],
        }),
        jsonEncode({
          'choices': [
            {'logprobs': null},
          ],
        }),
      ]) {
        expect(
          LogprobDecisionService.parseTopLogprobs(
            body,
            tokenKeys: {'0'},
          ),
          isNull,
        );
      }
    });

    test('非 JSON → null 不 throw', () {
      expect(
        LogprobDecisionService.parseTopLogprobs(
          'not json at all',
          tokenKeys: {'0'},
        ),
        isNull,
      );
    });

    test('正規化數學：logprob 相同 → 0.5/0.5', () {
      final body = jsonEncode({
        'choices': [
          {
            'logprobs': {
              'content': [
                {
                  'top_logprobs': [
                    {'token': '5', 'logprob': -1.0},
                    {'token': '6', 'logprob': -1.0},
                  ],
                },
              ],
            },
          },
        ],
      });
      final r = LogprobDecisionService.parseTopLogprobs(
        body,
        tokenKeys: {'0', '1', '2', '3', '4', '5', '6', '7'},
      );
      expect(r, isNotNull);
      expect(r!.choice, isIn(['5', '6']));
      expect(r.confidence, closeTo(0.5, 1e-9));
    });
  });

  group('answer()——假 vLLM 端到端', () {
    test('合法 logprobs 回應 → 正確 argmax/confidence', () async {
      final server = await startFakeVllm((req) async {
        if (req.uri.path.endsWith('/models')) {
          return jsonEncode({
            'data': [
              {'id': 'test-model-x'},
            ],
          });
        }
        // /chat/completions——驗 request body 協議鐵則
        final raw = await utf8.decoder.bind(req).join();
        final body = jsonDecode(raw) as Map<String, dynamic>;
        expect(body['logprobs'], isTrue);
        expect(body['top_logprobs'], 20);
        expect(body['temperature'], 0);
        expect(body['max_tokens'], 2);
        expect(body['model'], 'test-model-x');
        return jsonEncode({
          'choices': [
            {
              'message': {'content': '3'},
              'logprobs': {
                'content': [
                  {
                    'top_logprobs': [
                      {'token': '3', 'logprob': -0.05},
                      {'token': '6', 'logprob': -3.0},
                    ],
                  },
                ],
              },
            },
          ],
        });
      });
      LogprobDecisionService.instance.testBase = 'http://127.0.0.1:${server.port}/v1';
      final r = await LogprobDecisionService.instance.answer(
        stateText: '幫我修這段 Dart 程式碼',
        questions: {
          'task_type': {
            '0': 'research - investigation, analysis',
            '3': 'coding - writing or fixing code',
            '6': 'chat - casual conversation',
          },
        },
      );
      expect(r, isNotNull);
      expect(r!['task_type']!.choice, '3');
      // p3 = exp(-0.05) ≈ 0.9512、p6 = exp(-3.0) ≈ 0.0498
      // conf = 0.9512/(0.9512+0.0498) ≈ 0.9503
      expect(r['task_type']!.confidence, closeTo(0.9503, 0.001));
      await server.close();
    });

    test('多 question 逐題判斷 → 每題各得 (choice, confidence)', () async {
      var call = 0;
      final server = await startFakeVllm((req) async {
        if (req.uri.path.endsWith('/models')) {
          return jsonEncode({
            'data': [
              {'id': 'm'},
            ],
          });
        }
        call++;
        // 第一題回 1、第二題回 2
        final tok = call == 1 ? '1' : '2';
        return jsonEncode({
          'choices': [
            {
              'logprobs': {
                'content': [
                  {
                    'top_logprobs': [
                      {'token': tok, 'logprob': -0.01},
                      {'token': '0', 'logprob': -4.0},
                    ],
                  },
                ],
              },
            },
          ],
        });
      });
      LogprobDecisionService.instance.testBase = 'http://127.0.0.1:${server.port}/v1';
      final r = await LogprobDecisionService.instance.answer(
        stateText: 'state',
        questions: {
          'q1': {'1': 'one', '0': 'zero'},
          'q2': {'2': 'two', '0': 'zero'},
        },
      );
      expect(r, isNotNull);
      expect(r!['q1']!.choice, '1');
      expect(r['q2']!.choice, '2');
      expect(call, 2);
      await server.close();
    });

    test('回 400 → null（不 throw）', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        // 探測 /models 給 200，chat/completions 給 400
        if (req.uri.path.endsWith('/models')) {
          final body = jsonEncode({
            'data': [
              {'id': 'm'},
            ],
          });
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(body);
          await req.response.close();
        } else {
          await utf8.decoder.bind(req).join();
          req.response.statusCode = 400;
          await req.response.close();
        }
      });
      LogprobDecisionService.instance.testBase = 'http://127.0.0.1:${server.port}/v1';
      final r = await LogprobDecisionService.instance.answer(
        stateText: 'x',
        questions: {
          'q': {'0': 'a', '1': 'b'},
        },
      );
      expect(r, isNull);
      await server.close();
    });

    test('server 直接 close（斷線）→ null 不 throw', () async {
      // 起 server 拿 port 後立刻 close——連線必失敗
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close();
      LogprobDecisionService.instance.testBase = 'http://127.0.0.1:$port/v1';
      final r = await LogprobDecisionService.instance.answer(
        stateText: 'x',
        questions: {
          'q': {'0': 'a', '1': 'b'},
        },
      );
      expect(r, isNull);
    });

    test('questions 空 → 直接 null（不發請求）', () async {
      LogprobDecisionService.instance.testBase = 'http://127.0.0.1:1/v1';
      final r = await LogprobDecisionService.instance.answer(
        stateText: 'x',
        questions: {},
      );
      expect(r, isNull);
    });
  });

  group('shadowClassify()——開關與落帳', () {
    test('flag 關閉 → 直接返回（不發請求）', () async {
      LogprobDecisionService.instance.testFlagOverride = false;
      var hits = 0;
      final server = await startFakeVllm((req) async {
        hits++;
        return jsonEncode({'data': []});
      });
      LogprobDecisionService.instance.testBase = 'http://127.0.0.1:${server.port}/v1';
      await LogprobDecisionService.instance.shadowClassify('測試訊息');
      expect(hits, 0);
      await server.close();
    });

    test('flag 開啟 + 正常回應 → 完成（不 throw）', () async {
      LogprobDecisionService.instance.testFlagOverride = true;
      final server = await startFakeVllm((req) async {
        if (req.uri.path.endsWith('/models')) {
          return jsonEncode({
            'data': [
              {'id': 'q38n'},
            ],
          });
        }
        return jsonEncode({
          'choices': [
            {
              'logprobs': {
                'content': [
                  {
                    'top_logprobs': [
                      {'token': '6', 'logprob': -0.02},
                      {'token': '3', 'logprob': -3.8},
                    ],
                  },
                ],
              },
            },
          ],
        });
      });
      LogprobDecisionService.instance.testBase = 'http://127.0.0.1:${server.port}/v1';
      // shadowClassify 不 await 拋錯即過——這裡 await 確保完成不 throw
      await LogprobDecisionService.instance.shadowClassify('你好呀');
      await server.close();
    });

    test('端點全不通 → 不 throw（吞掉）', () async {
      LogprobDecisionService.instance.testFlagOverride = true;
      // testBase 指向必失敗埠
      LogprobDecisionService.instance.testBase = 'http://127.0.0.1:1/v1';
      await LogprobDecisionService.instance.shadowClassify('訊息');
      // 到這裡沒 throw 即過
    });
  });

  group('buildPrompt / taskType 正典', () {
    test('buildPrompt 與 arm_a build_a 格式對齊', () {
      final p = LogprobDecisionService.buildPrompt(
        stateText: 'hello',
        criteria: const {
          '0': 'research - investigation, analysis',
          '6': 'chat - casual conversation',
        },
      );
      expect(p, contains('Classify the user\'s request into exactly ONE category.'));
      expect(p, contains('Categories:\n0: research - investigation, analysis'));
      expect(p, contains('User request:\nhello'));
      expect(
        p,
        contains('Answer with the single digit code of the category only.'),
      );
    });

    test('taskTypeCriteria 8 類齊全（0-7）', () {
      expect(LogprobDecisionService.taskTypeCriteria.length, 8);
      for (var i = 0; i < 8; i++) {
        expect(LogprobDecisionService.taskTypeCriteria.containsKey('$i'), isTrue);
      }
      expect(
        LogprobDecisionService.taskTypeByCode['4'],
        'bible_faith',
      );
      expect(
        LogprobDecisionService.taskTypeByCode['7'],
        'farm_soul',
      );
    });
  });
}
