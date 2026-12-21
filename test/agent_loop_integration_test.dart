/// Agent Loop 整合測試 — Mock LLM client 下的控制流
///
/// [T10④ 2026-10-17] 從骨架變實作——不需要 UI、不需要 API key：
/// - mock LLM client 控制回應（正常/超時/錯誤）
/// - 驗證控制流：直通道、連續 timeout 真結束、hitTurnLimit
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/chat_modes.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';

/// 可編劇的 mock LLM client——按序吐回應
class ScriptedLLMClient implements AgentLoopLLMClient {
  final List<Object> script; // String=正常回應 / TimeoutException=超時 / Exception=錯誤
  int callIndex = 0;
  ScriptedLLMClient(this.script);

  @override
  Map<String, dynamic> get lastRoute => const {}; // [T12-⑥] interface 去 static 後補合約

  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
      {List<Map<String, dynamic>>? tools}) async {
    final i = callIndex++;
    if (i >= script.length) return '（script 用盡——直接結束）';
    final item = script[i];
    if (item is TimeoutException) throw item;
    if (item is Exception) throw item;
    return item as String;
  }
}

/// [跨對話污染修復 2026-11-05] 記錄型 mock——完整捕捉每次 LLM 呼叫的
/// 訊息內容，用於驗證插嘴 queue 的 drain 行為（送達/丟棄）
class RecordingLLMClient implements AgentLoopLLMClient {
  final List<List<Map<String, dynamic>>> calls = [];

  @override
  Map<String, dynamic> get lastRoute => const {};

  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
      {List<Map<String, dynamic>>? tools}) async {
    calls.add(messages.map((m) => Map<String, dynamic>.from(m)).toList());
    return '好的，收到。'; // 純文字回應——直接結束 loop
  }

  /// 所有 LLM 呼叫看過的文字總和（斷言用）
  String get allSeenText => calls
      .map((c) => c.map((m) => m['content'].toString()).join('\n'))
      .join('\n');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({}); // run() 內工具讀 prefs——mock 掉
  final registry = AgentToolRegistry();

  test('T10④-1 連續 3 次 LLM timeout → 真 return（非無限重試）', () async {
    final loop = AgentLoop(
      toolRegistry: registry,
      // 前 2 槽可能被 K1 escalate→E4B 仲裁消耗（fail-open 會吞掉）——
      // 給足 timeout，連續 3 次累積必觸發真 return
      llmClient: ScriptedLLMClient(
          List.generate(8, (i) => TimeoutException('t$i'))),
    );
    final result = await loop.run(
      systemPrompt: '你是測試助手。',
      userMessage: '幫我查個東西',
      maxTurns: 100000, // Hermes 模式——不靠輪數上限
    );
    // 關鍵：不是 100000 輪燒完，而是 3 次 timeout 就回來
    expect(result.reply, contains('連續三次'));
    expect(result.hitTurnLimit, isFalse);
    expect(result.cancelled, isFalse);
  });

  test('T10④-2 timeout 後成功回應 → 計數歸零（1 timeout + 1 ok 不觸發放棄）', () async {
    final loop = AgentLoop(
      toolRegistry: registry,
      llmClient: ScriptedLLMClient([
        TimeoutException('t1'),
        '好的，我直接告訴你：答案是 42。',
      ]),
    );
    final result = await loop.run(
      systemPrompt: '你是測試助手。',
      userMessage: '講個笑話來聽聽',
    );
    expect(result.reply, contains('42')); // [A案整合] 訊息改中性句——原句被 K1 判 need_memory_lookup 觸發查證 nudge 消耗腳本（2026-11-27）
    expect(result.hitTurnLimit, isFalse);
  });

  test('[跨對話污染修復 2026-11-05] 控制組：同對話插嘴必送達 LLM', () async {
    // 工程（非 chat）模式→不走對話直通道→完整 agent loop
    // （直通道單次 completion 不 drain 插嘴 queue，測不到 drain 行為）
    await ChatModeService.instance.setMode('engineering');
    final llm = RecordingLLMClient();
    final loop = AgentLoop(toolRegistry: registry, llmClient: llm);
    loop.injectUserMessage('這是同一個對話裡的插嘴');

    final result = await loop.run(
      systemPrompt: '你是測試助手。',
      userMessage: '幫我查個東西',
    );

    // 修復不得誤傷：queue 裡的插嘴必須在第一輪 drain 給 LLM
    expect(llm.allSeenText, contains('這是同一個對話裡的插嘴'));
    expect(result.hitTurnLimit, isFalse);
  });

  test('[跨對話污染修復 2026-11-05] 實驗組：切換對話（resetSessionStore）→ 殘留插嘴必丟棄', () async {
    await ChatModeService.instance.setMode('engineering');
    final llm = RecordingLLMClient();
    final loop = AgentLoop(toolRegistry: registry, llmClient: llm);
    loop.injectUserMessage('舊對話的殘留插嘴——切換後不得出現');

    loop.resetSessionStore(); // 模擬切換對話

    // 「查」字避開對話直通道（同控制組理由——直通道跳過 LLM 呼叫）
    final result = await loop.run(
      systemPrompt: '你是測試助手。',
      userMessage: '幫我查新對話的東西',
    );

    // 核心斷言：切換後的 run 不得 drain 舊對話的插嘴
    expect(llm.allSeenText, isNot(contains('舊對話的殘留插嘴')));
    // 且新對話自己的訊息正常送達
    expect(llm.allSeenText, contains('幫我查新對話的東西'));
    expect(result.hitTurnLimit, isFalse);
  });

  test('T10④-3 isCancelled → 立即結束（Blue 保留取消權）', () async {
    final loop = AgentLoop(
      toolRegistry: registry,
      llmClient: ScriptedLLMClient(['先想想...']),
    );
    final result = await loop.run(
      systemPrompt: '你是測試助手。',
      userMessage: '任務',
      isCancelled: () => true, // 一進來就取消
    );
    expect(result.cancelled, isTrue);
  });
}
