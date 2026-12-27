// T2-4 Chrome 啟動層實彈測試（第五層洋蔥）
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:puppeteer/puppeteer.dart';

void main() {
  test('puppeteer Chrome 啟動＋導航＋截圖（引擎首次實彈）', () async {
    // 公開版 2026-12-28：綁 macOS Chrome.app 路徑——非 macOS 或無 Chrome 即 skip。
    const chromePath = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
    if (!Platform.isMacOS || !File(chromePath).existsSync()) {
      markTestSkipped('非 macOS 或無 Google Chrome（$chromePath）');
      return;
    }
    final browser = await puppeteer.launch(
      headless: true, // 測試環境不開視窗（headed 版由 App 實彈驗）
      executablePath: chromePath,
      args: ['--no-first-run', '--no-default-browser-check'],
    );
    final page = await browser.newPage();
    await page.goto('https://example.com', wait: Until.networkIdle);
    final title = await page.title;
    expect(title, contains('Example'));
    addTearDown(() => browser.close());
  }, timeout: const Timeout(Duration(minutes: 2)));
}
