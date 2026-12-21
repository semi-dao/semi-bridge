// API 額度面板防溢回歸鎖（Blue 抓包 2026-11-30：儀表板破錶 26px 黃黑條）
// 病例：_buildProviderRow 明細 Row 三塊硬排 → RenderFlex overflow 26px。
// 刀：Row→Wrap（依內容自動換行）；警示量編輯列尾端同款硬化。
import 'package:flutter_test/flutter_test.dart';
import 'dart:io';

void main() {
  group('API 額度面板防溢（破錶刀）', () {
    late String src;
    setUpAll(() {
      src = File('lib/widgets/api_usage_dashboard.dart').readAsStringSync();
    });

    test('Provider 明細列是 Wrap（彈性換行）且含三個 _miniStat', () {
      // 找 _buildProviderRow 的函數體
      final f = src.indexOf('Widget _buildProviderRow(');
      expect(f, greaterThan(0));
      final body = src.substring(f, src.indexOf('Widget _miniStat('));
      expect(body.contains('Wrap('), isTrue, reason: '明細列必須 Wrap');
      expect(body.contains('spacing: 8'), isTrue, reason: 'Wrap 間距');
      expect(body.contains('_miniStat(\'\${p.requestCount} 次\''), isTrue);
      expect(body.contains('↓ \${_formatTokens(p.inputTokens)}'), isTrue);
      expect(body.contains('↑ \${_formatTokens(p.outputTokens)}'), isTrue);
    });

    test('警示量編輯列尾端是 Wrap 且無 Spacer 硬排', () {
      final f = src.indexOf('Widget _buildWarningThresholdEditor(');
      expect(f, greaterThan(0));
      final body = src.substring(f, src.indexOf('_applyThreshold(String')); // 函數體範圍
      expect(body.contains('const Spacer('), isFalse, reason: '編輯列不得 Spacer 硬排');
      expect(body.contains('Wrap('), isTrue, reason: '尾端必須彈性包裹');
    });
  });
}
