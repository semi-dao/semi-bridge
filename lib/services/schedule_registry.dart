// H4 2026-10-08 — 排程登記處（Schedule Registry）
// [J1 Hermes 獨立化 2026-11-27] 真相源已搬進 App（AppScheduleStore）：
// loadAll/setJobEnabled 全走 App schedule_store.json；Hermes jobs.json
// 只在首次 bootstrap 當搬遷來源＋過渡期鏡射對象（可不存在）。
// 溫度分類（life/work）由名單比對：生活卡的關鍵字手工維護（機器猜不如人定）。
import 'package:flutter/foundation.dart' show visibleForTesting;
import '../models/schedule_card.dart';
import 'app_schedule_store.dart';

/// [SPEC §9.5] setJobEnabled 失敗（檔案不存在/id 找不到/JSON 壞）——
/// gateway handler 接住轉誠實 ok:false，不假成功。
class ScheduleRegistryException implements Exception {
  final String message;
  const ScheduleRegistryException(this.message);
  @override
  String toString() => message;
}

class ScheduleRegistry {
  ScheduleRegistry._();
  static final ScheduleRegistry instance = ScheduleRegistry._();

  /// [J1 2026-11-27] 真相源＝AppScheduleStore（App schedule_store.json）。
  /// jobsPath getter 保留（測試/顯示用途）指向 store 路徑；
  /// 舊 jobsPathOverride 指向的是 store 檔（fixture）。
  @visibleForTesting
  static String? jobsPathOverride;

  /// 權威 store 路徑（讀寫共用單一真相源）
  static String get jobsPath =>
      jobsPathOverride ??
      '<HOME>/Library/Application Support/<APP_SUPPORT_DIR>/schedule_store.json';

  /// [SPEC §9.5] 改單一 job 的 enabled（上線/下架）。
  ///
  /// 寫 App store（真相源，enabled+state 同變）＋ best-effort 鏡射回
  /// Hermes jobs.json（過渡期：Hermes scheduler 仍執行）。Hermes 不存在
  /// ＝鏡射靜默跳過，App 照常。
  /// 回傳新 enabled 值；id 不存在/store 異常時拋 ScheduleRegistryException。
  Future<bool> setJobEnabled(String id, bool enabled) async {
    try {
      final v = await AppScheduleStore.instance.setJobEnabled(id, enabled);
      // 快取立即作廢——面板不用等 5 分鐘 TTL（規格的滯後地雷）。
      _cacheAt = DateTime.fromMillisecondsSinceEpoch(0);
      return v;
    } on AppScheduleStoreException catch (e) {
      throw ScheduleRegistryException(e.message);
    } catch (e) {
      throw ScheduleRegistryException('setJobEnabled 失敗：$e');
    }
  }

  /// 生活／儀式卡名單（精確比對 job name 前綴）——Blue 的「有溫度」清單
  static const Map<String, String> _lifeCards = {
    '小葵每日安靜時刻': '一天的最後，留一段安靜給自己',
    'agent-quiet-time': '午前十一點，全農場輕聲細語',
    '樂樂的六個月之約——立石回顧': '半年前立下的石頭，回來看看',
    '小葵生日約定｜2027-02-05 首次討禮物': '生日前先聊天，禮物不急',
    '10/8 晚間體力帳關懷（一日份）': '今晚早點休息，體力帳結清就好',
    '策劃室_每日近況與創意更新': '每天收工前，說說今天的好',
    '以利沙_每日農場日記': '農場的一天，值得被寫下來',
  };

  List<ScheduleCard> _cache = [];
  DateTime _cacheAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 全部排程卡（enabled 優先、生活卡優先）。
  /// [J1 2026-11-27] 真相源＝AppScheduleStore.readJobs()（含首次 bootstrap
  /// 從 Hermes 搬入）。Hermes 不存在＝store 首建為空或沿用既有 store。
  Future<List<ScheduleCard>> loadAll({
    bool forceReload = false,
    bool includeDisabled = false,
  }) async {
    if (!forceReload &&
        DateTime.now().difference(_cacheAt).inMinutes < 5 &&
        _cache.isNotEmpty) {
      return _cache;
    }
    List<Map<String, dynamic>> jobs;
    try {
      jobs = await AppScheduleStore.instance.readJobs();
    } catch (_) {
      return _cache; // store 解析失敗＝沿用快取（誠實降級不炸面板）
    }
    try {
      final cards = <ScheduleCard>[];
      for (final j in jobs) {
        final m = j;
        // [SPEC §9.5 按鈕③地基 2026-11-24] 內部快取恆保留 disabled 卡
        // （帶 enabled 欄），回傳前才依 includeDisabled 過濾——
        // 面板顯示下架態的真相源在 cache，過濾只是投影视圖。
        final enabled = m['enabled'] as bool? ?? true;
        final name = (m['name'] as String? ?? '').trim();
        if (name.isEmpty) continue;
        final sched = m['schedule'];
        final raw = sched is Map
            ? (sched['expr'] as String? ??
                (sched['kind'] == 'interval'
                    ? (sched['display'] as String? ??
                        '每 ${sched['every'] ?? sched['minutes']} ${sched['unit'] ?? '分鐘'}')
                    : sched['kind'] == 'once'
                        ? 'once ${sched['run_at'] ?? sched['runAt'] ?? sched['display'] ?? ''}'
                        : sched.toString()))
            : (sched?.toString() ?? '');
        final life = _matchLife(name);
        // [SPEC §8.6 2026-11-12] 前次執行成敗——真相源=jobs.json（last_status/last_error）
        final status = m['last_status'] as String?;
        final lastOk = status == null || status == 'ok';
        final lastErr = lastOk ? null : (m['last_error'] as String?);
        final lastAt = m['last_run_at'] == null
            ? null
            : DateTime.tryParse(m['last_run_at'].toString());
        cards.add(ScheduleCard(
          id: m['id']?.toString() ?? name,
          name: name,
          rawSchedule: raw,
          humanSchedule: humanizeCron(raw, name),
          warmth: life != null ? ScheduleWarmth.life : ScheduleWarmth.work,
          warmLine: life,
          nextRun: estimateNext(raw),
          lastRunOk: lastOk,
          lastRunAt: lastAt,
          lastRunError: lastErr,
          enabled: enabled,
          // [Blue 12-29 行事曆卡] 類型推斷線索（store 原欄位直傳，不改寫入端）
          category: m['category']?.toString(),
          skills: [
            for (final s in (m['skills'] as List?) ?? const [])
              if (s is String) s,
          ],
          script: m['script']?.toString(),
        ));
      }
      // 生活卡先排（溫度優先），其餘照名稱
      cards.sort((a, b) {
        final w = (a.warmth == ScheduleWarmth.life ? 0 : 1)
            .compareTo(b.warmth == ScheduleWarmth.life ? 0 : 1);
        return w != 0 ? w : a.name.compareTo(b.name);
      });
      _cache = cards;
      _cacheAt = DateTime.now();
      return includeDisabled
          ? _cache
          : _cache.where((c) => c.enabled).toList();
    } catch (_) {
      return _cache;
    }
  }

  String? _matchLife(String name) {
    for (final e in _lifeCards.entries) {
      if (name.contains(e.key)) return e.value;
    }
    return null;
  }

  /// cron → 中文時間。只覆蓋這 28 jobs 用到的形態（誠實範圍，不假裝全解析器）
  static String humanizeCron(String raw, String name) {
    if (raw.startsWith('每 ')) return raw; // interval
    if (raw.startsWith('once')) {
      final t = raw.replaceFirst('once', '').trim();
      return '一次性 $t';
    }
    final parts = raw.split(RegExp(r'\s+'));
    if (parts.length != 5) return raw;
    final min = parts[0], hour = parts[1], dom = parts[2], mon = parts[3],
        dow = parts[4];
    final hm = '${hour.padLeft(2, '0')}:${min.padLeft(2, '0')}';
    String day;
    if (dom != '*' || mon != '*') {
      return '每月指定日 $hm';
    }
    day = switch (dow) {
      '*' => '每天',
      '0' => '每週日',
      '1' => '每週一',
      '2' => '每週二',
      '3' => '每週三',
      '4' => '每週四',
      '5' => '每週五',
      '6' => '每週六',
      _ => '每週 $dow',
    };
    return '$day $hm';
  }

  /// 粗估下次觸發（本地時區）。once=runAt；cron 只支援「每天/每週X」形態。
  static DateTime? estimateNext(String raw) {
    final now = DateTime.now();
    if (raw.startsWith('once')) {
      final t = DateTime.tryParse(raw.replaceFirst('once', '').trim());
      return (t != null && t.isAfter(now)) ? t : null;
    }
    final parts = raw.split(RegExp(r'\s+'));
    if (parts.length != 5) return null;
    final min = int.tryParse(parts[0]) ?? 0;
    final hour = int.tryParse(parts[1]) ?? 0;
    final dow = parts[4] == '*' ? null : int.tryParse(parts[4]);
    if (parts[2] != '*' || parts[3] != '*') return null;
    for (var i = 0; i < 8; i++) {
      final d = DateTime(now.year, now.month, now.day + i, hour, min);
      if (d.isAfter(now) && (dow == null || d.weekday % 7 == dow)) {
        return d;
      }
    }
    return null;
  }
}
