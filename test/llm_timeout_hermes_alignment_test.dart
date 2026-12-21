/// [Blue 令 2026-11-27] LLM timeout 對齊 Hermes 設定——source-level 鎖
///
/// 病例（2026-11-27 17:32 第五輪）：「分析我們 Agent loop 系統的依賴關係」
/// ——memory_search 成功後，GLM-5.3（zai-coding、thinking 不可關）對
/// 長上下文+長輸出的回應時間超過 agent_loop 現行 90s 總時長預算，
/// 連續 3 次 timeout 誠實收場。
///
/// 契約（與 Hermes 對齊，來源標註）：
/// - 雲端單次 LLM 呼叫「總時長」預算 = 1800s
///   （= Hermes run_agent.py `_resolved_api_call_timeout`：config.yaml
///   無 providers.*.request_timeout_seconds 覆寫 → HERMES_API_TIMEOUT
///   預設 1800.0s）
/// - 串流「idle」偵測 = 90s（= Hermes conversation_loop.py 註解
///   「90s stale-stream detection」；SSE 每秒有 delta 就不算 idle）
/// - 本地模型總時長 = 300s（小葵 2026-10-01 Blue 令）
/// - 連續 3 次 timeout 真結束（T10④）保留不動
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// local ? 300 : 雲端 的三元式形狀（縮排agnostic，捕獲雲端秒數）
final _ternary = RegExp(
    r"== 'local'\s*\?\s*const Duration\(seconds: 300\)\s*:\s*const Duration\(seconds: (\d+)\)");

void main() {
  String read(String rel) =>
      File('${Directory.current.path}/$rel').readAsStringSync();

  test('agent_loop 雲端 LLM 總時長預算＝Hermes 1800s（直通道＋主迴圈）', () {
    final src = read('lib/services/agent_loop/agent_loop.dart');
    final hits = _ternary.allMatches(src);
    // 兩處：直通道 chatTimeout、主迴圈 llmTimeout
    expect(hits.length, greaterThanOrEqualTo(2),
        reason: 'agent_loop 應有兩處 local?300:雲端 的 timeout 三元式');
    expect(hits.every((m) => m.group(1) == '1800'), isTrue,
        reason: '雲端分支必須是 1800s（對齊 Hermes HERMES_API_TIMEOUT'
            ' 預設）——改回 90s 會復發 2026-11-27 GLM-5.3 thinking'
            ' 長回應連續超時病例');
    // 防呆：不得有任何雲端 90s 總時長殘留（idle 90s 在 api_service，非此檔）
    expect(_ternary.allMatches(src).any((m) => m.group(1) == '90'), isFalse);
  });

  test('api_service 串流 idle 門檻＝Hermes stale-stream 90s 在位', () {
    final src = read('lib/services/api_service.dart');
    expect(src, contains('final streamTimeout'));
    expect(src, contains('const Duration(seconds: 90)'));
  });

  test('T10④ 連續 3 次 timeout 真結束閘門仍在（重試邏輯保留）', () {
    final src = read('lib/services/agent_loop/agent_loop.dart');
    expect(src, contains('consecutiveTimeouts >= 3'),
        reason: 'timeout 對齊 Hermes 後，3 次重試閘門不可被一起移除');
  });
}
