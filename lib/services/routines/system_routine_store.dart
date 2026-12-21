// system_routine_store.dart
// [刀 5 延伸 P2.3 2026-09-09] routine 存檔持久化——命名、列表、載入。
//
// routine 檔＝平台中立 JSON（設計稿 §2 跨平台約束）：
//   { version, id, name, recordedAt, events: [...] }
// 存 SharedPreferences（輕量；量大時升級檔案系統）。

import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/routines/system_routine_recorder.dart';
import 'package:bridge_app/services/routines/routine_channel_map.dart';

class SavedRoutine {
  final String id;
  final String name;
  final DateTime recordedAt;
  final List<SystemRoutineEvent> events;

  /// [刀1 2026-11-26] 招式随行通道地圖（探路制——跟招式一起存）。
  /// 舊招式載入時為 null，回放器自動退化為事件推導骨架。
  final RoutineChannelMap? channelMap;

  const SavedRoutine({
    required this.id,
    required this.name,
    required this.recordedAt,
    required this.events,
    this.channelMap,
  });

  int get stepCount => events.length;
  List<String> get story => events.map((e) => e.story).toList();

  Map<String, dynamic> toMap() => {
        'version': 1,
        'id': id,
        'name': name,
        'recordedAt': recordedAt.toIso8601String(),
        'events': events.map((e) => e.toMap()).toList(),
        // 通道地圖跟招式一起存（Blue 拍板①）
        if (channelMap != null) 'channelMap': channelMap!.toJson(),
      };

  factory SavedRoutine.fromMap(Map<dynamic, dynamic> m) {
    final events = (m['events'] as List? ?? [])
        .map((raw) =>
            SystemRoutineEvent.fromMap(raw as Map<dynamic, dynamic>, 0))
        .toList();
    // 重編 seq（載入後 seq 連續）
    final reSeq = <SystemRoutineEvent>[];
    for (var i = 0; i < events.length; i++) {
      final e = events[i];
      reSeq.add(SystemRoutineEvent(
        seq: i, t: e.t, action: e.action, app: e.app,
        window: e.window, role: e.role, title: e.title,
        value: e.value, masked: e.masked, x: e.x, y: e.y,
        keyCode: e.keyCode, mods: e.mods,
        text: e.text, maskedLength: e.maskedLength, // [刀2] 打字文字不遺失
      ));
    }
    final rawMap = m['channelMap'];
    return SavedRoutine(
      id: (m['id'] as String?) ?? '',
      name: (m['name'] as String?) ?? '未命名',
      recordedAt: DateTime.tryParse((m['recordedAt'] as String?) ?? '') ??
          DateTime.now(),
      events: reSeq,
      channelMap:
          rawMap is Map ? RoutineChannelMap.fromJson(rawMap) : null,
    );
  }
}

class SystemRoutineStore {
  SystemRoutineStore._();
  static final SystemRoutineStore instance = SystemRoutineStore._();

  static const _key = 'system_routine_saved_list';
  List<SavedRoutine>? _cache;
  /// 已配發過的 id（含未 save 的——fromRecorder 建立即佔位）。
  final Set<String> _seenIds = <String>{};

  Future<List<SavedRoutine>> list() async {
    if (_cache != null) return _cache!;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_key) ?? [];
    _cache = raw
        .map((s) {
          try {
            return SavedRoutine.fromMap(jsonDecode(s));
          } catch (_) {
            return null;
          }
        })
        .whereType<SavedRoutine>()
        .toList();
    _seenIds.addAll(_cache!.map((r) => r.id));
    return _cache!;
  }

  Future<void> save(SavedRoutine routine) async {
    final prefs = await SharedPreferences.getInstance();
    final all = await list();
    final kept = all.where((r) => r.id != routine.id).toList();
    kept.add(routine);
    await prefs.setStringList(
        _key, kept.map((r) => jsonEncode(r.toMap())).toList());
    _cache = null;
    debugPrint('[SystemRoutine] 已存「${routine.name}」（${routine.stepCount} 步）');
  }

  Future<void> delete(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final all = await list();
    final kept = all.where((r) => r.id != id).toList();
    await prefs.setStringList(
        _key, kept.map((r) => jsonEncode(r.toMap())).toList());
    _cache = null;
  }

  /// 測試隔離——單例快取與 mock prefs 殘留跨測試互染
  /// （setMockInitialValues({}) 不清既有寫入，實證於 A4 刀1 測試）。
  @visibleForTesting
  Future<void> resetForTest() async {
    _cache = null;
    _seenIds.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }

  /// 從目前錄製器事件建一個 routine
  /// [刀1] 順帶生成通道地圖骨架（安裝制探路：scannedAt=null，
  /// 首次回放/裝入時由回放器補 probe；探路結果經 updateChannelMap 回寫）
  SavedRoutine fromRecorder(String name, List<SystemRoutineEvent> events) =>
      SavedRoutine(
        // 唯一性保證：同毫秒連錄兩招不同名時，時間戳 id 不得撞
        // （撞了會被 save() 的同 id 覆蓋語意互蓋——2026-12-09 測試 flake 實證）。
        id: _freshId(),
        name: name,
        recordedAt: DateTime.now(),
        events: List.of(events),
        channelMap: RoutineChannelMap.buildFromEvents(events),
      );

  /// 生成不與已配發/已存 id 衝突的新 id：時間戳撞毫秒就加 -2、-3… 序號。
  String _freshId() {
    var base = 'sr_${DateTime.now().millisecondsSinceEpoch}';
    while (_seenIds.contains(base)) {
      base = '$base-${_seenIds.length + 2}';
    }
    _seenIds.add(base);
    return base;
  }

  /// [A4 修訂版 2026-12-09 Blue 拍板①] 重錄即覆蓋——
  /// 「同一個招式錄了第二次後，就應該要學會」：
  /// 同名招式重錄＝最新示範就是地面真相，沿用舊 id 覆蓋
  /// （保持外部引用穩定），不該有兩套並存讓使用者困擾。
  /// 同名不存在 → 行為與 [fromRecorder] 完全一致（新 id）。
  Future<SavedRoutine> fromRecorderOverwriting(
      String name, List<SystemRoutineEvent> events) async {
    final all = await list();
    final prior = all.where((r) => r.name == name).firstOrNull;
    if (prior == null) return fromRecorder(name, events);
    return SavedRoutine(
      id: prior.id, // 沿用舊 id——外部引用（探路回寫、程序性記憶）不斷鏈
      name: name,
      recordedAt: DateTime.now(),
      events: List.of(events),
      channelMap: RoutineChannelMap.buildFromEvents(events),
    );
  }

  /// 探路/過期偵測後回寫通道地圖（地圖跟招式一起存——拍板①）
  Future<void> updateChannelMap(
      String routineId, RoutineChannelMap map) async {
    final all = await list();
    final target = all.where((r) => r.id == routineId).firstOrNull;
    if (target == null) return;
    await save(SavedRoutine(
      id: target.id, name: target.name,
      recordedAt: target.recordedAt, events: target.events,
      channelMap: map,
    ));
  }
}
