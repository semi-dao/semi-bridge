// [SPEC §9.5 2026-11-24 L1 正式版] 手機自訂群組 store——本地 JSON 持久化。
//
// 群組 = {id, name, createdAt, memberIds}（SPEC §9.5 資料面：群組成員
// =conversation 加 groupId 欄，本地 store 起、gateway 後補——桌面端
// conversationList payload 現行不帶 groupId，群籍以本 store memberIds 為準）。
//
// 同一檔順帶存「對話縮圖裝飾」overlay（SPEC §9.5 互動：長按換縮圖）：
// 桌面 gateway payload 不帶 thumbEmoji/thumbColor（gateway 檔案為禁區，
// 零新協定鐵則），縮圖決定權在手機本地→存這裡。conversation model 的
// thumbEmoji/thumbColor/groupId 欄為桌面端同源預留（model+json 已加），
// 手機 UI 讀取順序＝payload 欄 → 本 store overlay。
//
// 路徑慣例照 task_session_store / canvas_store：
// getApplicationSupportDirectory()/bridge_state/，測試環境（無 plugin）
// fallback systemTemp。單檔整包讀寫、cache 常駐（群組規模小，無需滾動備份）。
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 自訂群組（SPEC §9.5：使用者自訂、可多個，各含標題＋樹狀分類）。
class MobileConversationGroup {
  final String id;
  final String name;
  final DateTime createdAt;
  final List<String> memberIds;

  const MobileConversationGroup({
    required this.id,
    required this.name,
    required this.createdAt,
    this.memberIds = const [],
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAt': createdAt.toIso8601String(),
        'memberIds': memberIds,
      };

  factory MobileConversationGroup.fromJson(Map<String, dynamic> j) =>
      MobileConversationGroup(
        id: j['id'] as String,
        name: j['name'] as String? ?? '',
        createdAt:
            DateTime.tryParse(j['createdAt'] as String? ?? '') ?? DateTime.now(),
        memberIds: (j['memberIds'] as List? ?? [])
            .map((e) => e.toString())
            .toList(),
      );
}

class MobileConversationGroupStore {
  MobileConversationGroupStore._();

  static const String _folderName = 'bridge_state';
  static const String _fileName = 'mobile_conversation_groups.json';

  /// 群組清單 cache（null=尚未載入）。load() 之後同步可讀。
  static List<MobileConversationGroup>? _groups;

  /// 縮圖裝飾 overlay：conversationId → {emoji, colorToken}（null=未載入）。
  static Map<String, Map<String, dynamic>>? _decorations;

  /// 手機端本地新建對話（gateway 無 conversationCreate，本地起）
  static List<Map<String, dynamic>>? _localConvs;

  static Future<Directory> _directory() async {
    try {
      final support = await getApplicationSupportDirectory();
      return Directory('${support.path}/$_folderName');
    } catch (_) {
      // 測試環境（無 path_provider plugin）——跟 task_session_store 同款 fallback
      return Directory(
        '${Directory.systemTemp.path}/bridge_app/$_folderName',
      );
    }
  }

  static Future<File> _file() async {
    final dir = await _directory();
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/$_fileName');
  }

  static Future<void> _writeRoot(Map<String, dynamic> root) async {
    final file = await _file();
    await file.writeAsString(jsonEncode(root), flush: true);
  }

  static Future<Map<String, dynamic>> _readRoot() async {
    try {
      final file = await _file();
      if (!await file.exists()) return {};
      final raw = jsonDecode(await file.readAsString());
      return raw is Map<String, dynamic> ? raw : {};
    } catch (_) {
      return {}; // 損毀＝視空（群組是附加結構，絕不拖垮對話清單）
    }
  }

  /// 載入群組＋縮圖 overlay（idempotent；冪等＝重複呼叫只讀一次檔）。
  static Future<void> load() async {
    final root = await _readRoot();
    _groups = (root['groups'] as List? ?? [])
        .whereType<Map>()
        .map((e) =>
            MobileConversationGroup.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final dec = <String, Map<String, dynamic>>{};
    final decRaw = root['decorations'];
    if (decRaw is Map) {
      for (final e in decRaw.entries) {
        if (e.value is Map) {
          dec[e.key.toString()] = Map<String, dynamic>.from(e.value as Map);
        }
      }
    }
    _decorations = dec;
    final locals = root['localConversations'];
    _localConvs = locals is List
        ? locals
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : <Map<String, dynamic>>[];
  }

  static List<MobileConversationGroup> get groups => _groups ?? const [];

  /// 建群組（名稱由使用者輸入）。回傳新群組。
  static Future<MobileConversationGroup> createGroup(String name) async {
    if (_groups == null) await load();
    final now = DateTime.now();
    final g = MobileConversationGroup(
      id: 'grp-${now.millisecondsSinceEpoch}',
      name: name.trim().isEmpty ? '未命名群組' : name.trim(),
      createdAt: now,
    );
    _groups = [...?_groups, g];
    await _persist();
    return g;
  }

  /// 把對話移入群組（最小可用版＝「移動」語意：從其他群組 memberIds 移除、
  /// 加入本群組）。conversation model 的 groupId 欄同步＝桌面端後補時同源。
  static Future<void> moveConversationToGroup(
      String conversationId, String groupId) async {
    if (_groups == null) await load();
    _groups = _groups!
        .map((g) => g.id == groupId
            ? MobileConversationGroup(
                id: g.id,
                name: g.name,
                createdAt: g.createdAt,
                memberIds: {...g.memberIds, conversationId}.toList(),
              )
            : MobileConversationGroup(
                id: g.id,
                name: g.name,
                createdAt: g.createdAt,
                memberIds:
                    g.memberIds.where((m) => m != conversationId).toList(),
              ))
        .toList();
    await _persist();
  }

  /// 對話所屬群組 id（群籍查詢：payload 欄優先→本地 memberIds）。
  static String? groupOf(String conversationId) {
    for (final g in groups) {
      if (g.memberIds.contains(conversationId)) return g.id;
    }
    return null;
  }

  // ── 縮圖裝飾（SPEC §9.5 長按換縮圖）────────────────────────────
  // colorToken = BridgeDSColors accent 語意名（禁寫死顏色鐵則：存 token 名
  // 不存 hex）。emoji null＝未設定（UI 走 type 圖示 fallback）。

  static Map<String, dynamic>? decorationOf(String conversationId) =>
      _decorations?[conversationId];

  static Future<void> setDecoration(String conversationId,
      {String? emoji, String? colorToken}) async {
    if (_decorations == null) await load();
    final cur = Map<String, dynamic>.from(
        _decorations![conversationId] ?? const <String, dynamic>{});
    if (emoji != null) cur['emoji'] = emoji;
    if (colorToken != null) cur['color'] = colorToken;
    _decorations![conversationId] = cur;
    await _persist();
  }

  static Future<void> _persist() async {
    await _writeRoot({
      'groups': (_groups ?? []).map((g) => g.toJson()).toList(),
      'decorations': _decorations ?? const <String, dynamic>{},
      'localConversations': _localConvs ?? const <Map<String, dynamic>>[],
    });
  }

  // ── 手機端本地新建立對話（SPEC §9.5「＋新增對話」）─────────────
  // gateway 無 conversationCreate request（協議禁區，零新協定鐵則）——
  // 手機新建的對話先落本地檔（誠實分層：發送接現有 append 通道，
  // 桌面找不到對話時如實紅字復原，不假成功）。conversationList 回来後
  // 以此清單併入（同 id 以 gateway 版為準）。

  static List<Map<String, dynamic>> get localConversations =>
      _localConvs ?? const [];

  static Future<void> addLocalConversation(Map<String, dynamic> conv) async {
    if (_localConvs == null) await load();
    _localConvs = [...?_localConvs, conv];
    await _persist();
  }

  /// 測試注入（同 task_session_store._debugStorageDirectory 慣例）。
  static void debugReset() {
    _groups = null;
    _decorations = null;
    _localConvs = null;
  }
}
