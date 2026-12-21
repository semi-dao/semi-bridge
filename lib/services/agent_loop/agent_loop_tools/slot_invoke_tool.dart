/// 🕸️ slot_invoke — 操作網頁插槽（插槽行為化 v2 C5 缺口本體，
/// 偵察實錾 grep 零命中＝全新工具。Blue 拍板②：WebView 軟通道可接受，
/// 產出必照 App 規檔入向量庫）。
///
/// 單一工具＋動態插槽清單（偵察 §1.3 防呆：一插槽一工具會 122×1 爆量，
/// 正解是單一 slot_invoke(slot_name, instruction)）。
///
/// 流程：找卡（running＋非 skill://，即 Tier1 網頁插槽）→
/// SlotWebBridge 軟通道執行（插槽 Runner 沒開＝誠實失敗，不假裝）→
/// 產出照 App 規檔經 AgentKnowledgeService.createMemory（MemoryGateway
/// writeFact 正道）入向量庫。
///
/// 帶錯學習（Blue 拍板③）：執行失敗→SlotSpirit.recordFeedback
/// 寫一條 experience 記憶（對齊 use_move 樣板 move_memory_bridge 模式）。

import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';

import '../agent_tool.dart';
import '../../slots/slot_registry.dart';
import '../../slots/slot_spirit.dart';
import '../../slots/slot_web_bridge.dart';
import '../agent_knowledge_service.dart';

class SlotInvokeTool extends AgentTool {
  /// 注入點（測試用；null＝走現成正道）：
  /// [memoryWriter] 產出入庫（預設 AgentKnowledgeService.createMemory→
  /// MemoryGateway 向量庫正道）；[feedbackWriter] 帶錯學習寫入。
  final SlotSpiritWriter? memoryWriter;
  final SlotSpiritWriter? feedbackWriter;
  final SlotRegistry? registry;

  SlotInvokeTool({this.memoryWriter, this.feedbackWriter, this.registry});

  @override
  String get name => 'slot_invoke';

  @override
  String get description =>
      '操作一個已掛載的網頁插槽（Tier1 WebView 軟通道）：'
      'slot_name=插槽名（可先 slot_request 問精靈），instruction=給插槽的指令。'
      '需要該插槽的 Slot Runner 開著；產出会自動存進知識庫。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
        AgentToolParamSpec(
          name: 'slot_name',
          description: '插槽名（模糊匹配，例「mermview」）',
          required: true,
        ),
        AgentToolParamSpec(
          name: 'instruction',
          description: '要插槽做的事（白話指令）',
          required: true,
        ),
      ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final slotName = args['slot_name']?.toString().trim() ?? '';
    final instruction = args['instruction']?.toString().trim() ?? '';
    if (slotName.isEmpty || instruction.isEmpty) {
      return AgentToolResult.failure('slot_name 與 instruction 都必填。',
          toolName: name);
    }
    final reg = registry ?? SlotRegistry.instance;
    await reg.ensureLoaded();
    final candidates = reg.all
        .where((s) => s.isRunning && !s.sourceRepo.startsWith('skill://'));
    final slot = candidates //
        .where((s) =>
            s.userLabel.contains(slotName) || slotName.contains(s.userLabel))
        .firstOrNull;
    if (slot == null) {
      final names = candidates.map((s) => s.userLabel).join('、');
      // 帶錯工具學習：找不到卡也是失敗情報
      await SlotSpirit.recordFeedback(
        toolName: name,
        need: instruction,
        reason: '找不到可運行的網頁插槽「$slotName」（運行中網頁插槽：'
            '${names.isEmpty ? '無' : names}）',
        feedbackWriter: feedbackWriter,
      );
      return AgentToolResult.failure(
        '找不到運行中的網頁插槽「$slotName」。'
        '運行中清單：${names.isEmpty ? '（空）' : names}。'
        '先 slot_request 問精靈或請使用者到插槽管理頁啟用。',
        toolName: name,
      );
    }
    try {
      final output = await SlotWebBridge.instance.dispatch(
        slot: slot,
        instruction: instruction,
      );
      // [畫圖本能 Phase 1.2 2026-11-27] 渲染結果快照落回對話流——
      // 插槽畫面截圖存進 temp（渲染快取性質，不入備份庫），經 mediaUrl
      // 正道掛上 assistant 泡泡（第一個圖自動進 imagePath＝泡泡內預覽，
      // 點開=系統預設 App 看大圖）。截圖失敗＝無圖，如實不假裝。
      String? snapshotPath;
      final png = await SlotWebBridge.instance.captureScreenshot(slot.id);
      if (png != null && png.isNotEmpty) {
        try {
          final dir = Directory(
              '${(await getTemporaryDirectory()).path}/slot_snapshots');
          await dir.create(recursive: true);
          final f = File(
              '${dir.path}/${slot.id}_${DateTime.now().millisecondsSinceEpoch}.png');
          await f.writeAsBytes(png);
          snapshotPath = f.path;
        } catch (e) {
          debugPrint('[SlotInvoke] 快照存檔失敗（fail-open）: $e');
        }
      }
      // 產出照 App 規檔入向量庫（MemoryGateway writeFact 正道，
      // createMemory→L8＋agent_memories 真相源＋memories 向量鏡像）
      final snippet = output.length > 2000
          ? '${output.substring(0, 2000)}…（截斷）'
          : output;
      var stored = false;
      try {
        final writer = memoryWriter;
        if (writer != null) {
          await writer(
            title: '插槽產出：${slot.userLabel}',
            content: '插槽「${slot.userLabel}」執行指令「$instruction」的回讀結果：\n'
                '$snippet',
            tags: 'slot, 插槽產出, ${slot.userLabel}',
          );
        } else {
          await AgentKnowledgeService.instance.createMemory(
            title: '插槽產出：${slot.userLabel}',
            content: '插槽「${slot.userLabel}」執行指令「$instruction」的回讀結果：\n'
                '$snippet',
            tags: 'slot, 插槽產出, ${slot.userLabel}',
            memoryType: 'slot_output',
          );
        }
        stored = true;
      } catch (_) {
        // fail-open：入庫失敗不吞結果，但如實標注
      }
      return AgentToolResult.success(
        '插槽「${slot.userLabel}」回讀結果${stored ? '（已入知識庫）' : '（入庫失敗，僅本次可見）'}：\n'
        '${snippet.isEmpty ? '（頁面無文字內容）' : snippet}',
        // 快照經 mediaUrl 正道進對話流（泡泡掛圖預覽，點開看大圖）
        mediaUrl: snapshotPath,
      );
    } catch (e) {
      // 帶錯/斷鏈學習：失敗記 feedback
      await SlotSpirit.recordFeedback(
        toolName: name,
        need: instruction,
        reason: '插槽「${slot.userLabel}」執行失敗：$e',
        feedbackWriter: feedbackWriter,
      );
      return AgentToolResult.failure(
        '$e\n（插槽 Runner 需要開著——請使用者到插槽管理頁按「運行」，'
        '或改用其他武器。）',
        toolName: name,
      );
    }
  }
}
