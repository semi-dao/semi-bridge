// 此刻牆內容萃取單一真相源回歸鎖（2026-12-02 搬家清單3）
//
// 鎖的是 gateway dreamList／手機時刻磚／桌面此刻帶三處共用的判讀：
// 空殼攔截、同文去重、一天一夢、標題萃取（內容為王令）。
// 測試注入 = LifeTreeStore.dbPathOverride（11-xx 教訓：絕不碰真庫）。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/life_tree/life_tree_store.dart';
import 'package:bridge_app/services/now/now_content.dart';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('now_content_test');
    LifeTreeStore.dbPathOverride = '${tmp.path}/ledger.db';
    LifeTreeStore.instance.dispose();
  });

  tearDown(() {
    LifeTreeStore.instance.dispose();
    LifeTreeStore.dbPathOverride = null;
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  void addDream(String conclusion, DateTime at,
      {String decision = 'maintain'}) {
    LifeTreeStore.instance.addDream(LifeTreeDream(
      branchType: 'agent_consensus',
      conclusion: conclusion,
      decision: decision,
      sourceClues: const [],
      companionIds: const [],
      createdAt: at,
    ));
  }

  group('pickRecentRealDreams', () {
    test('空殼結論（無養分卡/本場無顯著偏差）攔截', () {
      addDream('（本場無顯著偏差）無養分卡', DateTime(2026, 12, 2, 2));
      addDream('（無養分卡：沒有可提煉的教訓）', DateTime(2026, 12, 1, 2));
      addDream('真實教訓：宣稱看到不等於真的看到', DateTime(2026, 11, 30, 2));
      final picked = pickRecentRealDreams(limit: 3);
      expect(picked, hasLength(1));
      expect(picked.first['conclusion'], contains('真實教訓'));
    });

    test('同 conclusion 去重——同文多筆只留一筆', () {
      addDream('同一場夢拆兩張卡', DateTime(2026, 12, 2, 1));
      addDream('同一場夢拆兩張卡', DateTime(2026, 12, 2, 2));
      final picked = pickRecentRealDreams(limit: 5);
      expect(picked, hasLength(1));
    });

    test('一天一夢——同日多張真卡取最新一筆代表當天', () {
      addDream('白天的夢（早）', DateTime(2026, 12, 1, 1));
      addDream('白天的夢（晚）', DateTime(2026, 12, 1, 23));
      addDream('昨天的夢', DateTime(2026, 11, 30, 12));
      final picked = pickRecentRealDreams(limit: 5);
      expect(picked, hasLength(2));
      // 12/1 代表＝最新那筆
      expect(picked.first['conclusion'], contains('晚'));
    });

    test('時間新→舊排序', () {
      addDream('後天的夢', DateTime(2026, 12, 2, 12));
      addDream('前天的夢', DateTime(2026, 11, 29, 12));
      final picked = pickRecentRealDreams(limit: 5);
      expect(picked[0]['conclusion'], contains('後天'));
      expect(picked[1]['conclusion'], contains('前天'));
    });

    test('[真庫實證] 跨天同一教訓（全文尾注略異）萃取後撞標題→只留最新一場',
        () {
      // 11-30 與 12-01 夢到同教訓：主文相同、尾注（近期例日期）不同——
      // 全文去重與一天一夢都攔不住，標題級去重攔得住。
      addDream('工具連續失敗——先查參數再重試（近期例：11/30）',
          DateTime(2026, 11, 30, 23));
      addDream('工具連續失敗——先查參數再重試（近期例：12/01）',
          DateTime(2026, 12, 1, 18));
      addDream('另一場不一樣的夢', DateTime(2026, 11, 29, 10));
      final picked = pickRecentRealDreams(limit: 3);
      final headlines =
          picked.map((d) => dreamHeadline(d['conclusion'])).toList();
      expect(headlines.toSet().length, headlines.length,
          reason: '磚面標題不得重複（Blue 同文案紅線）');
      expect(headlines.any((h) => h.contains('不一樣')), isTrue);
      // 撞標題者留最新那場
      expect(
          picked.firstWhere((d) => dreamHeadline(d['conclusion']).contains('工具'))['createdAt'],
          contains('2026-12-01'));
    });

    test('空池 fail-open 回空表不炸', () {
      expect(pickRecentRealDreams(limit: 3), isEmpty);
    });
  });

  group('dreamHeadline 標題萃取（內容為王令）', () {
    test('前綴鏈全剝：[標記] + 深夢想到：', () {
      expect(
        dreamHeadline('[已用於白天·升級] 深夢想到：口頭做到了不等於系統讀到了'),
        '口頭做到了不等於系統讀到了',
      );
    });

    test('編號開頭也剝（1. / 一、）', () {
      expect(dreamHeadline('1. 路徑要查真相源'), '路徑要查真相源');
      expect(dreamHeadline('二、布點要覆蓋'), '布點要覆蓋');
    });

    test('取第一個標點前（≤18字）', () {
      expect(dreamHeadline('先看見，再動手。這是核心。'), '先看見');
    });

    test('超長無標點→截 18 字加…,空內容回退文案', () {
      final long = '一二三四五六七八九十一二三四五六七八九十';
      final h = dreamHeadline(long);
      expect(h.length, lessThanOrEqualTo(19));
      expect(dreamHeadline(''), '最近的一場夢');
    });
  });

  test('dreamDateShort / dreamDecisionLabel', () {
    expect(dreamDateShort('2026-12-02T10:00:00.000'), isNotEmpty);
    expect(dreamDecisionLabel('escalate_to_user'), '上呈拍板');
    expect(dreamDecisionLabel(''), '—');
  });
}
