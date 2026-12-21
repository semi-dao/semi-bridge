// 右側插槽預覽欄回歸鎖（Blue 令 2026-11-30）
import 'package:flutter_test/flutter_test.dart';
import 'dart:io';

void main() {
  group('SlotPreviewPanel 接線鎖', () {
    final panel = File('lib/widgets/slot_preview_panel.dart').readAsStringSync();
    final host = File('lib/screens/bridge_desktop_screen.dart').readAsStringSync();

    test('三態齊備：collapsed / normal / maximized', () {
      expect(panel.contains('SlotPreviewState.collapsed'), isTrue);
      expect(panel.contains('SlotPreviewState.normal'), isTrue);
      expect(panel.contains('SlotPreviewState.maximized'), isTrue);
    });

    test('收最小是貼右欄（rail），預設 420，滿版 Expanded flex', () {
      expect(panel.contains('_railWidth'), isTrue);
      expect(panel.contains('_normalWidth = 420'), isTrue);
      expect(panel.contains('Expanded(flex: 3'), isTrue);
    });

    test('通道生命週期：欄開＝SlotWebBridge attach；欄關＝detach', () {
      expect(panel.contains('SlotWebBridge.instance.attach'), isTrue);
      expect(panel.contains('SlotWebBridge.instance.detach'), isTrue);
    });

    test('走資產站 http:// 通道（file:// 只是 fallback）', () {
      expect(panel.contains('SlotAssetServer.instance.attach'), isTrue);
      expect(panel.contains("SlotAssetServer.instance.detach"), isTrue);
    });

    test('主對話頁並排接線：Row + Expanded(chat) + panel + TopBar 開關', () {
      expect(host.contains('SlotPreviewPanel('), isTrue);
      expect(host.contains('_slotPreviewOpen'), isTrue);
      expect(host.contains('插槽預覽欄'), isTrue);
    });
  });
}
