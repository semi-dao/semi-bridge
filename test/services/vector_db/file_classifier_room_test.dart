// file_classifier_room_test.dart
// [小葵 2026-12-12 刀一回歸鎖] 路徑段語意層 + confidence 真值化。
// 12-12 三刀：doors/pendulums 從全庫掛零重生，關鍵在優先級
// 路徑語意(0.9) > 內容關鍵字(0.6) > 副檔名(0.4) > 無孤兒兜底(0.3)。
// 並鎖死 inspection⊃spec 假命中回歸（英字必須字形邊界比對）。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/vector_db/file_classifier.dart';

void main() {
  group('FileClassifier 路徑語意層 [12-12 刀一]', () {
    test('路徑含「報價」→ doors 0.9（壓過 .pdf→heartMind 副檔名規則）', () {
      final r = FileClassifier.instance.classify(
        fileName: 'HX58 Quotation.pdf',
        fileExt: '.pdf',
        absolutePath: '/data/農場資料庫/03_工程施工/工法筆記/方舟帳篷屋/報價/q.pdf',
      );
      expect(r.room, FileRoom.doors);
      expect(r.confidence, 0.9);
    });

    test('路徑含「待辦」→ pendulums 0.9', () {
      final r = FileClassifier.instance.classify(
        fileName: 'list.md',
        fileExt: '.md',
        absolutePath: '/data/docs/today-tasks/待辦.md',
      );
      expect(r.room, FileRoom.pendulums);
      expect(r.confidence, 0.9);
    });

    test('時程優先序：鐘擺詞先於門詞（同 wall_room_classifier 順序）', () {
      final r = FileClassifier.instance.classify(
        fileName: 'x.md',
        fileExt: '.md',
        absolutePath: '/data/計畫/a-b-提醒.md',
      );
      expect(r.room, FileRoom.pendulums);
    });

    test('inspection-record 不誤入 doors（英字字形邊界防假命中）', () {
      final r = FileClassifier.instance.classify(
        fileName: 'inspection-record-IMG_3628.jpeg',
        fileExt: '.jpeg',
        absolutePath: '/data/照片庫/inspection-record-IMG_3628.jpeg',
      );
      expect(r.room, isNot(FileRoom.doors));
      expect(r.room, FileRoom.fraile); // 純副檔名層
      expect(r.confidence, 0.4);
    });

    test('bamboo 目錄下的「文件」→ doors（竹＝竹構工程計畫，對文件成立）', () {
      final r = FileClassifier.instance.classify(
        fileName: '工法筆記.md',
        fileExt: '.md',
        absolutePath: '/data/農場資料庫/03_工程施工/Bamboo U/工法筆記.md',
      );
      expect(r.room, FileRoom.doors);
      expect(r.confidence, 0.9);
    });

    // ── [刀四二A] 計劃名路徑的照片留門（Blue：「門＝展開中的計劃＋其過程證據」） ──
    // 刀四「媒體一律退出」翻轉：計劃名路徑下照片是計劃過程證據，進門。

    test('[刀四二A] 龍舌蘭巡查照（農場日記計劃產物）→ doors', () {
      final r = FileClassifier.instance.classify(
        fileName: 'IMG_5221_龍舌蘭全株.jpeg',
        fileExt: '.jpeg',
        absolutePath:
            '/Volumes/DATA/農場資料庫/01_現況紀錄/照片紀錄/營本部/2026-10-05/以勒小日子/龍舌蘭/IMG_5221_龍舌蘭全株.jpeg',
      );
      expect(r.room, FileRoom.doors);
      expect(r.confidence, 0.9);
    });

    test('[刀四二A] 糯米椒採收照（Peter陽台/照片紀錄）→ doors', () {
      final r = FileClassifier.instance.classify(
        fileName: 'inspection-record-1786351590733-IMG_9655.jpeg',
        fileExt: '.jpeg',
        absolutePath:
            '/Volumes/DATA/農場資料庫/01_現況紀錄/照片紀錄/營本部/2026-08-10/Peter陽台/糯米椒/inspection-record-1786351590733-IMG_9655.jpeg',
      );
      expect(r.room, FileRoom.doors);
      expect(r.confidence, 0.9);
    });

    test('[刀四二A] Bamboo U 施工照 → doors（翻轉刀四舊期望）', () {
      final r = FileClassifier.instance.classify(
        fileName: 'IMG_5140.JPG',
        fileExt: '.jpg',
        absolutePath: '/Volumes/DATA/農場資料庫/03_工程施工/Bamboo U/IMG_5140.JPG',
      );
      expect(r.room, FileRoom.doors);
      expect(r.confidence, 0.9);
    });

    test('[刀四二A] 訓練集備份照片（作戰室/BAMBOO）→ doors（計劃名全 kind）', () {
      final r = FileClassifier.instance.classify(
        fileName: '7bb74c21b5d1.jpg',
        fileExt: '.jpg',
        absolutePath:
            '/data/農場資料庫/Blue資料區/作戰室/BAMBOO/訓練集備份-bamboo-life-1101對/7bb74c21b5d1.jpg',
      );
      expect(r.room, FileRoom.doors);
    });

    test('[刀四二A] 竹構工程影片（工程施工段）→ doors', () {
      final r = FileClassifier.instance.classify(
        fileName: 'IMG_E5565.MOV',
        fileExt: '.mov',
        absolutePath: '/Volumes/DATA/農場資料庫/03_工程施工/Bamboo U/IMG_E5565.MOV',
      );
      expect(r.room, FileRoom.doors);
    });

    test('[刀四二A] 普通照片（bridge_media 無計劃名）→ fraile 不變', () {
      final r = FileClassifier.instance.classify(
        fileName: 'bridge_image_1784305749559.png',
        fileExt: '.png',
        absolutePath:
            '/Users/alice/Documents/bridge_media/images/bridge_image_1784305749559.png',
      );
      expect(r.room, FileRoom.fraile);
      expect(r.confidence, 0.4);
    });

    test('[刀四二A] IG 成品圖（W21 定稿封面）→ fraile 不進門', () {
      final r = FileClassifier.instance.classify(
        fileName: 'W21_P1_封面.png',
        fileExt: '.png',
        absolutePath:
            '/Volumes/DATA/農場資料庫/07_對外素材與輸出/山門若水營運/W21/定稿/W21_P1_封面.png',
      );
      expect(r.room, FileRoom.fraile);
      expect(r.confidence, 0.4);
    });

    test('[刀四二A] 泛用詞路徑的 IG 圖（下週計畫.png）→ fraile（泛用詞不觸發媒體）', () {
      final r = FileClassifier.instance.classify(
        fileName: 'W09_P5_下週計畫.png',
        fileExt: '.png',
        absolutePath:
            '/Volumes/DATA/農場資料庫/07_對外素材與輸出/山門若水營運/IG待發佈素材匣/W09/定稿/W09_P5_下週計畫.png',
      );
      expect(r.room, FileRoom.fraile);
      expect(r.confidence, 0.4);
    });

    test('[刀四二A] 泛用詞路徑的「文件」→ doors 照舊（文件側零變動）', () {
      final r = FileClassifier.instance.classify(
        fileName: '工法筆記.md',
        fileExt: '.md',
        absolutePath: '/data/農場資料庫/03_規劃設計/竹構工法/工法筆記.md',
      );
      expect(r.room, FileRoom.doors);
      expect(r.confidence, 0.9);
    });

    test('[刀四二A] 竹裸字路徑的照片（非計劃名）→ fraile（竹留在泛用詞表）', () {
      final r = FileClassifier.instance.classify(
        fileName: 'scene3_履歷寫在農場.png',
        fileExt: '.png',
        absolutePath:
            '/data/農場資料庫/Blue資料區/AI打工人-虛擬IP專案/02-內容素材/繪本02-風的履歷/_replaced_竹拱不明確v1/scene3_履歷寫在農場.png',
      );
      expect(r.room, FileRoom.fraile);
      expect(r.confidence, 0.4);
    });

    test('[刀四二A] 竹裸字路徑的文件 → doors 照舊', () {
      final r = FileClassifier.instance.classify(
        fileName: '竹構造說明.md',
        fileExt: '.md',
        absolutePath: '/data/農場資料庫/02_規劃設計/竹/竹構造說明.md',
      );
      expect(r.room, FileRoom.doors);
    });

    // ── [刀四 病2] browser-profile 殘骸不入鐘擺房（黑名單短路） ──

    test('[刀四] shopee-radar browser-profile LOCK → 不入 pendulums', () {
      final r = FileClassifier.instance.classify(
        fileName: 'LOCK',
        fileExt: '',
        absolutePath:
            '/data/農場資料庫/docs/money/shopee-radar/browser-profile/Default/GCM Store/Encryption/LOCK',
      );
      expect(r.room, isNot(FileRoom.pendulums));
      expect(r.room, FileRoom.bridges); // 未知副檔名兜底
      expect(r.confidence, 0.3);
    });

    test('[刀四] browser-profile Cache .json → 不被 radar 語意吸進鐘擺房', () {
      final r = FileClassifier.instance.classify(
        fileName: 'metadata.json',
        fileExt: '.json',
        absolutePath:
            '/data/農場資料庫/docs/money/shopee-radar/browser-profile/component_crx_cache/metadata.json',
      );
      expect(r.room, isNot(FileRoom.pendulums));
      expect(r.room, FileRoom.bridges); // .json 副檔名層
    });

    test('[刀四] 蝦皮雷達自身的報告 md（非 profile）→ pendulums 照舊', () {
      final r = FileClassifier.instance.classify(
        fileName: 'radar-daily.md',
        fileExt: '.md',
        absolutePath: '/data/農場資料庫/docs/money/shopee-radar/radar-daily.md',
      );
      expect(r.room, FileRoom.pendulums);
      expect(r.confidence, 0.9);
    });

    // ── [刀四 病3] vendored 依賴樹不入門房 ──

    test('[刀四] openzeppelin-contracts .sol → 不入 doors（依賴黑名單）', () {
      final r = FileClassifier.instance.classify(
        fileName: 'MerkleProof.sol',
        fileExt: '.sol',
        absolutePath:
            '/data/橋樑計劃/semidao-contracts/lib/openzeppelin-contracts/contracts/utils/cryptography/MerkleProof.sol',
      );
      expect(r.room, isNot(FileRoom.doors));
      expect(r.room, FileRoom.bridges); // 未知副檔名兜底
    });

    test('[刀四] openzeppelin docs 圖片 png → 不入 doors（依賴黑名單先於副檔名）', () {
      final r = FileClassifier.instance.classify(
        fileName: 'tally-vote.png',
        fileExt: '.png',
        absolutePath:
            '/data/橋樑計劃/semidao-contracts/lib/openzeppelin-contracts/docs/modules/ROOT/images/tally-vote.png',
      );
      expect(r.room, FileRoom.fraile); // 黑名單擋路徑語意，副檔名照走
      expect(r.confidence, 0.4);
    });

    test('[刀四] forge-std LICENSE-MIT（依賴樹）→ 不被內容關鍵字誤吸', () {
      final r = FileClassifier.instance.classify(
        fileName: 'LICENSE-MIT',
        fileExt: '',
        contentText: 'This proposal plan decision roadmap for the project',
        absolutePath:
            '/data/橋樑計劃/semidao-contracts/lib/forge-std/LICENSE-MIT',
      );
      expect(r.room, isNot(FileRoom.doors));
      expect(r.room, FileRoom.bridges);
    });

    test('[刀四] 黑名單 API isBlacklistedPath 直接可測', () {
      expect(
        FileClassifier.isBlacklistedPath(
            '/data/docs/money/shopee-radar/browser-profile/Default/LOCK'),
        isTrue,
      );
      expect(
        FileClassifier.isBlacklistedPath(
            '/data/semidao-contracts/lib/openzeppelin-contracts/x.sol'),
        isTrue,
      );
      expect(
        FileClassifier.isBlacklistedPath(
            '/data/農場資料庫/03_工程施工/竹構造/工法筆記.md'),
        isFalse,
      );
    });

    test('無路徑提示降檔：副檔名規則 confidence = 0.4', () {
      final r = FileClassifier.instance.classify(
        fileName: 'photo.png',
        fileExt: '.png',
      );
      expect(r.room, FileRoom.fraile);
      expect(r.confidence, 0.4);
    });

    test('內容關鍵字層優先於副檔名，confidence = 0.6', () {
      final r = FileClassifier.instance.classify(
        fileName: 'notes.py',
        fileExt: '.py',
        contentText: '這份紀錄了壓力與焦慮的来源',
      );
      expect(r.room, FileRoom.pendulums);
      expect(r.confidence, 0.6);
    });

    test('未知副檔名 → 兜底 bridges 0.3（無孤兒原則）', () {
      final r = FileClassifier.instance.classify(
        fileName: 'weird.xyz',
        fileExt: '.xyz',
      );
      expect(r.room, FileRoom.bridges);
      expect(r.confidence, 0.3);
    });

    test('SKILL.md 檔名規則 confidence 真值化 = 0.9', () {
      final r = FileClassifier.instance.classify(
        fileName: 'SKILL.md',
        fileExt: '.md',
      );
      expect(r.room, FileRoom.bridges);
      expect(r.confidence, 0.9);
    });
  });
}
