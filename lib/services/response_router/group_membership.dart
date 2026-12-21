// [W3 A案 第一刀 2026-11-25] 群組成員結構——「誰是候選人」的真相源骨架
//
// 背景（/tmp/w3_recon/report.md §一）：現況 App 沒有「一rooms多 agent」的
// container——「群組」現存語義＝手機左欄清單分區（SPEC §9.5，
// mobile_conversation_group_store.dart，memberIds=conversation ids，
// 同名異物）。本檔是 W3 決策路由的**新**群組結構：以 conversation.groupId
// （conversation.dart L50，唯讀引用）為 key，掛「成員 companion id 清單
// ＋ leadId」。一個 conversation 的 groupId 指到這裡的一条 membership。
//
// 設計鐵則（比照 decision/ 目錄形態）：
// - GroupMembership 本體＝純不可變值物件＋純函式（add/remove 回傳新例），
//   零 DB／零 UI／零 flutter import，可直接單測。
// - 持久化走專案既有 JSON 單檔模式（比照 mobile_conversation_group_store：
//   getApplicationSupportDirectory()/bridge_state/，測試環境 fallback
//   systemTemp，單檔整包讀寫、cache 常駐）。檔名獨立
//   （group_memberships.json），不與手機線 store 撞檔。
// - fail-open 哲學：壞輸入一律視空，絕不拖垮呼叫端。

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 一個群組的成員結構（不可變）。
///
/// - [groupId]：群組 id——與 conversation.dart L50 `groupId` 欄同源（讀語義）。
/// - [memberIds]：成員 companion id 清單（候選名單，路由器的輸入）。
/// - [leadId]：fail-open 落點——任何壞輸入/無匹配都由 lead 回話，永不 null。
/// - [memberNames]：companionId → 顯示名（@mention 解析用；未登記時
///   fallback 以 id 字面本身可比對）。
class GroupMembership {
  final String groupId;
  final List<String> memberIds;
  final String leadId;
  final Map<String, String> memberNames;

  const GroupMembership({
    required this.groupId,
    required this.memberIds,
    required this.leadId,
    this.memberNames = const {},
  });

  bool contains(String companionId) => memberIds.contains(companionId);

  /// 加入成員（純函式、冪等：已在→回傳原例，清單不重複）。
  GroupMembership withMember(String companionId, {String? displayName}) {
    final alreadyIn = memberIds.contains(companionId);
    if (alreadyIn &&
        (displayName == null || memberNames[companionId] == displayName)) {
      return this; // 冪等：完全無變化＝同一例
    }
    return GroupMembership(
      groupId: groupId,
      memberIds:
          alreadyIn ? memberIds : [...memberIds, companionId],
      leadId: leadId,
      memberNames: displayName == null
          ? memberNames
          : {...memberNames, companionId: displayName},
    );
  }

  /// 移除成員（純函式、冪等：不在→回傳原例）。leadId 不因此自動改選——
  /// lead 不在清單時路由器自然照樣 fail-open 到 leadId，語義不卡死。
  GroupMembership withoutMember(String companionId) {
    if (!memberIds.contains(companionId) && !memberNames.containsKey(companionId)) {
      return this;
    }
    final names = Map<String, String>.from(memberNames)..remove(companionId);
    return GroupMembership(
      groupId: groupId,
      memberIds: memberIds.where((m) => m != companionId).toList(),
      leadId: leadId,
      memberNames: names,
    );
  }

  /// 換 lead（純函式；不改清單）。
  GroupMembership withLead(String newLeadId) => GroupMembership(
        groupId: groupId,
        memberIds: memberIds,
        leadId: newLeadId,
        memberNames: memberNames,
      );

  Map<String, dynamic> toJson() => {
        'groupId': groupId,
        'memberIds': memberIds,
        'leadId': leadId,
        if (memberNames.isNotEmpty) 'memberNames': memberNames,
      };

  /// 解析（fail-open：壞欄位視預設值，唯 groupId/leadId 缺一＝整筆作廢回 null）。
  static GroupMembership? fromJson(Map<String, dynamic> j) {
    final groupId = j['groupId'];
    final leadId = j['leadId'];
    if (groupId is! String || groupId.isEmpty) return null;
    if (leadId is! String || leadId.isEmpty) return null;
    final names = <String, String>{};
    final namesRaw = j['memberNames'];
    if (namesRaw is Map) {
      for (final e in namesRaw.entries) {
        names[e.key.toString()] = e.value.toString();
      }
    }
    return GroupMembership(
      groupId: groupId,
      memberIds: (j['memberIds'] as List? ?? [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList(),
      leadId: leadId,
      memberNames: names,
    );
  }
}

/// membership 持久化（專案既有 JSON 單檔模式，比照 mobile_conversation_group_store）。
///
/// 路徑慣例：getApplicationSupportDirectory()/bridge_state/group_memberships.json，
/// 測試環境（無 path_provider plugin）fallback systemTemp。
/// 單檔整包讀寫＋cache 常駐（群組規模小）。損毀＝視空，絕不拋錯拖垮呼叫端。
class GroupMembershipStore {
  GroupMembershipStore._();
  static final GroupMembershipStore instance = GroupMembershipStore._();

  static const String _folderName = 'bridge_state';
  static const String _fileName = 'group_memberships.json';

  /// groupId → membership（null=尚未載入）。
  final Map<String, GroupMembership> _cache = {};
  bool _loaded = false;

  /// 載入（冪等：重複呼叫只讀一次檔）。
  Future<void> load() async {
    if (_loaded) return;
    try {
      final file = await _file();
      if (await file.exists()) {
        final raw = jsonDecode(await file.readAsString());
        if (raw is List) {
          for (final e in raw) {
            if (e is Map) {
              final m =
                  GroupMembership.fromJson(Map<String, dynamic>.from(e));
              if (m != null) _cache[m.groupId] = m;
            }
          }
        }
      }
    } catch (_) {
      // 損毀＝視空（附加結構，絕不拖垮對話主鏈）
    }
    _loaded = true;
  }

  /// 記憶體注入（單測/除錯用；不觸碰磁碟）。
  void debugPut(GroupMembership m) {
    _cache[m.groupId] = m;
    _loaded = true;
  }

  /// 讀一筆（純記憶體讀，需先 load()；未載入/查無＝null）。
  GroupMembership? find(String? groupId) =>
      groupId == null ? null : _cache[groupId];

  /// 寫入 cache（落盤另呼叫 save()）。冪等＝同 groupId 覆蓋。
  void put(GroupMembership m) => _cache[m.groupId] = m;

  void remove(String groupId) => _cache.remove(groupId);

  /// 全量落盤。寫失敗靜默（fail-open：記錄失敗不擋主鏈）。
  Future<void> save() async {
    try {
      final file = await _file();
      await file.writeAsString(
        jsonEncode(_cache.values.map((m) => m.toJson()).toList()),
        flush: true,
      );
    } catch (_) {
      // fail-open
    }
  }

  static Future<Directory> _directory() async {
    try {
      final support = await getApplicationSupportDirectory();
      return Directory('${support.path}/$_folderName');
    } catch (_) {
      // 測試環境（無 plugin）——照 task_session_store / mobile store 同款 fallback
      return Directory('${Directory.systemTemp.path}/bridge_app/$_folderName');
    }
  }

  static Future<File> _file() async {
    final dir = await _directory();
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/$_fileName');
  }

  /// 測試收尾：清 cache（不動磁碟）。
  void debugReset() {
    _cache.clear();
    _loaded = false;
  }
}
