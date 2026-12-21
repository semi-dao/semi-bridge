// routine_executor.dart
// [訓練→開光真執行 刀1-3 2026-11-26] 回放器的「手」抽象層——開光通道橋接。
//
// 偵察藍本（/tmp/decision_recon/report.md 案二）：「全是接開光，不是發明的新
// ——工程量在橋接不在研究」。回放器不再直接摸 MethodChannel，而是對照開光
// 語義工具箱：
//   eo_open_app  → openApp（三段式：偵測運行中→需要才啟動→等視窗定位）
//   T1 原生語意  → pressElement（ax.press：app+role+title 直接按下，零座標）
//   T2 語意重定位→ findElement（ax.findElement 現拍 frame——僵座標降為最後備援）
//   T3 即借即還  → clickAt（裸座標點擊，經 gate 狀態機；用時誠實標示「借了焦點」）
//   eo_type_bg   → typeText（text 欄注入——schema 已在，回放接完半截接線）
//   eo_verify    → captureApp（pixel diff 指紋源：視窗截圖位元組）
//
// 抽成抽象類別的兩個理由：
//   1. 測試可注入 Fake（每步重定位/驗證失敗即停/shadow dry-run 都要 mock）
//   2. 未來 Windows 後端（UIA）同接口餵實作，回放器零改動（跨平台分層約束同款）

import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:bridge_app/services/computer_use/computer_use_service.dart';

/// 回放器的行動界面——語義對齊開光工具箱（見檔頭對照表）。
abstract class RoutineExecutor {
  /// 三段式開 App（eo_open_app 語義）：回傳 (ok, wasRunning)。
  /// 實作含視窗定位（activate + AXRaise）。
  Future<({bool ok, bool wasRunning})> openApp(String app);

  /// T1：AX 語意直擊（ax.press）——零座標，App 沒在前後也能按。
  Future<bool> pressElement(String app, String role, String title);

  /// T2：AX 現拍重定位（ax.findElement）——回傳元素當前中心座標（找不到 null）。
  Future<({double x, double y})?> findElement(String app, String role, String title);

  /// T3：座標點擊（經 TakeoverGate；即借即還語義——用時上層須誠實標示）。
  Future<bool> clickAt(double x, double y);

  /// 打字注入（eo_type_bg 語義——text 欄直注，不逐鍵重放）。
  Future<bool> typeText(String text);

  /// 控制鍵重放（Enter/Tab/Esc/方向鍵等——字元鍵走 typeText）。
  Future<bool> key(int keyCode);

  /// 視窗位元組指紋（pixel diff 驗證源；拍不到回 null＝不可驗證，非失敗）。
  Future<List<int>?> captureApp(String app);

  /// 圍欄：開（gate arm＋activate，Esc 急停由 Swift 狀態機保障）。
  Future<bool> openGate(String taskId);

  /// 圍欄：關。
  Future<void> closeGate();
}

/// 原生實作——全部橋接既有官方通道，零新发明。
class NativeRoutineExecutor implements RoutineExecutor {
  NativeRoutineExecutor();

  static const MethodChannel _routineCh =
      MethodChannel('bridge.system_routine.macos.v1');
  static const MethodChannel _captureCh =
      MethodChannel('bridge.screen_capture.macos.v1');
  final _cu = ComputerUseService.instance;

  @override
  Future<({bool ok, bool wasRunning})> openApp(String app) async {
    try {
      final r = await _routineCh
          .invokeMethod('app.open', {'app': app}) as Map;
      return (
        ok: r['ok'] == true,
        wasRunning: r['wasRunning'] == true,
      );
    } on PlatformException catch (e) {
      debugPrint('[RoutineExec] app.open 失敗: ${e.message}');
      return (ok: false, wasRunning: false);
    }
  }

  @override
  Future<bool> pressElement(String app, String role, String title) async {
    try {
      final r = await _routineCh.invokeMethod('ax.press',
          {'app': app, 'role': role, 'title': title}) as Map;
      return r['ok'] == true;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<({double x, double y})?> findElement(
      String app, String role, String title) async {
    try {
      final r = await _routineCh.invokeMethod('ax.findElement',
          {'app': app, 'role': role, 'title': title}) as Map;
      final x = (r['x'] as num?)?.toDouble();
      final y = (r['y'] as num?)?.toDouble();
      if (x == null || y == null) return null;
      return (x: x, y: y);
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<bool> clickAt(double x, double y) => _cu.click(x, y);

  @override
  Future<bool> typeText(String text) => _cu.typeText(text);

  @override
  Future<bool> key(int keyCode) => _cu.key(keyCode);

  @override
  Future<List<int>?> captureApp(String app) async {
    try {
      final r = await _captureCh
          .invokeMethod<Map>('captureWindow', {'appId': app})
          .timeout(const Duration(seconds: 4));
      final path = r?['screenshotPath'] as String?;
      if (path == null || path.isEmpty) return null;
      final f = File(path);
      if (!await f.exists()) return null;
      final bytes = await f.readAsBytes();
      await f.delete(); // 讀完即刪（同 onScreenCapture 慣例）
      return bytes;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> openGate(String taskId) async {
    final id = await _cu.arm(taskId);
    if (id == null) return false;
    return await _cu.activate();
  }

  @override
  Future<void> closeGate() => _cu.disarm();
}
