/// AppRetina stale-frame 防護測試（夜戰 2026-11-26 眼科隊）
///
/// 鎖定三個行為：
/// 1. 畫面有變動時連拍兩次 → bytes 必須不同（不吃舊幀）
/// 2. 畫面靜止時連拍兩次 → bytes 相同是合理（不是 bug，測試鎖住此事實）
/// 3. capture() 在任何環境（含 endOfFrame 不推進的 fake-async 測試 binding）
///    都不得卡死——freshFrameTimeout 降級路徑必須可靠
///
/// 注意：capture() 讀的是單例 AppRetina.rootKey（非任意 boundary），
/// 所以測試把 rootKey 直接掛在 RepaintBoundary 上（對齊 app.dart 根部掛法）。
import 'dart:convert';
import 'dart:typed_data';

import 'package:bridge_app/services/app_retina.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 取 PNG bytes（capture 回 base64）
Uint8List _pngBytes(String? b64) => b64 == null ? Uint8List(0) : base64Decode(b64);

bool _bytesEq(Uint8List a, Uint8List b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

void main() {
  setUp(() {
    // 測試 binding 下 endOfFrame 可能永不到來（fake-async vsync 不由真實
    // 時鐘推進）——縮短降級閘門，capture 走「逾時→拍現有層」路徑，
    // 不影響斷言（pumpWidget 已同步完成 repaint，層內容即最新畫面）。
    AppRetina.freshFrameTimeout = const Duration(milliseconds: 100);
  });

  tearDown(() {
    AppRetina.freshFrameTimeout = const Duration(milliseconds: 800);
  });

  Widget app(double position) => RepaintBoundary(
        key: AppRetina.rootKey,
        child: Center(
          child: Transform.translate(
            offset: Offset(position * 120, 0),
            child: Container(width: 40, height: 40, color: Colors.blue),
          ),
        ),
      );

  Future<String?> shoot(WidgetTester tester) async =>
      await tester.runAsync<String?>(
          () => AppRetina.capture(pixelRatio: 1.0));

  testWidgets('畫面變動時連拍兩次 bytes 必須不同（不吃舊幀）', (tester) async {
    await tester.pumpWidget(app(0));

    final a = await shoot(tester);
    expect(a, isNotNull, reason: '渲染環境異常：capture 不該回 null');

    // 推進「動畫」：物體位移 → repaint → 下一幀內容不同
    await tester.pumpWidget(app(1));
    final b = await shoot(tester);
    expect(b, isNotNull);

    // 防呆前提：兩張圖非零大小（不然「不同」是空圖假象）
    expect(_pngBytes(a).length, greaterThan(100));
    expect(_pngBytes(b).length, greaterThan(100));

    expect(_bytesEq(_pngBytes(a), _pngBytes(b)), isFalse,
        reason: 'stale frame：畫面已變動但兩拍 bytes 相同——AppRetina 吃到舊幀');
  });

  testWidgets('畫面靜止時連拍兩次 bytes 相同（合理行為，鎖住非 bug）', (tester) async {
    await tester.pumpWidget(app(0));

    final a = await shoot(tester);
    final b = await shoot(tester);
    expect(a, isNotNull);
    expect(b, isNotNull);
    expect(_bytesEq(_pngBytes(a), _pngBytes(b)), isTrue,
        reason: '靜止幀本該產出相同 bytes（PNG 編碼確定性）；'
            '若這條變紅，代表 capture 引入了非確定性雜訊');
  });

  testWidgets('freshOnly=false 快拍路徑可用且回傳合法 PNG', (tester) async {
    await tester.pumpWidget(app(0));

    final fast = await tester.runAsync(
        () => AppRetina.capture(pixelRatio: 1.0, freshOnly: false));
    expect(fast, isNotNull);
    // PNG magic bytes
    final bytes = _pngBytes(fast);
    expect(bytes.length, greaterThan(8));
    expect(bytes[0], 0x89);
    expect(bytes[1], 0x50); // P
    expect(bytes[2], 0x4E); // N
    expect(bytes[3], 0x47); // G
  });

  testWidgets('endOfFrame 永不推進（超短逾時）仍不卡死——降級拍現有幀', (tester) async {
    AppRetina.freshFrameTimeout = const Duration(milliseconds: 1);
    await tester.pumpWidget(app(0));

    final t0 = DateTime.now();
    final shot = await tester.runAsync(() async {
      // runAsync 錨定真實時鐘——若 endOfFrame 懸掛且無 timeout 降級，
      // 這條會吊死（capture 卡死的證據），timeout 降級則順利過
      return AppRetina.capture(pixelRatio: 1.0);
    });
    expect(shot, isNotNull, reason: '降級路徑失守：等幀逾時應改拍現有層而非回 null');
    expect(DateTime.now().difference(t0).inSeconds, lessThan(10),
        reason: 'capture 卡死風險未封頂');
  });

  testWidgets('未掛載 RepaintBoundary → capture 回 null（現況鎖住）', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: Text('no boundary attached'))),
    );
    // rootKey 未掛在任何 element 上
    final shot = await tester.runAsync(() => AppRetina.capture());
    expect(shot, isNull);
  });
}
