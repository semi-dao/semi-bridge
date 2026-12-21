import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bridge_app/models/conversation.dart';
import 'package:bridge_app/services/conversation_store.dart';
import 'package:bridge_app/services/canvas_mirror.dart';

/// [A案鏡像制 2026-12-01 Blue 令] 回歸鎖
/// 病例：畫布綁定對話串只有機器〔畫布狀態〕快照、零人機對話——
/// 使用者在畫布頁打開對話框看到的是無聲監視器畫面。
/// A案鏡像制：agent 碰畫布的回合，痕跡（人類指令＋操作軌跡＋結論）
/// 必須鏡像進畫布綁定對話；同一件事的痕跡跟著那件事走。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;

  setUp(() async {
    // 遷移鏈 _migrateLegacyPrefsIfNeeded 讀 prefs——mock 空值隔離真庫
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('canvas_mirror_test');
    ConversationStore.debugSetStorageDirectory(tmp);
  });

  tearDown(() async {
    ConversationStore.debugSetStorageDirectory(null);
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Future<Conversation> seedCanvasConversation(String canvasId) async {
    final conv = Conversation.createProjectCanvas(
      canvasId: canvasId,
      title: '測試畫布對話',
    );
    await ConversationStore.save(conv);
    return conv;
  }

  group('CanvasMirror 判定面', () {
    test('寫入類 canvas 工具＝碰畫布；唯讀/導航/直寫本尊的不算', () {
      // 寫入類（預設鏡像）
      expect(CanvasMirror.isCanvasTouch('canvas_add_node'), isTrue);
      expect(CanvasMirror.isCanvasTouch('canvas_move_node'), isTrue);
      expect(CanvasMirror.isCanvasTouch('canvas_update_node'), isTrue);
      expect(CanvasMirror.isCanvasTouch('canvas_connect'), isTrue);
      expect(CanvasMirror.isCanvasTouch('canvas_add_diagram'), isTrue);
      // 唯讀類（鏡像只是噪音）
      expect(CanvasMirror.isCanvasTouch('canvas_get_state'), isFalse);
      expect(CanvasMirror.isCanvasTouch('canvas_look'), isFalse);
      expect(CanvasMirror.isCanvasTouch('canvas_screenshot'), isFalse);
      // 直接寫畫布對話本尊的工具——鏡像＝重複
      expect(CanvasMirror.isCanvasTouch('canvas_send_chat'), isFalse);
      // 非畫布工具
      expect(CanvasMirror.isCanvasTouch('read_source_file'), isFalse);
      expect(CanvasMirror.isCanvasTouch('generate_image'), isFalse);
    });

    test('clipped 截斷超長文字並留溯源提示', () {
      final long = '啊' * 700;
      final out = CanvasMirror.clipped(long);
      expect(out.length, lessThan(700));
      expect(out, endsWith('…（全文在來源對話）'));
      expect(CanvasMirror.clipped('short'), 'short');
    });
  });

  group('CanvasMirror 落地面', () {
    test('鏡像訊息落進畫布綁定對話：角色/內容/metadata 可溯源', () async {
      final target = await seedCanvasConversation('cv-mirror-1');
      final ok = await CanvasMirror.appendToCanvasConversation(
        canvasId: 'cv-mirror-1',
        fromConversationId: '999999',
        role: 'assistant',
        content: '我在這個畫布上做了 2 個操作',
        speakerId: 'native-agent',
      );
      expect(ok, isTrue);
      final reloaded = await ConversationStore.getById(target.id);
      expect(reloaded!.messages, hasLength(1));
      final msg = reloaded.messages.last;
      expect(msg.role, 'assistant');
      expect(msg.content, contains('2 個操作'));
      expect(CanvasMirror.isMirrorMessage(msg.metadata), isTrue);
      expect(CanvasMirror.decodeSource(msg.metadata), '999999');
    });

    test('自我鏡像防呆：來源＝畫布對話本尊時跳過（不迴聲）', () async {
      final target = await seedCanvasConversation('cv-mirror-2');
      final ok = await CanvasMirror.appendToCanvasConversation(
        canvasId: 'cv-mirror-2',
        fromConversationId: target.id, // 來源就是本尊
        role: 'user',
        content: '不該出現的迴聲',
      );
      expect(ok, isFalse);
      final reloaded = await ConversationStore.getById(target.id);
      expect(reloaded!.messages, isEmpty);
    });

    test('無綁定對話的畫布：回 false 不炸（fail-open）', () async {
      final ok = await CanvasMirror.appendToCanvasConversation(
        canvasId: 'cv-no-such-canvas',
        fromConversationId: '123',
        role: 'user',
        content: 'x',
      );
      expect(ok, isFalse);
    });

    test('canvasId 為 null/空：直接跳過', () async {
      expect(
        await CanvasMirror.appendToCanvasConversation(
          canvasId: null, fromConversationId: '1', role: 'user', content: 'x',
        ),
        isFalse,
      );
      expect(
        await CanvasMirror.appendToCanvasConversation(
          canvasId: '', fromConversationId: '1', role: 'user', content: 'x',
        ),
        isFalse,
      );
    });

    test('鏡像 append 不覆蓋既有訊息（畫布對話原有快照仍在）', () async {
      final target = await seedCanvasConversation('cv-mirror-3');
      // 先放一則既有〔畫布狀態〕快照
      await ConversationStore.save(target.copyWith(messages: [
        Message(
          id: 'canvas-event-1',
          role: 'user',
          content: '[畫布狀態] 全量快照',
          timestamp: DateTime.now(),
          metadata: const {'kind': 'canvas_snapshot', 'silent': true},
        ),
      ]));
      await CanvasMirror.appendToCanvasConversation(
        canvasId: 'cv-mirror-3',
        fromConversationId: '888',
        role: 'user',
        content: '人類指令鏡像',
      );
      final reloaded = await ConversationStore.getById(target.id);
      expect(reloaded!.messages, hasLength(2));
      expect(reloaded.messages[0].metadata?['kind'], 'canvas_snapshot');
      expect(CanvasMirror.isMirrorMessage(reloaded.messages[1].metadata),
          isTrue);
    });
  });
}
