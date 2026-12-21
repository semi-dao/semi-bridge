// app_schedule_store.dart
// [J1 Hermes 獨立化 2026-11-27] App 自有排程真相源
//
// Blue 令：「原則上我希望我們的 APP 能夠獨立執行，不需要其他系統」——
// 排程真相源從 ~/.hermes/cron/jobs.json 搬進 App（Application Support）。
//
// 設計（照大搬家同構）：
//   - schema 照 Hermes jobs.json 原樣（{"jobs":[...]}）——零翻譯成本，
//     last_status/last_run_at 等歷史欄位全保留
//   - 首次讀取時冪等 bootstrap：store 不存在 && Hermes jobs.json 存在
//     → 整包複製一次；之後 Hermes 只是「外部鏡射對象」不是依賴
//   - setJobEnabled 寫 App store（真相源）＋ best-effort 鏡射回 Hermes
//     jobs.json（過渡期：Hermes scheduler 仍是執行引擎 J1b，上下架要同步）
//   - Hermes 不存在＝全部功能照常（bootstrap 跳過、鏡射跳過）
//
// 誠實邊界：本 store 只管「定義＋狀態」；prompt 的實際執行
// （LLM 呼叫＋Discord 推送）仍由 Hermes scheduler 承擔——J1b 另案。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path_provider/path_provider.dart';

class AppScheduleStoreException implements Exception {
  final String message;
  const AppScheduleStoreException(this.message);
  @override
  String toString() => message;
}

class AppScheduleStore {
  AppScheduleStore._();
  static final AppScheduleStore instance = AppScheduleStore._();

  static String get _hermesJobsPath =>
      '${Platform.environment['HOME'] ?? ''}/.hermes/cron/jobs.json';
  static const String storeFileName = 'schedule_store.json';

  /// 測試注入（照 ScheduleRegistry.jobsPathOverride 模式）——
  /// store/hermes 都是活體檔，測試必指到 fixture，絕不碰真檔。
  @visibleForTesting
  static String? storePathOverride;
  @visibleForTesting
  static String? hermesPathOverride;

  String? _storePathCached;

  /// 測試用：清快取路徑（換 override 後重算）
  @visibleForTesting
  // ignore: unused_element
  void resetForTest() => _storePathCached = null;

  /// store 路徑（Application Support／bridge_app）
  Future<String> storePath() async {
    if (_storePathCached != null) return _storePathCached!;
    if (storePathOverride != null) {
      _storePathCached = storePathOverride!;
    } else {
      final dir = await getApplicationSupportDirectory();
      _storePathCached = '${dir.path}/$storeFileName';
    }
    return _storePathCached!;
  }

  /// Hermes jobs.json 路徑（bootstrap 來源＋鏡射對象；可不存在）
  String get hermesJobsPath => hermesPathOverride ?? _hermesJobsPath;

  /// store 是否存在（bootstrap 判斷用）
  Future<bool> storeExists() async =>
      File(await storePath()).existsSync();

  /// 讀取 jobs（store 不存在時先 bootstrap）。回傳原始 job Map 清單。
  /// 檔不存在（兩邊都沒有）＝空清單（全新安裝的正常態）。
  Future<List<Map<String, dynamic>>> readJobs() async {
    await ensureBootstrapped();
    final f = File(await storePath());
    if (!f.existsSync()) return const [];
    try {
      final decoded = jsonDecode(f.readAsStringSync());
      final jobs = decoded is Map
          ? (decoded['jobs'] as List? ?? [])
          : (decoded as List? ?? []);
      return jobs.whereType<Map<String, dynamic>>().toList();
    } catch (e) {
      throw AppScheduleStoreException('schedule_store.json 解析失敗：$e');
    }
  }

  /// 冪等 bootstrap：store 不存在 && Hermes 來源存在 → 整包複製一次。
  /// 回傳是否執行了複製。已存在／來源不存在＝false（不動）。
  Future<bool> ensureBootstrapped() async {
    final storeFile = File(await storePath());
    if (storeFile.existsSync()) return false;
    final src = File(hermesJobsPath);
    if (!src.existsSync()) return false;
    await storeFile.parent.create(recursive: true);
    // 原樣複製（schema 零翻譯）＋ 落款來源（人類可讀的 provenance）
    final content = jsonDecode(src.readAsStringSync());
    if (content is Map) {
      content['migrated_from'] = hermesJobsPath;
      content['migrated_at'] = DateTime.now().toIso8601String();
    }
    final tmp = File('${storeFile.path}.tmp-boot');
    tmp.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(content));
    tmp.renameSync(storeFile.path);
    return true;
  }

  /// 改單一 job 的 enabled（+state 對齊 Hermes pause/resume 語義）。
  /// 寫 App store（真相源，原子寫 temp→rename）＋ best-effort 鏡射回
  /// Hermes jobs.json（過渡期同步執行引擎；Hermes 不在=靜默跳過）。
  /// 回傳新 enabled；id 不存在拋例外（寧紅字不假成功）。
  Future<bool> setJobEnabled(String id, bool enabled) async {
    final path = await storePath();
    final f = File(path);
    if (!f.existsSync()) {
      throw AppScheduleStoreException('schedule_store.json 不存在：$path');
    }
    final decoded = jsonDecode(f.readAsStringSync());
    final jobs = decoded is Map
        ? (decoded['jobs'] as List? ?? [])
        : (decoded as List? ?? []);
    var found = false;
    for (final j in jobs) {
      if (j is Map && j['id']?.toString() == id) {
        j['enabled'] = enabled;
        // state 欄與 hermes pause/resume 對齊（enabled+state 同變）
        j['state'] = enabled ? 'scheduled' : 'paused';
        found = true;
        break;
      }
    }
    if (!found) {
      throw AppScheduleStoreException('job 不存在：$id');
    }
    _atomicWrite(f, decoded);
    // best-effort 鏡射（過渡期：Hermes scheduler 仍執行，上下架需同步）
    _mirrorToHermes(id, enabled);
    return enabled;
  }

  /// 原子寫：temp 寫入後 rename 覆蓋（照 Hermes jobs.py _save_jobs 精神）。
  void _atomicWrite(File f, Object data) {
    final tmp = File('${f.path}.tmp-toggle');
    tmp.writeAsStringSync(const JsonEncoder().convert(data));
    tmp.renameSync(f.path);
  }

  /// 鏡射 enabled/state 到 Hermes jobs.json（不存在／任何失敗＝靜默，
  /// Hermes 是可選同步對象不是依賴）。
  void _mirrorToHermes(String id, bool enabled) {
    try {
      final hf = File(hermesJobsPath);
      if (!hf.existsSync()) return;
      final decoded = jsonDecode(hf.readAsStringSync());
      final jobs = decoded is Map
          ? (decoded['jobs'] as List? ?? [])
          : (decoded as List? ?? []);
      for (final j in jobs) {
        if (j is Map && j['id']?.toString() == id) {
          j['enabled'] = enabled;
          j['state'] = enabled ? 'scheduled' : 'paused';
          break;
        }
      }
      _atomicWrite(hf, decoded);
    } catch (_) {
      // 鏡射失敗不影響真相源寫入（App store 已成功）
    }
  }
}
