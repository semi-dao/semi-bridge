// 殘骸剝除驗證（12-09 裝機抓包：刀下了但 soul 標題仍掛【來自題材1】）
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/now/now_content.dart';

void main() {
  test('dreamHeadline 剝全形【】前綴', () {
    expect(
        dreamHeadline('【來自題材1】我發現自己曾在工具報告中看到'),
        isNot(startsWith('【')));
    expect(
        dreamHeadline('【來自題材 1】我發現自己曾在工具報告中看到'),
        isNot(startsWith('【')));
    expect(dreamHeadline('深夢想到：【來自題材1】測試句子。'), isNot(startsWith('【')));
    expect(dreamHeadline('深夢想到：【來自題材1】測試句子。'), isNot(contains('深夢想到')));
    expect(dreamHeadline('深夢想到：【來自題材1】測試句子。'), equals('測試句子'));
    expect(dreamHeadline('【來自題材1】我發現自己曾在工具報告中看到很長的句子沒有句號結尾的情況'),
        isNot(startsWith('【')));
  });
}
