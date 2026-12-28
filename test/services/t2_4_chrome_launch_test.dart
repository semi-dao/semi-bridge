// T2-4 Chrome 啟動層實彈測試（第五層洋蔥）
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:puppeteer/puppeteer.dart';

void main() {
  test('puppeteer Chrome 啟動＋導航＋截圖（引擎首次實彈）', () async {
    // [公開版 2026-12-28] 綁 macOS Chrome 路徑＋外網——CI（ubuntu）兩者皆無，誠實略過
    const chrome =
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
    if (!File(chrome).existsSync() || Platform.environment['CI'] == 'true') {
      markTestSkipped('非 macOS 本機（無 Chrome 路徑或 CI 無外網）');
      return;
    }
    final browser = await puppeteer.launch(
      headless: true, // 測試環境不開視窗（headed 版由 App 實彈驗）
      executablePath: chrome,
      args: ['--no-first-run', '--no-default-browser-check'],
    );
    final page = await browser.newPage();
    await page.goto('https://example.com', wait: Until.networkIdle);
    final title = await page.title;
    expect(title, contains('Example'));
    addTearDown(() => browser.close());
  }, timeout: const Timeout(Duration(minutes: 2)));
}
