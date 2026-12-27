import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/screens/desktop/desktop_chat_panel.dart').readAsStringSync();

  group('[刀S1/S2 2026-12-27] 顯示端保險絲接線鎖', () {
    test('S1：氣泡渲染走 replyDisplayText（非 user 分流）', () {
      expect(
        src.contains('isUser ? cleanContent : replyDisplayText(cleanContent)'),
        isTrue,
        reason: '主渲染字串必須過 S1 保險絲；user 原樣、assistant 過濾',
      );
    });

    test('S1：SelectableText 主渲染點消費 displayContent', () {
      final f = src.indexOf('displayContent,');
      expect(f, greaterThan(0));
      // 主渲染點＝displayContent 出現處，往前找 SelectableText( 開頭
      final head = src.lastIndexOf('SelectableText(', f);
      final window = src.substring(head, f + 40);
      expect(window.contains('displayContent,'), isTrue,
          reason: '主文字渲染點必須吃 displayContent（病例 Q12 [自動重發]）');
    });

    test('S2：空白回覆不再整顆 shrink（Q16 病例鎖）', () {
      expect(src.contains('if (!isUser && cleanContent.isEmpty)'), isFalse,
          reason: '舊路徑「空內容直接 SizedBox.shrink」必須退役');
    });

    test('S1：函數本體在 chat_display_triad（非凍結檔）', () {
      final triad =
          File('lib/screens/desktop/widgets/chat_display_triad.dart')
              .readAsStringSync();
      expect(triad.contains('String replyDisplayText(String text)'), isTrue);
      // 保守正則：只剝已知內部詞、不誤傷 [0] / [x](url)
      expect(triad.contains('自動重發'), isTrue);
      expect(triad.contains('（這輪沒有產生文字回覆）'), isTrue);
    });

    test('S2：佔位文案存在', () {
      expect(src.contains('（這輪沒有產生文字回覆）'), isFalse,
          reason: '佔位文案住在純函數檔（單一真相源），panel 只引用');
    });
  });
}
