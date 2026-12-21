// memory_health_marker.dart
// [OPTIMIZE 戰線 W2+W5 合併刀 2026-11-24] 記憶層健康機制——純函式核心。
// 檔名刻意與 service 區隔：本檔零依賴（不 import DB），單測直打。
//
// ⚠️ 鐵律：DB 資料本體永不移除。until＝讀時隱藏、superseded＝標記，
// 兩者都是「可見性層」操作，不是刪除。
class MemoryHealth {
  MemoryHealth._();

  /// `· until YYYY-MM-DD` 後綴（前後空白彈性）。
  /// group 1 = 日期字串。
  static final RegExp untilSuffix =
      RegExp(r'[·•]\s*until\s+(\d{4}-\d{2}-\d{2})\s*$');

  /// 主題鍵 tag（同鍵覆蓋機制的索引鍵）。
  static const String topicTagPrefix = 'topic:';

  /// 小本門檻：活條目 <5 → 模型覆蓋上限 0（小本不許模型改）。
  static const int smallLedgerFloor = 5;

  /// fail-open 合理年限邊界：日期距今超過 ±10 年視為「打錯日期的
  /// 永不過期條目」→ 保持可見。寧多看、不漏看。
  static const int failOpenYearWindow = 10;

  /// 模型批次覆蓋變更上限 = floor(n×0.2)；n < 5 時恒為 0。
  ///
  /// 邊界：n=4 → 0（小本）、n=5 → 1、n=9 → 1、n=10 → 2。
  static int batchChangeCap(int activeCount) {
    if (activeCount < smallLedgerFloor) return 0;
    return (activeCount * 2) ~/ 10; // 整數 floor(n×0.2)，規避浮點誤差
  }

  /// 從內容解析 until 到期日（含後綴條目才有值）。
  static DateTime? untilDate(String content) {
    final m = untilSuffix.firstMatch(content);
    if (m == null) return null;
    return DateTime.tryParse(m.group(1)!);
  }

  /// 條目是否過期（讀取端過濾用）。
  ///
  /// ★ fail-open 鐵則——下列一律回傳 false（保持可見）：
  /// - 無 until 後綴／日期解析失敗（如 `· until 2026-13-45`）
  /// - 日期年份距今超過 ±10 年（typo 防呆：打錯年份的條目不被隱藏）
  /// 只有「日期可解析、在 ±10 年窗口內、且已過去」才算過期。
  static bool isExpired(String content, {DateTime? now}) {
    final raw = untilSuffix.firstMatch(content)?.group(1);
    if (raw == null) return false; // 無 until → 可見
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return false; // 壞日期 → fail-open 可見
    final reference = now ?? DateTime.now();
    // 字面年差（非 days/365 浮點近似——閏年邊界不誤判）
    final yearGap = (parsed.year - reference.year).abs();
    if (yearGap > failOpenYearWindow) return false; // ±10 年外 → fail-open
    return !parsed.isAfter(reference); // 含當日：當天 00:00 起過期
  }

  /// 剝掉 until 後綴後的乾淨內容（進 prompt 用——過期標記是給人的
  /// 審計註記，不進模型上下文）。無後綴原樣返回。
  static String cleanContent(String content) =>
      content.replaceFirst(untilSuffix, '').trimRight();

  /// 寫入端：until 後綴 → expires_at 欄位值（fail-open 同款鐵則：
  /// 解析失敗或 ±10 年窗外 → null＝永不過期可見，絕不亂設到期日）。
  static int? safeExpiresAt(String content, {DateTime? now}) {
    final d = untilDate(content);
    if (d == null) return null;
    final reference = now ?? DateTime.now();
    if ((d.year - reference.year).abs() > failOpenYearWindow) return null;
    return d.millisecondsSinceEpoch;
  }

  /// 從 tags 抽出主題鍵（`topic:<key>` 第一個命中者）；無則 null。
  static String? topicKeyFromTags(List<String> tags) {
    for (final t in tags) {
      if (t.startsWith(topicTagPrefix) && t.length > topicTagPrefix.length) {
        return t.substring(topicTagPrefix.length);
      }
    }
    return null;
  }

  /// agent_memories 層讀取端：tags 字串（逗號分隔）→ tag 清單。
  ///
  /// [OPTIMIZE W2+W5 殘項 2026-11-24] agent_memories.tags 是逗號分隔
  /// TEXT（MemoryLayerService.write / onL4Write 皆此格式），非 brain
  /// memories 表的 JSON 欄——主題鍵解析前先拆。
  static List<String> splitTags(String? tags) {
    if (tags == null || tags.trim().isEmpty) return const [];
    return tags
        .split(',')
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
  }

  /// agent_memories 層【讀時】同主題鍵覆蓋過濾（回傳該隱藏列的 index 集合）。
  ///
  /// [OPTIMIZE W2+W5 殘項 2026-11-24] 把 memory_health 的主題鍵覆蓋標記
  /// 機制接到 agent_memories 進 prompt 的讀取路徑（workingSnapshot →
  /// buildInjectionSection）。DB 無 superseded_by 欄、本函式零 DB 依賴：
  /// 「誰被誰蓋」在讀取瞬間按同一規則重算——與寫時合併
  /// [MemoryHealthMerger.applyTopicMerge] 完全同語義：
  /// - 同 `topic:<key>` 分組，n=組內活條目數；cap=floor(n×0.2)，n<5→0
  ///   （小本不許改，[batchChangeCap]）
  /// - 依 created_at 舊→新，最舊 cap 條標記為被最新條覆蓋 → 隱藏
  /// 隱藏非刪除：只回傳可見性判斷，資料本體與寫入路徑一律不動。
  ///
  /// [tags]／[createdAt] 等長（列序=SELECT 列序）；created_at 為
  /// agent_memories 的 TEXT datetime（字典序＝時間序），null 視同最舊。
  static Set<int> topicSupersededIndices({
    required List<String?> tags,
    required List<String> createdAt,
  }) {
    assert(tags.length == createdAt.length);
    final hidden = <int>{};
    // 主題鍵 → 該組列 index（保序：原列序，同 created_at 者先出現者在前）
    final byKey = <String, List<int>>{};
    for (var i = 0; i < tags.length; i++) {
      final key = topicKeyFromTags(splitTags(tags[i]));
      if (key == null) continue; // 無主題鍵 → 永不参与覆蓋
      byKey.putIfAbsent(key, () => []).add(i);
    }
    for (final e in byKey.entries) {
      final idxs = e.value;
      final n = idxs.length;
      final cap = batchChangeCap(n); // n<5→0（小本不許改）
      if (cap <= 0) continue;
      // 舊→新排序（stable：同時間戳維持原列序），最舊 cap 條隱藏
      final sorted = [...idxs]
        ..sort((a, b) => createdAt[a].compareTo(createdAt[b]));
      for (final i in sorted.take(cap)) {
        hidden.add(i);
      }
    }
    return hidden;
  }

  /// 數值互斥矛盾偵測：新舊條目的「數字集」都非空且完全不相交 → 互斥
  /// （例：「水溫 22 度」vs「水溫 28 度」→ 舊條為歷史值）。
  /// 任一方無數字、或有共同數字 → 非互斥（追加/補充敘述不動舊條）。
  static bool numericContradiction(String oldContent, String newContent) {
    final a = _numbers(oldContent);
    final b = _numbers(newContent);
    if (a.isEmpty || b.isEmpty) return false;
    return a.intersection(b).isEmpty;
  }

  static Set<String> _numbers(String s) =>
      RegExp(r'\d+(?:\.\d+)?').allMatches(s).map((m) => m[0]!).toSet();
}
