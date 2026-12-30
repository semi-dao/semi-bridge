// [Blue 12-29 令] 排程類型六色表——首頁行事曆卡的「排程依類型編顏色」真相源。
//
// 類型由名稱／skills／script 關鍵詞推斷（inferCategory）；ScheduleCard 若帶
// category 欄位（store JSON 可選欄）則優先。顏色對應走 BridgeDSColors 既有
// 六個 accent token（scheduleCategoryColor），不另造顏色——主題包改版自動跟隨。
//
// 關鍵詞表維護規則：一條排程只能屬一類；多類命中時依 enum 順序先贏
// （system → farm → content → reflect → finance），其餘 other。

import 'package:flutter/material.dart' show Color, BuildContext;

import '../models/schedule_card.dart';
import '../theme/bridge_design_system.dart';

/// 排程類型（六類；順序＝推斷優先序，enum 順序即先贏序）
enum ScheduleCategory {
  system,
  farm,
  content,
  reflect,
  finance,
  other;

  /// 中文標籤（hover 提示／測試斷言用）
  String get label => switch (this) {
        system => '系統',
        farm => '農場',
        content => '內容',
        reflect => '反思',
        finance => '財務',
        other => '其他',
      };

  /// store JSON `category` 欄位值 ↔ enum（向後相容：舊 JSON 無此欄＝null）
  static ScheduleCategory? fromName(String? s) {
    if (s == null) return null;
    for (final c in ScheduleCategory.values) {
      if (c.name == s) return c;
    }
    return null;
  }
}

/// 關鍵詞表（依 enum 順序；命中即定類）。
/// 已對 2026-12-29 真實 store（47 條啟用）校準：skills 欄多為空、script 多為英文
/// 檔名（cleanup-hermes-sessions.sh / disk_watermark_watchdog.sh），故英文關鍵詞不可少。
const Map<ScheduleCategory, List<String>> _keywords = {
  ScheduleCategory.system: [
    'watchdog', '看門狗', '清理', '清道夫', 'session', '備份', '守門', '巡檢',
    '健康', '哨兵', '水位', '殘骸', '殘影', '稽核', '自動檢查', '修復', '健康哨兵',
    'cleanup', 'sweeper', 'sentinel', 'backup', 'health', 'reboot', 'net-health',
    'gateway', '守衛', '看守', '偵測', '巡邏', '更新檢查', '用量', '限流',
  ],
  ScheduleCategory.farm: [
    '農場', '巡查', '以利沙', '陽台', '天氣', '氣象', '魚菜', '竹構', 'farm',
    'weather', 'journal', 'aquaponic',
  ],
  ScheduleCategory.content: [
    'ig', '發文', '小劇場', '彙報', '拾穗', '內容', '發想', '週報', '圖卡', '素材',
    'glean', 'post', 'weekly-report', '小葵出道',
  ],
  ScheduleCategory.reflect: [
    '反思', '安靜時刻', '夢', '記憶壓縮', 'quiet', '回顧', '之約', '生日', '日記',
    'reflect', 'dream', 'memory', 'compress', '壓縮',
  ],
  ScheduleCategory.finance: [
    '股', 'token', '帳本', 'x402', '營收', '聯賽', '持倉', 'gumroad',
    'semidao', 'ots-', '錨定', '比特', 'revenue', 'ledger', 'proposal', '獵手',
  ],
};

/// 從 ScheduleCard 推斷類型。
///
/// 優先序：① card.category（store 顯式欄位）② 關鍵詞推斷（名稱＋skills＋script）
/// ③ other。純函數、可測。
ScheduleCategory inferCategory(ScheduleCard card) {
  final explicit = ScheduleCategory.fromName(card.category);
  if (explicit != null) return explicit;
  return inferCategoryFromText(
    name: card.name,
    skills: card.skills,
    script: card.script,
  );
}

/// 純文字推斷（名稱＋skills＋script 全部小寫拼接後比對）
ScheduleCategory inferCategoryFromText({
  required String name,
  List<String>? skills,
  String? script,
}) {
  final hay = StringBuffer()
    ..write(name)
    ..write(' ')
    ..write((skills ?? const <String>[]).join(' '))
    ..write(' ')
    ..write(script ?? '');
  final text = hay.toString().toLowerCase();
  for (final c in ScheduleCategory.values) {
    if (c == ScheduleCategory.other) break;
    final kws = _keywords[c];
    if (kws == null) continue;
    for (final kw in kws) {
      if (text.contains(kw)) return c;
    }
  }
  return ScheduleCategory.other;
}

/// 六類顏色——走 BridgeDSColors 既有 accent token（不另造顏色）。
///
/// 語意對應：系統＝藍（info）、農場＝綠（成功／生長）、內容＝洋紅（創作）、
/// 反思＝紫（沉澱）、財務＝黃（警示／價值）、其他＝灰（中性）。
/// light/dark 由 token 自帶，主題包改版自動跟隨。
Color scheduleCategoryColor(BuildContext context, ScheduleCategory c) {
  final ds = BridgeDSColors.of(context);
  return switch (c) {
    ScheduleCategory.system => ds.accentBlue,
    ScheduleCategory.farm => ds.accentGreen,
    ScheduleCategory.content => ds.accentMagenta,
    ScheduleCategory.reflect => ds.accentPurple,
    ScheduleCategory.finance => ds.accentYellow,
    ScheduleCategory.other => ds.textTertiary,
  };
}
