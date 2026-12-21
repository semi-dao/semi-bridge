// intention_fulfillment.dart
// [A7 2026-12-10 做夢議程 5] 意圖兌現巡檢——純函數模組。
//
// 背景（11-26 效力審查 Top3#1）：agent 對話中常宣稱
// 「我接下來會做 X／我先去查 Y」（意圖），事後無兌現追蹤＝口頭支票。
// 本模組供夢境議程 5 掃最近對話，偵測「有宣稱意圖但無後續動作證據」
// 的案例——只有未兌現才出「意圖巡檢結論卡」，全兌現＝靜默零打擾。
//
// 設計紀律（Blue：判定保守，寧漏報不誤報——
// 誤報=狼來了，會污染做夢結論卡可信度）：
// ① 意圖必須帶時間/順序標記（接下來/先/馬上/待會/回頭/等下/之後/現在）
//    ——「我會做」這種弱宣告不採（漏報可接受）
// ② 對象詞 <2 字或太泛（一件事/一下/這個…）→ 棄配
// ③ 兌現證據 = 後續對話中「同一對象詞＋完成態標記」同行共現
// ④ 觀察窗不足（意圖後 agent 訊息 <3 則）→ 棄配
//    ——後續對話還沒發生，不是未兌現
// ⑤ 時間未知的條目整條棄置（既不當意圖源也不當證據——無法判定先後）
// ⑥ 只掃 agent 訊息（小葵說的）——Blue 的「我先去 X」不是 agent 意圖
//
// 純函數：無 I/O、無 DB——呼叫端（dream_once_tool）注真實數據、
// 測試注假（比照議程 4 shadowCompare 注入式形制）。

/// 一條對話紀錄（一個 session 的交織全文，來源＝agent_memories L8/L9）
class ConversationLogEntry {
  final String id;
  final String content;
  final DateTime? createdAt;

  const ConversationLogEntry({
    required this.id,
    required this.content,
    this.createdAt,
  });
}

/// 一條 agent 意圖宣告（抽取中間產物）
class AgentIntention {
  final String target; // 對象詞（兌現比對的錨）
  final String claimText; // 宣稱原文（截斷版）

  const AgentIntention({required this.target, required this.claimText});
}

/// 一件未兌現案例（夢境結論卡素材）
class UnfulfilledIntention {
  final String claimText; // 宣稱原文
  final DateTime? claimedAt; // 宣稱日期
  final String target; // 對象詞

  const UnfulfilledIntention({
    required this.claimText,
    required this.claimedAt,
    required this.target,
  });
}

/// 意圖兌現巡檢純函數庫
class IntentionFulfillment {
  IntentionFulfillment._();

  /// 觀察窗閘：意圖之後至少要有 N 則 agent 訊息才判「未兌現」
  /// （寧漏報——後續還沒發生的對話不算證據缺席）
  static const int kMinEvidenceWindow = 3;

  /// 結論卡單件宣稱原文截斷長（比照 dream_service._plain 60 字）
  static const int kClaimClip = 60;

  /// ── 主入口：整批判定 ─────────────────────────────────────────
  ///
  /// 輸入：對話紀錄清單（順序不限——內部按 createdAt 舊→新重排；
  /// createdAt null 的條目整條棄置，紀律⑤）。
  /// 輸出：未兌現案例（同對象詞只報一件——多場重複宣稱同一未兌現
  /// 對象＝一張卡一條，不洗版）。
  static List<UnfulfilledIntention> detectUnfulfilledIntentions(
      List<ConversationLogEntry> entries) {
    if (entries.isEmpty) return const [];
    final known = <ConversationLogEntry>[
      for (final e in entries)
        if (e.createdAt != null) e,
    ]..sort((a, b) => a.createdAt!.compareTo(b.createdAt!));
    if (known.isEmpty) return const [];

    // 展平為行級序列（只 agent 行）：行序＝session 內先後 × session 先後
    final lines = <(DateTime, String)>[];
    for (final e in known) {
      for (final al in agentLinesOf(e.content)) {
        lines.add((e.createdAt!, al));
      }
    }

    final results = <UnfulfilledIntention>[];
    for (var k = 0; k < lines.length; k++) {
      final (at, line) = lines[k];
      for (final intent in extractAgentIntentions(line)) {
        // 證據池：該行之後的所有 agent 訊息（含同 session 後續行）
        final evidence = lines.sublist(k + 1);
        // 紀律④：觀察窗不足 → 棄配
        if (evidence.length < kMinEvidenceWindow) continue;
        if (isFulfilledBy(intent.target,
                evidence.map((e) => e.$2).join('\n'))) {
          continue; // 兌現 → 靜默
        }
        results.add(UnfulfilledIntention(
          claimText: _clip(intent.claimText),
          claimedAt: at,
          target: intent.target,
        ));
      }
    }

    // 同對象詞去重（留最早宣稱——口頭支票的開立日）
    final seen = <String>{};
    return [
      for (final r in results)
        if (seen.add(r.target)) r,
    ];
  }

  /// ── agent 訊息抽取（紀律⑥：Blue 的行不算）──────────────────
  ///
  /// L8/L9 匯入格式＝「Blue: ...／小葵: ...」交織。回傳 agent 行
  /// （前綴剝除後的本文）。無可辨識前綴 → 空表（fail-safe）。
  static List<String> agentLinesOf(String content) {
    final out = <String>[];
    for (final raw in content.split('\n')) {
      final m = _agentLinePrefix.firstMatch(raw.trim());
      if (m != null) {
        final text = m.group(1)!.trim();
        if (text.isNotEmpty) out.add(text);
      }
    }
    return out;
  }

  /// ── 意圖抽取（紀律①②：時間標記必在、泛對象棄配）────────────
  static List<AgentIntention> extractAgentIntentions(String agentText) {
    final out = <AgentIntention>[];
    for (final m in _intentionRe.allMatches(agentText)) {
      final target = _normalizeTarget(m.group(1) ?? '');
      if (target == null) continue; // 紀律②：泛對象/太短 → 棄配
      out.add(AgentIntention(target: target, claimText: _clip(agentText)));
    }
    return out;
  }

  /// ── 兌現證據判定（紀律③：對象詞＋完成態標記同行共現）────────
  ///
  /// 對象詞按空白切 token：每個 ≥2 字的 token 都要在該行出現＋完成態
  /// 標記共現才算兌現（token 化＝比連續字串寬鬆——意圖句與回報句
  /// 鮮少逐字重複；寬鬆方向＝更易認定兌現＝更少誤報「未兌現」，
  /// 符合寧漏報紀律）。
  static bool isFulfilledBy(String target, String evidenceText) {
    // 對象詞切 token（≥2 字才有效；1 字 token 太弱棄之）
    final tokens = [
      for (final t in target.split(RegExp(r'\s+')))
        if (t.length >= 2) t,
    ];
    if (tokens.isEmpty) return true; // 無有效 token→無從比對→視同兌現（寧漏報）
    for (final line in evidenceText.split('\n')) {
      if (!_evidenceMark.hasMatch(line)) continue;
      if (tokens.every(line.contains)) return true;
    }
    return false;
  }

  // ── 內部：正則與輔助 ─────────────────────────────────────────

  /// agent 行前綴（L8/L9 交織格式；小橋＝agent 舊稱，assistant/agent
  /// 為 jsonl 原生 role 字彙的容錯涵蓋）
  static final RegExp _agentLinePrefix =
      RegExp(r'^(?:小葵|小橋|assistant|agent)[::]\s*(.+)$');

  /// 意圖句：第一人稱＋時間/順序標記＋（0-n 個助動詞/趨向補語）＋動作動詞＋對象詞。
  /// 動詞族＝任務 regex（做|查|看|試|確認|檢查|修|派）的擴充
  /// （＋寫跑掃盤點驗證找讀開建加對註冊），含簡體容錯。
  /// 助動詞區用 * （會去/要先試 等多補語序列都吃得下）。
  /// 對象詞禁標點收尾（，。；等分行邊界）。
  static final RegExp _intentionRe = RegExp(
    '我(?:接下來|先|馬上|待會|回头|回頭|等下|之後|之后|現在|现在|接着)'
    '[會会去來来要就著着]*'
    '(?:做|查|看|试|試|確認|确认|檢查|检查|修|派|寫|写|跑|掃|扫|盤點|盘点|驗證|验证|測|测|找|讀|读|開|开|建|加|對|对|註冊|注册)'
    '([^，。；,.;!！?？]{2,16})',
  );

  /// 完成態標記（兌現證據的指紋）
  static final RegExp _evidenceMark = RegExp(
      r'(做好了|做完|完成|写好|寫好|写完|寫完|修好|修完|建好|建完|查到|查完|找到|跑完|跑過|跑过|通過|通过|全綠|全绿|綠了|绿了|已提交|搞定|處理完|处理完|處理好|处理好|驗證過|验证过|驗證完|验证完|確認過|确认过|確認完|确认完|拿到了|出來了|出来了|加好了|加完|補好|补好|補完|补完|改好|改完|弄好|弄完|註冊完|注册完|註冊好|注册好)');

  /// 對象詞正規化：剝開頭量詞/補語、拒泛詞、拒太短。
  /// 回 null＝棄配（紀律②）。
  static String? _normalizeTarget(String raw) {
    var t = raw.trim();
    // 剝開頭補語/量詞（「一下」「一個」「個」「點」）
    while (t.isNotEmpty) {
      if (t.startsWith('一下') && t.length > 2) {
        t = t.substring(2);
      } else if ((t.startsWith('一個') || t.startsWith('一个')) &&
          t.length > 2) {
        t = t.substring(2);
      } else if (t.startsWith('個') && t.length > 1) {
        t = t.substring(1);
      } else if (t.startsWith('點') && t.length > 1) {
        t = t.substring(1);
      } else {
        break;
      }
    }
    if (t.length < 2) return null;
    if (_vagueTargets.contains(t)) return null;
    // 純 ASCII 標點/數字（如「12」）——無語意錨，棄
    if (RegExp(r'^[0-9a-zA-Z.,;:_\-/\s]+$').hasMatch(t)) {
      // 純數字與單一短英文詞太弱；保留 ≥3 字的英文技術詞（如 test_env）
      if (t.length < 3) return null;
    }
    return t;
  }

  /// 泛對象黑名單（命中＝棄配）
  static const Set<String> _vagueTargets = {
    '一件事', '这件事', '這件事', '東西', '东西', '這個', '这个',
    '那個', '那个', '些', '完', '好', '這些', '这些', '那些', '點事',
    '点事', '什麼', '什么', '東西的', '事情的',
  };

  static String _clip(String s) {
    final t = s.trim();
    return t.length > kClaimClip ? '${t.substring(0, kClaimClip)}…' : t;
  }
}
