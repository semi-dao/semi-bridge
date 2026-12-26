// Ticket: T3-三層樓梯
// SPEC: §6.2 出門連線三層樓梯：第1層同網直連（預設永遠優先）；第2層自開後門（能開就一鍵引導，開不了明講——寧紅字不假成功）；第3層自架中繼（選配）。

import 'package:flutter_test/flutter_test.dart';

// TODO(T3): Replace local draft API below with production implementation/import.
// Expected production API:
// ConnectionStrategyResult decideConnectionStrategy({
//   required bool sameNetworkReachable,
//   required bool layer2Openable,
//   required bool layer3Configured,
// });

enum ConnectionAction {
  direct('direct'),
  guideOpen('guide-open'),
  honestFail('honest-fail'),
  relay('relay');

  const ConnectionAction(this.id);

  final String id;
}

class ConnectionStrategyResult {
  const ConnectionStrategyResult({
    required this.action,
    required this.message,
  });

  final ConnectionAction action;
  final String message;
}

ConnectionStrategyResult decideConnectionStrategy({
  required bool sameNetworkReachable,
  required bool layer2Openable,
  required bool layer3Configured,
}) {
  if (sameNetworkReachable) {
    return const ConnectionStrategyResult(
      action: ConnectionAction.direct,
      message: '同網可達，使用第 1 層直連。',
    );
  }

  if (layer2Openable) {
    return const ConnectionStrategyResult(
      action: ConnectionAction.guideOpen,
      message: '同網不可達，第 2 層後門可開啟，進入一鍵引導。',
    );
  }

  if (layer3Configured) {
    return const ConnectionStrategyResult(
      action: ConnectionAction.relay,
      message: '同網不可達且第 2 層後門無法開啟，使用第 3 層中繼。',
    );
  }

  return const ConnectionStrategyResult(
    action: ConnectionAction.honestFail,
    message: '連線失敗：同網不可達、第 2 層後門無法開啟，且未設置第 3 層中繼。',
  );
}

void main() {
  test('T3: 同網可達時永遠優先 direct', () {
    final result = decideConnectionStrategy(
      sameNetworkReachable: true,
      layer2Openable: false,
      layer3Configured: false,
    );

    expect(result.action.id, 'direct');
  });

  test('T3: 同網不可達且第 2 層可開時 guide-open', () {
    final result = decideConnectionStrategy(
      sameNetworkReachable: false,
      layer2Openable: true,
      layer3Configured: false,
    );

    expect(result.action.id, 'guide-open');
  });

  test('T3: 三層皆不可用時 honest-fail 且文案誠實', () {
    final result = decideConnectionStrategy(
      sameNetworkReachable: false,
      layer2Openable: false,
      layer3Configured: false,
    );

    expect(result.action.id, 'honest-fail');
    expect(result.message, isNotEmpty);
    expect(result.message, isNot(contains('連線中')));
  });

  test('T3: 同網不可達、第 2 層開不了但第 3 層已設置時 relay', () {
    final result = decideConnectionStrategy(
      sameNetworkReachable: false,
      layer2Openable: false,
      layer3Configured: true,
    );

    expect(result.action.id, 'relay');
  });
}