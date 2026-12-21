import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/conversation.dart';
import 'conversation_store.dart';

/// [A案鏡像制 2026-12-01 Blue 令] 畫布對話鏡像——「同一件事的痕跡要跟著那件事走」。
///
/// 病例：畫布綁定對話串只收到機器的〔畫布狀態〕快照，人機對話全在主對話串，
/// 使用者在畫布頁打開對話框看到的是無聲的監視器畫面，不是工作的來龍去脈。
///
/// 鏡像規則（Blue 裁決 A 案）：agent 在「非畫布對話」的回合碰了畫布寫入工具，
/// 就把——①觸發這次工作的使用者原文（每回合鏡像一次）②每個成功的畫布操作軌跡
/// ③最終結論——鏡像進畫布綁定的專案畫布對話。畫布頁對話框从此看得到工作脈絡。
///
/// 邊界鐵則：
/// - 鏡像＝痕跡複寫，非平行真相源——主對話串仍是工作主流，鏡像訊息標
///   `mirrorFrom`（來源對話 id）可溯源。
/// - 自我鏡像防呆：來源對話＝畫布綁定對話本尊時跳過（畫布頁自己工作的
///   對話不用抄給自己，防迴聲）。
/// - 唯讀工具不鏡像（get_state/look/screenshot 之類不改變畫布，鏡像只是噪音）。
class CanvasMirror {
  CanvasMirror._();

  /// 鏡像訊息的 metadata.kind（UI 據此可見＋可溯源；非 silent）
  static const kind = 'canvas_mirror';

  /// 畫布唯讀工具清單——這些不碰畫布內容，不觸發鏡像。
  /// 探測/讀取/導航/截圖全在列內；寫入類採預設鏡像（新增工具自動涵蓋，
  /// 寧多鏡一條痕跡，不漏一段脈絡）。
  static const readOnlyCanvasTools = {
    'canvas_get_state',
    'canvas_get_snapshot',
    'canvas_get_annotations',
    'canvas_get_node_params',
    'canvas_get_topology',
    'canvas_look',
    'canvas_screenshot',
    'canvas_capture',
    'canvas_find_nodes',
    'canvas_detect_crossings',
    'canvas_list',
    'canvas_highlight_node',
    'canvas_pan_to_node',
    'canvas_navigate',
    'canvas_load',
    'canvas_load_template',
    // canvas_send_chat 直接寫進畫布對話本尊，鏡像＝重複，排除
    'canvas_send_chat',
  };

  /// 是否為「碰了畫布」的工具呼叫（寫入語意的 canvas_* 工具）
  static bool isCanvasTouch(String toolName) =>
      toolName.startsWith('canvas_') && !readOnlyCanvasTools.contains(toolName);

  /// 找畫布綁定的專案對話（與 desktop screen 反查邏輯同口徑：
  /// canvasId ＋ type=projectCanvas 取第一筆）
  static Future<Conversation?> findCanvasConversation(String canvasId) async {
    final all = await ConversationStore.getAll();
    for (final c in all) {
      if (c.canvasId == canvasId && c.type == ConversationType.projectCanvas) {
        return c;
      }
    }
    return null;
  }

  /// 鏡像一則訊息進畫布綁定對話。回傳是否落地。
  /// [selfId]＝來源對話 id：等於目標對話 id 時跳過（自我鏡像防呆）。
  /// 落檔採「重讀最新版本再追加」，降低與畫布頁 controller 的寫入競態
  /// （記憶體回沖病已知風險：畫布對話正被別處記憶體持有時可能被回沖，
  /// 鏡像屬痕跡增益非關鍵資料，可容忍）。
  static Future<bool> appendToCanvasConversation({
    required String? canvasId,
    required String? fromConversationId,
    required String role,
    required String content,
    String? speakerId,
  }) async {
    if (canvasId == null || canvasId.isEmpty) return false;
    final target = await findCanvasConversation(canvasId);
    if (target == null) return false;
    if (fromConversationId != null && target.id == fromConversationId) {
      // 自我鏡像防呆——來源就是畫布對話本尊，不抄給自己
      return false;
    }
    final msg = Message(
      id: 'canvas-mirror-${DateTime.now().microsecondsSinceEpoch}',
      role: role,
      content: content,
      timestamp: DateTime.now(),
      speakerId: speakerId,
      metadata: {
        'kind': kind,
        'mirrorFrom': fromConversationId,
      },
    );
    final updated = target.copyWith(
      messages: [...target.messages, msg],
      updatedAt: DateTime.now(),
    );
    await ConversationStore.save(updated);
    debugPrint(
      '[CanvasMirror] 鏡像落地 → 畫布 $canvasId 對話 ${target.id}：'
      '$role「${content.length}字」',
    );
    return true;
  }

  /// 單則鏡像訊息的人話排版（截斷防超长——鏡像是脈絡索引非全文複製）
  static String clipped(String text, {int max = 600}) {
    final trimmed = text.trim();
    if (trimmed.length <= max) return trimmed;
    return '${trimmed.substring(0, max)}…（全文在來源對話）';
  }

  /// 給 UI 判別用
  static bool isMirrorMessage(Map<String, dynamic>? metadata) =>
      metadata?['kind'] == kind;

  static String decodeSource(Map<String, dynamic>? metadata) =>
      (metadata?['mirrorFrom'] as String?) ?? '';

  static String encodeMetadataJson(Map<String, dynamic> metadata) =>
      jsonEncode(metadata);
}
