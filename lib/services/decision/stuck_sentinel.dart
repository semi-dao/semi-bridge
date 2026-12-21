/// [卡住偵測 shadow 2026-12-10 Blue 令] StuckSentinel——卡住偵測 shadow
///
/// 依據：LangChain×TypeSafe 演講六站第六站＝卡住偵測；影片原話
/// 「分數一路往下掉，系統就出手——換方法或換下來問人」。
/// 姿勢鐵則：shadow＝**純觀測零干預**。規則引擎離線跑（零端點依賴零
/// 延遲），落帳不接管——不 break、不改流程、不注入訊息。轉正在
/// 數據說話後另案。
///
/// 與既有防衛的分工（本刀的存在理由——既有防衛的自白盲區）：
/// - agent_loop.dart consecutiveSameTool（L946-949）：只防同一工具
///   **同參數連續 ≥5 次**才響——S1 在 shadow 面量化「4 次內自己停下來」
///   的命中率（干預面沒接到的空間）。
/// - agent_loop.dart 週期偵測 _detectRepeatingPattern（L2615-2629）：
///   週期 2-4、重複 ≥2 即注入 nudge——它是**干預側**私有函數，且本刀
///   接線鐵則限定「每輪末一行」不可展開接既有私有結構。S2 同演算法
///   口徑對齊 shadow 需求（週期 2-3、≥3 週期）——形狀重複是有意的：
///   干預側與觀測側各自獨立演化，shadow 先驗證規則命中品質。
///
/// 純靜態類別（比照 MonologueGuard / IntentAckGate 先例）：
/// 無 IO、無狀態、冪等可重放——單測直接餵 `List<AgentLoopTurn>`。
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;

import '../agent_loop/agent_tool.dart';

/// 觀測結論。
class StuckVerdict {
  /// 卡住分數 0..1。score ≥ 0.5 才落帳（省帳本體積）。
  final double score;

  /// 訊號名（'clear' / 's1_same_call' / 's2_alternating' / 's3_spinning'）。
  final String signal;

  /// 人類可讀訊號摘要（落帳 intervention 文案用）。
  final String detail;

  const StuckVerdict({required this.score, required this.signal})
      : detail = '';

  const StuckVerdict._(this.score, this.signal, this.detail);

  /// 無訊號。
  const StuckVerdict.clear()
      : this._(0.0, 'clear', '無卡住訊號');
}

class StuckSentinel {
  StuckSentinel._();

  /// 滑動窗大小——只觀測最近 8 輪（規格節拍板）。
  static const int windowSize = 8;

  /// S1：同（工具名＋參數正規化雜湊）連續 ≥3 次。
  static const int s1RepeatThreshold = 3;

  /// S2：交替循環週期長 2-3、出現 ≥3 週期。
  static const int s2MinPeriod = 2;
  static const int s2MaxPeriod = 3;
  static const int s2MinPeriods = 3;

  /// S3：連續 ≥3 輪零工具＋文字回覆前綴 40 字與前輪相同。
  static const int s3SpinsThreshold = 3;
  static const int s3PrefixChars = 40;

  /// 參數值截斷長度（防大 payload 灌爆雜湊輸入）。
  static const int _argValueTruncate = 120;

  /// 主入口：觀測一串輪次，回傳卡住判定。純函數——任何髒資料
  /// （空清單、null toolCall、怪參數）都不炸，最壞回 clear。
  static StuckVerdict observe(List<AgentLoopTurn> turns) {
    try {
      if (turns.isEmpty) return const StuckVerdict.clear();
      final window =
          turns.length <= windowSize ? turns : turns.sublist(turns.length - windowSize);

      final s1 = _checkS1SameCall(window);
      if (s1 != null) return s1;
      // S2 吃完整 turns——工具 name 尾段自取規格需求步數
      // （plen×3 週期，最長 9 步 > 8 輪窗，見 _checkS2Alternating 註解）。
      final s2 = _checkS2Alternating(turns);
      if (s2 != null) return s2;
      final s3 = _checkS3Spinning(window);
      if (s3 != null) return s3;
      return const StuckVerdict.clear();
    } catch (_) {
      // 禁 throw 鐵則——觀測器自己先倒＝最大的反諷，靜默回 clear。
      return const StuckVerdict.clear();
    }
  }

  // ── S1 同址重複 ─────────────────────────────

  /// 同 (toolName, 參數正規化雜湊) 連續 ≥3 次。
  /// 既有 consecutiveSameTool 防衛 ≥5 才響——S1 量化「4 次內自己
  /// 停下來」的命中率（干預面的覆蓋率觀察）。
  static StuckVerdict? _checkS1SameCall(List<AgentLoopTurn> window) {
    String? lastKey;
    int run = 0;
    int bestRun = 0;
    String? bestTool;
    for (final t in window) {
      final call = t.toolCall;
      if (call == null) {
        run = 0;
        lastKey = null;
        continue;
      }
      final key = '${call.name}|${normalizeArgs(call.args)}';
      if (key == lastKey) {
        run++;
      } else {
        run = 1;
        lastKey = key;
      }
      if (run >= bestRun) {
        bestRun = run;
        bestTool = call.name;
      }
    }
    if (bestRun >= s1RepeatThreshold) {
      // 連 3 次 0.8、連 4 次 0.9、連 5+ 次 0.95 封頂（既有干預 ≥5 才響，
      // shadow 在 3-4 次區間命中＝干預面覆蓋不到的自白盲區）。
      final score = 0.8 + (bestRun - s1RepeatThreshold) * 0.1;
      return StuckVerdict._(
        score > 0.95 ? 0.95 : score,
        's1_same_call',
        '同址重複：$bestTool 同參數連續 $bestRun 次',
      );
    }
    return null;
  }

  // ── S2 交替循環（本刀主目標） ─────────────────────────────

  /// 工具序列尾部是否形成週期 2-3、≥3 週期的交替循環
  /// （ABABAB / ABCABCABC）。
  /// 形狀對齊既有 _detectRepeatingPattern（尾部整數倍段落比對），
  /// 口徑取 shadow 規格（plen 2-3、reps ≥3）。
  ///
  /// 窗口調和：主窗 8 輪對 plen=3×3 週期（9 步）裝不下——S2 對
  /// 工具 name 序列取「規格最小需求步數」（plen×s2MinPeriods）的
  /// 尾部段，不受 8 輪輪窗截斷（plen=2 用 6 步、plen=3 用 9 步）。
  static StuckVerdict? _checkS2Alternating(List<AgentLoopTurn> turns) {
    final names = [
      for (final t in turns)
        if (t.toolCall != null) t.toolCall!.name,
    ];
    // 週期內全同名＝不是交替，是 S1 的工作。
    for (var plen = s2MinPeriod; plen <= s2MaxPeriod; plen++) {
      final need = plen * s2MinPeriods;
      if (names.length < need) continue;
      final tail = names.sublist(names.length - need);
      final pattern = tail.sublist(0, plen);
      if (pattern.toSet().length < 2) continue;
      var allMatch = true;
      for (var r = 1; r < s2MinPeriods && allMatch; r++) {
        for (var i = 0; i < plen; i++) {
          if (tail[r * plen + i] != pattern[i]) {
            allMatch = false;
            break;
          }
        }
      }
      if (allMatch) {
        return StuckVerdict._(
          0.8,
          's2_alternating',
          '交替循環：${pattern.join(' → ')} ×$s2MinPeriods',
        );
      }
    }
    return null;
  }

  // ── S3 連續空轉 ─────────────────────────────

  /// 連續 ≥3 輪 toolCall==null 且文字回覆與前輪高度重複
  /// （前綴 40 字相同）。既有 consecutiveEmptyReplies ≥2 已收場
  /// ——同樣是覆蓋率觀察。
  static StuckVerdict? _checkS3Spinning(List<AgentLoopTurn> window) {
    var consecutiveEmpty = 0;
    var repeatPairs = 0;
    String? prevText;
    for (final t in window) {
      if (t.toolCall == null) {
        consecutiveEmpty++;
        final text = _textOf(t);
        if (prevText != null &&
            _samePrefix(text, prevText, s3PrefixChars)) {
          repeatPairs++;
        }
        prevText = text;
      } else {
        consecutiveEmpty = 0;
        repeatPairs = 0;
        prevText = null;
      }
      if (consecutiveEmpty >= s3SpinsThreshold && repeatPairs >= 1) {
        return StuckVerdict._(
          0.6,
          's3_spinning',
          '連續空轉：$consecutiveEmpty 輪零工具且文字重複',
        );
      }
    }
    return null;
  }

  /// 輪的文字面——收工輪用 finalReply，否則取 llmRawOutput 前綴
  /// （工具輪的 raw 輸出混工具標記，S3 只看零工具輪，不受影響）。
  static String _textOf(AgentLoopTurn t) {
    final r = t.finalReply;
    if (r != null && r.isNotEmpty) return r;
    return t.llmRawOutput;
  }

  /// 兩字串前綴 [n] 字是否相同（皆短於 n 時比整串）。
  static bool _samePrefix(String a, String b, int n) {
    if (a.length < n || b.length < n) return a == b;
    return a.substring(0, n) == b.substring(0, n);
  }

  // ── 參數正規化 ─────────────────────────────

  /// 工具參數 map 經 key 排序＋值截斷 120 字再 md5——
  /// 「同 tool 不同 args」正確區分、大 payload 不灌爆。
  /// 對「同 tool 不同 args」的區分力是規格驗收點之一。
  static String normalizeArgs(Map<String, dynamic> args) {
    try {
      final keys = args.keys.toList()..sort();
      final parts = [
        for (final k in keys)
          '$k=${_truncate(_stableValue(args[k]))}',
      ];
      return crypto.md5.convert(utf8.encode(parts.join(';'))).toString();
    } catch (_) {
      // 序列化失敗（循環參照等怪形狀）——退回長度指紋，寧可漏報不炸。
      return 'raw-${args.length}';
    }
  }

  /// 值轉穩定字串（map/list 遞迴 key 排序，防同內容不同順序誤判相異）。
  static String _stableValue(Object? v) {
    if (v == null) return 'null';
    if (v is Map) {
      final keys = v.keys.map((k) => '$k').toList()..sort();
      return '{${keys.map((k) => '$k:${_stableValue(v[k])}').join(',')}}';
    }
    if (v is List) {
      return '[${v.map(_stableValue).join(',')}]';
    }
    return v.toString();
  }

  static String _truncate(String s) =>
      s.length > _argValueTruncate ? s.substring(0, _argValueTruncate) : s;
}
