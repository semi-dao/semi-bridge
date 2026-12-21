// arithmetic_phrase_parser_test.dart
// [向量庫補完計劃 §C3] 人話算術解析單測——純函數，零 IO。

import 'package:bridge_app/services/search/arithmetic_phrase_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseArithmeticPhrase 基本三段', () {
    test('Blue 拍板例句：像…但不要…偏向…', () {
      final r = parseArithmeticPhrase('像竹構的工法，但不要溫室，偏向建築結構');
      expect(r, isNotNull);
      expect(r!.a, '像竹構的工法');
      expect(r.b, '溫室');
      expect(r.c, '建築結構');
    });

    test('無標點空字分隔也能拆', () {
      final r = parseArithmeticPhrase('农场日記 不要日期 加上客戶X');
      expect(r, isNotNull);
      expect(r!.a, '农场日記');
      expect(r.b, '日期');
      expect(r.c, '客戶X');
    });

    test('加上詞在減去詞之前（倒裝句）——C 取最早加上詞，A 為剩餘', () {
      final r = parseArithmeticPhrase('竹建工法，偏向建築結構，但不要溫室');
      expect(r, isNotNull);
      expect(r!.b, '溫室');
      expect(r.c, '建築結構');
      expect(r.a, '竹建工法');
    });
  });

  group('減去詞族——每詞至少一例', () {
    final minusWords = ['不要', '去掉', '除了', '少了', '拿掉', '減去', '不用', '除外'];
    for (final w in minusWords) {
      test('減去詞「$w」可拆', () {
        final r = parseArithmeticPhrase('竹構工法，$w溫室，偏向建築');
        expect(r, isNotNull, reason: '減去詞 $w 應解析成功');
        expect(r!.b, '溫室');
        expect(r.c, '建築');
        expect(r.a, contains('竹構工法'));
      });
    }
  });

  group('加上詞族——每詞至少一例', () {
    final plusWords = ['偏向', '更接近', '像是', '加上', '近似', '類似', '靠向', '等同'];
    for (final w in plusWords) {
      test('加上詞「$w」可拆', () {
        final r = parseArithmeticPhrase('竹構工法，不要溫室，$w建築結構');
        expect(r, isNotNull, reason: '加上詞 $w 應解析成功');
        expect(r!.b, '溫室');
        expect(r.c, '建築結構');
      });
    }
  });

  group('競合與邊界', () {
    test('最長匹配優先：「減去」不被「去」搶斷', () {
      // 句中有「減去」——B 段應從「減去」後開始，不是從「去」
      final r = parseArithmeticPhrase('竹構工法，減去溫室，偏向建築');
      expect(r, isNotNull);
      expect(r!.b, '溫室');
      expect(r.a, contains('竹構工法'));
      expect(r.a.contains('減'), isFalse, reason: 'A 不該殘留已消耗的連接詞');
    });

    test('句同時含減去與加上詞但 C 連接詞先出現（更接近）', () {
      final r = parseArithmeticPhrase('老屋改建，更接近民宿，不要旅館感');
      expect(r, isNotNull);
      expect(r!.b, '旅館感');
      expect(r.c, '民宿');
      expect(r.a, '老屋改建');
    });

    test('同族兩詞競合取最早出現者為 B', () {
      final r = parseArithmeticPhrase('工法，不要溫室，不要鐵件，偏向木作');
      expect(r, isNotNull);
      // 最早減去詞起算，B 段在下一個連接詞（第二個「不要」）前收刀
      expect(r!.b, '溫室');
      expect(r.c, '木作');
    });

    test('完全不含連接詞 → null', () {
      expect(parseArithmeticPhrase('竹構溫室建築結構'), isNull);
    });

    test('只含減去詞、缺加上段 → null', () {
      expect(parseArithmeticPhrase('竹構的工法，但不要溫室'), isNull);
    });

    test('只含加上詞、缺減去段 → null', () {
      expect(parseArithmeticPhrase('竹構的工法，偏向建築結構'), isNull);
    });

    test('連接詞後無內容（B 空段）→ null', () {
      expect(parseArithmeticPhrase('竹構工法，不要，偏向建築'), isNull);
    });

    test('主句被吃光（A 空段）→ null', () {
      expect(parseArithmeticPhrase('不要溫室，偏向建築'), isNull);
    });

    test('標點切段：B 段止於標點不吞後段', () {
      final r = parseArithmeticPhrase('竹構工法，不要溫室。偏向建築結構');
      expect(r, isNotNull);
      expect(r!.b, '溫室');
      expect(r.c, '建築結構');
    });

    test('空字串與純空白 → null', () {
      expect(parseArithmeticPhrase(''), isNull);
      expect(parseArithmeticPhrase('   '), isNull);
    });

    test('三段全角標點混用', () {
      final r = parseArithmeticPhrase('竹構工法；除了溫室、偏向建築');
      expect(r, isNotNull);
      expect(r!.b, '溫室');
      expect(r.c, '建築');
    });
  });
}
