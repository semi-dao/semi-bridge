import 'package:flutter/foundation.dart';

/// [小葵 2026-12-21 復活失敗根治·刀2] 「餵錯檔/載入即死」失敗分類器。
///
/// 事故實錄：runtime-state.json 的 modelFilePath/activeModelName 被目錄掃描
/// first-wins 誤指到同目錄的 mmproj-f16.gguf（990MB 視覺投影副檔），
/// llama-server 秒死 → BrainRevivalService 每次都對同一個汙染路徑重試同一個
/// 確定性失敗（「復活失敗——冷卻 10 分鐘」無限LOOP）。
///
/// 本檔是純邏輯（零 IO）， Swift 側（MainFlutterWindow.swift 刀1 自癒）為根治
/// 點；Dart 側復活鏈以此分類器決定「糾正路徑→重試一次」還是維持原行為。
class LocalModelFailureClassifier {
  /// 從 startServer 回傳的 state map 判定是否「餵錯檔/載入即死」：
  ///  條件 A（必要）：serverHealthy != true
  ///  AND（其一）：
  ///    B1 modelFilePath / expectedModelFilePath 指向 mmproj 副檔；
  ///    B2 activeModelName 含 mmproj（state 汙染的另一形態）；
  ///    B3 detail/healthDetail/testResult.error 含「啟動後立即結束」等載入即死
  ///       話術（llama-server 對純投影檔的秒死描述）。
  static bool isWrongModelFileFailure(Map<String, Object?> state) {
    if (state['serverHealthy'] == true) return false;
    final mmprojReferred = _pointsAtMmproj(state['modelFilePath']) ||
        _pointsAtMmproj(state['expectedModelFilePath']) ||
        _pointsAtMmproj(state['activeModelName']);
    if (mmprojReferred) return true;
    final detailParts = <String>[
      ...switch (state['testResult']) {
        final Map<Object?, Object?> t => [t['error']?.toString() ?? ''],
        _ => const <String>[],
      },
      state['detail']?.toString() ?? '',
      state['healthDetail']?.toString() ?? '',
    ];
    final detail = detailParts.join(' ');
    final deathPatterns = [
      '啟動後立即結束',
      '啟動後立即退出',
      'require a vision projector',
      '模型檔遺失',
    ];
    return deathPatterns.any((p) => detail.contains(p));
  }

  /// 從 state map 組「糾正後啟動 payload」：modelFilePath 換正體路徑。
  /// 正體路徑由呼叫端注入（解析失敗傳 null → 回傳 null＝無從糾正，誠實放棄）。
  static Map<String, Object?>? correctedStartPayload({
    required Map<String, Object?> state,
    required String? canonicalModelFilePath,
  }) {
    if (canonicalModelFilePath == null) return null;
    if (_pointsAtMmproj(canonicalModelFilePath)) {
      return null; // 防呆：正體不能又是 mmproj
    }
    final modelId = state['modelId'] as String?;
    return {
      if (modelId != null) 'modelId': modelId, // ignore: use_null_aware_elements
      'modelFilePath': canonicalModelFilePath,
    };
  }

  static bool _pointsAtMmproj(Object? value) {
    if (value is! String) return false;
    final name = value.split('/').last.toLowerCase();
    return name.contains('mmproj');
  }

  @visibleForTesting
  static bool exposeMmprojTest() => _pointsAtMmproj('MMPROJ-f16.gguf');
}
