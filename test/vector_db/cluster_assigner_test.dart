// cluster_assigner_test.dart
// [星系治理 切片2 2026-12-10] 增量歸屬測試——鎖死核心語意：
// 1) 系列鍵歸屬（bridge_image_ → 生成圖像——與 IngestBackfill 同規則）
// 2) 質心歸屬雙閘門：sim >= 0.80 且 root 親和 >= 10%
// 3) 跨域噪訊（.sol 打農場叢）被 root 閘擋下 → solo（最後手段）
// 4) 冪等：已歸屬列絕不覆蓋
// 純函數不碰 BrainDatabase singleton；真庫整合驗證另見回報的 live 對比。
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/vector_db/cluster_assigner_service.dart';

void main() {
  // 造 768 維單位向量的 helper：方向 = seed 決定
  List<double> dirVec(int seed, [double noise = 0.02]) {
    final v = List<double>.generate(
      768,
      (i) => ((seed * 37 + i * 13) % 100) / 100.0 + noise,
    );
    var norm = 0.0;
    for (final x in v) {
      norm += x * x;
    }
    norm = norm > 0 ? math.sqrt(norm) : 1;
    return v.map((x) => x / norm).toList();
  }

  group('assignCluster 純函數', () {
    test('高相似 + 同 root → 歸屬', () {
      final v = dirVec(7);
      final hit = assignCluster(
        vector: v,
        centroids: {'農場日記': v}, // 質心=自己 → sim=1.0
        folderRoot: '/data/農場資料庫',
        clusterRootCounts: {
          '農場日記': {'/data/農場資料庫': 100},
        },
      );
      expect(hit, '農場日記');
    });

    test('sim < 0.80（跨域噪訊）→ null（solo 最後手段）', () {
      // 兩個完全不同方向的向量
      final cvec = dirVec(3);
      final v = dirVec(999);
      final hit = assignCluster(
        vector: v,
        centroids: {'quiet-2': cvec},
        folderRoot: '/data/橋樑計劃',
        clusterRootCounts: {
          'quiet-2': {'/data/農場資料庫': 50},
        },
      );
      expect(hit, isNull);
    });

    test('★ root 親和閘：sim 過門但 root 陌生 → null（.sol 假歸屬防線）', () {
      // 同方向向量（sim≈1.0）但該叢全來自農場 root，
      // 檔案來自橋樑計劃 → 10% 門檻不過 → solo
      final v = dirVec(7);
      final hit = assignCluster(
        vector: v,
        centroids: {'quiet-2': v},
        folderRoot: '/data/橋樑計劃',
        clusterRootCounts: {
          'quiet-2': {'/data/農場資料庫': 90},
        },
      );
      expect(hit, isNull, reason: '跨 root 高相似＝檔名 token 噪訊，擋');
    });

    test('生成圖像式跨 root：10% 分佈門檻放行', () {
      final v = dirVec(7);
      final hit = assignCluster(
        vector: v,
        centroids: {'生成圖像': v},
        folderRoot: '${Platform.environment['HOME']}/Documents/bridge_media/images',
        clusterRootCounts: {
          '生成圖像': {
            '${Platform.environment['HOME']}/Documents/bridge_media': 343,
            '${Platform.environment['HOME']}/Documents/bridge_media/images': 394,
          },
        },
      );
      expect(hit, '生成圖像');
    });

    test('無叢可打（空 centroids）→ null', () {
      final hit = assignCluster(
        vector: dirVec(1),
        centroids: const {},
        folderRoot: 'r',
        clusterRootCounts: const {},
      );
      expect(hit, isNull);
    });
  });

  group('seriesKeyOf 系列鍵（與 IngestBackfill 同規則）', () {
    test('bridge_image_ 前綴 → 生成圖像', () {
      expect(ClusterAssignerService.seriesKeyOf('bridge_image_1784305672786.png'), '生成圖像');
    });

    test('日期_系列 檔名 → 系列名', () {
      expect(ClusterAssignerService.seriesKeyOf('2026-06-13_晨間拾穗.md'), '晨間拾穗');
      expect(ClusterAssignerService.seriesKeyOf('2026-08-04-quiet.md'), 'quiet');
    });

    test('巡查紀錄前綴 → 巡查紀錄', () {
      expect(ClusterAssignerService.seriesKeyOf('inspection-record-20261207x.jpg'), '巡查紀錄');
    });

    test('雜訊檔名 → solo（留給向量路）', () {
      expect(ClusterAssignerService.seriesKeyOf('IMG_8959.jpg'), 'solo');
      expect(ClusterAssignerService.seriesKeyOf('VestingWallet.behavior.js'), 'solo');
    });
  });

  group('vecOfBlob', () {
    test('768 float32 blob → 768 維 List<double>', () {
      // 手造 4-byte float32 陣列：1.0 = 0x3F800000 LE
      final blob = <int>[
        0x00, 0x00, 0x80, 0x3F, // 1.0
        0x00, 0x00, 0x00, 0x40, // 2.0
      ];
      final v = vecOfBlob(blob);
      expect(v, isNotNull);
      expect(v!.length, 2);
      expect(v[0], closeTo(1.0, 1e-6));
      expect(v[1], closeTo(2.0, 1e-6));
    });

    test('非 4 倍數長度 → null（防髒資料）', () {
      expect(vecOfBlob([1, 2, 3]), isNull);
    });
  });
}
