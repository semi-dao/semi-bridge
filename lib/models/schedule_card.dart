// H4 2026-10-08 — 排程任務卡 model
// Hermes 43 cron jobs（28 啟用）重現為專案頁任務卡（Phase H spec §4）
// 「生活類排程要有溫度有反饋——不是冷冰冰數據與完成燈號」
import 'conversation.dart';

class ScheduleCard {
  final String id;
  final String name;

  /// cron 表達式或 interval/once 描述
  final String rawSchedule;

  /// 人類可讀時間（中文）——「每天 07:30」「每週六 08:30」「一次性 2026-10-08 18:00」
  final String humanSchedule;

  /// 溫度維度：工作卡看進度，生活卡看心意（Blue 開放設計題的初步答案）
  final ScheduleWarmth warmth;

  /// 生活卡的心意一行（工作卡為 null——用功能描述）
  final String? warmLine;

  /// 下次觸發（估算；once=排定時間）
  final DateTime? nextRun;

  /// [SPEC §8.6 2026-11-12] 前次執行成敗（真相源=Hermes jobs.json last_status）
  final bool lastRunOk;

  /// 前次執行時間
  final DateTime? lastRunAt;

  /// 失敗原因（成功=null）
  final String? lastRunError;

  /// [SPEC §9.5 按鈕③地基 2026-11-24] 排程是否上線（jobs.json enabled）。
  /// 下架任務留在面板顯示下架態——taskList handler 帶出給手機。
  final bool enabled;

  /// [Blue 12-29 行事曆卡] 類型（store JSON 可選欄 `category`；舊資料無此欄＝null，
  /// 由行事曆端 inferCategory 關鍵詞推斷）。向後相容：不寫入、不改序列化。
  final String? category;

  /// [Blue 12-29 行事曆卡] 綁定的 skills（類型推斷線索；store 原欄位 `skills`）
  final List<String> skills;

  /// [Blue 12-29 行事曆卡] 腳本檔名（類型推斷線索；store 原欄位 `script`）
  final String? script;

  const ScheduleCard({
    required this.id,
    required this.name,
    required this.rawSchedule,
    required this.humanSchedule,
    required this.warmth,
    this.warmLine,
    this.nextRun,
    this.lastRunOk = true,
    this.lastRunAt,
    this.lastRunError,
    this.enabled = true,
    this.category,
    this.skills = const [],
    this.script,
  });

  /// [SPEC §8.3/8.6] 轉 TaskCardData——任務卡出生自綁討論串用（桌面手機同源）
  TaskCardData toTaskCardData() => TaskCardData(
        id: id,
        name: name,
        kind: 'scheduled',
        schedule: humanSchedule,
        nextRunAt: nextRun?.toIso8601String(),
        lastRunOk: lastRunOk,
        lastRunError: lastRunError,
      );
}

/// 溫度維度——生活與工作在同一面板共存的方式
enum ScheduleWarmth {
  /// 生活／儀式：安靜時刻、生日約定、六個月之約、體力帳關懷…
  life,

  /// 維運／工作：看門狗、清理、稽核、更新偵測…
  work;

  static ScheduleWarmth fromName(String? s) =>
      s == 'life' ? ScheduleWarmth.life : ScheduleWarmth.work;
}
