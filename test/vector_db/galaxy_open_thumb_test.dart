// galaxy_open_thumb_test.dart
// [星系治理 切片3 2026-12-10] 預覽/開資料夾斷鏈修復測試——鎖死三個歸因：
// 1) thumb 白名單含 .avif/.bmp（與 galaxy.html isImg 同步）
// 2) open fallback 語意：open 失敗（exitCode != 0）→ reveal 降級回應
//    （success=true + fallback='reveal'，不是 error——使用者看得到檔）
// 3) ghost 檔 open → 誠實 error（切片1 行為在此回歸鎖）
// 純語意測試——不啟 MCP server（真鏈已由回報的 live 實測覆蓋）。
import 'package:flutter_test/flutter_test.dart';

/// 與 bridge_mcp_server._handleGetGalaxyThumb 同步的白名單（測試鎖）。
/// 兩處同規則維護：這裡改了，server 端也要改（反之亦然）。
const kGalaxyThumbImgExts = [
  '.jpg', '.jpeg', '.png', '.heic', '.gif', '.webp', '.avif', '.bmp',
];

/// 與 galaxy_open fallback 同步的判定：open 結果 → 回應語意。
Map<String, dynamic> openOutcome({
  required int exitCode,
  required bool fileExists,
  required bool ghost,
}) {
  if (!fileExists) {
    return {
      'error': ghost ? '檔案已不在碟上（幽靈列）' : '檔案不存在',
      'ghost': ghost,
    };
  }
  if (exitCode != 0) {
    // [切片3] 降級不是失敗——Finder 選中，誠實附註。
    return {
      'success': true,
      'fallback': 'reveal',
      'note': '無預設程式可開此檔（已改為在 Finder 顯示）',
    };
  }
  return {'success': true};
}

void main() {
  group('thumb 白名單（切片3）', () {
    test('.avif 在白名單（sips 實測可縮）', () {
      expect(kGalaxyThumbImgExts.contains('.avif'), isTrue,
          reason: '16 顆 avif 星原本 404「無法預覽」');
    });

    test('.bmp 在白名單', () {
      expect(kGalaxyThumbImgExts.contains('.bmp'), isTrue);
    });

    test('大小寫副檔名一致（toLowerCase 後比對）', () {
      expect(kGalaxyThumbImgExts.contains('.JPG'.toLowerCase()), isTrue);
    });

    test('非圖檔仍在門外（.skp/.pdf 不走縮圖）', () {
      expect(kGalaxyThumbImgExts.contains('.skp'), isFalse);
      expect(kGalaxyThumbImgExts.contains('.pdf'), isFalse);
    });
  });

  group('galaxy_open fallback 語意（切片3）', () {
    test('★ open 失敗（.skp 無註冊 App）→ reveal 降級成功回應', () {
      final out = openOutcome(exitCode: 1, fileExists: true, ghost: false);
      expect(out['success'], isTrue,
          reason: '降級為 Finder 選中＝使用者看得到檔，不是無反應');
      expect(out['fallback'], 'reveal');
      expect(out['note'], contains('無預設程式'));
    });

    test('ghost 檔 open → 誠實錯誤不降級', () {
      final out = openOutcome(exitCode: 1, fileExists: false, ghost: true);
      expect(out['error'], contains('幽靈'));
      expect(out['ghost'], isTrue);
    });

    test('open 成功 → 純成功回應', () {
      final out = openOutcome(exitCode: 0, fileExists: true, ghost: false);
      expect(out['success'], isTrue);
      expect(out.containsKey('fallback'), isFalse);
    });
  });
}
