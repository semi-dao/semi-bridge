// [2026-12-08 五環節版位落地·刀一] 選題去重公式回歸鎖（三條）：
//   (a) 8 筆同群只進 2——同來源群（父目錄＋檔名去日期後綴主幹）
//       一面牆最多 2 筆
//   (b) 順延不丟——超額項不從池中消失，後頁 _slice 重跑配額時接手
//   (c) 他群不動——不同父目錄/不同主幹的項不受配額影響
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/now/now_wall.dart';

void main() {
  Map<String, dynamic> item(String path, {int ts = 0}) =>
      <String, dynamic>{'path': path, 'ts': ts, 'kind': 'text'};

  group('[刀一] wallDedupGroupKey 群鑰', () {
    test('同主幹去日期後綴＝同群', () {
      expect(
        wallDedupGroupKey(item('/vault/diary/隨筆_2026-12-07.md')),
        wallDedupGroupKey(item('/vault/diary/隨筆_2026-12-06.md')),
      );
      expect(
        wallDedupGroupKey(item('/vault/diary/隨筆_2026-12-07.md')),
        equals('diary/隨筆'),
      );
    });

    test('不同父目錄＝不同群；同日期但不同主幹＝不同群', () {
      expect(
        wallDedupGroupKey(item('/vault/diary/隨筆_2026-12-07.md')),
        isNot(wallDedupGroupKey(item('/vault/notes/隨筆_2026-12-07.md'))),
      );
      expect(
        wallDedupGroupKey(item('/vault/diary/晨間_2026-12-07.md')),
        isNot(wallDedupGroupKey(item('/vault/diary/夜間_2026-12-07.md'))),
      );
    });
  });

  group('[刀一] wallDedupPage 去重公式', () {
    test('(a) 8 筆同群只進 2——超額全數攔下', () {
      final same = List.generate(
          8, (i) => item('/vault/diary/隨筆_2026-12-0${i + 1}.md'));
      final out = wallDedupPage(same, same);
      expect(out.length, 2, reason: '同群配額=2，8 筆只放行最前 2 筆');
      expect(out.first['path'], '/vault/diary/隨筆_2026-12-01.md');
      expect(out.last['path'], '/vault/diary/隨筆_2026-12-02.md');
    });

    test('(b) 順延不丟——超額項後頁重跑配額時接手', () {
      // 池：8 筆同群 + 4 筆他群（新→舊混排：前 8 同群，後 4 他群）
      final pool = [
        ...List.generate(
            8, (i) => item('/vault/diary/隨筆_2026-12-0${i + 1}.md')),
        ...List.generate(4, (i) => item('/vault/notes/筆記${i + 1}.md')),
      ];
      // 頁0＝前 8 筆（全同群）→ 只留 2，補位從池尾他群拉滿可用額
      // （池只剩 4 筆他群可補 → 頁滿度 6＝供給上限，非丟棄）
      final page0 = wallDedupPage(pool.sublist(0, 8), pool, backfillFrom: 8);
      expect(page0.length, 6, reason: '2 同群＋4 他群補位＝池供給上限（補位不造假）');
      final diaryCount = page0
          .where((f) => (f['path'] as String).contains('diary'))
          .length;
      expect(diaryCount, 2, reason: '同群上限 2 依舊成立（補位只拉他群）');

      // 順延驗證：同群第 3+8 筆沒有消失——模擬「後頁取池序 2..6」，
      // 隨筆_03..08 落在池 2..8。後頁的 pageItems 若包含這些項，
      // 後頁配額重新起算（每頁獨立 seen）→ 隨筆可再進 2 筆。
      final page1Items = pool.sublist(2, 6); // 隨筆_03..06（新→舊池序）
      final page1 = wallDedupPage(page1Items, pool);
      expect(page1.length, 2, reason: '後頁重跑配額：隨筆_03..04 進場（後頁自己≤2）');
      expect(page1.any((f) => f['path'] == '/vault/diary/隨筆_2026-12-03.md'),
          isTrue,
          reason: '順延項在後頁被消費＝沒被丟棄');
    });

    test('(c) 他群不動——配額互不干擾', () {
      final pool = [
        ...List.generate(
            5, (i) => item('/vault/diary/隨筆_2026-12-0${i + 1}.md')),
        ...List.generate(5, (i) => item('/vault/notes/筆記${i + 1}.md')),
        // IG 群：三筆各自主幹（無日期後綴）→ 三個獨立群
        item('/vault/ig/限動.png'),
        item('/vault/ig/貼文.png'),
        item('/vault/ig/推廣.png'),
      ];
      // 頁＝13 筆全量（perPage 大於池）：日記群 5→2、筆記群 5→5、IG 三獨立群全保留
      final out = wallDedupPage(pool, pool);
      expect(
          out.where((f) => (f['path'] as String).contains('diary')).length, 2);
      expect(
          out.where((f) => (f['path'] as String).contains('notes')).length, 5,
          reason: '他群（筆記）不受日記群配額影響');
      expect(out.where((f) => (f['path'] as String).contains('ig')).length, 3,
          reason: '他群（IG 三獨立主幹）原樣保留');
    });

    test('空頁零行為（fail-open）', () {
      expect(wallDedupPage(const [], const []), isEmpty);
    });
  });

  // [12-08 洗版刀] 蒸餾線索：掃描圖抓出「真相源每日條目 | 2026-12-07」同文案
  // 在牆面重複 5~6 次——路徑群鑰漏網（目錄制每日一檔，不同檔同標題）。
  // 標題群鑰回歸鎖：(a) 同文案不同檔→同群限額2 (b) 日期 token 歸一化
  // (c) 標題取不到→fallback 路徑鑰行為不退回
  group('[洗版刀] 標題群鑰', () {
    test('wallTitleKey 消滅日期 token 差異', () {
      expect(wallTitleKey('真相源每日條目 | 2026-12-07'),
          wallTitleKey('真相源每日條目|2026-12-01'));
      expect(wallTitleKey('農場日記 2026年12月7日'), wallTitleKey('農場日記'));
      expect(wallTitleKey(''), isEmpty);
    });
    test('空白分隔日期格式（策劃室日更病根）同樣拍平', () {
      // Blue 抓包：策劃室日更 ×40 洗版——檔名底稿「策劃室日更_2026-12-08.md」
      // 經 plainFileTitle 底線轉空格 → 「策劃室日更 2026 12 08」逃過日期正則
      expect(wallTitleKey('策劃室日更 2026 12 08'),
          wallTitleKey('策劃室日更 2026 12 07'));
      expect(wallTitleKey('策劃室日更_2026-12-08'),
          wallTitleKey('策劃室日更 2026-12-07'));
      expect(wallTitleKey('SABRE 2026.12.08'), wallTitleKey('SABRE|20261207'));
    });
    test('同文案不同檔（目錄制每日一檔）→ 同群限額 2', () {
      final pool = List.generate(
          6, (i) => item('/vault/entries/2026-12-0${i + 1}.md'));
      // titleOf 模擬檔內標題：每檔首行都是「真相源每日條目 | <該檔日期>」
      final out = wallDedupPage(pool, pool,
          titleOf: (f) =>
              '真相源每日條目 | ${(f['path'] as String).split('/').last.replaceAll('.md', '')}');
      expect(out.length, 2, reason: '同標題 6 檔 → 一面牆只進 2');
    });
    test('titleOf 缺省（未預取）→ fallback 路徑群鑰', () {
      final pool = List.generate(
          4, (i) => item('/vault/diary/隨筆_2026-12-0${i + 1}.md'));
      // 不傳 titleOf：行為與舊版全同（同目錄同主幹限額 2）
      expect(wallDedupPage(pool, pool).length, 2);
    });
    test('priorPages 全牆配額——前頁已上牆同群項計入本頁配額', () {
      // Blue 抓包病根：逐頁配額各自歸零＝每頁都看到同文案（面1~5 各有1筆）
      final pool = List.generate(
          12, (i) => item('/vault/entries/2026-12-${(i % 9) + 1}.md'));
      String titleOf(Map<String, dynamic> f) =>
          '真相源每日條目 | ${(f['path'] as String).split('/').last.replaceAll('.md', '')}';
      // 面0：無前頁 → 照常進 2
      final p0 = wallDedupPage(pool.sublist(0, 5), pool,
          backfillFrom: 5, titleOf: titleOf);
      expect(p0.length, 2, reason: '面0 同群限額 2（其餘補位）');
      // 面1：priorPages=前5筆全計配額 → 同群 0 筆再進（2 已額滿）
      final p1 = wallDedupPage(pool.sublist(5, 10), pool,
          backfillFrom: 10, priorPages: pool.sublist(0, 5), titleOf: titleOf);
      expect(p1.where((f) => titleOf(f).startsWith('真相源每日條目')).length, 0,
          reason: '全牆配額：前頁已見 2 筆，本頁同群必須 0');
    });
  });

  // [12-08 六欄收尾·刀2] 英文標題拍平規則（DGX Spark 系洗版收斂）：
  // cron 產出檔每份尾綴序號/版本/日期不同但主體同文案，且大小寫漂移——
  // 舊鑰只吃數字日期 → 群鑰各自獨立 ×N 洗版。新規則三刀：
  //   ① 大小寫歸一（Dgx/dgx 同鑰）
  //   ② 尾綴戳消滅（#001/_01/v1/v1.2.1/-v3）
  //   ③ 井號前綴剝除（markdown 標題殘留「#DGX Spark」）
  // 樣本來源＝farm-data/docs/ceo 真實檔名（AMMO_001 / daily_001 /
  // skill-scout-2026-07-18 / IG_LoRA_v3 / reminder-*-rule-v1）。
  group('[刀2] 英文標題拍平（DGX Spark 系洗版收斂）', () {
    test('① 大小寫歸一——DGX Spark 大小寫漂移＝同鑰', () {
      expect(wallTitleKey('DGX Spark Report'),
          wallTitleKey('dgx spark report'));
      expect(wallTitleKey('#DGX Spark 每日戰報'),
          wallTitleKey('#dgx spark 每日戰報'));
      expect(wallTitleKey('Dgx Spark Status'), wallTitleKey('DGX SPARK STATUS'));
    });

    test('② 尾綴序號/版本戳消滅——cron 系列檔各戳不同但主體同文案', () {
      // 真實形態：shopee-radar 彈藥系（AMMO_001 → AMMO_002 …）
      expect(wallTitleKey('客戶開發彈藥 #001｜三家 A 級候選深掃報告'),
          wallTitleKey('客戶開發彈藥 #002｜三家 A 級候選深掃報告'));
      // daily_001（底線流水號，經 plainFileTitle 底線轉空格）
      expect(wallTitleKey('蝦皮雷達｜每日情報 #001（2026-12-01）'),
          wallTitleKey('蝦皮雷達｜每日情報 #002（2026-12-02）'));
      // 版本戳：v1 / v1.2.1 / v3（中段或字尾版號——IG_LoRA_v3 形態）
      expect(wallTitleKey('IG LoRA 盲測素材 v1'),
          wallTitleKey('IG LoRA 盲測素材 v3'));
      expect(wallTitleKey('開光補測報告 v1.2.1'),
          wallTitleKey('開光補測報告 v1.2.2'));
      // 純序號尾綴（_01 形態，底線已被分隔規則吃掉前先剝戳）
      expect(wallTitleKey('戰報_01'), wallTitleKey('戰報_02'));
    });

    test('②b 日期尾綴＋英文主體（skill-scout 週報系）＝同群', () {
      expect(wallTitleKey('weekly skill scout report 2026-07-18'),
          wallTitleKey('weekly skill scout report 2026-07-25'));
      expect(wallTitleKey('週日 Skill 偵察報告 | 2026-12-05'),
          wallTitleKey('週日 Skill 偵察報告 | 2026-11-28'));
    });

    test('③ 井號前綴剝除——markdown 標題殘留不造成假差異', () {
      expect(wallTitleKey('#DGX Spark'), wallTitleKey('DGX Spark'));
      expect(wallTitleKey('### 戰報'), wallTitleKey('戰報'));
    });

    test('主體真的不同＝仍不同鑰（不過度拍平）', () {
      expect(wallTitleKey('DGX Spark 每日戰報'),
          isNot(wallTitleKey('DGX Spark 每週戰報')));
      expect(wallTitleKey('IG LoRA v1'), isNot(wallTitleKey('CosyVoice v1')));
      // 中文主體大小寫規則零影響（中文無大小寫）
      expect(wallTitleKey('真相源每日條目 | 2026-12-07'),
          wallTitleKey('真相源每日條目 | 2026-12-01'));
    });

    test('端到端：DGX Spark 系列 ×5 → 同群限額 2（洗版收斂）', () {
      // 模擬活體 OCR 實錄：同主體（dgx spark 戰報）不同大小寫/戳/日期
      // 的 5 檔洗版——全部拍平成同群鑰
      final pool = [
        item('/vault/ops/dgx-spark-戰報-2026-12-04.md'),
        item('/vault/ops/DGX_SPARK_戰報_2026-12-05.md'),
        item('/vault/ops/dgx spark 戰報_01.md'),
        item('/vault/ops/DGX Spark 戰報 #3.md'),
        item('/vault/ops/dgx-spark-戰報-v2.md'),
      ];
      final out = wallDedupPage(pool, pool,
          titleOf: (f) => (f['path'] as String).split('/').last);
      expect(out.length, 2, reason: '5 檔 DGX Spark 系洗版→同群只進 2');
    });
  });
}
