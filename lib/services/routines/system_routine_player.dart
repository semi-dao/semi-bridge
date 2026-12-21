// system_routine_player.dart
// [刀 5 延伸 SR.4 2026-09-09] 全電腦示範重播——agent 的手。
// [訓練→開光真執行 刀1-3 2026-11-26] 換腦接開光——Blue 拍板三件落地：
//   ①探路制：招式随行通道地圖（routine_channel_map）決定每步走 T1/T2/T3，
//     開場先 eo_open_app 三段式開 App＋視窗定位（錄的 app 名終於被用上），
//     座標/元素對不上 → 標過期 + 自動重探（三次上限後誠實失敗）。
//   ②每步語意重定位（ax.findElement 現拍——錄製座標降為 T3 最後備援）、
//     每步後像素驗證（開光安全鐵則第一條：驗證失敗即重定位一次，仍無變化
//     =誠實停機不硬走）、key 事件 text 欄接 typeText（半截接線接完）。
//   ③白黑名單閘門（routine_app_policy：錄過的 App 自動白、終端機/密碼管理器
//     硬黑）、T3 使用誠實標示「此步借了焦點」、shadow 對帳（dry-run 產新計畫
//     vs 舊座標序列，出差異報告——不直接切換）。
//
// 安全：重播前必經 computer_use gate.arm（既有真人接管狀態機——Esc 隨時殺）

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:bridge_app/services/routines/routine_app_policy.dart';
import 'package:bridge_app/services/routines/routine_channel_map.dart';
import 'package:bridge_app/services/routines/routine_executor.dart';
import 'package:bridge_app/services/routines/system_routine_recorder.dart';

/// 重播結果——played/skipped 沿用舊契約（呼叫端零改），新增欄位誠實加報。
class RoutineReplayReport {
  final int played;
  final int skipped;

  /// 借用焦點（T3 裸座標）的步數——回報須帶「此步借了焦點」
  final int t3Borrowed;

  /// 是否提前停機（驗證失敗即停 / 黑名單攔截 / 開 App 失敗）
  final bool stoppedEarly;
  final String? stopReason;

  /// 逐事件通道軌跡摘要（T1/T2/T3/跳過/失敗）——shadow 與經驗記憶用
  final List<String> trace;

  const RoutineReplayReport({
    required this.played,
    required this.skipped,
    this.t3Borrowed = 0,
    this.stoppedEarly = false,
    this.stopReason,
    this.trace = const [],
  });

  String get summary {
    final parts = ['$played 步執行、$skipped 步跳過'];
    if (t3Borrowed > 0) parts.add('其中 $t3Borrowed 步借了焦點（T3）');
    if (stoppedEarly) parts.add('提前停機：$stopReason');
    return parts.join('，');
  }
}

/// 單步行動計畫（dry-run / shadow 對帳的單位）
class PlannedStep {
  final int seq;
  final String kind; // open | click | type | key | scroll | skip
  final String tier; // t1 | t2 | t3 | coord(舊) | -
  final String app;
  final String detail;

  const PlannedStep({
    required this.seq,
    required this.kind,
    required this.tier,
    required this.app,
    this.detail = '',
  });

  Map<String, dynamic> toJson() =>
      {'seq': seq, 'kind': kind, 'tier': tier, 'app': app, 'detail': detail};
}

class SystemRoutinePlayer {
  SystemRoutinePlayer._();
  static final SystemRoutinePlayer instance = SystemRoutinePlayer._();

  // 控制鍵語意備忘：Enter/Tab/Esc/方向鍵等在舊錄裡是 keyCode 事件原樣重放；
  // 字元打字則由 Swift 端重組為 text 欄走 typeText（見 _replayStep key 分支）。

  /// 每步最多嘗試輪次（含重探重試）——三次定律：重探滿即誠實失敗
  static const _maxStepAttempts = 3;

  /// 單步重播。回傳 (執行了, 用了T3, 語意通道全滅)
  /// ——第三旗標 true 時上層才觸發過期重探邏輯。
  Future<({bool done, bool t3, bool semanticDead})> _replayStep(
    SystemRoutineEvent e,
    RoutineChannelMap map,
    RoutineExecutor exec,
  ) async {
    final semantic = e.role.isNotEmpty && e.title.isNotEmpty && e.app.isNotEmpty;

    if (e.action == 'click') {
      // 依地圖偏好排序語意嘗試（T1 直擊 → T2 現拍重定位）
      final preferred = map.preferredTierFor(e);
      final order = preferred == ChannelTier.t2 ? [false, true] : [true, false];
      for (final tryPressFirst in order) {
        if (!semantic) break;
        if (tryPressFirst) {
          if (await exec.pressElement(e.app, e.role, e.title)) {
            return (done: true, t3: false, semanticDead: false);
          }
        } else {
          final found = await exec.findElement(e.app, e.role, e.title);
          if (found != null && await exec.clickAt(found.x, found.y)) {
            return (done: true, t3: false, semanticDead: false);
          }
        }
      }
      // 語意全滅（或根本無語意欄位）→ T3 僵座標最後備援（借焦點，誠實報）
      if (e.x != null && e.y != null) {
        final ok = await exec.clickAt(e.x!, e.y!);
        // [過期偵測] 有語意欄位卻淪落到 T3 = 語意通道與畫面對不上——
        // 立即標 stale（App 改版嫌疑），通知走 debugPrint＋trace
        if (ok && semantic) {
          map.entryFor(e).stale = true;
          debugPrint('[ChannelMap] 「${e.app}/${e.title}」語意失效降 T3——'
              '已標記過期，下次裝入時重探');
        }
        return (done: ok, t3: true, semanticDead: semantic && !ok);
      }
      return (done: false, t3: false, semanticDead: semantic);
    }

    if (e.action == 'key') {
      // [刀2] 半截接線接完：text 欄（schema 已在、回放從未讀）優先 typeText
      if ((e.text ?? '').isNotEmpty) {
        final ok = await exec.typeText(e.text!);
        return (done: ok, t3: false, semanticDead: false);
      }
      if (e.keyCode != null) {
        final ok = await exec.key(e.keyCode!);
        return (done: ok, t3: false, semanticDead: false);
      }
      return (done: false, t3: false, semanticDead: false);
    }

    // scroll 語意化（eo_scroll_bg to_text）未接——列殘項，舊行為=跳過
    return (done: false, t3: false, semanticDead: false);
  }

  /// 像素驗證（開光鐵則第一條）：動作前後指紋比對。
  /// 回傳 true=畫面有變化(通過)；null=拍不到（不可驗證，非失敗）；false=無變化。
  Future<bool?> _verifyChange(RoutineExecutor exec, String app,
      List<int>? before) async {
    if (before == null) return null;
    final after = await exec.captureApp(app);
    if (after == null) return null;
    if (after.length != before.length) return true;
    // 快速指紋：長度高相等時採樣比對（全等=靜幺嫌疑）
    var same = true;
    for (var i = 0; i < after.length && same; i += 1021) {
      if (after[i] != before[i]) same = false;
    }
    return !same;
  }

  /// 重播一組事件（帶步間延遲——模擬真人節奏）
  ///
  /// [channelMap] 招式随行通道地圖（null=自動由事件推導骨架）。
  /// [exec] 行動注入器（測試注入 Fake；null=原生開光橋接）。
  Future<RoutineReplayReport> replay(
    List<SystemRoutineEvent> events, {
    RoutineChannelMap? channelMap,
    RoutineExecutor? exec,
    Duration stepDelay = const Duration(milliseconds: 600),
  }) async {
    final executor = exec ?? NativeRoutineExecutor();
    final map = channelMap ?? RoutineChannelMap.buildFromEvents(events);

    // [刀3] 白黑名單閘門：黑名單 App 一票否決，整場不動手
    final verdict = RoutineAppPolicy.verdictFor(events);
    if (!verdict.allowed) {
      debugPrint('[SystemRoutine] 回放拒執行：${verdict.reason}');
      return RoutineReplayReport(
        played: 0,
        skipped: events.length,
        stoppedEarly: true,
        stopReason: verdict.reason,
        trace: const [],
      );
    }

    var played = 0;
    var skipped = 0;
    var t3 = 0;
    final trace = <String>[];

    // 安全圍欄：arm gate（Esc 急停 + 真人接管由既有狀態機保障）
    if (!await executor.openGate(
        'routine-replay-${DateTime.now().millisecondsSinceEpoch}')) {
      debugPrint('[SystemRoutine] 重播被拒——gate arm/activate 失敗');
      return RoutineReplayReport(
          played: 0, skipped: events.length,
          stoppedEarly: true, stopReason: 'gate 圍欄未能武裝');
    }

    try {
      // ── [刀1] 開場：eo_open_app 三段式（錄的 app 名終於被用上）──
      final targetApp =
          events.map((e) => e.app).firstWhere((a) => a.isNotEmpty, orElse: () => '');
      if (targetApp.isNotEmpty) {
        final opened = await executor.openApp(targetApp);
        trace.add('open:$targetApp'
            '${opened.wasRunning ? "(已在場)" : "(新啟動)"}');
        if (!opened.ok) {
          debugPrint('[SystemRoutine] 開場開 App 失敗：$targetApp——誠實停機');
          return RoutineReplayReport(
              played: 0, skipped: events.length, stoppedEarly: true,
              stopReason: '開 App「$targetApp」失敗——整場未動手',
              trace: trace);
        }
      }

      // 首次使招若地圖未探路（骨架態）——裝入制補掃：現在探一次
      if (map.scannedAt == null) await map.probe(executor);

      List<int>? before;
      for (final e in events) {
        // 遮罩事件絕不重播（密碼框——隱私鐵則）
        if (e.masked) {
          skipped++;
          trace.add('#${e.seq} skip(masked)');
          continue;
        }
        await Future<void>.delayed(stepDelay);

        // 驗證基準：動作前拍（click 步才有像素語意）
        before = await executor.captureApp(e.app.isNotEmpty ? e.app : targetApp);

        // 失敗即停前給三次定律：重探重試上限 _maxStepAttempts 輪
        var done = false;
        var usedT3 = false;
        for (var attempt = 1; attempt <= _maxStepAttempts && !done; attempt++) {
          final r = await _replayStep(e, map, executor);
          done = r.done;
          usedT3 = r.t3;
          if (!done && r.semanticDead) {
            // [刀1] 過期偵測：座標/元素對不上 → 標記 + 自動重探（通知在 trace）
            final mayReprobe =
                map.markStaleAndMayReprobe(e, maxReprobe: _maxStepAttempts);
            trace.add('#${e.seq} stale-reprobe($attempt)');
            if (mayReprobe) {
              await map.probe(executor);
              await Future<void>.delayed(const Duration(milliseconds: 300));
            } else {
              break; // 不上報就重試三次後誠實失敗
            }
          } else if (!done) {
            break; // 非語意類失敗（無通道可用）——不空轉
          }
        }

        if (!done) {
          skipped++; // 本步失敗
          trace.add('#${e.seq} FAIL(${e.action})');
          debugPrint('[SystemRoutine] 步 #${e.seq} ${e.story} 失敗——即停不硬走');
          return RoutineReplayReport(
            played: played,
            skipped: skipped + events.length - events.indexOf(e) - 1,
            t3Borrowed: t3,
            stoppedEarly: true,
            stopReason: '步 #${e.seq}「${e.story}」失敗即停',
            trace: trace,
          );
        }

        played++;
        if (usedT3) {
          t3++;
          trace.add('#${e.seq} ${e.action}:T3(借了焦點)');
        } else {
          trace.add('#${e.seq} ${e.action}:T1/T2');
        }

        // [刀2] 每步後像素驗證：無變化=重定位一次重試，仍無變化=誠實停機
        if (e.action == 'click') {
          final changed = await _verifyChange(
              executor, e.app.isNotEmpty ? e.app : targetApp, before);
          if (changed == false) {
            trace.add('#${e.seq} verify(no-change) → 重定位重試');
            final retry = await _replayStep(e, map, executor);
            final changed2 = await _verifyChange(
                executor, e.app.isNotEmpty ? e.app : targetApp, before);
            if (!retry.done || changed2 == false) {
              return RoutineReplayReport(
                played: played,
                skipped: skipped + events.length - events.indexOf(e) - 1,
                t3Borrowed: t3,
                stoppedEarly: true,
                stopReason: '步 #${e.seq}「${e.story}」畫面無變化——'
                    '驗證失敗即停不硬走',
                trace: trace,
              );
            }
            trace.add('#${e.seq} verify(retry ok)');
          }
        }
      }
    } finally {
      await executor.closeGate();
    }
    debugPrint('[SystemRoutine] 重播完成：$played 步執行、$skipped 步跳過'
        '${t3 > 0 ? '、$t3 步借了焦點' : ''}');
    return RoutineReplayReport(
        played: played, skipped: skipped, t3Borrowed: t3, trace: trace);
  }

  /// 純計畫（不執行）——新回放器對每步的意圖：開場+通道選擇。
  /// dry-run 與 shadow 對帳共用。
  List<PlannedStep> planReplay(
    List<SystemRoutineEvent> events, {
    RoutineChannelMap? channelMap,
  }) {
    final map = channelMap ?? RoutineChannelMap.buildFromEvents(events);
    final steps = <PlannedStep>[];
    final targetApp =
        events.map((e) => e.app).firstWhere((a) => a.isNotEmpty, orElse: () => '');
    if (targetApp.isNotEmpty) {
      steps.add(PlannedStep(
          seq: -1, kind: 'open', tier: '-', app: targetApp,
          detail: 'eo_open_app 三段式＋視窗定位'));
    }
    for (final e in events) {
      if (e.masked) {
        steps.add(PlannedStep(
            seq: e.seq, kind: 'skip', tier: '-', app: e.app,
            detail: 'masked 隱私跳過'));
        continue;
      }
      switch (e.action) {
        case 'click':
          final semantic =
              e.role.isNotEmpty && e.title.isNotEmpty && e.app.isNotEmpty;
          final tier = !semantic
              ? 't3'
              : (map.preferredTierFor(e) ?? ChannelTier.t1).name;
          steps.add(PlannedStep(
              seq: e.seq, kind: 'click', tier: tier, app: e.app,
              detail: semantic ? '${e.role}/${e.title}' : '僅座標'));
        case 'key':
          final viaText = (e.text ?? '').isNotEmpty;
          steps.add(PlannedStep(
              seq: e.seq, kind: viaText ? 'type' : 'key',
              tier: viaText ? 'type_bg' : 'keycode', app: e.app,
              detail: viaText ? e.text! : 'keyCode=${e.keyCode}'));
        case 'scroll':
          steps.add(PlannedStep(
              seq: e.seq, kind: 'scroll', tier: 'residual', app: e.app,
              detail: '語意滾動未接（殘項）'));
        default:
          steps.add(PlannedStep(
              seq: e.seq, kind: 'skip', tier: '-', app: e.app,
              detail: '未知動作'));
      }
    }
    return steps;
  }

  /// [刀3] shadow 對帳：新回放器 dry-run 計畫 vs 舊回放行為（座標序列）。
  ///
  /// 不直接切換、不動電腦——出差異報告等小葵驗（Blue 拍板③）。
  Map<String, dynamic> shadowCompare(
    List<SystemRoutineEvent> events, {
    RoutineChannelMap? channelMap,
  }) {
    final newPlan = planReplay(events, channelMap: channelMap);
    // 舊回放行為＝無腦座標/keycode 序列（舊版 _replayStep 的等價描述）
    final diffs = <Map<String, dynamic>>[];
    for (final step in newPlan) {
      if (step.kind == 'skip') continue;
      // 舊計畫：click=錄製座標、key=keycode（無開場、無驗證、無重定位）
      final legacyRoute =
          step.kind == 'click' ? 'coord(錄製座標直點)' : '${step.kind} 直執行';
      final newRoute = switch (step.kind) {
        'open' => 'eo_open_app 前置',
        'click' => '${step.tier} 語意優先',
        'type' => 'eo_type_bg text 注入',
        'scroll' => '未實裝(舊=跳過，同)',
        _ => step.kind,
      };
      final changed = switch (step.kind) {
        'open' => true, // 舊回放從不開 App——行為漂移點
        'click' => step.tier != 't3', // T3 且僅座標=舊新同路
        'type' => true, // 舊版從不讀 text 欄
        'scroll' => false,
        _ => false,
      };
      if (changed) {
        diffs.add({
          'seq': step.seq,
          'app': step.app,
          'legacy': legacyRoute,
          'new': newRoute,
          'detail': step.detail,
        });
      }
    }
    return {
      'verdict': diffs.isEmpty ? 'identical' : 'diverged',
      'totalSteps': newPlan.length,
      'divergedSteps': diffs.length,
      'note': 'shadow 模式不動電腦——新舊並行比對後才切正（Blue 拍板③）',
      'diffs': diffs,
    };
  }
}
