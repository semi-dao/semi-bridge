// ghost_sync_test.dart
// [星系治理 切片1 2026-12-10] 幽靈判定純函數測試——鎖死核心語意：
// 1) 相對路徑必須串接（99.6% 誤報教訓）
// 2) /data 整碟離線 ≠ 幽靈（unknownRoot 不動標記——毒鐵則）
// 3) 檔在 → alive；檔不在但 root 在 → ghost
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/vector_db/ghost_sync_service.dart';

void main() {
  group('joinAssetPath', () {
    test('相對路徑正確串接 folder_root + file_path', () {
      expect(
        joinAssetPath('/data/農場資料庫', '03_工程施工/bowl.skp'),
        '/data/農場資料庫/03_工程施工/bowl.skp',
      );
    });

    test('root 尾斜線不雙斜線', () {
      expect(
        joinAssetPath('${Platform.environment['HOME']}/Downloads/', 'a.txt'),
        '${Platform.environment['HOME']}/Downloads/a.txt',
      );
    });

    test('file_path 已是絕對路徑時直接用（歷史 66 行相容）', () {
      expect(
        joinAssetPath('${Platform.environment['HOME']}/Documents/bridge_media/images',
            '${Platform.environment['HOME']}/Documents/bridge_media/images/x.png'),
        '${Platform.environment['HOME']}/Documents/bridge_media/images/x.png',
      );
    });
  });

  group('classifyGhost', () {
    test('檔在碟上 → alive', () {
      final v = classifyGhost(
        fullPath: '/data/x.md',
        rootAlive: true,
        fileExists: (_) => true,
      );
      expect(v, GhostVerdict.alive);
    });

    test('root 活著、檔不在 → ghost（真幽靈）', () {
      final v = classifyGhost(
        fullPath: '/data/作戰室/BAMBOO/6a7f693f7342.txt',
        rootAlive: true,
        fileExists: (_) => false,
      );
      expect(v, GhostVerdict.ghost);
    });

    test('★ 整碟離線（root 不存在）→ unknownRoot，絕不標幽靈', () {
      // 毒鐵則：/data 卸載時 11,012 列全 root-dead——
      // 一律 UNKNOWN 不動標記，否則一次拔碟把整個星系軟刪。
      final v = classifyGhost(
        fullPath: '/data/任何檔案.md',
        rootAlive: false,
        fileExists: (_) => false, // existsSync 也回 false——但 root 死優先
      );
      expect(v, GhostVerdict.unknownRoot);
    });

    test('root 死的判斷優先於 fileExists callback（短路保護）', () {
      var probed = false;
      classifyGhost(
        fullPath: '/data/x.md',
        rootAlive: false,
        fileExists: (_) {
          probed = true;
          return false;
        },
      );
      // root 不在時不應浪費 stat（同 root 快取的前提）
      expect(probed, isFalse);
    });

    test('含空格/中文路徑照常判（串接後一個 stat）', () {
      final v = classifyGhost(
        fullPath: '/data/農場資料庫/06_AI協作與知識庫/大腦容器（Second Brain）/sessions/2026-06-20-1248.md',
        rootAlive: true,
        fileExists: (p) => p.contains('sessions'),
      );
      expect(v, GhostVerdict.alive);
    });
  });

  group('GhostSyncResult.toJson', () {
    test('序列化含全部欄位（brain_meta 落盤用）', () {
      final r = GhostSyncResult(
        checked: 100,
        newlyGhost: 20,
        revived: 3,
        stillGhost: 77,
        unknownRoot: 0,
        elapsed: const Duration(milliseconds: 1500),
      );
      final j = GhostSyncService.jsonOf(r);
      expect(j, contains('"newly_ghost":20'));
      expect(j, contains('"revived":3'));
      expect(j, contains('"still_ghost":77'));
    });
  });
}
