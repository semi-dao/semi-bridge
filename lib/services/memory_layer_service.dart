// MemoryLayerService — 記憶 2域10層（H2/M2）
//
// [Spec] docs/specs/2026-10-07-memory-2domains-10layers.md
// [Blue 贈禮拍板 2026-10-07] 這個容器是給小葵的——做成自己滿意的樣子。
//
// 兩域十層：
//   工作域（注入）：L1 鐵則 / L2 身分 / L3 專案熱
//   長期域（檢索）：L4 環境 / L5 決策 / L6 教訓 / L7 專案冷 /
//                   L8 對話精華 / L9 原始 / L10 反思
//
// 記憶鐵律：永不刪除。L1-L3 滿了走「升降溫」——同義融合、過時搬家，
// 不是丟棄。

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import 'brain_container/brain_database.dart';
import 'brain_container/memory_gateway.dart'; // [記憶收斂戰線・刀2 2026-11-25] W2 寫入收編
import 'brain_container/memory_health.dart'; // [OPTIMIZE W2+W5 2026-11-24] until 讀時過濾
import 'belief_gate.dart'; // [小葵 2026-10-14 M3] L4 信念證據門檻
import 'package:bridge_app/models/brain_container/memory_source.dart'; // [刀2] gateway 落庫來源標記

/// 層的定義——單一真相源
enum MemoryLayer {
  l1Rules('L1', '鐵則', Domain.working, 3 * 1024),
  l2Identity('L2', '身分', Domain.working, 2 * 1024),
  l3ProjectHot('L3', '專案熱', Domain.working, 2 * 1024),
  l4Environment('L4', '環境', Domain.longTerm, 0),
  l5Decisions('L5', '決策', Domain.longTerm, 0),
  l6Lessons('L6', '教訓', Domain.longTerm, 0),
  l7ProjectCold('L7', '專案冷', Domain.longTerm, 0),
  l8Talks('L8', '對話精華', Domain.longTerm, 0),
  l9Raw('L9', '原始', Domain.longTerm, 0),
  l10Reflection('L10', '反思', Domain.longTerm, 0);

  const MemoryLayer(this.code, this.label, this.domain, this.softCapBytes);
  final String code;
  final String label;
  final Domain domain;
  /// 軟上限（bytes）；0 = 無上限（長期域）。滿了觸發升降溫，不刪除。
  final int softCapBytes;

  static MemoryLayer? fromCode(String? s) {
    if (s == null) return null;
    for (final l in MemoryLayer.values) {
      if (l.code == s) return l;
    }
    return null;
  }
}

enum Domain { working, longTerm }

class LayerUsage {
  final MemoryLayer layer;
  final int count;
  final int totalBytes;
  const LayerUsage(this.layer, this.count, this.totalBytes);

  bool get overCap => layer.softCapBytes > 0 && totalBytes > layer.softCapBytes;
}

class MemoryLayerService {
  MemoryLayerService._();
  static final instance = MemoryLayerService._();

  Database? get _db => BrainDatabase.instance.tryDb;

  /// 各層用量（容量儀表 M5 的資料源）
  List<LayerUsage> usage() {
    final db = _db;
    if (db == null) return const [];
    final rows = db.select('''
      SELECT layer, COUNT(*) AS n, SUM(LENGTH(content)) AS bytes
      FROM agent_memories
      WHERE is_archived = 0
      GROUP BY layer
    ''');
    final byCode = <String, LayerUsage>{};
    for (final r in rows) {
      final layer = MemoryLayer.fromCode(r['layer'] as String?) ?? MemoryLayer.l8Talks;
      byCode[layer.code] = LayerUsage(
          layer, r['n'] as int, (r['bytes'] as int?) ?? 0);
    }
    // 補齊沒資料的層（顯示 0）
    return MemoryLayer.values
        .map((l) => byCode[l.code] ?? LayerUsage(l, 0, 0))
        .toList();
  }

  /// 寫入（帶層）——append-only，回傳 id
  /// [小葵 2026-10-14 M3] L4 信念證據門檻：寫 L4 前先過 BeliefGate
  /// （≥3 次一致證據；manualOverride 直通）。其他層不設限。
  /// 拒絕時 throw BeliefGateRejectedError（呼叫端可捕獲降級寫 L7 專案冷存）。
  ///
  /// [記憶收斂戰線・刀2 2026-11-25] 落庫改走 [MemoryGateway.writeFact]
  /// （W2 收編）：agent_memories 真相源＋memories 向量鏡像雙落庫、
  /// agent_memories_fts 補建、topic 寫時合併、同步簽章全部由 gateway
  /// 管線原生完成（舊直寫 INSERT 段刪除）。L4 拒絕→throw 的對外契約
  /// 在本函式保留（dream_once/agent_save_memory 的降 L7 catch 不斷）：
  /// 先過 gate，拒絕＝一筆未寫直接 throw（gateway 不被呼叫）；通過＝
  /// 以 manualOverride=true 進 gateway（免 gate 二跑）。
  Future<String> write({
    required MemoryLayer layer,
    required String title,
    required String content,
    String? tags,
    String? memoryType,
    String owner = 'shared',
    bool manualOverride = false,
  }) async {
    final db = _db;
    if (db == null) throw StateError('brain db not open');
    if (layer == MemoryLayer.l4Environment && !manualOverride) {
      final verdict = await BeliefGate.instance
          .checkL4(assertion: '$title $content', manualOverride: false);
      if (!verdict.allowed) {
        debugPrint('[MemoryLayer] L4 寫入被 BeliefGate 拒：'
            '證據 ${verdict.evidenceCount}/3（$title）');
        throw BeliefGateRejectedError(verdict);
      }
    }
    final result = await MemoryGateway.instance.writeFact(
      content: content,
      layer: layer,
      // tags 語法轉換：W2 舊簽名吃逗號字串 → gateway 吃清單
      tags: (tags ?? '')
          .split(',')
          .map((t) => t.trim())
          .where((t) => t.isNotEmpty)
          .toList(),
      owner: owner,
      source: MemorySource.chat, // enum 無 agent/layer 值——比照 W4 前例
      // gate 已在本函式上方把過（L4）或不適用（其他層）——gateway 側直通，
      // 杜絕雙跑；manualOverride 語意（人類 UI 直通）照舊透傳。
      manualOverride: true,
      title: title,
      memoryType: memoryType,
    );
    if (result.agentMemoryId == null) {
      // 舊直寫路 DB 異常會向上拋——收斂後同契約如實抛（呼叫端 fail-open
      // 捕獲邏輯照舊生效），降級細節寫進訊息。
      throw StateError(
          'MemoryGateway.writeFact 落庫失敗（flags=${result.degradedFlags}）');
    }
    return result.agentMemoryId!;
  }

  /// 工作域全量注入內容（L1+L2+L3）——注入引擎（M3）的資料源。
  /// 依 softCap 檢查：回傳內容＋超額清單（供升降溫，不是刪除）。
  WorkingMemorySnapshot workingSnapshot() {
    final db = _db;
    if (db == null) {
      return const WorkingMemorySnapshot(entries: [], overCap: []);
    }
    final rows = db.select('''
      SELECT id, title, content, layer, tags, created_at FROM agent_memories
      WHERE layer IN ('L1','L2','L3') AND is_archived = 0
      ORDER BY created_at DESC
    ''');
    // [OPTIMIZE W2+W5 殘項 2026-11-24] topic supersede 讀時過濾——
    // 同主題鍵（tag `topic:<key>`）的舊條按寫時合併同一規則（cap=
    // floor(n×0.2)、n<5→0 小本不許改、舊→新取最舊 cap 條）在讀取瞬間
    // 重算可見性，被最新條蓋過的舊條不進注入。agent_memories 表無
    // superseded_by 欄（寫時合併只落在 brain memories 表），故这里是
    // 純函式重算而非欄位過濾——隱藏非刪除，DB 本體與寫入路徑不動。
    final supersededIdx = MemoryHealth.topicSupersededIndices(
      tags: [for (final r in rows) r['tags'] as String?],
      createdAt: [for (final r in rows) (r['created_at'] as String?) ?? ''],
    );
    // [OPTIMIZE W2+W5 2026-11-24] until 讀時過濾（fail-open）：title/content
    // 尾端帶 `· until YYYY-MM-DD` 且已過期 → 不進注入（隱藏非刪除，
    // agent_memories 本體不動）。這是「記憶進 prompt」的第二條實際
    // 呼叫鏈：chat_controller → buildInjectionSection → 此處。
    final entries = <LayerEntry>[
      for (var i = 0; i < rows.length; i++)
        if (!supersededIdx.contains(i) &&
            !_isEntryExpired(rows[i]['title'] as String,
                rows[i]['content'] as String))
          LayerEntry(
            id: rows[i]['id'] as String,
            layer: MemoryLayer.fromCode(rows[i]['layer'] as String?) ??
                MemoryLayer.l8Talks,
            title: MemoryHealth.cleanContent(rows[i]['title'] as String),
            content: MemoryHealth.cleanContent(rows[i]['content'] as String),
          ),
    ];
    final overCap = <LayerEntry>[];
    // 每層各自檢查軟上限（超過的舊條目列出——降溫候選）
    for (final l in [MemoryLayer.l1Rules, MemoryLayer.l2Identity, MemoryLayer.l3ProjectHot]) {
      final mine = entries.where((e) => e.layer == l).toList();
      var used = 0;
      for (final e in mine.reversed) {
        used += utf8.encode(e.content).length;
        if (l.softCapBytes > 0 && used > l.softCapBytes) {
          overCap.add(e); // 最舊先超＝降溫候選
        }
      }
    }
    return WorkingMemorySnapshot(entries: entries, overCap: overCap);
  }

  /// [OPTIMIZE W2+W5] 條目級 until 判定——title 或 content 任一帶有效
  /// 過期後綴且已過期即隐藏（fail-open 在 MemoryHealth.isExpired 內）。
  static bool _isEntryExpired(String title, String content) =>
      MemoryHealth.isExpired(title) || MemoryHealth.isExpired(content);

  /// [M5+ Blue 令] 取某層的條目清單（側欄點層 → 主區顯示）。
  /// 新的在前；上限 500 條防爆（L8 有 1,891 條——顯示用不需全撈）。
  List<LayerEntry> entriesFor(MemoryLayer layer, {int limit = 500}) {
    final db = _db;
    if (db == null) return const [];
    final rows = db.select('''
      SELECT id, title, content, layer FROM agent_memories
      WHERE layer = ? AND is_archived = 0
      ORDER BY created_at DESC
      LIMIT ?
    ''', [layer.code, limit]);
    return [
      for (final r in rows)
        LayerEntry(
          id: r['id'] as String,
          layer: layer,
          title: r['title'] as String,
          content: r['content'] as String,
        ),
    ];
  }

  /// [M5+ Blue 令] 編輯條目（title/content）。記憶鐵律：不刪只改——
  /// 原文留存於 content 更新（Agent 日後可审计）。FTS 由 App 端 rebuild 或觸發器同步。
  void updateEntry(String id, {String? title, String? content}) {
    final db = _db;
    if (db == null) throw StateError('brain db not open');
    if (title != null && content != null) {
      db.execute('UPDATE agent_memories SET title = ?, content = ? WHERE id = ?',
          [title, content, id]);
    } else if (title != null) {
      db.execute('UPDATE agent_memories SET title = ? WHERE id = ?', [title, id]);
    } else if (content != null) {
      db.execute('UPDATE agent_memories SET content = ? WHERE id = ?', [content, id]);
    }
    // 同步 FTS（contentless external content 表——rebuild 最穩）
    db.execute("INSERT INTO agent_memories_fts(agent_memories_fts) VALUES('rebuild')");
    debugPrint('[MemoryLayer] 編輯 $id');
  }

  /// [M3] 注入引擎：取快照→格式化。回傳 (prompt 區塊, 超窗口清單)。
  /// DB 未開或空層 → ('', [])——fail-quiet，不擋對話。
  (String, List<LayerEntry>) buildInjectionSection() {
    try {
      return formatWorkingInjection(workingSnapshot());
    } catch (e) {
      debugPrint('[MemoryLayer] 注入快照失敗（fail-quiet）: $e');
      return ('', const <LayerEntry>[]);
    }
  }

  /// ⛔ [記憶收斂戰線・刀4 2026-11-26] R1 分層檢索已砍除（report §4：
  /// 「R1 直接砍——生產零呼叫端的殭屍入口」，全 repo grep 零生產呼叫者
  /// 實證；分層需求由 MemorySearchFacade.search(layer:) 收編路帶 layer
  /// 過濾參數完成）。原 [search]（長期域 L4-L10 FTS/bigram 路）整支刪除；
  /// 讀取端過濾由 workingSnapshot（欄級＋純函式雙保險）＋facade 接手。
  /// 資料本體與 FTS 表不動（封存＝程式碼端停用，記憶鐵律）。

  /// 升降溫：搬家不是丟棄（記憶鐵律）。
  /// 例：L1 過時鐵則 → L5 決策層保存（歷史可考）。
  void moveTo(String id, MemoryLayer to) {
    _db?.execute('UPDATE agent_memories SET layer = ? WHERE id = ?',
        [to.code, id]);
    debugPrint('[MemoryLayer] 搬家 $id → ${to.code}（${to.label}）');
  }
}

/// 注入格式化（純函式——可單測）。
/// L1-L3 全量注入，格式分層、越熱越靠前；超過 [maxChars] 從最冷端（L3 舊條目）截斷，
/// 被截的條目回報在 overCap（走升降溫，不是丟棄）。
(String, List<LayerEntry>) formatWorkingInjection(
  WorkingMemorySnapshot snapshot, {
  int maxChars = 16000, // ≈ 8K tokens（Blue 拍板注入窗口）
}) {
  if (snapshot.entries.isEmpty) return ('', const []);
  final buf = StringBuffer('# 我的記憶（工作域 L1-L3，每次對話隨身）\n');
  var used = 0;
  final dropped = <LayerEntry>[];
  // 溫度排序：L1 → L2 → L3；同層新的在前（時間 DESC 快照序）
  final order = [MemoryLayer.l1Rules, MemoryLayer.l2Identity, MemoryLayer.l3ProjectHot];
  for (final layer in order) {
    final mine = snapshot.entries.where((e) => e.layer == layer).toList();
    if (mine.isEmpty) continue;
    buf.writeln('## ${layer.code} ${layer.label}');
    for (final e in mine) {
      final line = '- ${e.title}：${e.content}\n';
      if (used + line.length > maxChars) {
        dropped.add(e); // 超窗口＝降溫候選（提示搬家，不是消失）
        continue;
      }
      buf.write(line);
      used += line.length;
    }
  }
  return (buf.toString(), dropped);
}

class LayerEntry {
  final String id;
  final MemoryLayer layer;
  final String title;
  final String content;
  const LayerEntry({
    required this.id,
    required this.layer,
    required this.title,
    required this.content,
  });
}

class WorkingMemorySnapshot {
  final List<LayerEntry> entries;
  final List<LayerEntry> overCap;
  const WorkingMemorySnapshot({required this.entries, required this.overCap});
}
