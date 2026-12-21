// asset_sandbox_test.dart
// [小葵 2026-10-30 暴衝案回歸鎖] 04-備份 排除規則——10-29 主碟清查搬遷後
// 索引器遞迴吃進 62,726 筆備份垃圾 → Dart heap 暴衝 83GB → jetsam 連環殺。
// 此測試鎖死：備份區（與其他垃圾目錄）必須被掃描排除，防止回歸。
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/vector_db/asset_sandbox.dart';

void main() {
  group('AssetSandbox.isExcludedDir [10-30 暴衝案回歸鎖]', () {
    test('04-備份（備份區）必須被排除', () {
      expect(AssetSandbox.isExcludedDir('04-備份'), isTrue,
          reason: '10-30 暴衝案：備份區被索引吃進 62,726 筆垃圾');
    });

    test('主碟清查備份子目錄名也涵蓋（同層判準）', () {
      // 排除是按「目錄名」精確比對，04-備份 下的子樹因頂層被剪枝而不入
      expect(AssetSandbox.isExcludedDir('主碟清查-20261029'), isFalse,
          reason: '子目錄名不單獨排除——由父層 04-備份 剪枝保護');
    });

    test('既有排除清單不回歸', () {
      for (final d in [
        '.bridge', '.git', '.trash', 'node_modules', '__pycache__',
        '.DS_Store', 'tmp', 'cache', '.cache', 'Thumbs.db',
      ]) {
        expect(AssetSandbox.isExcludedDir(d), isTrue, reason: '$d 應維持排除');
      }
    });

    test('正常素材目錄不受影響', () {
      for (final d in [
        '01_現況紀錄', '照片紀錄', 'Blue陽台', '07_對外素材與輸出', 'assets',
      ]) {
        expect(AssetSandbox.isExcludedDir(d), isFalse, reason: '$d 不應被誤排除');
      }
    });

    test('defaultExcludedDirs 清單完整同步', () {
      expect(AssetSandbox.defaultExcludedDirs, contains('04-備份'));
      // [刀四二B] 11→14：+browser-profile/openzeppelin-contracts/forge-std
      expect(AssetSandbox.defaultExcludedDirs.length, 14);
      expect(AssetSandbox.isExcludedDir('browser-profile'), isTrue);
      expect(AssetSandbox.isExcludedDir('openzeppelin-contracts'), isTrue);
      expect(AssetSandbox.isExcludedDir('forge-std'), isTrue);
    });
  });
}
