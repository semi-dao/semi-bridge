// [小葵 2026-12-21 復活失敗根治·刀1/刀2] state 汙染糾正＋復活失敗分類回歸鎖。
// 事故實錄：runtime-state.json 的 activeModelName/modelFilePath 被目錄掃描
// first-wins 誤指到 models/gemma-4-e4b-q4/mmproj-f16.gguf（990MB 視覺投影副檔），
// 啟動/復活都餵錯檔 → llama-server 秒死 →「復活失敗」確定性重演。
// Swift 端純函數鏡像另見 macos/RunnerTests/MmprojModelSelectionTests.swift。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/local_model_failure_classifier.dart';
import 'package:bridge_app/services/local_model_runtime_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pollutedPath =
      '/Users/x/Library/Application Support/Bridge/LocalRuntime/models/gemma-4-e4b-q4/mmproj-f16.gguf';
  const canonicalPath =
      '/Users/x/Library/Application Support/Bridge/LocalRuntime/models/gemma-4-e4b-q4/Gemma-4-E4B-Uncensored-HauhauCS-Aggressive-Q4_K_M.gguf';

  group('刀1 state 汙染糾正（Dart 側欄位面）', () {
    test('① mmproj 路徑汙染 → 判定餵錯檔＋糾正 payload 指向正體', () {
      final state = BridgeLocalRuntimeState(
        phase: BridgeLocalRuntimePhase.running,
        title: 'Gemma-4-E4B-Uncensored-HauhauCS-Aggressive-Q4_K_M',
        detail: '本地模型 server 已啟動：http://127.0.0.1:18789。',
        primaryCommand: BridgeLocalRuntimeCommand.stopServer,
        primaryActionLabel: '停止本地 server',
        primaryActionEnabled: true,
        modelFilePath: pollutedPath,
        expectedModelFilePath: pollutedPath,
        activeModelName: 'mmproj-f16',
        modelId: 'gemma-4-e4b-q4',
        serverUrl: 'http://127.0.0.1:18789',
        serverHealthy: false,
      );
      // 分類：serverHealthy=false ＋路徑指向 mmproj → 餵錯檔
      expect(
          LocalModelFailureClassifier.isWrongModelFileFailure(
              state.stateToMap()),
          isTrue);
      // 糾正 payload 帶正體路徑
      final payload = LocalModelFailureClassifier.correctedStartPayload(
          state: state.stateToMap(), canonicalModelFilePath: canonicalPath);
      expect(payload, isNotNull);
      expect(payload!['modelFilePath'], canonicalPath);
      expect(payload['modelId'], 'gemma-4-e4b-q4');
    });

    test('② 正常路徑 → 不誤判、不干預', () {
      final state = BridgeLocalRuntimeState(
        phase: BridgeLocalRuntimePhase.running,
        title: 'Gemma-4-E4B',
        detail: '本地模型 server 已在運行。',
        primaryCommand: BridgeLocalRuntimeCommand.stopServer,
        primaryActionLabel: '停止本地 server',
        primaryActionEnabled: true,
        modelFilePath: canonicalPath,
        activeModelName: 'gemma-4-e4b-q4',
        modelId: 'gemma-4-e4b-q4',
        serverHealthy: false, // 假設因記憶體壓力死——非餵錯檔類型
        healthDetail: '健康檢查失敗：SocketException',
      );
      expect(
          LocalModelFailureClassifier.isWrongModelFileFailure(
              state.stateToMap()),
          isFalse);
    });

    test('③ 正體不存在 → 糾正放棄（null），由啟動鏈誠實報錯不假 running', () {
      final state = BridgeLocalRuntimeState(
        phase: BridgeLocalRuntimePhase.running,
        title: 'Gemma-4-E4B',
        detail: '本地模型 server 已啟動：http://127.0.0.1:18789。',
        primaryCommand: BridgeLocalRuntimeCommand.stopServer,
        primaryActionLabel: '停止本地 server',
        primaryActionEnabled: true,
        modelFilePath: pollutedPath,
        activeModelName: 'mmproj-f16',
        modelId: 'gemma-4-e4b-q4',
        serverHealthy: false,
      );
      expect(
          LocalModelFailureClassifier.correctedStartPayload(
              state: state.stateToMap(), canonicalModelFilePath: null),
          isNull);
      // 防呆：「正體」又是 mmproj → 同樣拒絕
      expect(
          LocalModelFailureClassifier.correctedStartPayload(
              state: state.stateToMap(), canonicalModelFilePath: pollutedPath),
          isNull);
    });

    test('③b 大小寫變體（MMPROJ-*）同樣判定副檔', () {
      expect(LocalModelFailureClassifier.exposeMmprojTest(), isTrue);
    });
  });

  group('刀2 復活失敗分類（fake seam）', () {
    test('載入即死話術（server 啟動後立即結束）→ 餵錯檔判定', () {
      final state = BridgeLocalRuntimeState(
        phase: BridgeLocalRuntimePhase.running,
        title: 'Gemma-4-E4B',
        detail: '本地模型 server 已啟動，但尚未通過健康檢查。',
        primaryCommand: BridgeLocalRuntimeCommand.stopServer,
        primaryActionLabel: '停止本地 server',
        primaryActionEnabled: true,
        modelFilePath: canonicalPath, // 路徑乾淨，只有秒死話術
        modelId: 'gemma-4-e4b-q4',
        serverHealthy: false,
      );
      // testResult.error 路徑（state 檔 testResult.testDebug 欄位面）
      final map = {...state.stateToMap()};
      map['testResult'] = {'error': 'server 啟動後立即結束', 'passed': false};
      expect(LocalModelFailureClassifier.isWrongModelFileFailure(map), isTrue);
    });

    test('健康 server 永不判定餵錯檔（serverHealthy=true 短路）', () {
      final map = <String, Object?>{
        'modelFilePath': pollutedPath,
        'activeModelName': 'mmproj-f16',
        'serverHealthy': true,
      };
      expect(LocalModelFailureClassifier.isWrongModelFileFailure(map), isFalse);
    });
  });
}
