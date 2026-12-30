// two_rod_task_tool_test.dart
// [兩棒制引擎常駐化 2026-12-18 Blue 立案] 單元測試
// 案卷：/Volumes/DATA/農場資料庫/Blue資料區/作戰室/BRIDGE/兩棒制引擎常駐化-立案-v0.md
//
// 驗證兩個核心路徑（mock Dio 攔截器假 SSE 流＋mock 驗收官指令執行器）：
// 1. 打回迴圈：第 1 輪驗收失敗 → 失敗證據注入第 2 輪實作棒 prompt →
//    第 2 輪通過 → 成功收工（rounds=2，非 3）
// 2. 三振紅字：三輪全敗 → AgentToolResult.failure（寧紅字不假成功）
//
// mock 手法：
// - Dio：InterceptorsWrapper.onRequest 攔截，handler.resolve 塞
//   ResponseBody.fromString（SSE data: 行流）——比照 bridge_action_test.dart
//   的 interceptor.resolve 先例，但 responseType=stream 需給 ResponseBody。
// - 驗收官：TwoRodTaskTool.acceptorRunnerOverride 注入假 (exitCode, output)。
// - Token：StorageService.useTestTokenDirectory 暫存目錄（path_provider
//   沙盒 hang 坑——見 capability_default_picker_test.dart 註解）。

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bridge_app/services/agent_loop/agent_loop_tools/two_rod_task_tool.dart';
import 'package:bridge_app/services/storage_service.dart';

/// 把一段純文字包成 OpenAI 相容 SSE data: 行流（含 [DONE] 收尾）。
/// 每個 data: 行後補空行（真實 SSE 以 \n\n 結束一個 event——
/// 工具的解析器按 event 切，無空行會整包卡在 lineBuf 不解析）。
String _sseBody(String text) {
  final buf = StringBuffer();
  // 切小塊模擬真實 streaming（跨 chunk 邊界解析也要過）
  for (var i = 0; i < text.length; i += 7) {
    final piece = text.substring(i, i + 7 > text.length ? text.length : i + 7);
    buf.write(
        'data: ${jsonEncode({'choices': [{'delta': {'content': piece}}]})}\n\n');
  }
  buf.write('data: [DONE]\n\n');
  return buf.toString();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // [hang 坑] getToken 在 flutter_test 下走 path_provider channel 永不回
    // （storage_service.dart 註解明載）——注入臨時目錄繞過。
    StorageService.useTestTokenDirectory(
      Directory.systemTemp.createTempSync('two_rod_token_'),
    );
    SharedPreferences.setMockInitialValues({});
    // glm token 存進假目錄（_completeWithSpecifiedProvider 會先讀）
    // → setUp 內非同步 saveToken（測試體 runAsync 外也可：setMockInitialValues
    //    的 prefs 路徑 saveToken 會雙寫，getToken 兩處都讀得到）
  });

  tearDown(() {
    StorageService.useTestTokenDirectory(null);
  });

  group('兩棒制引擎 two_rod_task', () {
    test('打回迴圈——第1輪驗收敗帶證據打回，第2輪通過收工', () async {
      // 假 provider 端點：偵察棒(1次) + 實作棒(2輪) = 共 3 次 SSE 呼叫
      final subagentCalls = <List<Map<String, dynamic>>>[];
      final dio = Dio(BaseOptions(
        baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
      ));
      dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          final data = options.data as Map<String, dynamic>;
          final messages = (data['messages'] as List).cast<Map<String, dynamic>>();
          subagentCalls.add(messages);
          // 偵察棒→地圖；第1輪實作棒→「做了但沒做對」；第2輪→修好了
          final isScout = messages.first['role'] == 'system' &&
              (messages.first['content'] as String).contains('偵察子代理');
          if (isScout) {
            handler.resolve(Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: ResponseBody.fromString(
                _sseBody('地圖：lib/x.dart L10-L40，依賴 api_service.dart，風險：凍結檔案'),
                200,
                headers: {
                  'content-type': ['text/event-stream'],
                },
              ),
            ));
          } else {
            final prompt = messages.last['content'] as String;
            final isRetry = prompt.contains('上一輪打回');
            handler.resolve(Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: ResponseBody.fromString(
                _sseBody(isRetry ? '已修復失敗項，證據：補上缺失實作' : '第一版實作完成'),
                200,
                headers: {
                  'content-type': ['text/event-stream'],
                },
              ),
            ));
          }
        },
      ));

      // 驗收官 mock：第 1 輪 exit 1（敗），之後 exit 0（過）
      var acceptorRound = 0;
      final tool = TwoRodTaskTool(dio: dio);
      tool.acceptorRunnerOverride = (cmd) async {
        acceptorRound++;
        return acceptorRound == 1
            ? (1, 'lib/x.dart: 找不到 class X')
            : (0, '1');
      };

      // glm token 注入（假目錄內）
      await StorageService.saveToken('test-glm-key', provider: 'glm');

      final result = await tool.execute({
        'goal': '在 lib/x.dart 加 class X',
        'spec': {
          'target_files': ['lib/x.dart'],
          'accept_commands': ['grep -c "class X" lib/x.dart'],
        },
        'provider': 'glm',
      });

      // ── 斷言：成功、但走了 2 輪 ──
      expect(result.success, isTrue, reason: '第 2 輪驗收通過應成功收工');
      expect(result.metadata?['status'], 'passed');
      expect(result.metadata?['rounds'], 2, reason: '第1輪打回、第2輪過＝共2輪');
      expect(result.content, contains('第 2 輪驗收通過'));

      // ── 斷言：打迴圈證據注入──第 2 輪實作棒 prompt 有「上一輪打回」與失敗證據 ──
      expect(subagentCalls.length, 3,
          reason: '偵察棒1次＋實作棒2輪＝3次 subagent 呼叫');
      final round2Prompt =
          subagentCalls[2].last['content'] as String;
      expect(round2Prompt, contains('上一輪打回'));
      expect(round2Prompt, contains('找不到 class X'),
          reason: '失敗證據（驗收官輸出）必須帶進打回 prompt');
      expect(round2Prompt, contains('禁重複偵察'),
          reason: '打回條款含「禁重複偵察」（案卷規格）');

      // ── 斷言：偵察棒只讀不寫鐵則在 system prompt ──
      final scoutSystem = subagentCalls[0].first['content'] as String;
      expect(scoutSystem, contains('禁止修改任何檔案'));

      // ── 斷言：第 1 輪實作棒 prompt 帶地圖（禁重複偵察條款） ──
      final round1Prompt =
          subagentCalls[1].last['content'] as String;
      expect(round1Prompt, contains('偵察地圖'));
      expect(round1Prompt, contains('lib/x.dart'));
    });

    test('三振紅字——三輪全敗回明確失敗報告（寧紅字不假成功）', () async {
      final dio = Dio(BaseOptions(
        baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
      ));
      dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(Response<dynamic>(
            requestOptions: options,
            statusCode: 200,
            data: ResponseBody.fromString(
              _sseBody('子代理回覆'),
              200,
              headers: {
                'content-type': ['text/event-stream'],
              },
            ),
          ));
        },
      ));

      // 驗收官 mock：永遠 exit 1
      var acceptorHits = 0;
      final tool = TwoRodTaskTool(dio: dio);
      tool.acceptorRunnerOverride = (cmd) async {
        acceptorHits++;
        return (1, '驗收永遠失敗的輸出證據');
      };

      await StorageService.saveToken('test-glm-key', provider: 'glm');

      final result = await tool.execute({
        'goal': '不會成功的任務',
        'spec': {
          'target_files': ['lib/y.dart'],
          'accept_commands': ['grep -c "class Y" lib/y.dart'],
        },
        'provider': 'glm',
      });

      // ── 斷言：紅字失敗，非假成功 ──
      expect(result.success, isFalse, reason: '三輪全敗必須回 failure（寧紅字鐵則）');
      expect(result.content, contains('三振出局'));
      expect(result.content, contains('3 輪驗收全敗'));
      expect(result.content, contains('寧紅字不假成功'));
      expect(result.content, contains('驗收永遠失敗的輸出證據'),
          reason: '失敗證據要進報告');
      expect(result.content, contains('各輪摘要'));
      expect(acceptorHits, 3, reason: '驗收官恰好跑 3 輪（上限）');
    });

    test('驗收官白名單外的指令直接列為失敗項', () async {
      final dio = Dio(BaseOptions(
        baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
      ));
      dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(Response<dynamic>(
            requestOptions: options,
            statusCode: 200,
            data: ResponseBody.fromString(_sseBody('回覆'), 200),
          ));
        },
      ));

      final tool = TwoRodTaskTool(dio: dio);
      tool.acceptorRunnerOverride = (cmd) async => (0, '');

      await StorageService.saveToken('test-glm-key', provider: 'glm');

      final result = await tool.execute({
        'goal': '帶危險指令的任務',
        'spec': {
          'target_files': [],
          'accept_commands': ['rm -rf /'],
        },
        'provider': 'glm',
      });

      // rm -rf 不在白名單 → 每輪都列失敗 → 三振紅字
      expect(result.success, isFalse);
      expect(result.content, contains('指令不在白名單'));
    });

    test('缺 provider token → 明確紅字（不假成功）', () async {
      final dio = Dio(BaseOptions(
        baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
      ));
      final tool = TwoRodTaskTool(dio: dio);

      // 不存 token——指定 provider 路徑會先查 token
      final result = await tool.execute({
        'goal': '任務',
        'spec': {
          'target_files': ['lib/a.dart'],
          'accept_commands': ['grep -c x lib/a.dart'],
        },
        'provider': 'glm',
      });

      expect(result.success, isFalse);
      expect(result.content, contains('未設定 API Token'));
    });

    test('spec 格式錯誤 → 教學型紅字', () async {
      final tool = TwoRodTaskTool();
      final result = await tool.execute({
        'goal': '任務',
        'spec': '不是 JSON 的字串',
      });
      expect(result.success, isFalse);
      expect(result.content, contains('spec 格式錯誤'));

      final result2 = await tool.execute({
        'goal': '任務',
        'spec': {'target_files': ['lib/a.dart'], 'accept_commands': []},
      });
      expect(result2.success, isFalse);
      expect(result2.content, contains('accept_commands 不可為空'));
    });
  });
}
