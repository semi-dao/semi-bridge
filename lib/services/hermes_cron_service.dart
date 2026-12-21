// [SPEC §9.5 按鈕③地基 2026-11-24] Hermes cron 觸發服務 — taskRunNow 的通道。
//
// 調查結論（當日實測）：Hermes CLI 有手動觸發命令 `hermes cron run <job_id>`
// （hermes_cli/cron.py `_job_action('run')` → cron/jobs.py trigger_job L1428：
// 把 next_run_at 改成現在，scheduler 下个 tick 執行；若 scheduler 同進程跑
// 則可能直接 executed）。本機 hermes 二進位：
//   ~/.hermes/hermes-agent/venv/bin/hermes（已驗證存在）
// 觸發失敗（無二進位/exit code 非零/逾時）一律誠實回 ok:false——不假成功。
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

class HermesCronService {
  HermesCronService._();
  static final HermesCronService instance = HermesCronService._();

  /// hermes 二進位候選（依序試）：venv 路徑 → PATH 裡的 hermes。
  static List<String> get _candidates {
    final home = Platform.environment['HOME'] ?? '';
    return [
      if (home.isNotEmpty) '$home/.hermes/hermes-agent/venv/bin/hermes',
      'hermes', // PATH fallback（which hermes 找得到就用）
    ];
  }

  /// 測試注入：假 hermes 腳本路徑（避免測試真觸發排程任務）——
  /// 測試用 shell script 記錄參數＋控制 exit code。null=用真候選清單。
  @visibleForTesting
  static String? executableOverride;

  /// 找可執行的 hermes 二進位；找不到回 null（呼叫端誠實失敗）。
  String? resolveExecutable() {
    if (executableOverride != null) {
      return File(executableOverride!).existsSync()
          ? executableOverride
          : null;
    }
    for (final c in _candidates) {
      // PATH 裡的 'hermes'（無斜線）交給 Process.run 自己解析——
      // 先用 which 驗證存在，避免對不存在命令盲目 spawn。
      if (!c.contains('/')) {
        final which = Process.runSync('which', [c]);
        if (which.exitCode == 0 &&
            (which.stdout as String).trim().isNotEmpty) {
          return c;
        }
        continue;
      }
      if (File(c).existsSync()) return c;
    }
    return null;
  }

  /// 立即執行一次：`hermes cron run <jobId>`。
  ///
  /// 成功（exit 0）回 started=true（語義：排入下个 tick 執行，非同步跑）。
  /// 任何失敗（找不到 hermes／非零 exit／逾時）拋 HermesCronException，
  /// gateway handler 接住轉 ok:false——寧紅字不假成功。
  Future<bool> runJobNow(String jobId) async {
    final bin = resolveExecutable();
    if (bin == null) {
      throw const HermesCronException('找不到 hermes 執行檔（cron 觸發通道不存在）');
    }
    // jobId 來自 jobs.json 內容（十六进制 id），仍做字元白名單防注入——
    // Process.run 非 shell 執行已擋 shell 注入，這層是防意外垃圾。
    if (!RegExp(r'^[\w\-.]+$').hasMatch(jobId)) {
      throw HermesCronException('非法 job id：$jobId');
    }
    final result = await Process.run(bin, ['cron', 'run', jobId])
        .timeout(const Duration(seconds: 30), onTimeout: () {
      throw const HermesCronException('hermes cron run 逾時（30s）');
    });
    if (result.exitCode != 0) {
      final stderr = (result.stderr as String?)?.trim() ?? '';
      throw HermesCronException(
          'hermes cron run 失敗（exit ${result.exitCode}）${stderr.isEmpty ? '' : '：$stderr'}');
    }
    return true;
  }
}

class HermesCronException implements Exception {
  final String message;
  const HermesCronException(this.message);
  @override
  String toString() => message;
}
