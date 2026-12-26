// probe_before_abort_test.dart
// [2026-12-26 斷線刀①] 探活前置（probe-before-abort）單測
//
// 借鑑：OpenCode 2.0 machine.rs:229-239——斷線徵兆先發低價 probe，探得通
// 不殺連線，探不通才重連。防「NAT 抖動誤殺健康連線」。
//
// 驗收面：
// ①gateway 對非 WS 請求回 426（/bridge）/ 404（其他路徑）＝活著——這是
//   desktop_bridge_local_gateway.dart:419-427 的實況，probe 必須認得。
// ②2xx/3xx 也算活著（未來 gateway 加 health route 不必改 client）。
// ③5xx／逾時／SocketException／連線被拒＝死（才准重連）。
// ④探得通 → keepConnection；探不通 → reconnect。決策是純函數。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/mobile/connection/probe_before_abort.dart';

void main() {
  group('classifyProbeHttpStatus', () {
    test('426 Upgrade Required（gateway /bridge 非 WS 實況）＝ alive', () {
      expect(classifyProbeHttpStatus(426), ProbeLiveness.alive);
    });

    test('404（gateway 非 /bridge 路徑實況）＝ alive', () {
      expect(classifyProbeHttpStatus(404), ProbeLiveness.alive);
    });

    test('200/204/302 ＝ alive', () {
      expect(classifyProbeHttpStatus(200), ProbeLiveness.alive);
      expect(classifyProbeHttpStatus(204), ProbeLiveness.alive);
      expect(classifyProbeHttpStatus(302), ProbeLiveness.alive);
    });

    test('401/403（gateway 活著但身分被擋）＝ alive（網路層通）', () {
      // probe 只回答「路通不通」；認證問題交給 hello 分支與錯誤分類，
      // 不可因 401 就砍掉一條其實網路層活著的連線再盲重連。
      expect(classifyProbeHttpStatus(401), ProbeLiveness.alive);
      expect(classifyProbeHttpStatus(403), ProbeLiveness.alive);
    });

    test('500/502/503/504 ＝ dead', () {
      for (final s in [500, 502, 503, 504]) {
        expect(classifyProbeHttpStatus(s), ProbeLiveness.dead,
            reason: 'status $s');
      }
    });
  });

  group('classifyProbeFailure', () {
    test('TimeoutException ＝ dead（類型 silent——連上但不回）', () {
      final r = classifyProbeFailure(Exception('x'), timedOut: true);
      expect(r.liveness, ProbeLiveness.dead);
      expect(r.kind, ProbeFailureKind.silent);
    });

    test('SocketException errno 51 Network unreachable ＝ dead/refused', () {
      final e = SocketException('Network is unreachable',
          osError: const OSError('Network is unreachable', 51), port: 8790);
      final r = classifyProbeFailure(e);
      expect(r.liveness, ProbeLiveness.dead);
      expect(r.kind, ProbeFailureKind.refused);
    });

    test('SocketException errno 61 Connection refused ＝ dead/refused', () {
      final e = SocketException('Connection refused',
          osError: const OSError('Connection refused', 61), port: 8790);
      final r = classifyProbeFailure(e);
      expect(r.liveness, ProbeLiveness.dead);
      expect(r.kind, ProbeFailureKind.refused);
    });

    test('SocketException errno 60 timed out ＝ dead/silent', () {
      final e = SocketException('Operation timed out',
          osError: const OSError('Operation timed out', 60), port: 8790);
      final r = classifyProbeFailure(e);
      expect(r.liveness, ProbeLiveness.dead);
      expect(r.kind, ProbeFailureKind.silent);
    });

    test('其他未知例外 ＝ dead/unknown（保守：探不準就當死，交重連驗證）', () {
      final r = classifyProbeFailure(StateError('weird'));
      expect(r.liveness, ProbeLiveness.dead);
      expect(r.kind, ProbeFailureKind.unknown);
    });
  });

  group('decideAfterProbe', () {
    test('探得通 → keepConnection（不殺健康連線）', () {
      expect(
        decideAfterProbe(const ProbeResult.alive(426)),
        ProbeDecision.keepConnection,
      );
      expect(
        decideAfterProbe(const ProbeResult.alive(404)),
        ProbeDecision.keepConnection,
      );
    });

    test('探不通 → reconnect（任何失敗類型）', () {
      for (final kind in ProbeFailureKind.values) {
        expect(
          decideAfterProbe(ProbeResult.dead(kind)),
          ProbeDecision.reconnect,
          reason: '$kind',
        );
      }
    });
  });
}
