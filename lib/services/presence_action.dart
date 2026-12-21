// presence_action.dart
// [共視游標 Layer B · 小葵 2026-12-18] 合成事件帶 owner 身份——「你分得清是誰在動手」。
//
// 案卷（共視游標系統-立案卷-v0.1 Layer B 節，Blue 12-18 拍板）：
// 1. 事件 owner 標記：dispatchAgentPointer(pos, {owner, isSecondary})——事件層照舊走
//    GestureBinding.handlePointerEvent（PointerEvent 無法塞 metadata，owner 記在
//    PresenceStore＋操作帳本；不發明 PointerEvent 子類欺騙框架）。
// 2. 讓位規則：dispatch 前查「最近一次使用者實體 pointer 事件時刻」——經
//    GestureBinding.pointerRouter.registerGlobalRoute 記錄真實硬體事件
//    （kind==mouse 且非合成 pid 範圍）；距今 <300ms → await 延後（最多重試 3 次，
//    每次等 300ms，超過照做並回傳 delayed:true）。
// 3. 操作帳本：每筆 dispatch 落
//    <appSupport>/bridge_state/presence_action_ledger.jsonl
//    （{ts, owner, tool, x, y, ok, delayed}，IOSink append、失敗不擋主流程）。
//
// ⚠️ 讓位對策（案卷風險表）：「agent 永遠等不到」→ 讓位上限 3 次重試，
//    超過照做並在帳本記 delayed。帳本寫入 fail-open（絕不擋 MCP 工具回傳）。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:path_provider/path_provider.dart';

import 'presence_store.dart';

/// 合成 pointer pid 範圍（[P1 修正刀 2026-12-04] 慣例：動態唯一 id 落於此）。
/// 讓位偵測用「非合成 pid 範圍」反查真實硬體事件——Layer A/咽喉點已定案，
/// 本檔只讀不寫這條慣例。
const int kSyntheticPointerIdBase = 991000;
const int kSyntheticPointerIdSpan = 1000000;

/// 讓位規則參數（案卷：時距 <300ms 讓位；上限 3 次重試）。
const Duration kYieldWindow = Duration(milliseconds: 300);
const int kYieldMaxRetries = 3;

/// 一筆 dispatch 的回報。
class PresenceActionResult {
  const PresenceActionResult({
    required this.dispatched,
    required this.owner,
    required this.delayed,
    required this.yieldRetries,
  });

  /// 事件是否已派發（讓位上限後照做 → true）。
  final bool dispatched;

  /// 操作者（帳本/視覺用，非 PointerEvent metadata）。
  final String owner;

  /// 是否經讓位延後（含 3 次上限後照做）。
  final bool delayed;

  /// 讓位重試次數（0=直行）。
  final int yieldRetries;
}

/// Layer B 咽喉點：合成 pointer 事件帶 owner 身份派發（單一函數，防漏包）。
class PresenceAction {
  PresenceAction._();
  static final PresenceAction instance = PresenceAction._();

  /// 最近一次使用者實體 mouse 事件時刻（global route 記錄）。
  DateTime? _lastUserPointerAt;

  /// 測試注入：讓位等待的可等待物件（正式碼走 Future.delayed）。
  @visibleForTesting
  Future<void> Function(Duration)? yieldWaitOverride;

  /// 測試/正式兩用：時間源（與 presenceClock 同源）。
  DateTime Function() clock = presenceClock;

  /// 帳本檔根目錄（null = 尚未解析；測試注入 debugLedgerDirectory）。
  Directory? _ledgerDir;
  bool _ledgerDirResolved = false;
  IOSink? _ledgerSink;

  @visibleForTesting
  set debugLedgerDirectory(Directory? dir) {
    _ledgerSink?.flush().catchError((_) {});
    _ledgerSink = null;
    _ledgerDir = dir;
    _ledgerDirResolved = dir != null;
  }

  /// global route——由 app 啟動時掛上（addGlobalRoute 常駐，重複掛會 assert，
  /// 拆卸用 removeGlobalRoute；這裡用旗標防重複）。
  bool _routeRegistered = false;

  void registerUserPointerRoute() {
    if (_routeRegistered) return;
    _routeRegistered = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onGlobalPointerEvent);
  }

  /// 真實硬體 pointer 事件記錄：kind==mouse 且 pid 非合成範圍＝使用者實體滑鼠。
  void _onGlobalPointerEvent(PointerEvent event) {
    if (event.kind != PointerDeviceKind.mouse) return;
    if (_isSyntheticPointerId(event.pointer)) return;
    _lastUserPointerAt = clock();
  }

  /// 最近一次使用者實體 pointer 事件距今（null=從未記錄）。
  Duration? timeSinceUserPointer() {
    final t = _lastUserPointerAt;
    if (t == null) return null;
    return clock().difference(t);
  }

  /// 測試/除錯用：清 讓位記錄（不動帳本 sink、不卸 global route——
  /// route 常駐只記時間戳，_lastUserPointerAt 清空即等效於「沒有使用者事件」；
  /// 卸 route 反而會踩 addGlobalRoute/removeGlobalRoute 的 assert）。
  @visibleForTesting
  void resetForTest() {
    _lastUserPointerAt = null;
    yieldWaitOverride = null;
    clock = presenceClock;
  }

  static bool _isSyntheticPointerId(int pid) =>
      pid >= kSyntheticPointerIdBase &&
      pid < kSyntheticPointerIdBase + kSyntheticPointerIdSpan;

  /// Layer B 核心：讓位檢查（<300ms → 重試至上限）→ 帳本 → 派發。
  ///
  /// [emit] 事件層照舊走 handlePointerEvent（由呼叫端提供，owner 不進事件）。
  /// [owner] 記在帳本＋PresenceStore（視覺層狀態點/發光用）。
  Future<PresenceActionResult> dispatchAgentPointer(
    Offset pos, {
    String owner = '小葵',
    bool isSecondary = false,
    String tool = 'app_tap',
    required Future<void> Function() emit,
  }) async {
    // ① 讓位：使用者實體滑鼠 300ms 內有動 → 等 300ms 重試（上限 3 次）。
    var retries = 0;
    var delayed = false;
    while (timeSinceUserPointer() != null &&
        timeSinceUserPointer()! < kYieldWindow &&
        retries < kYieldMaxRetries) {
      delayed = true;
      retries++;
      await (yieldWaitOverride?.call(kYieldWindow) ??
          Future<void>.delayed(kYieldWindow));
    }
    // ② 停駐＋操作中視覺（beginAction=狀態點亮）。
    PresenceStore.instance.parkAgent(owner, pos.dx, pos.dy);
    PresenceStore.instance.beginAction(owner);
    // ③ 帳本（先記 ok:null 前置？不行——ok 由派發結果決定，派發後落筆）。
    var ok = true;
    var dispatchError = '';
    try {
      await emit();
    } catch (e) {
      ok = false;
      dispatchError = e.toString();
    }
    PresenceStore.instance.endAction(owner);
    // ④ 帳本 append（fail-open：寫失敗絕不擋 MCP 回傳）。
    try {
      await _appendLedger({
        'ts': clock().toIso8601String(),
        'owner': owner,
        'tool': tool,
        'x': pos.dx,
        'y': pos.dy,
        'ok': ok,
        'delayed': delayed,
        if (dispatchError.isNotEmpty) 'error': dispatchError,
      });
    } catch (_) {}
    return PresenceActionResult(
      dispatched: ok,
      owner: owner,
      delayed: delayed,
      yieldRetries: retries,
    );
  }

  /// 帳本檔路徑（`<appSupport>/bridge_state/presence_action_ledger.jsonl`）。
  /// 測試環境（無 path_provider plugin）fallback systemTemp（比照
  /// group_membership / task_session_store 同款慣例）。
  Future<Directory> _resolveLedgerDir() async {
    if (_ledgerDirResolved) return _ledgerDir!;
    try {
      final support = await getApplicationSupportDirectory();
      _ledgerDir = Directory('${support.path}/bridge_state');
    } catch (_) {
      _ledgerDir = Directory('${Directory.systemTemp.path}/bridge_app/bridge_state');
    }
    _ledgerDirResolved = true;
    return _ledgerDir!;
  }

  /// IOSink append（單例 sink 常駐；建檔失敗直接 throw 由呼叫端吞）。
  Future<IOSink> _ledgerSinkFor() async {
    if (_ledgerSink != null) return _ledgerSink!;
    final dir = await _resolveLedgerDir();
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final f = File('${dir.path}/presence_action_ledger.jsonl');
    _ledgerSink = f.openWrite(mode: FileMode.append);
    return _ledgerSink!;
  }

  Future<void> _appendLedger(Map<String, dynamic> entry) async {
    final sink = await _ledgerSinkFor();
    sink.writeln(jsonEncode(entry));
    await sink.flush();
  }

  /// 測試直讀帳本內容（正式碼禁用）。
  @visibleForTesting
  Future<List<Map<String, dynamic>>> debugReadLedger() async {
    final dir = await _resolveLedgerDir();
    final f = File('${dir.path}/presence_action_ledger.jsonl');
    if (!await f.exists()) return [];
    final lines = await f.readAsLines();
    return [
      for (final l in lines)
        if (l.trim().isNotEmpty)
          Map<String, dynamic>.from(jsonDecode(l) as Map),
    ];
  }
}
