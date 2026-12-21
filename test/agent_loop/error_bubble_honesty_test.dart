/// [UI 誠實顯示 2026-11-27 Blue 令] 錯誤回覆必修現——回歸鎖
///
/// 病例（Blue 15:38:12 抓包病2）：格式崩潰錯誤回覆已寫進
/// conversations.json（conv 1795751113331 最後一則 assistant，metadata
/// 完整、非 silent），但 Blue 完全沒看到泡泡。
///
/// 根因（證據鏈）：
/// 1. panel 以 ValueKey('chat-$_currentConversationId') 掛載
///    （bridge_desktop_screen.dart L5710）→ 中途重建＝新 State＋新
///    ChatController 實例（desktop_chat_panel.dart L260）。
/// 2. loop 跑在「送出那一刻」的 controller 上；跑 3 分鐘期間任何
///    tab 切換/重建都會生出「讀過磁碟開跑前快照」的替身 controller。
/// 3. 舊 controller 終局落檔（sendMessage L8756 save）後 notifyListeners
///    的是舊實例——活著的 panel 訂閱的是替身，收不到通知；
///    ConversationActivityStore.finish 讓燈熄滅（真相源正常），但訊息
///    清單顯示的仍是替身的過期記憶體→泡泡永遠不出現。
/// 4. 疊加分支：sendMessage 終局以開跑前快照 updatedMessages 重建清單，
///    期間其他 controller 落檔的訊息（loop_observation 泡泡等）會被
///    覆寫擠掉。
/// 修法：①sendMessage 終局入列前與磁碟對帳（chat_controller
///    finalMessages merge）②panel 偵測本對話 running→stopped 邊緣時
///    syncCurrentConversationFromDisk() 對帳。磁碟＝各 controller
///    共寫的單一真相源。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_loop.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/chat_modes.dart';

class ScriptedLLMClient implements AgentLoopLLMClient {
  final List<String> script;
  int callIndex = 0;
  ScriptedLLMClient(this.script);
  @override
  Map<String, dynamic> get lastRoute => const {};
  @override
  Future<String> complete(List<Map<String, dynamic>> messages,
      {List<Map<String, dynamic>>? tools}) async {
    final i = callIndex++;
    if (i >= script.length) return '（script 用盡——直接結束）';
    return script[i];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  setUp(() async => ChatModeService.instance.setMode('engineering'));
  tearDown(() async => ChatModeService.instance.setMode('chat'));

  group('病2 錯誤泡泡必修現', () {
    test('① 格式崩潰收場＝正常非取消結果（cancelled=false、reply 非空）'
        '→ sendMessage 主鏈必走 assistant 泡泡分支', () async {
      // 15:35 病例重現：本地軌（route 未記帳＝保守從嚴）連續崩潰收場
      final llm = ScriptedLLMClient([
        '我來查 compass_read', // 崩潰 1
        '我查 memory_search', // 崩潰 2 → 收場
      ]);
      final loop = AgentLoop(
        toolRegistry: AgentToolRegistry(),
        llmClient: llm,
      );
      final result = await loop.run(
        systemPrompt: '你是測試助手。',
        userMessage: '分析我們Agent loop系統的依賴關係',
        maxTurns: 10,
      );
      // 錯誤收場必須是「可入列的正常結果」：非取消、非空——
      // sendMessage L8607 `if (agentLoopReply != null)` 分支會為它建
      // assistant Message 泡泡（不是 stopThinking 吞掉、不是走不落泡泡的分支）
      expect(result.cancelled, isFalse,
          reason: '取消結果會被 UI 跳過——錯誤收場不能誤標 cancelled');
      expect(result.reply.trim().isNotEmpty, isTrue,
          reason: '空 reply 會被 cleanContent.isEmpty 過濾不顯示（病2同族路徑）');
    });

    test('② 源碼鎖：終局入列與磁碟對帳（兩側修法都在）', () {
      final ctrl =
          File('lib/controllers/chat_controller.dart').readAsStringSync();
      final panel =
          File('lib/screens/desktop/desktop_chat_panel.dart').readAsStringSync();
      expect(ctrl.contains('syncCurrentConversationFromDisk'), isTrue,
          reason: '磁碟對帳方法存在（controller 端）');
      expect(ctrl.contains('ConversationStore.getById(conv.id)'), isTrue,
          reason: 'sendMessage 終局入列前與磁碟 merge（防舊快照覆寫擠掉訊息）');
      expect(panel.contains('_syncDiskOnStopEdge'), isTrue,
          reason: 'panel 端 running→stopped 邊緣對帳存在');
      expect(panel.contains('ConversationActivityStore.instance.isRunning'),
          isTrue, reason: '邊緣偵測讀真相源（跨 controller 實例）');
    });
  });
}
