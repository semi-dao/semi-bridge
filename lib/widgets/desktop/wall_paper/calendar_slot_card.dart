// [Blue 12-29 令] 報紙牆 03 鐘擺槽＝行事曆整欄。
// 殼沿用 ClockCard 版型：紙底（_SlotShell 給）＋前景 Padding(16,14,16,12)
// ＋WallSectionLabel.ember 貼頂＋Expanded 塞 HomeCalendarCard(fill)。
// ClockCard 的「03 鐘擺／提醒與時間」標籤由此卡接手，牆面標籤不丟。
import 'package:flutter/widgets.dart';

import '../../../theme/bridge_design_system.dart';
import '../../home/home_calendar_card.dart';
import 'wall_story_styles.dart';


class CalendarSlotCard extends StatelessWidget {
  const CalendarSlotCard({super.key, this.nowOverride});

  /// 測試注入固定時刻；default＝HomeCalendarCard 內部 DateTime.now。
  final DateTime? nowOverride;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const WallSectionLabel.ember(number: '03', text: '鐘擺／提醒與時間'),
          const SizedBox(height: 10),
          Expanded(
            child: HomeCalendarCard(
              fill: true,
              nowOverride: nowOverride,
              embed: true, // 殼已給紙底＋內距，卡內不再自畫卡殼
            ),
          ),
        ],
      ),
    );
  }
}

