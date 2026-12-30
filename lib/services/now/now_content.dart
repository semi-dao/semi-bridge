/// 「此刻」內容萃取單一真相源（此刻牆 tile 化 2026-12-02 搬家清單3）
///
/// 真夢過濾（空殼攔截／同文去重／一天一夢）與標題萃取（內容为王令：
/// 標題＝夢境內容萃取第一句，日期降小字）原本各自住在
/// `desktop_bridge_local_gateway._handleDreamList` 與
/// `domino_wall._MomentBrick`——桌面首頁「此刻」區要复用同套判讀，
/// 抽到這裡，三處（gateway／手機時刻磚／桌面首頁）共用一份邏輯。
library;

import 'dart:convert';

import '../brain_container/brain_database.dart';
import '../life_tree/life_tree_store.dart';
import '../vector_db/hybrid_search_service.dart';

/// 空殼結論標記（夢 session 無顯著偏差的自動佔位，非真內容）。
const List<String> kDreamShellMarkers = ['無養分卡', '本場無顯著偏差'];

/// 最近「真夢」——真夢過濾：①空殼結論濾除 ②同 conclusion 去重
/// ③一天一夢（同日多張卡＝同一場夢 session 拆卡，取最新一筆代表當天）。
/// 過濾後不足 limit → 加倍往前找（池乾了才停）。回傳依時間新→舊，
/// 每筆 {conclusion, decision, createdAt(ISO)}。fail-open：DB 讀不到＝空表。
List<Map<String, dynamic>> pickRecentRealDreams({int limit = 3}) {
  final picked = <Map<String, dynamic>>[];
  final seen = <String>{};
  final seenDays = <String>{};
  // 標題級去重：跨天重複的同一教訓（全文尾注略異逃過全文去重、日期不同
  // 逃過一天一夢）萃取後會撞標題——Blue「同文案」紅線，磚面只留最新一場。
  final seenHeadlines = <String>{};
  try {
    for (var scan = limit * 5; scan <= 200; scan *= 2) {
      final dreams = LifeTreeStore.instance.recentDreams(limit: scan);
      for (final d in dreams) {
        final c = d.conclusion.trim();
        // [12-30] 反思卡（含「深夢想到」）歸「安靜時刻」欄——夢境列表排除，
        // 否則同一條同時出現在兩欄（實機抓包：兩欄文字完全相同）。
        final isShell = c.isEmpty ||
            c.contains('深夢想到') ||
            (c.startsWith('（') && kDreamShellMarkers.any(c.contains)) ||
            shellMarkerHit(c);
        final dayKey = '${d.createdAt.year}-${d.createdAt.month}-${d.createdAt.day}';
        final hl = dreamHeadline(c);
        if (isShell || seen.contains(c) || seenDays.contains(dayKey) ||
            seenHeadlines.contains(hl)) {
          continue;
        }
        seen.add(c);
        seenDays.add(dayKey);
        seenHeadlines.add(hl);
        picked.add({
          'id': d.id, // [刀1 12-30] 彈窗回應入口需要夢卡 id
          'conclusion': d.conclusion,
          'decision': d.decision,
          'createdAt': d.createdAt.toIso8601String(),
        });
        if (picked.length >= limit) break;
      }
      if (picked.length >= limit) break;
      if (dreams.length < scan) break; // 池乾了
    }
  } catch (_) {
    // fail-open：讀不到＝此刻磚走 fallback，永不炸牆
  }
  return picked;
}

/// 空殼判定（結論任何位置出現空殼標記且極短＝佔位卡）。
bool shellMarkerHit(String c) {
  if (c.length > 40) return false; // 長結論是內容不是佔位
  return kDreamShellMarkers.any((m) => c.contains(m));
}

/// 夢境標題萃取（內容为王令）：前綴鏈全剝（[已用於白天·升級]、深夢想到：、
/// 編號開頭），取第一個標點前或 18 字。與 domino_wall._MomentBrick 同源。
String dreamHeadline(String conclusion) {
  var s = conclusion.trim();
  // 循環剝前綴至穩定（12-09 時序病根治：「深夢想到：【來自題材1】…」
  // 順序式 replaceFirst 剝了前者就輪不到後者，活體殘骸復發）。
  String prev;
  do {
    prev = s;
    s = s.replaceFirst(RegExp(r'^(\[[^\]]*\]\s*)*'), '');
    s = s.replaceFirst(RegExp(r'^(【[^】]*】\s*)*'), '');
    s = s.replaceFirst(RegExp(r'^深夢想到[:：]\s*'), '');
    s = s.replaceFirst(RegExp(r'^[0-9一二三四五六七八九十]+[.、．]\s*'), '');
    s = s.trim();
  } while (s != prev);
  final cut = RegExp(r'[。．，,！!？?：:；;\n]').firstMatch(s);
  if (cut != null && cut.start <= 18) s = s.substring(0, cut.start);
  if (s.isEmpty) return '最近的一場夢';
  s = s.trim();
  return s.length > 18 ? '${s.substring(0, 18)}…' : s;
}

/// 日期短版（M/D）——磚內小字用。
String dreamDateShort(String iso) {
  final dt = DateTime.tryParse(iso);
  if (dt == null) return '';
  final local = dt.toLocal();
  return '${local.month}/${local.day}';
}

/// [2026-12-07 雜誌化·刀丙] 反思簡訊抽取（真相源：生命樹深夢結論卡）。
///
/// 「安靜時刻」的反思＝深夢結論卡（dream_once_tool 落庫約定：
/// conclusion 前綴「深夢想到：」）——與夢列同表（life_tree_dreams）、
/// 不同標記。此處只認該前綴分流，同文去重，回傳新→舊。fail-open：
/// DB 讀不到＝空表（呼叫端不出卡，版位讓給圖磚，牆永遠填滿）。
/// 敏感攔紅線註記：本資料直接來自 LifeTreeStore（不經 vault 檔路徑），
/// 比照手機版夢磚（pickRecentRealDreams）先例＝白名單內，不走
/// isSensitiveAssetForWall（那條攔的是 vault 檔路徑黑名單）。
List<Map<String, dynamic>> pickRecentReflections({int limit = 2}) {
  final picked = <Map<String, dynamic>>[];
  final seen = <String>{};
  try {
    final dreams = LifeTreeStore.instance.recentDreams(limit: 60);
    for (final d in dreams) {
      final c = d.conclusion.trim();
      if (!c.contains('深夢想到')) continue; // 非反思卡（普通夢結論）
      if (c.isEmpty || seen.contains(c)) continue;
      seen.add(c);
      picked.add({
        'id': d.id, // [刀1 12-30] 彈窗回應入口需要反思卡 id
        'conclusion': d.conclusion,
        'decision': d.decision,
        'createdAt': d.createdAt.toIso8601String(),
      });
      if (picked.length >= limit) break;
    }
  } catch (_) {
    // fail-open：讀不到＝反思卡不出現，永不炸牆
  }
  return picked;
}

/// 裁決白話標籤（與 _MomentBrick 同源）。
String dreamDecisionLabel(String d) => switch (d) {
      'maintain' => '維持',
      'propose' => '提議',
      'escalate_to_user' => '上呈拍板',
      _ when d.isNotEmpty => d,
      _ => '—',
    };

/// [2026-12-08 五環節版位落地·刀一] 鐘擺簡訊抽取（真相源：腦庫
/// memories.room='pendulums'——擺錘類記憶房間，room_rules/萃取管線落庫）。
///
/// 近期 2~4 條擺錘訊息，一行式：色點＋label＋白話日期。同 label 去重
/// （同型擺錘一日多筆＝同一擺錘反覆擺，牆上留最新一筆代表）。
/// **fail-open 鐵則（受保護版位不可歸零≠硬湊）**：過濾後不足 2 條 →
/// 直接回空表（呼叫端整條不出，勿留空壳/黑槽）；DB 未開/讀不到 → 空表。
/// 敏感攔紅線註記：資料直接來自 BrainDatabase memories 表（不經 vault
/// 檔路徑），比照手機版夢磚先例＝白名單內，不走 isSensitiveAssetForWall。
List<Map<String, dynamic>> pickRecentPendulums({
  int limit = 4,
  int minCount = 2,
}) {
  final picked = <Map<String, dynamic>>[];
  if (limit < minCount) minCount = limit;
  try {
    final db = BrainDatabase.instance.tryDb;
    if (db == null) return const [];
    final rows = db.select(
      "SELECT content, sub_category, created_at FROM memories "
      "WHERE room = 'pendulums' AND archived = 0 "
      "AND superseded_by IS NULL "
      "AND (expires_at IS NULL OR expires_at > ?) "
      "ORDER BY created_at DESC LIMIT ?",
      [DateTime.now().millisecondsSinceEpoch, (limit * 5).clamp(20, 60)],
    );
    final seenLabels = <String>{};
    for (final r in rows) {
      final c = (r['content'] as String? ?? '').trim();
      if (c.isEmpty) continue;
      final label = pendulumLabelFor(r['sub_category'] as String? ?? '');
      // [刀1補刀] 去重鍵＝型＋日期（非純型）：同型同一天＝同一擺同一訊號
      // 留一筆；同型跨天＝不同日子的同一擺，各留一筆是生活軌跡不是洗版。
      // （實測病：pendulums 房全 mustMoment，純型去重 13 筆塌 1 條 <minCount
      //  → 整條永不現身，fail-open 變成永遠假空。）
      final ts = r['created_at'] as int? ?? 0;
      final dt = DateTime.fromMillisecondsSinceEpoch(ts);
      final dayKey = '${dt.year}-${dt.month}-${dt.day}';
      final key = '$label|$dayKey';
      if (seenLabels.contains(key)) continue;
      seenLabels.add(key);
      picked.add({
        'label': label,
        'text': c,
        'createdAtMs': r['created_at'] as int? ?? 0,
      });
      if (picked.length >= limit) break;
    }
  } catch (_) {
    // fail-open：讀不到＝鐘擺簡訊條不出現，永不炸牆
  }
  // 不足 minCount（預設 2）＝不出條（誠實不硬湊——寧缺勿濫）
  return picked.length >= minCount ? picked : const [];
}

/// 擺錘 sub_category → 白話短標（room_rules.kPendulumEventKeys 同源枚舉；
/// 未知值 fallback「擺錘」——標籤可讀優先，不暴露 enum 原文）。
String pendulumLabelFor(String subCategory) {
  return switch (subCategory) {
    'mustMoment' => '急迫感',
    'anxietySource' => '恐懼與焦慮',
    'comparisonTarget' => '比較與跟風',
    'groupPressure' => '義務與愧疚',
    _ => '擺錘',
  };
}

/// [2026-12-08 五環節版位落地·刀2] 心流驚喜位——判讀門檻常數：
/// - [kFlowColdDays] 冷檔定義＝90 天（引擎 _ageDecayHalfLifeDays 同值，
///   「半年衰減過半」的另一面＝三個月前的記憶才算「冷」）。
/// - [kFlowMinScore] 相似度閘＝0.55（語意近鄰 top-1 至少要「真的像」，
///   0.5 以下＝牽強引文寧可不出卡——fail-open 寧缺勿濫）。
const int kFlowColdDays = 90;
const double kFlowMinScore = 0.55;

/// [刀2] 引文頭條萃取＝夢境卡同款第一句（dreamHeadline 語意近鄰查詢
/// 本來就吃這個長度），過長時 ellipsis 由渲染端 maxLines 處理。
String flowHeadline(String content) => dreamHeadline(content);

/// [刀2] 心流驚喜卡素材萃取（純函數，panel 餵引擎、引擎零 IO）：
/// 候選=MemoryHit 語意近鄰（panel 以 SearchMode.semantic 查詢——
/// memories + agent_memories 兩路語意命中），過濾閘：
///   ① 90 天以上冷檔（createdAtMs 可證且 ≥ kFlowColdDays 天前）；
///   ② 相似度 ≥ kFlowMinScore（分數＝引擎 age decay 加權後——冷檔
///      decay 必然折半，0.55 的閘代表「距離近且確實是舊記憶」）。
/// top-1 出卡；無命中回 null（呼叫端不出卡不留黑槽——fail-open 鐵則）。
/// null createdAtMs（FTS 路徑/時間欄缺）＝不可證冷檔＝直接淘汰
/// （誠實：寧缺勿濫，不猜年紀）。
Map<String, String>? pickFlowSurpriseCard(List<MemoryHit> hits) {
  Map<String, String>? best;
  var bestScore = -1.0;
  final cutoff = DateTime.now().millisecondsSinceEpoch -
      kFlowColdDays * 24 * 60 * 60 * 1000;
  for (final h in hits) {
    final ms = h.createdAtMs;
    if (ms == null || ms <= 0 || ms > cutoff) continue; // ②冷檔閘
    if (h.content.trim().isEmpty) continue; // 空內容＝不出卡
    if (h.score < kFlowMinScore) continue; // ③相似度閘
    if (h.score > bestScore) {
      bestScore = h.score;
      best = {
        'id': h.id,
        'content': h.content.trim(),
        'createdAtMs': ms.toString(),
        'speakerName': h.speakerName ?? '',
        'createdAtLabel': h.createdAtLabel ?? '',
        'score': h.score.toStringAsFixed(2),
      };
    }
  }
  return best;
}

// ── [2026-12-08 五環節版位落地·刀5] 橋專訪 ────────────────────────────
//
// 「橋專訪」＝把人跟小橋的一段真對話，當成一篇訪談引文擺上牆。
// 資料源：bridge_state/conversations.json（活檔，chat_controller 落檔）。

/// [刀5] 稀缺閘常數：
/// - [kBridgeInterviewFreshDays] 候選鮮度＝7 天（一週內的對話才有「最近
///   的訪談」感；舊對話是歷史不是新聞）。
/// - [kBridgeInterviewWeeklyCap] 一週 ≤3 篇——牆上最多備 3 個訪談素材
///   （每面仍只出 1：引擎端 page seed 選一，稀缺感兩層夾）。
const int kBridgeInterviewFreshDays = 7;
const int kBridgeInterviewWeeklyCap = 3;

/// [刀5] 噪音攔截——這些前綴是系統/工作流訊息，不是人話提問：
/// [畫布狀態]（畫布事件推播）、（系統記錄、（上一則走了、〔來自對話
/// （跨對話任務移交）、BRIDGE_MANAGED_FOLDER_RULE_PICKER_CARD（規則卡
/// payload）、[[TASK_DONE]]、```mermaid（工具殼）。
bool _isBridgeNoise(String content) {
  final c = content.trim();
  if (c.isEmpty) return true;
  return c.startsWith('[畫布狀態]') ||
      c.startsWith('（系統記錄') ||
      c.startsWith('（上一則走了') ||
      c.startsWith('〔來自對話') ||
      c.startsWith('BRIDGE_MANAGED_FOLDER_RULE_PICKER_CARD') ||
      c.startsWith('[[TASK_DONE]]') ||
      c.startsWith('```');
}

/// [刀5] 金句萃取——一句人話：
/// 剝掉模型自稱前綴（【OpenAI｜小橋】等 tag）、剝 emotion/confidence
/// 標籤殼，取第一個句讀（。！？）前的主句；長度夾 10~42 字（太短無料、
/// 太長不是金句）。取不到句讀→直接截 32 字。
String bridgeQuoteSentence(String raw) {
  var s = raw.trim();
  // 剝模型 tag 前綴（【…｜…】）
  s = s.replaceFirst(RegExp(r'^【[^】]*】\s*'), '');
  // 剝 <emotion>/<confidence> 標籤殼（實錄：助手訊息開頭連發這種標籤）
  while (true) {
    final stripped =
        s.replaceFirst(RegExp(r'^<(emotion|confidence)>[^<]*</\1>\s*'), '');
    if (stripped == s) break;
    s = stripped;
  }
  // 換行後的第一段才有主句感
  s = s.split('\n').first.trim();
  if (s.isEmpty) return '';
  final cut = RegExp(r'[。！？!?\n]').firstMatch(s);
  if (cut != null && cut.start >= 10) s = s.substring(0, cut.start);
  s = s.trim();
  if (s.length < 10) return ''; // 太短＝無料不出
  return s.length > 42 ? '${s.substring(0, 42)}…' : s;
}

/// [刀5] 橋專訪候選萃取（純函數、零 IO——入參＝已讀的 JSON 字串）。
///
/// 起承轉合偵測（一組提問＋多輪來回＝訪談候選）：
///   起＝user 真人提問（噪音攔後仍非空）；承＝assistant 有實質回答
///   （非空、非工具殼、非「操作已取消」）；轉合＝該對話 ≥2 輪 user↔
///   assistant 來回（單問單答是快問快答，不是訪談）。
///
/// 出卡素材＝一句人話問句（起）＋一句最佳金句答（承，最長且非噪音的
/// assistant 句）＋對照小欄（對話標題/日期/輪數）。
///
/// 稀缺閘（時間戳過濾）：conversation updatedAt 距 [now] ≤7 天才入池，
/// 最多 [weeklyCap] 篇，新→舊排序。壞 JSON/空池 → 空表（fail-open：
/// 呼叫端不出卡不留黑槽——寧缺勿濫）。
List<Map<String, String>> pickBridgeInterviews(
  String conversationsJson, {
  DateTime? now,
  int weeklyCap = kBridgeInterviewWeeklyCap,
}) {
  final picked = <Map<String, String>>[];
  try {
    final data = jsonDecode(conversationsJson);
    final convs = data is List ? data : (data['conversations'] as List? ?? []);
    final cutoff = (now ?? DateTime.now())
        .subtract(const Duration(days: kBridgeInterviewFreshDays));
    for (final c in convs) {
      if (picked.length >= weeklyCap) break;
      if (c is! Map) continue;
      // 稀缺閘：時間戳過濾（updatedAt＝對話最後活躍，距今>7天=過期候選）
      final updated = DateTime.tryParse('${c['updatedAt'] ?? c['createdAt']}');
      if (updated == null || updated.isBefore(cutoff)) continue;
      final msgs = (c['messages'] as List? ?? []).whereType<Map>().toList();
      if (msgs.length < 4) continue; // 起承轉合需要起碼的篇幅
      // 起承轉合偵測
      String? question; // 起：第一句人話提問
      var rounds = 0; // 轉合：user↔assistant 來回輪數
      var bestAnswer = ''; // 承：最佳金句答（最長實質句）
      for (final m in msgs) {
        final role = m['role'];
        final content = '${m['content'] ?? ''}'.trim();
        if (content.isEmpty) continue;
        if (role == 'user') {
          if (!_isBridgeNoise(content)) {
            rounds++;
            question ??= bridgeQuoteSentence(content).isNotEmpty
                ? bridgeQuoteSentence(content)
                : content;
          }
        } else if (role == 'assistant') {
          if (_isBridgeNoise(content) || content.contains('操作已取消')) {
            continue;
          }
          rounds++;
          final q = bridgeQuoteSentence(content);
          if (q.length > bestAnswer.length) bestAnswer = q;
        }
      }
      // 起承轉合成案：有問句＋有金句答＋≥2 輪實質來回
      if (question == null || bestAnswer.isEmpty || rounds < 4) continue;
      picked.add({
        'id': '${c['id'] ?? updated.millisecondsSinceEpoch}',
        'title': '${c['title'] ?? ''}'.trim(),
        'question': question,
        'answer': bestAnswer,
        'rounds': '$rounds',
        'createdAt': updated.toIso8601String(),
      });
    }
  } catch (_) {
    // fail-open：壞 JSON＝空表，呼叫端不出卡（永不炸牆）
  }
  return picked;
}
