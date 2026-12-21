// crossroad_backfill.dart
// [A8 2026-12-10 Blue 批 A 路] 做夢掃描餵料——十字路口回溯補記。
//
// 背景：A7 議程 5 掃「未兌現意圖」時，掃描器看見的第二類副產物——
// agent 對話中明顯走過十字路口（列了選項 A/B、比較過、然後選了
// 其中一個），但 life_tree_thought_branches 表沒有對應分支記錄。
// 這些「當時想過的岔路」正是歷史主幹的糧食（K5 遺憾清單素材），
// 卻因為選擇當下沒立案而永久流失。本模組在夢裡回溯補記：
// thought=選項描述摘錄、whyNotTaken 留 null（補記者不知道當時
// 為什麼不選——不假裝知道，誠實留空待夢境重評/人裁決）、
// source 欄標記 'dream_scan_backfill'（與即時立案區隔）。
//
// 設計紀律（Blue：判定保守，寧漏報不誤報——同 A7）：
// ① 十字路口必須「選項結構明確」：列點句式（方案A…方案B／1. 2.）、
//    「或／要嘛」二擇句式、明示「兩個選項／幾種做法」——模糊的
//    「也可以」「不如」口語跳過
// ② 必須有「後續選擇動作」：同 session 之後的 agent 訊息出現
//    選擇標記（我選／我決定／就用／採用／走…路線）——只列選項
//    沒下決定＝討論中，不算走過路口
// ③ 選項兩側都要有名詞性內容（≥2 字）——「A 或 B」裸代號
//    無語意錨，棄（A/B 代號法：option 標記字母＋後隨內容可解）
// ④ 只掃 agent 訊息（小葵說的）——Blue 列的選項是給 agent 的
//    提問不是 agent 的岔路
// ⑤ 一次做夢補記上限 5 筆——防掃描器發瘋灌水生命樹
//    （夢日日跑，灌水會把遺憾清單變垃圾場）
// ⑥ createdAt null 條目整條棄置（同 A7 紀律⑤——無法判先後）
//
// 純函數：無 I/O、無 DB——呼叫端（dream_service 議程 5 副產物區）
// 注真實數據、測試注假（比照 IntentionFulfillment 注入式形制）。

import 'intention_fulfillment.dart';

/// 一個偵測到的十字路口（補記素材）
class CrossroadChoice {
  final String thought; // 選項描述摘錄（補記進 thought 欄的本文）
  final DateTime? decidedAt; // 選擇發生的時間（補記 createdAt 用）
  final String sourceText; // 偵測原文（診斷用，不入庫）

  const CrossroadChoice({
    required this.thought,
    required this.decidedAt,
    required this.sourceText,
  });
}

/// 十字路口回溯補記純函數庫
class CrossroadBackfill {
  CrossroadBackfill._();

  /// 紀律⑤：一次做夢補記上限——防灌水
  static const int kMaxBackfillPerDream = 5;

  /// thought 欄截斷長（比照 dream_service._plain 60 字）
  static const int kThoughtClip = 60;

  /// 補記來源標記（life_tree_thought_branches.source 欄）
  static const String kSourceMark = 'dream_scan_backfill';

  /// ── 主入口：整批偵測（上限內的補記素材）──────────────────
  ///
  /// 輸入：對話紀錄清單（同 A7 conversationLog——內部按 createdAt
  /// 舊→新重排；null 條目整條棄置，紀律⑥）。
  /// 輸出：最多 [kMaxBackfillPerDream] 筆十字路口素材（時間序）。
  static List<CrossroadChoice> detectCrossroads(
      List<ConversationLogEntry> entries) {
    if (entries.isEmpty) return const [];
    final known = <ConversationLogEntry>[
      for (final e in entries)
        if (e.createdAt != null) e,
    ]..sort((a, b) => a.createdAt!.compareTo(b.createdAt!));
    if (known.isEmpty) return const [];

    // 行級序列（只 agent 行）：行序＝session 先後 × session 內先後
    final lines = <(DateTime, String)>[];
    for (final e in known) {
      for (final al in IntentionFulfillment.agentLinesOf(e.content)) {
        lines.add((e.createdAt!, al));
      }
    }

    final results = <CrossroadChoice>[];
    for (var k = 0; k < lines.length && results.length < kMaxBackfillPerDream; k++) {
      final (at, line) = lines[k];
      for (final cr in extractCrossroads(line)) {
        // 紀律②：同 session 之後（含跨 session 更晚）的 agent 行
        // 要出現選擇動作，才算「走過」路口
        final after = lines.sublist(k + 1);
        if (!hasDecisionAfter(cr, after)) continue;
        results.add(CrossroadChoice(
          thought: _clip(cr.thought),
          decidedAt: at,
          sourceText: _clip(line),
        ));
        if (results.length >= kMaxBackfillPerDream) break; // 紀律⑤
      }
    }
    return results;
  }

  /// ── 十字路口抽取（紀律①③：選項結構明確）──────────────────
  ///
  /// 兩種句式（同 session 一行內完成「列選項＋可選擇」才算結構明確）：
  /// - 列點式：「方案A xxx／方案B yyy」「選項1. xxx」「兩個做法：…」
  /// - 二擇式：「要嘛 X 要嘛 Y」「X 或 Y——我選 X」
  /// 選項內容 ≥2 字才算有語意錨（紀律③）。
  static List<CrossroadChoice> extractCrossroads(String agentText) {
    final out = <CrossroadChoice>[];
    // 列點式：方案A/選項一/做法1 標記＋分隔後另一個標記
    for (final m in _listOptionPair.allMatches(agentText)) {
      final optA = m.group(1)!.trim();
      final optB = m.group(2)!.trim();
      if (optA.length >= 2 && optB.length >= 2) {
        out.add(CrossroadChoice(
          thought: '當時列過兩個選項：「$optA」vs「$optB」，選了其一'
              '但沒記下為什麼',
          decidedAt: null, // 由主入口補（行時間戳）
          sourceText: '',
        ));
      }
    }
    // 二擇式：要嘛…要嘛…／X 或 Y（兩側 ≥2 字，且中間距離不過遠
    // ——隔太開通常是兩句無關的話被「或」誤串）
    for (final m in _eitherOrPair.allMatches(agentText)) {
      final optA = m.group(1)!.trim();
      final optB = m.group(2)!.trim();
      if (optA.length >= 2 && optB.length >= 2) {
        out.add(CrossroadChoice(
          thought: '當時在「$optA」跟「$optB」之間做過選擇，'
              '但沒記下為什麼選這邊',
          decidedAt: null,
          sourceText: '',
        ));
      }
    }
    return out;
  }

  /// ── 選擇動作偵測（紀律②）────────────────────────────────
  ///
  /// 後續 agent 行出現選擇標記詞（我選／我決定／就用／採用／
  /// 走…路線／定案）即算。詞庫刻意窄——「好」「可以」不算選擇。
  static bool hasDecisionAfter(CrossroadChoice cr,
      List<(DateTime, String)> subsequentLines) {
    for (final (_, line) in subsequentLines) {
      if (_decisionMark.hasMatch(line)) return true;
    }
    return false;
  }

  // ── 內部：正則與輔助 ─────────────────────────────────────────

  /// 列點式選項對：方案A/選項B/做法一…＋（內容）＋分隔（；、，／）
  /// ＋另一個標記＋（內容）。內容貪吃到分隔符。
  static final RegExp _listOptionPair = RegExp(
    r'(?:方案[ABab１２1212]|選項[一二三AB12１２]|做法[一二三12１２])'
    r'[：:、\s]*'
    r'([^，。；,.;!！?？\n]{2,40})'
    r'[，,；;、]?\s*'
    r'(?:方案[ABab１２1212]|選項[一二三AB12１２]|做法[一二三12１２])'
    r'[：:、\s]*'
    r'([^，。；,.;!！?？\n]{2,40})',
  );

  /// 二擇式：要嘛 X 要嘛 Y（繁簡容錯——幺 U+5E7A/么 U+4E48 兩個
  /// 碼位都收）。第一段允許句中標點（真實句「要嘛 X，要嘛 Y」
  /// 中間常有逗號）；或「X，或者 Y」弱式不採（寧漏報——
  /// 「或者」在對話裡太常當連接詞用）。
  static final RegExp _eitherOrPair = RegExp(
    r'要[嘛幺么]([^。；.!！?？\n]{2,60}?)'
    r'要[嘛幺么]([^，。；,.;!！?？\n]{2,40})',
  );

  /// 選擇動作標記（決策指紋）——刻意窄詞庫
  static final RegExp _decisionMark = RegExp(
      r'(我選|我決定|決定採用|就用|採用|走.{0,12}路線|定案|拍板用|選定了|最後選)');
  // 誠實邊界（回報用，不參與判定）：「或者」弱二擇、「也可以」
  // 建議式、列了選項但選擇動作用了同義詞庫外的說法（如「那就
  // 前者吧」）——都判不出來，寧可漏。

  static String _clip(String s) {
    final t = s.trim();
    return t.length > kThoughtClip ? '${t.substring(0, kThoughtClip)}…' : t;
  }
}
