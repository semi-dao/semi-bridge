// T2-3 拒絕鈕移植回歸鎖（Blue 令 2026-11-30）
// 病例：主對話面（DesktopChatPanel）把受管資料夾規則卡渲染成
// _SystemCardBubble（純展示 JSON、零按鈕）＝拒絕鈕在主對話面死路
// （00:01 實錘：卡片以原文渲染，使用者無從拍板）。
// 修法：互動卡 ManagedFolderRulePickerCard 移植進桌面面板——
// 拒絕鈕落史實訊息（#11 修法同款）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('桌面面板：受管規則卡走互動渲染器（不走 _SystemCardBubble）', () {
    final src = File('lib/screens/desktop/desktop_chat_panel.dart')
        .readAsStringSync();
    // 攔截塊：managedFolderRulePickerCardPrefix 從 _SystemCardBubble 名單移除
    // 攔截鏈主體：第一個 if（ends with _buildSystemCardBubble）不得含規則卡前綴
    final chainStart = src.indexOf('msg.content.startsWith(projectDoorCardPrefix)');
    final chainEnd = src.indexOf('return _buildSystemCardBubble(msg.content);', chainStart);
    final chain = src.substring(chainStart, chainEnd);
    expect(chain.contains('managedFolderRulePickerCardPrefix'), isFalse,
        reason: '規則卡不得再走純展示渲染（否則拒絕鈕消失）');
    expect(src.contains('_buildManagedFolderRuleBubble'), isTrue,
        reason: '必須有互動版渲染器');
    expect(src.contains('onReject'), isTrue, reason: '拒絕鈕必須接線');
  });

  test('拒絕事件落史實訊息（#11 修法：事件可見、不喚醒 loop）', () {
    final src = File('lib/screens/desktop/desktop_chat_panel.dart')
        .readAsStringSync();
    expect(src.contains('appendLocalSystemMessage'), isTrue,
        reason: '拒絕/套用都走 appendLocalSystemMessage 落對話史');
    expect(src.contains('選擇了「拒絕」'), isTrue,
        reason: '拒絕史實文字必須出現（agent 下輪讀對話史的訊號）');
    expect(src.contains('不要假設仍在進行中'), isTrue,
        reason: '拒絕史實必須明確告知 agent 以被拒絕為準');
  });
}
