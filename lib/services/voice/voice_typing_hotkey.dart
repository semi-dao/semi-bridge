// [語音打字鈕分離 2026-12-21 Blue 拍板] 語音打字全域快速鍵服務
//
// 規格（Blue 原話）：
// - 錄音鈕（VoiceButton）只負責全雙工短按；長按聽寫手勢自三頁移除。
// - 發送鈕右邊一顆「語音打字」鈕，點擊設定一顆快速鍵（單鍵或含修飾鍵組合）。
// - 快速鍵為全域（hotkey_manager 0.2.3 HotKeyScope.system）：
//   按一次＝開始聽寫（STT partial 寫入當前對話輸入框）、再按一次＝停止。
//   文字停在輸入框，不自動送出。
// - 互斥：VoiceEngine 全雙工活躍時按熱鍵 → 不啟動，走全域通知提示。
//
// 架構（企圖最小侵入，不動 chat_controller 凍結區）：
// - 本服務是單例樞紐：持久化快速鍵（SharedPreferences key `voice_typing_hotkey`）、
//   向 hotkey_manager 註冊/除名、冷啟動自動重掛。
// - 頁面（desktop_chat_panel / canvas_chat_panel / chat_screen）在 initState
//   登記 start/stop/active 回調，dispose 除名；「最年輕登記的頁面」＝當前頁，
//   天然處理多頁共存。
// - 按鍵設定 UI（widgets/voice/voice_typing_button.dart 的彈窗）只呼叫
//   setHotkey() / clearHotkey()。
// - 全雙工啟動路徑（三頁 _toggleVoiceConversation）呼叫 yieldToFullDuplex()，
//   熱鍵聽寫無條件讓位，避免兩路 STT 搶麥。
//
// hotkey_manager 0.2.3 實據 API（pubspec ^0.2.3，實裝 0.2.3）：
//   HotKey({String? identifier, required KeyboardKey key,
//           List<HotKeyModifier>? modifiers, HotKeyScope scope = system})
//   HotKeyManager.instance.register(hk, {keyDownHandler: HotKeyHandler})  // Future<void>
//   typedef HotKeyHandler = void Function(HotKey hotKey)
//   修飾鍵是 HotKeyModifier 列舉（.control/.alt/.shift/.meta，非 LogicalKeyboardKey）。
//
// [測試接縫] registerOverride/unregisterOverride 比照 project_knowledge_sink
// _probeOverride 先例——widget test 環境無 plugin，用假回調即可走過註冊路徑。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 全域提示出口（main.dart 可掛全域通知；未掛時 fallback debugPrint）。
typedef VoiceTypingNotice = void Function(String message);

class VoiceTypingHotkey extends ChangeNotifier {
  VoiceTypingHotkey._();

  static final VoiceTypingHotkey instance = VoiceTypingHotkey._();

  static const prefsKey = 'voice_typing_hotkey';
  static const _hotkeyIdPrefix = 'bridge_voice_typing_';

  // ── 快速鍵狀態 ──
  LogicalKeyboardKey? _key;
  List<HotKeyModifier> _modifiers = const [];
  HotKey? _registered;

  // ── 頁面接縫（最後登記的頁面＝當前頁）──
  Future<void> Function()? _startFn;
  Future<void> Function()? _stopFn;
  bool Function()? _duplexActiveFn;

  /// 聽寫是否由熱鍵進行中（UI 指示燈用）
  bool _dictating = false;

  /// 全域通知出口（main.dart 掛全域通知服務；null 時僅 debugPrint）
  static VoiceTypingNotice? notice;

  /// [測試接縫] 假註冊／假除名（比照 _probeOverride 先例）
  @visibleForTesting
  static Future<bool> Function(HotKey)? registerOverride;
  @visibleForTesting
  static Future<bool> Function(HotKey)? unregisterOverride;

  bool get isSet => _key != null;
  bool get isDictating => _dictating;

  /// 目前快速鍵的可讀名稱，例：「F2」「⌥D」。未設定回傳 null。
  String? get label {
    final k = _key;
    if (k == null) return null;
    return '${modifierLabel(_modifiers)}${keyName(k)}';
  }

  /// 單個按鍵的可讀名稱（F1-F12、字母、數字、符號、編輯鍵全覆盖）。
  static String keyName(LogicalKeyboardKey k) {
    if (k == LogicalKeyboardKey.space) return 'Space';
    final n = k.debugName;
    if (n == null || n.isEmpty) return '?';
    if (n.startsWith('Numpad ')) return 'Num${n.substring(7)}';
    return n;
  }

  /// 修飾鍵符串（⌃⌥⇧⌘ 慣例順序）
  static String modifierLabel(List<HotKeyModifier> mods) {
    final sb = StringBuffer();
    if (mods.contains(HotKeyModifier.control)) sb.write('⌃');
    if (mods.contains(HotKeyModifier.alt)) sb.write('⌥');
    if (mods.contains(HotKeyModifier.shift)) sb.write('⇧');
    if (mods.contains(HotKeyModifier.meta)) sb.write('⌘');
    return sb.toString();
  }

  /// 把 KeyDownEvent 的修飾鍵狀態換算成 hotkey_manager 0.2.3 修飾鍵列舉。
  static List<HotKeyModifier> modifiersFromHardware(HardwareKeyboard kb) {
    final mods = <HotKeyModifier>[];
    bool held(LogicalKeyboardKey l) => kb.isLogicalKeyPressed(l);
    if (held(LogicalKeyboardKey.controlLeft) || held(LogicalKeyboardKey.controlRight)) {
      mods.add(HotKeyModifier.control);
    }
    if (held(LogicalKeyboardKey.altLeft) || held(LogicalKeyboardKey.altRight)) {
      mods.add(HotKeyModifier.alt);
    }
    if (held(LogicalKeyboardKey.shiftLeft) || held(LogicalKeyboardKey.shiftRight)) {
      mods.add(HotKeyModifier.shift);
    }
    if (held(LogicalKeyboardKey.metaLeft) || held(LogicalKeyboardKey.metaRight)) {
      mods.add(HotKeyModifier.meta);
    }
    return mods;
  }

  // ── 生命週期 ──

  /// 冷啟動重掛（main.dart 呼叫）。讀持久化快速鍵並重新註冊全域監聽。
  Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final keyId = prefs.getInt('${prefsKey}_key');
      if (keyId == null) return;
      _key = LogicalKeyboardKey.findKeyByKeyId(keyId);
      if (_key == null) {
        // [12-22 自愈] 幽靈設定（例：舊版誤收的 fn 鍵 183）＝清檔不殘留
        await prefs.remove('${prefsKey}_key');
        await prefs.remove('${prefsKey}_mods');
        debugPrint('[VoiceTyping] 偵測幽靈快速鍵 keyId=$keyId，已自動清除');
        return;
      }
      _modifiers = (prefs.getStringList('${prefsKey}_mods') ?? const [])
          .map(int.parse)
          .map(_modifierByOrdinal)
          .whereType<HotKeyModifier>()
          .toList();
      if (_key == null) return;
      await _register();
      notifyListeners();
      debugPrint('[VoiceTyping] 冷啟動重掛快速鍵 $label');
    } catch (e) {
      debugPrint('[VoiceTyping] restore 失敗（不擋啟動）: $e');
    }
  }

  /// 設定快速鍵＝存檔＋重新註冊全域。
  Future<void> setHotkey(LogicalKeyboardKey key, List<HotKeyModifier> modifiers) async {
    // 改鍵前若還在聽寫＝先停舊的，防舊鍵 release 事件遺失造成卡 dictating
    if (_dictating) await _stopDictation();
    await _unregisterCurrent();
    _key = key;
    _modifiers = modifiers;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('${prefsKey}_key', key.keyId);
    await prefs.setStringList('${prefsKey}_mods', modifiers.map((m) => '${m.index}').toList());
    final ok = await _register();
    notifyListeners();
    if (!ok) {
      _notify('快速鍵 $label 註冊失敗（可能已被其他程式佔用）');
    }
  }

  /// 清除快速鍵＝除名＋刪檔。
  Future<void> clearHotkey() async {
    if (_dictating) await _stopDictation(); // 同上，防卡 dictating
    await _unregisterCurrent();
    _key = null;
    _modifiers = const [];
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('${prefsKey}_key');
    await prefs.remove('${prefsKey}_mods');
    notifyListeners();
  }

  static const _modifierValues = HotKeyModifier.values;

  static HotKeyModifier? _modifierByOrdinal(int index) {
    if (index < 0 || index >= _modifierValues.length) return null;
    return _modifierValues[index];
  }

  // ── 熱鍵按下／放開（按住語意，比照 VoiceKey：按住＝開始辨識、放開＝停止出字）──
  // [Blue 12-22 拍板] 從 toggle 改 hold-to-talk——與自家 VoiceKey 聽打同款操作。

  /// 快速鍵按下＝開始聽寫（按住期間的 auto-repeat 重複觸發直接忽略，冪等）。
  @visibleForTesting
  Future<void> onHotkeyPressed() async {
    if (_dictating) return; // 按住重複事件／已在使用中——冪等不重啟
    // 互斥：全雙工語音對談活躍時不啟動聽寫
    if (_duplexActiveFn?.call() ?? false) {
      _notify('全雙工語音對話進行中，快速鍵聽寫暫不啟動');
      return;
    }
    final start = _startFn;
    if (start == null) return; // 沒有可接聽的頁面
    _dictating = true;
    notifyListeners();
    try {
      await start();
    } catch (e) {
      debugPrint('[VoiceTyping] start 失敗: $e');
      _dictating = false;
      notifyListeners();
    }
  }

  /// 快速鍵放開＝停止聽寫（辨識修正後的文字留在輸入框，不自動送出）。
  /// 沒在聽寫時放開＝冪等 no-op（例：全雙工互斥沒啟動成功，放開啥也不做）。
  @visibleForTesting
  Future<void> onHotkeyReleased() async {
    if (!_dictating) return;
    await _stopDictation();
  }

  Future<void> _stopDictation() async {
    _dictating = false;
    notifyListeners();
    final stop = _stopFn;
    if (stop == null) return;
    try {
      await stop();
    } catch (e) {
      debugPrint('[VoiceTyping] stop 失敗: $e');
    }
  }

  /// 全雙工啟動時呼叫——熱鍵聽寫無條件讓位（先停），避免兩路 STT 搶麥。
  void yieldToFullDuplex() {
    if (_dictating) {
      unawaited(_stopDictation());
    }
  }

  // ── 頁面接縫 ──

  /// 頁面 initState 登記三個回調：開始聽寫／停止聽寫／全雙工是否活躍。
  void bindPage({
    required Future<void> Function() start,
    required Future<void> Function() stop,
    required bool Function() duplexActive,
  }) {
    _startFn = start;
    _stopFn = stop;
    _duplexActiveFn = duplexActive;
  }

  /// 頁面 dispose 除名——只除自己（identity 比對，防誤除他頁）。
  void unbindPage({
    required Future<void> Function() start,
    required Future<void> Function() stop,
  }) {
    if (identical(_startFn, start)) _startFn = null;
    if (identical(_stopFn, stop)) _stopFn = null;
    if (_startFn == null && _stopFn == null) {
      _duplexActiveFn = null;
      if (_dictating) _dictating = false;
      notifyListeners();
    }
  }

  // ── hotkey_manager 0.2.3 註冊 ──

  Future<bool> _register() async {
    final key = _key;
    if (key == null) return false;
    final hk = HotKey(
      identifier:
          '$_hotkeyIdPrefix${key.keyId}', // identifier 固定＝重設同鍵不重複掛
      key: key,
      modifiers: _modifiers,
      scope: HotKeyScope.system,
    );
    try {
      final override = registerOverride;
      if (override != null) {
        final ok = await override(hk);
        if (ok) _registered = hk;
        return ok;
      }
      await HotKeyManager.instance.register(
        hk,
        keyDownHandler: (_) => unawaited(onHotkeyPressed()),
        // [Blue 12-22 拍板] 放開＝停止（hold-to-talk，比照 VoiceKey）
        keyUpHandler: (_) => unawaited(onHotkeyReleased()),
      );
      _registered = hk;
      return true;
    } catch (e) {
      debugPrint('[VoiceTyping] 註冊失敗: $e');
      return false;
    }
  }

  Future<void> _unregisterCurrent() async {
    final hk = _registered;
    _registered = null;
    if (hk == null) return;
    try {
      final override = unregisterOverride;
      if (override != null) {
        await override(hk);
      } else {
        await HotKeyManager.instance.unregister(hk);
      }
    } catch (e) {
      debugPrint('[VoiceTyping] 除名失敗: $e');
    }
  }

  void _notify(String msg) {
    final n = notice;
    if (n != null) {
      n(msg);
      return;
    }
    debugPrint('[VoiceTyping] $msg');
  }
}
