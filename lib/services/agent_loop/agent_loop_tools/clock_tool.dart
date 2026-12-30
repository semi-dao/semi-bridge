import '../agent_loop_prompt_builder.dart';
import '../agent_tool.dart';

/// [時間感 L3 2026-12-28] clock 工具——Agent 的隨手時鐘。
///
/// 病例（Blue 12-28 令）：Agent 算天數靠心算會錯（E3 考卷把 07/01 算成「545 天前」，
/// 實際 180 天）；「今天幾號」「距離 X 幾天」這種事該是程式算，不是模型猜。
///
/// 兩個 mode：
/// - `now`：回現在的完整人話時刻（年月日星期＋時段詞＋HH:mm）＋今天/明天/昨天日期。
/// - `days`：`days_since`／`days_until`——輸入 `YYYY-MM-DD`，程式算天數（含跨年、閏年）。
class ClockTool extends AgentTool {
  ClockTool({DateTime Function()? nowProvider})
      : _nowProvider = nowProvider ?? DateTime.now;

  final DateTime Function() _nowProvider;

  @override
  String get name => 'clock';

  @override
  String get description =>
      '查現在的日期時間（含時段：清晨/早上/中午/下午/傍晚/晚上/深夜/凌晨、星期、今天/明天/昨天日期），'
      '或用程式算天數（days_since=某日距今幾天、days_until=距某日幾天）。'
      '算天數一律用這個工具，不要心算。';

  @override
  List<AgentToolParamSpec> get paramSpecs => const [
        AgentToolParamSpec(
          name: 'mode',
          description: 'now | days_since | days_until',
          required: false,
          defaultValue: 'now',
        ),
        AgentToolParamSpec(
          name: 'date',
          description: 'days 模式必填：YYYY-MM-DD（也吃 YYYY/MM/DD、YYYYMMDD）',
          required: false,
        ),
      ];

  /// 解析 `YYYY-MM-DD` / `YYYY/MM/DD` / `YYYYMMDD` / `YYYY-MM-DD HH:mm`。
  /// 回 null＝格式不對（呼叫端給誠實錯誤，不猜）。
  static DateTime? parseDate(String raw) {
    final s = raw.trim();
    final m = RegExp(r'^(\d{4})[-/]?(\d{1,2})[-/]?(\d{1,2})(?:[\sT]+(\d{1,2}):(\d{2}))?$')
        .firstMatch(s);
    if (m == null) return null;
    final y = int.parse(m.group(1)!);
    final mo = int.parse(m.group(2)!);
    final d = int.parse(m.group(3)!);
    final hh = m.group(4) == null ? 0 : int.parse(m.group(4)!);
    final mi = m.group(5) == null ? 0 : int.parse(m.group(5)!);
    if (mo < 1 || mo > 12 || d < 1 || d > 31) return null;
    final dt = DateTime(y, mo, d, hh, mi);
    // DateTime 會把 2/30 滾成 3/2——滾了＝輸入非法
    if (dt.year != y || dt.month != mo || dt.day != d) return null;
    return dt;
  }

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final mode = (args['mode']?.toString().trim().isNotEmpty == true)
        ? args['mode'].toString().trim()
        : 'now';
    final now = _nowProvider();

    if (mode == 'now') {
      final tomorrow = now.add(const Duration(days: 1));
      final yesterday = now.subtract(const Duration(days: 1));
      final content = '現在：${AgentLoopPromptBuilder.nowLabel(now)}\n'
          '今天＝${_md(now)}；明天＝${_md(tomorrow)}；昨天＝${_md(yesterday)}\n'
          '時段：${AgentLoopPromptBuilder.dayPeriodLabel(now)}';
      return AgentToolResult.success(content, metadata: {
        'now': now.toIso8601String(),
        'period': AgentLoopPromptBuilder.dayPeriodLabel(now),
      });
    }

    if (mode == 'days_since' || mode == 'days_until') {
      final raw = args['date']?.toString() ?? '';
      if (raw.trim().isEmpty) {
        return AgentToolResult.failure(
          '$mode 需要 date 參數（YYYY-MM-DD）',
          toolName: name,
        );
      }
      final target = parseDate(raw);
      if (target == null) {
        return AgentToolResult.failure(
          'date 格式無法辨識：「$raw」——請用 YYYY-MM-DD',
          toolName: name,
        );
      }
      // 以「日」為單位算（去掉時分），才不會 23:59 vs 00:01 差一天
      final today = DateTime(now.year, now.month, now.day);
      final targetDay = DateTime(target.year, target.month, target.day);
      final diff = mode == 'days_since'
          ? today.difference(targetDay).inDays
          : targetDay.difference(today).inDays;
      final label = _md(target);
      final content = mode == 'days_since'
          ? '$label 距今 ${diff.abs()} 天（${diff < 0 ? '在未來' : diff == 0 ? '就是今天' : '已過去'}）'
          : '距離 $label 還有 ${diff.abs()} 天（${diff < 0 ? '已經過了' : diff == 0 ? '就是今天' : '在未來'}）';
      return AgentToolResult.success(content, metadata: {
        'days': diff,
        'target': targetDay.toIso8601String().substring(0, 10),
        'today': today.toIso8601String().substring(0, 10),
      });
    }

    return AgentToolResult.failure('未知 mode：「$mode」（可用 now/days_since/days_until）',
        toolName: name);
  }

  static String _md(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}'
      '（${d.month} 月 ${d.day} 日）';
}
