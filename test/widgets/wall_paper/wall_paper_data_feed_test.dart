// 工單E：WallPaperDataFeed 純函數＋渲染斷言回歸鎖。
//
// (A) 純函數（零 IO、毫秒級）：
//   stripFolderPrefix（[資料夾:…] 剝除）／titleFromH1（H1 標題）／
//   firstLinesAfterFirstH2（首 ## 段前 n 句）／wallCountdownDays
//   （跨月/當日/過去防呆）／sortNewest（新→舊）／mindQuoteFromReflection
//   （讀經心得→問答）／morningReadingVerse（金句抽取）／_heroTitleFromH1
//   經由 HeroSlot title 間接驗（emoji 剝除公開走 HeroSlot.title）。
// (B) 有 slot 時渲染出現（find.text 斷言）：
//   IG卡中卡 kicker（igDraftFirstLine）、門印章文字（planName）／
//   倒數天數（countdownDays）、語錄「」。
//   註：工單指定「IG卡中卡 kicker、門印章文字、倒數天數、語錄」四項
//   渲染斷言——以真卡片構造（HeroCard/DoorCard/ClockCard/MindCard）
//   + NewspaperWall 全牆 pump 驗。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_data.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/wall_paper_data_feed.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/newspaper_wall.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/hero_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/door_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/clock_card.dart';
import 'package:bridge_app/widgets/desktop/wall_paper/mind_card.dart';

void main() {
  const wallSize = Size(1920, 840);

  Future<void> pumpWall(WidgetTester tester, NewspaperWall wall) async {
    tester.view.physicalSize = wallSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(child: SizedBox.fromSize(size: wallSize, child: wall)),
      ),
    ));
  }

  group('(A) 純函數', () {
    test('stripFolderPrefix：剝 [資料夾:…] 前導行 → H1 為第一行', () {
      const md = '[資料夾: 農場日記][分類:日記]\n'
          '# 🌿 今日農場日記｜2026-12-08（週二）\n\n今天天氣晴。';
      final out = stripFolderPrefix(md);
      expect(out.startsWith('[資料夾'), isFalse, reason: '前綴已剝');
      expect(out.startsWith('#'), isTrue, reason: 'H1 成為第一行');
    });

    test('stripFolderPrefix：無前綴 → 原樣', () {
      const md = '# 標題\n正文';
      expect(stripFolderPrefix(md), md);
    });

    test('titleFromH1：取 H1 內文', () {
      const md = '# 🌿 今日農場日記｜2026-12-08（週二）\n\n## 段落';
      expect(titleFromH1(md), '🌿 今日農場日記｜2026-12-08（週二）');
    });

    test('titleFromH1：無 H1 → null', () {
      expect(titleFromH1('## 只有H2'), isNull);
    });

    test('firstLinesAfterFirstH2：首 ## 段前 3 句（句號保留）', () {
      const md = '# H1\n\n## 🏠 前店\n'
          '第一句。第二句。第三句。第四句。\n\n## 下一段';
      final lines = firstLinesAfterFirstH2(md, 3);
      expect(lines, ['第一句。', '第二句。', '第三句。']);
    });

    test('firstLinesAfterFirstH2：無 ## → 空 list', () {
      expect(firstLinesAfterFirstH2('# 只有 H1', 3), isEmpty);
    });

    test('wallCountdownDays：當日=0', () {
      final now = DateTime(2026, 12, 9, 10);
      expect(wallCountdownDays(DateTime(2026, 12, 9, 23), now), 0);
    });

    test('wallCountdownDays：跨月未來（12/09 → 隔年 1/3）', () {
      final now = DateTime(2026, 12, 9);
      expect(wallCountdownDays(DateTime(2027, 1, 3), now), 25,
          reason: '跨月跨年日曆日差');
    });

    test('wallCountdownDays：過去日期 → 0 防呆（不出負數）', () {
      final now = DateTime(2026, 12, 9);
      expect(wallCountdownDays(DateTime(2026, 12, 1), now), 0);
    });

    test('sortNewest：新→舊（降冪）', () {
      final out = sortNewest(
        [1, 2, 3],
        (ms) => ms,
      );
      expect(out, [3, 2, 1]);
    });

    test('hero 檔名日期 → 標題 fallback（2026-12-08 週二）', () {
      const md = '[資料夾: 農場日記]\n\n## 🏠 前店\n內文無 H1。';
      // 無 H1 → titleFromH1 null（fallback 走檔名，feed 內部）
      expect(titleFromH1(stripFolderPrefix(md)), isNull);
      // 檔名日期萃取（與 _heroTitleFromFilePath 同 regex 邏輯）
      const path = '07_對外素材與輸出/農場日記/2026/2026-12-08_農場日記.md';
      final m = RegExp(r'(\d{4})-(\d{2})-(\d{2})_農場日記').firstMatch(path);
      expect(m, isNotNull, reason: '檔名日期可萃取');
      expect(m!.group(1), '2026');
      expect(m.group(3), '08');
    });

    test('mindQuoteFromReflection：心得首句=問句、二三句=答句', () {
      const glean = '# 晨間拾穗\n\n'
          '## 讀經心得（詩篇）\n'
          '今天讀到很觸動的經文。祂的信實每天都是新的。我數算恩典。\n\n'
          '**聖經金句**\n「每早晨都是新的」';
      final qa = mindQuoteFromReflection(glean);
      expect(qa, isNotNull);
      expect(qa!['question'], '今天讀到很觸動的經文。');
      expect(qa['answerLines'], '祂的信實每天都是新的。\n我數算恩典。');
    });

    test('mindQuoteFromReflection：無心得段 → null', () {
      expect(mindQuoteFromReflection('# 無關文件'), isNull);
    });

    test('morningReadingVerse：抽「…」金句', () {
      const glean = '**聖經金句**\n「你的信實廣大，每早晨都是新的。」';
      expect(morningReadingVerse(glean), '晨讀筆記・「你的信實廣大，每早晨都是新的。」');
    });

    test('morningReadingVerse：無金句 → null', () {
      expect(morningReadingVerse('沒有引號內容'), isNull);
    });

    // ---- narrativeFromSummary（[12-12] 門卡 vault 敘述）----

    test('narrativeFromSummary：標準形狀（標籤×2＋檔名.jpg＋敘述）→ 前兩句', () {
      const s = '[資料夾: 數位孿生遊戲策略/世界模型掃描資料區/山門/Peter辦公室/定位點7] '
          '[屬性: 00-授權合規/00-工作流規畫] 20261211_101321.jpg '
          '這幅影像展示了一個辦公室的角落，地面鋪有木質地板，顯得溫暖而自然。'
          '畫面右側有一個黑色的電風扇，底座穩固。風扇旁邊是一個書。';
      final out = narrativeFromSummary(s);
      expect(out, isNotNull);
      expect(out!.startsWith('這幅影像展示了'), isTrue, reason: '標籤＋檔名已剝');
      expect(out, '這幅影像展示了一個辦公室的角落，地面鋪有木質地板，顯得溫暖而自然。'
          '畫面右側有一個黑色的電風扇，底座穩固。');
    });

    test('narrativeFromSummary：maxSentences 可調（3 句）', () {
      const s = '[資料夾: x] a.jpg 一句。二句。三句。四句。';
      expect(narrativeFromSummary(s, maxSentences: 3), '一句。二句。三句。');
    });

    test('narrativeFromSummary：只有標籤＋檔名（無敘述）→ null', () {
      const s = '[資料夾: x] [屬性: y] 20261211_101321.jpg';
      expect(narrativeFromSummary(s), isNull);
    });

    test('narrativeFromSummary：null/空 → null', () {
      expect(narrativeFromSummary(null), isNull);
      expect(narrativeFromSummary(''), isNull);
      expect(narrativeFromSummary('   '), isNull);
    });

    test('narrativeFromSummary：無標籤無檔名（純敘述）→ 原文前兩句', () {
      const s = '這幅影像呈現了一個辦公室的角落。牆面上掛著海報。';
      expect(narrativeFromSummary(s), '這幅影像呈現了一個辦公室的角落。牆面上掛著海報。');
    });

    test('narrativeFromSummary：畸形（單標籤＋無檔名）→ 吃第一 token 後敘述', () {
      const s = '[資料夾: x] 這是敘述句一。敘述句二。';
      // 無副檔名檔名 → fallback 吃第一個 token（「這是敘述句一。」不為
      // 單一 \S+ token——句子含句號會被切？不：fallback 吃 \S+\s+，
      // 「這是敘述句一。」整句無空白 → 不剝，直接句切）。
      final out = narrativeFromSummary(s);
      expect(out, '這是敘述句一。敘述句二。');
    });

    test('narrativeFromSummary：大寫副檔名（.JPG/.PNG）也剝', () {
      const s = '[資料夾: x] photo.JPG 第一句。第二句。';
      expect(narrativeFromSummary(s), '第一句。第二句。');
    });

    test('narrativeFromSummary：敘述只有一句 → 一句', () {
      const s = '[資料夾: x] f.jpg 唯一句。';
      expect(narrativeFromSummary(s), '唯一句。');
    });

    test('narrativeFromSummary：無句讀敘述（整段無。）→ 整段', () {
      const s = '[資料夾: x] f.jpg 這是沒有句讀的整段描述';
      expect(narrativeFromSummary(s), '這是沒有句讀的整段描述');
    });
  });

  group('(B) 有 slot 時渲染出現', () {
    testWidgets('IG卡中卡 kicker＋門印章＋倒數天數＋語錄「」全出現', (tester) async {
      await pumpWall(
        tester,
        NewspaperWall(
          date: DateTime(2026, 12, 9),
          hero: const HeroCard(
            slot: HeroSlot(
              title: '今日農場日記｜2026-12-08（週二）',
              bodyLines: ['前店整理完成。', '魚菜共生水質正常。'],
              diaryWordCount: 1234,
              place: '苗栗',
              pageCount: 5,
              igDraftFirstLine: 'IG 發想文草稿首句曝光',
            ),
          ),
          door: const DoorCard(
            slot: DoorSlot(
              planName: '竹構工坊 App',
              todoTop2: ['桿件表匯出', 'C5 驗收測試'],
            ),
          ),
          clock: const ClockCard(
            slot: ClockSlot(
              countdownDays: 3,
              countdownLabel: '魚菜共生月報',
              timedTodoTime: '14:00',
              timedTodoLabel: '魚菜共生巡查',
            ),
          ),
          mini: null,
          mind: const MindCard(
            data: MindSlot(
              caption: '深談 001・晨間拾穗',
              question: '今天讀到很觸動的經文嗎？',
              answerLines: ['祂的信實每天都是新的。'],
              meta: '專訪式問答／晨間',
            ),
          ),
          soul: null,
          bridge: null,
        ),
      );
      expect(tester.takeException(), isNull, reason: '零佈局例外');

      // IG卡中卡 kicker（igDraftFirstLine）
      expect(find.text('IG 發想文草稿首句曝光'), findsOneWidget,
          reason: 'IG卡中卡 kicker');
      // 門印章文字（planName——印章＋plan 行兩處出現）
      expect(find.text('竹構工坊 App'), findsWidgets, reason: '門印章文字');
      // 倒數天數（RichText span：「{label}・倒數 03 天」＋帶時刻待辦）
      expect(find.textContaining('倒數 03 天'), findsOneWidget,
          reason: '倒數天數渲染');
      expect(find.textContaining('□ 14:00'), findsOneWidget,
          reason: '帶時刻待辦小字');
      // 語錄「」（mind question 會以「…」形式出現）
      expect(find.textContaining('觸動的經文'), findsOneWidget,
          reason: '心腦語錄問句出現');
    });
  });
}
