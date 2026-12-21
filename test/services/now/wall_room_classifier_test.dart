import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/now/wall_room_classifier.dart';

/// [六房欄位化·刀1] 歸房純函數題庫——路徑語彙取自 asset_index 真實採樣
/// （2026-12-08 35 筆隨機樣），非想像題。
void main() {
  group('歸房 classifyRoomForWall', () {
    test('memories 目錄直取最高權', () {
      expect(
          classifyRoomForWall(
              '/x/memories/doors/1786293953310618_2.md',
              ext: 'md'),
          'doors');
      expect(
          classifyRoomForWall(
              '/x/memories/heartmind/1.md',
              ext: 'md'),
          'heartMind');
      expect(
          classifyRoomForWall(
              '/x/memories/fraile/1785681946892717_1.md',
              ext: 'md'),
          'fraile');
    });

    test('手機上傳圖→水流', () {
      expect(
          classifyRoomForWall('/vault/misc/img_001.jpg',
              ext: 'jpg', source: 'mobile'),
          'stream');
    });

    test('農場照片→水流／帳單圖→門／入庫圖→橋', () {
      expect(
          classifyRoomForWall('/農場資料庫/05_營運管理/糯米椒近照.jpg', ext: 'jpg'),
          'stream');
      expect(
          classifyRoomForWall('/Downloads/發票估價單.jpeg', ext: 'jpeg'),
          'doors');
      expect(
          classifyRoomForWall('/vault/下載素材/参考圖.png', ext: 'png'),
          'bridges');
    });

    test('真實採樣路徑歸房', () {
      // 晨間拾穗 temp（bible/prayer/reflection→靈魂；farm-response→預設橋?
      // farm-response 無日記關鍵字 →落橋，誠實記錄現規則行為）
      expect(
          classifyRoomForWall('morning-glean/temp/bible-study-2026-12-02.txt',
              ext: 'txt'),
          'fraile');
      expect(
          classifyRoomForWall('morning-glean/temp/prayer-2026-09-05.txt',
              ext: 'txt'),
          'fraile');
      expect(
          classifyRoomForWall('morning-glean/temp/reflection-2026-08-02.txt',
              ext: 'txt'),
          'fraile');
      expect(
          classifyRoomForWall('07_對外素材與輸出/策劃室/2026/2026-09-17_策劃室日更.md',
              ext: 'md'),
          'doors'); // 策劃室(門)優先於日更(水流)——先規則先贏
      expect(
          classifyRoomForWall('農場資料庫/05_營運管理/每日節奏/農場日結_SOP.md',
              ext: 'md'),
          'doors'); // SOP 優先於日結
      expect(
          classifyRoomForWall('docs/ceo/cron-health/補登隨手單.md', ext: 'md'),
          'bridges');
      expect(
          classifyRoomForWall(
              'Blue資料區/作戰室/OPTIMIZE/總檢2分報告8-靈魂系統.md',
              ext: 'md'),
          'doors');
    });

    test('提醒待辦→鐘擺', () {
      expect(classifyRoomForWall('/x/今日待辦.md', ext: 'md'), 'pendulums');
      expect(
          classifyRoomForWall('/x/yingbenbu-today-tasks.json', ext: 'json'),
          'pendulums');
      expect(
          classifyRoomForWall('/x/蝦皮雷達.md', ext: 'md'), 'pendulums');
    });

    test('對話專訪→心腦', () {
      expect(
          classifyRoomForWall('/x/專訪-wesley.md', ext: 'md'), 'heartMind');
      expect(
          classifyRoomForWall('/x/conversations_log.txt', ext: 'txt'),
          'heartMind');
    });

    test('書籍→橋（Blue 拍板）', () {
      expect(
          classifyRoomForWall('/vault/book-skills/atomic-habits.md',
              ext: 'md'),
          'bridges');
      expect(classifyRoomForWall('/x/某書.pdf', ext: 'pdf'), 'bridges');
    });

    test('網頁類：竹構VR→門、three.js→門、其他網頁→橋', () {
      expect(
          classifyRoomForWall('/x/bamboo-vr/index.html', ext: 'html'),
          'doors');
      expect(
          classifyRoomForWall('/x/threejs-galaxy.html', ext: 'html'),
          'doors');
      expect(
          classifyRoomForWall('/x/morning-tea/index.html', ext: 'html'),
          'bridges');
    });

    test('發想/發文/日記→水流', () {
      expect(classifyRoomForWall('/x/IG發文_12月稿.md', ext: 'md'), 'stream');
      expect(classifyRoomForWall('/x/以利沙農場日記.md', ext: 'md'), 'stream');
      expect(
          classifyRoomForWall('morning-glean/晨間拾穗_2026-12-08.md',
              ext: 'md'),
          'stream');
    });

    test('預設落橋且六房名合法', () {
      final r = classifyRoomForWall('/x/神祕檔案.dat', ext: 'dat');
      expect(kWallRoomColumns, contains(r));
      expect(kWallRoomLabels.containsKey(r), isTrue);
    });

    test('確定性：同路徑重複呼叫一致', () {
      final a = classifyRoomForWall('/x/作戰室/計畫a.md', ext: 'md');
      for (var i = 0; i < 5; i++) {
        expect(classifyRoomForWall('/x/作戰室/計畫a.md', ext: 'md'), a);
      }
    });
  });
}
