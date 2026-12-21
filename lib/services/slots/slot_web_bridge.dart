// slot_web_bridge.dart
// Tier1 WebView 插槽軟通道橋（插槽行為化 v2，Blue 拍板 2026-11-26②：
// 「WebView 軟通道可接受，但產出必照 App 規檔入向量庫」）。
//
// 偵察實錾（/tmp/decision_recon/report.md §1.5-2）：插槽是人的 UI，
// 插槽作者沒義務實裝 postMessage 橋——嚴肅雙向往要等 C7/插槽 SDK 生態。
// 本橋是誠實軟通道，兩步：
//   ①注入：window.dispatchEvent(CustomEvent('slot_instruction', detail))
//     ——有實裝監聽的插槽會接到指令；沒實裝的静默忽略（不假裝成功）
//   ②回讀：document.body.innerText——插槽沒協定也拿得到渲染文字，
//     結果「完全知道」（Blue 鐵則①：背景可操作、結果完全知道）
//
// 綁定生命週期：SlotRunnerScreen 開著＝通道在；關掉＝通道亡。
// 未綁定時 dispatch 如實拋（slot_invoke 工具轉成誠實失敗訊息，
// 不導航、不搶焦點、不假裝執行成功）。

import 'dart:convert' show jsonEncode;

import 'package:flutter/foundation.dart';

import 'slot_registry.dart';

/// JS 執行器抽象——SlotRunnerScreen 用 InAppWebViewController 實裝，
/// 測試用假執行器注入（本檔零 flutter_inappwebview 依賴）。
typedef SlotJsEvaluator = Future<String?> Function(String javaScript);

/// 截圖器抽象（[畫圖本能 Phase 1.2 2026-11-27]）——SlotRunnerScreen 用
/// InAppWebViewController.takeScreenshot 實裝。回傳 PNG bytes；
/// 不支援/失敗回 null（呼叫端 fail-open，不假裝截到圖）。
typedef SlotScreenshotter = Future<Uint8List?> Function();

class SlotWebBridge {
  SlotWebBridge._();
  static final SlotWebBridge instance = SlotWebBridge._();

  final Map<String, SlotJsEvaluator> _channels = {};

  /// 截圖通道（與 _channels 同生命週期：Runner 開＝在，關＝亡）
  final Map<String, SlotScreenshotter> _screens = {};

  /// SlotRunnerScreen 上線時綁定（onWebViewCreated）
  ///
  /// [screenshotter] 選填——畫圖本能需要插槽畫面快照（渲染結果掛回
  /// 對話泡泡預覽）；未綁定時 captureScreenshot 如實回 null。
  void attach(String slotId, SlotJsEvaluator evaluator,
      {SlotScreenshotter? screenshotter}) {
    _channels[slotId] = evaluator;
    if (screenshotter != null) {
      _screens[slotId] = screenshotter;
    }
  }

  /// SlotRunnerScreen dispose 時除綁
  void detach(String slotId) {
    _channels.remove(slotId);
    _screens.remove(slotId);
  }

  /// 插槽畫面快照（PNG bytes）。未綁定/WebView 不支援/失敗 → null，
  /// 不擲不假裝（插槽渲染失敗 fallback 由呼叫端走「寧降級不假成功」）。
  Future<Uint8List?> captureScreenshot(String slotId) async {
    final shoot = _screens[slotId];
    if (shoot == null) return null;
    try {
      return await shoot();
    } catch (e) {
      debugPrint('[SlotWebBridge] 插槽快照失敗（fail-open）: $e');
      return null;
    }
  }

  /// 插槽目前有沒有開著的 WebView 通道
  bool isAttached(String slotId) => _channels.containsKey(slotId);

  /// 目前綁定中的插槽 id（測試/診斷用）
  List<String> get attachedSlotIds => List.unmodifiable(_channels.keys);

  /// 軟通道派工：注入指令 → 等待渲染 → 回讀頁面文字。
  ///
  /// 回傳頁面文字（可能為空字串＝頁面無文字，呼叫端如實呈現）。
  /// 未綁定 → throw StateError（誠實：插槽沒開著就是沒開著）。
  Future<String> dispatch({
    required SlotRecord slot,
    required String instruction,
    @visibleForTesting Duration readBackDelay = const Duration(milliseconds: 800),
  }) async {
    final evalJs = _channels[slot.id];
    if (evalJs == null) {
      throw StateError('插槽「${slot.userLabel}」目前沒有開啟的 WebView——'
          '軟通道需要 Slot Runner 開著（插槽管理頁按「運行」）。');
    }
    // ① 注入指令（jsonEncode 產生合法 JS 字串字面量，免自行跳脫）
    try {
      await evalJs(
        "window.dispatchEvent(new CustomEvent('slot_instruction',"
        "{detail: ${jsonEncode(instruction)}}));"
        // [注入加強 2026-11-30 通道刀續作] CustomEvent 是「有實裝監聽的插槽」
        // 才接得到；mermview 等一般 SPA 沒有監聽 → 靜默忽略（實錾：小橋送
        // 圖碼被當空氣）。加強為通用 DOM 注入：找到常見編輯器元素
        // （textarea/#editor/[contenteditable]/CodeMirror/monaco），
        // 直接設值＋dispatch input event（Vue/React 單向綁定需要事件才會
        // 重新渲染）。找不到編輯元素＝只發 CustomEvent（原行為），不假裝。
        "var __t=document.querySelector('textarea,#editor,[contenteditable=\"true\"]');"
        "if(!__t){var cm=document.querySelector('.CodeMirror');"
        "if(cm&&cm.CodeMirror){__t=cm.CodeMirror;}}"
        "if(__t){"
        "try{"
        "if(__t.CodeMirror){__t.setValue(${jsonEncode(instruction)});}"
        "else{__t.value=${jsonEncode(instruction)};"
        "__t.dispatchEvent(new Event('input',{bubbles:true}));"
        "__t.dispatchEvent(new Event('change',{bubbles:true}));}"
        "}catch(e){}}",
      );
    } catch (e) {
      debugPrint('[SlotWebBridge] 指令注入失敗（繼續回讀現狀）: $e');
    }
    // ② 等插槽渲染後回讀
    await Future.delayed(readBackDelay);
    try {
      final text = await evalJs(
        "document.body ? document.body.innerText : ''",
      );
      return (text ?? '').toString();
    } catch (e) {
      throw StateError('插槽「${slot.userLabel}」回讀失敗：$e');
    }
  }

}
