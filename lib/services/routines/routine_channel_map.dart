// routine_channel_map.dart
// [訓練→開光真執行 刀1 2026-11-26] 招式通道地圖——「探路制」的本體。
//
// Blue 拍板①：安裝招式時（或首次錄製完成時）用開光通道預掃目標 App 結構，
// 每個元素標好 T1/T2/T3 備援階梯——地圖跟招式一起存（version:1 JSON 加欄，
// 舊招式載入時自動由事件序列推導出骨架地圖，向後相容）。
//
// 通道階梯（對齊開光口徑）：
//   T1 = AX 語意直擊（ax.press：app+role+title 零座標，真背景）
//   T2 = 語意重定位（ax.findElement 現拍新座標再點，真背景）
//   T3 = 錄製時的僵座標裸點（T3 使用＝即借即還——用時誠實標示「借了焦點」）
//
// 過期偵測：App 改版 → 回放時 T1/T2 都摸不到 → 標 stale + 自動重探
// （probe 重掃）；連續重試三次仍失敗 → 誠實失敗上報（不硬走）。

import 'package:flutter/foundation.dart';
import 'package:bridge_app/services/routines/routine_executor.dart';
import 'package:bridge_app/services/routines/system_routine_recorder.dart';

/// 通道階梯等級
enum ChannelTier { t1, t2, t3 }

/// 地圖上一個元素（app+role+title 為鍵）的通道檔案
class ChannelEntry {
  final String app;
  final String role;
  final String title;

  /// 上次探路時驗證「可用」的最高階梯（null=尚未探路/探過全滅）
  ChannelTier? bestTier;

  /// 探到过哪些階梯（過期偵測後可能縮短）
  final Set<ChannelTier> availableTiers = {};

  /// 過期標記：回放中 T1/T2 相繼失效時竖起（App 改版嫌疑）
  bool stale = false;

  /// 重探計數（連續失敗重探三次仍敗 = 誠實失敗）
  int reprobeCount = 0;

  ChannelEntry({
    required this.app,
    required this.role,
    required this.title,
    this.bestTier,
  });

  static String keyFor(String app, String role, String title) =>
      '$app|$role|$title';

  String get key => keyFor(app, role, title);

  Map<String, dynamic> toJson() => {
        'app': app, 'role': role, 'title': title,
        'bestTier': bestTier?.name,
        'tiers': availableTiers.map((t) => t.name).toList(),
        'stale': stale,
      };

  factory ChannelEntry.fromJson(Map<dynamic, dynamic> m) {
    final e = ChannelEntry(
      app: (m['app'] as String?) ?? '',
      role: (m['role'] as String?) ?? '',
      title: (m['title'] as String?) ?? '',
      bestTier: ChannelTier.values.firstWhere(
        (t) => t.name == m['bestTier'],
        orElse: () => ChannelTier.t3, // 不明一律最保守
      ) as ChannelTier?,
    );
    // bestTier 欄位缺失/null → 尚未探路，不預設 t3
    if (m['bestTier'] == null) e.bestTier = null;
    for (final t in (m['tiers'] as List? ?? [])) {
      final tier = ChannelTier.values
          .firstWhere((x) => x.name == t, orElse: () => ChannelTier.t3);
      e.availableTiers.add(tier);
    }
    e.stale = (m['stale'] as bool?) ?? false;
    return e;
  }
}

/// 招式随行通道地圖——跟招式一起存進 routine JSON 的 'channelMap' 欄
class RoutineChannelMap {
  /// 掃描時間（null = 尚未探路，只有骨架）
  DateTime? scannedAt;

  final Map<String, ChannelEntry> entries;

  RoutineChannelMap({this.scannedAt, Map<String, ChannelEntry>? entries})
      : entries = entries ?? {};

  ChannelEntry entryFor(SystemRoutineEvent e) => entries.putIfAbsent(
        ChannelEntry.keyFor(e.app, e.role, e.title),
        () => ChannelEntry(app: e.app, role: e.role, title: e.title),
      );

  /// 從事件序列推導骨架地圖（舊招式載入／錄製完成即刻可得，零探路成本）
  ///
  /// 骨架階段只按 schema 分「理論可用階梯」：
  ///   有 role+title → 宣稱 T1+T2；有座標 → T3。實際可用性由 probe 驗證。
  factory RoutineChannelMap.buildFromEvents(List<SystemRoutineEvent> events) {
    final map = RoutineChannelMap();
    for (final e in events) {
      final entry = map.entryFor(e);
      if (e.role.isNotEmpty && e.title.isNotEmpty) {
        entry.availableTiers.addAll({ChannelTier.t1, ChannelTier.t2});
        entry.bestTier ??= ChannelTier.t1;
      }
      if (e.x != null && e.y != null) {
        entry.availableTiers.add(ChannelTier.t3);
        entry.bestTier ??= ChannelTier.t3;
      }
    }
    return map;
  }

  /// 探路：用開光通道實掃每個元素當前可用性（裝入/首錄/過期重探時呼叫）。
  ///
  /// T2（findElement 現拍）當探路針——不觸發任何動作、純觀察；
  /// 找得到的元素至少 T2（有 role+title 則 T1 理論同在）。
  Future<void> probe(RoutineExecutor exec) async {
    for (final entry in entries.values) {
      if (entry.role.isEmpty || entry.title.isEmpty) continue;
      final found = await exec.findElement(entry.app, entry.role, entry.title);
      if (found != null) {
        entry.availableTiers.addAll({ChannelTier.t1, ChannelTier.t2});
        entry.bestTier = ChannelTier.t1;
        entry.stale = false;
      } else {
        // 語意通道失效——只剩僵座標備援（T3），且標過期嫌疑
        entry.availableTiers.remove(ChannelTier.t1);
        entry.availableTiers.remove(ChannelTier.t2);
        if (entry.availableTiers.isEmpty) entry.bestTier = null;
      }
    }
    scannedAt = DateTime.now();
    final staleCount = entries.values.where((e) => e.stale).length;
    if (staleCount > 0) {
      debugPrint('[ChannelMap] 探路完成：$staleCount 個元素語意通道失效（App 改版嫌疑）');
    }
  }

  /// 回放某步時依地圖選通道（由高到低）。回傳 null = 地圖無此步資訊，
  /// 回放器自行退化處理。
  ChannelTier? preferredTierFor(SystemRoutineEvent e) {
    final entry = entries[ChannelEntry.keyFor(e.app, e.role, e.title)];
    if (entry == null) {
      // 地圖未收錄（骨架沒建到）——按 schema 直覺
      if (e.role.isNotEmpty && e.title.isNotEmpty) return ChannelTier.t1;
      if (e.x != null && e.y != null) return ChannelTier.t3;
      return null;
    }
    if (entry.availableTiers.contains(ChannelTier.t1)) return ChannelTier.t1;
    if (entry.availableTiers.contains(ChannelTier.t2)) return ChannelTier.t2;
    if (entry.availableTiers.contains(ChannelTier.t3)) return ChannelTier.t3;
    return null;
  }

  /// 過期偵測：某步 T1/T2 相繼落空時呼叫——豎 stale 標 + 計數。
  /// 回傳是否還准重探（重探滿三次 = false，回放器據此誠實失敗）。
  bool markStaleAndMayReprobe(SystemRoutineEvent e, {int maxReprobe = 3}) {
    final entry = entryFor(e);
    entry.stale = true;
    entry.availableTiers.remove(ChannelTier.t1);
    entry.availableTiers.remove(ChannelTier.t2);
    entry.reprobeCount++;
    if (entry.reprobeCount >= maxReprobe) {
      debugPrint('[ChannelMap] 「${entry.app}/${entry.title}」重探 '
          '${entry.reprobeCount} 次仍失效——誠實失敗上報');
      return false;
    }
    debugPrint('[ChannelMap] 「${entry.app}/${entry.title}」對不上 → '
        '標記過期，自動重探（第 ${entry.reprobeCount} 次）');
    return true;
  }

  Map<String, dynamic> toJson() => {
        'scannedAt': scannedAt?.toIso8601String(),
        'entries': entries.values.map((e) => e.toJson()).toList(),
      };

  factory RoutineChannelMap.fromJson(Map<dynamic, dynamic> m) {
    final map = RoutineChannelMap(
      scannedAt: DateTime.tryParse((m['scannedAt'] as String?) ?? ''),
    );
    for (final raw in (m['entries'] as List? ?? [])) {
      final e = ChannelEntry.fromJson(raw as Map<dynamic, dynamic>);
      map.entries[e.key] = e;
    }
    return map;
  }
}
