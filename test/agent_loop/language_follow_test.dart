/// [語言跟隨引擎 2026-11-28 Blue 令] 回歸鎖
///
/// 四件套驗收：
/// ① 偵測：中文→zh、英文→en、模糊→other（維持已存值）
/// ② 對話層屬性：Conversation.replyLanguage 序列化往還（非全域）
/// ③ 每輪注入：builder 雲端/本地兩路徑都吃到「本對話回覆語言」事實段
/// ④ 獨白同步：extractClue 傳語言時線索本地化（zh 原文／en 查表）
/// 跑法：flutter test test/agent_loop/language_follow_test.dart
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/models/conversation.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_prompt_builder.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/agent_loop/language_follow.dart';
import 'package:bridge_app/services/agent_loop/monologue_guard.dart';
import 'package:bridge_app/services/chat_modes.dart';

AgentToolRegistry makeRegistry() => AgentToolRegistry();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() async {
    await ChatModeService.instance.setMode('chat');
  });

  group('① 語言偵測', () {
    test('中文訊息→zh', () {
      expect(LanguageFollow.detect('嗨你好，今天可以幫我看看這個嗎？'), 'zh');
    });
    test('英文訊息→en', () {
      expect(LanguageFollow.detect('Hey, can you help me look at this today?'),
          'en');
    });
    test('模糊訊息（嗯嗯/emoji/極短）→other 不表態', () {
      expect(LanguageFollow.detect('嗯嗯'), 'other');
      expect(LanguageFollow.detect('🤔'), 'other');
      expect(LanguageFollow.detect('OK'), 'other');
    });
    test('resolve：偵測明確即用新值（中途換語言即時跟隨）', () {
      expect(
          LanguageFollow.resolve(stored: 'zh', latestMessage: 'Now speak English please'),
          'en');
    });
    test('resolve：偵測不出→維持對話已存語言（第一則錨定）', () {
      expect(LanguageFollow.resolve(stored: 'en', latestMessage: '嗯嗯'), 'en');
      expect(LanguageFollow.resolve(stored: null, latestMessage: '嗯嗯'), 'zh');
    });
  });

  group('② 對話層屬性（非全域）', () {
    test('Conversation replyLanguage json 往還', () {
      final conv = Conversation(
        id: '1',
        title: 't',
        createdAt: DateTime(2026, 11, 28),
        updatedAt: DateTime(2026, 11, 28),
        messages: [],
        replyLanguage: 'en',
      );
      final round = Conversation.fromJson(conv.toJson());
      expect(round.replyLanguage, 'en');
      expect(round.copyWith(title: 'x').replyLanguage, 'en');
    });
    test('舊對話（無欄位）向後相容＝null', () {
      final round = Conversation.fromJson({
        'id': '1',
        'title': 't',
        'createdAt': DateTime(2026, 11, 28).toIso8601String(),
        'updatedAt': DateTime(2026, 11, 28).toIso8601String(),
        'messages': [],
      });
      expect(round.replyLanguage, isNull);
    });
  });

  group('③ 每輪語言事實注入', () {
    test('雲端路徑：zh/en 都注入「本對話回覆語言」事實段', () {
      for (final lang in ['zh', 'en']) {
        final prompt = AgentLoopPromptBuilder.build(
          toolRegistry: makeRegistry(),
          replyLanguage: lang,
        );
        expect(prompt, contains('本對話回覆語言'), reason: '$lang 必須注入語言事實');
        expect(prompt, contains('內部獨白'),
            reason: '$lang 事實段須綁定獨白同語言');
      }
    });
    test('null＝不注入，零回歸（既有 prompt 不含語言段）', () {
      final baseline = AgentLoopPromptBuilder.build(
        toolRegistry: makeRegistry(),
      );
      expect(baseline, isNot(contains('# 本對話語言事實')));
    });
    test('本地輕量路徑同樣注入（語言離合器病型防呆）', () {
      final prompt = AgentLoopPromptBuilder.build(
        toolRegistry: makeRegistry(),
        isLocalProvider: true,
        replyLanguage: 'en',
      );
      expect(prompt, contains('本對話回覆語言'));
    });
    test('語言段位置在聊天模式紀律之前（紀律 endsWith 鎖不動）', () async {
      await ChatModeService.instance.setMode('engineering');
      final prompt = AgentLoopPromptBuilder.build(
        toolRegistry: makeRegistry(),
        replyLanguage: 'en',
        chatModePrompt: ChatModeService.instance.currentPrompt,
      );
      expect(prompt.indexOf('# 本對話語言事實') <
              prompt.indexOf('# 聊天模式紀律'),
          isTrue);
      expect(prompt, contains('工程開發'));
    });
  });

  group('④ 獨白/線索同步同語言', () {
    test('zh（預設）：線索維持中文原文', () {
      expect(
          MonologueGuard.extractClue(
              'Hmm, looking at the format examples in the system prompt.',
              language: 'zh'),
          '正在核對回覆格式');
      // 不傳 language＝零回歸（舊呼叫簽容）
      expect(
          MonologueGuard.extractClue(
              'Hmm, looking at the format examples in the system prompt.'),
          '正在核對回覆格式');
    });
    test('en：線索本地化成英文', () {
      expect(
          MonologueGuard.extractClue(
              'Hmm, looking at the format examples in the system prompt.',
              language: 'en'),
          'Checking the reply format');
      expect(MonologueGuard.localizeClue('正在等工具結果', 'en'),
          'Waiting for tool results');
    });
  });
}
