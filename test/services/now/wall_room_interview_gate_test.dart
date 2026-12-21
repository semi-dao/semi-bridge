// [2026-12-08 六欄收尾·刀1] 專訪頭卡髒磚閘回歸鎖：
//   (a) tool_call 殘骸對話（question/answer/title 任一）不成為專訪頭卡
//   (b) raw log 殘骸特徵集：tool_call / tool_use / >>> / Shows the template
//   (c) 乾淨卡不受閘影響（正常問答照出）；髒卡清洗後乾淨卡遞補順位
//   (d) 指紋登記：專訪卡上牆後同指紋池磚在他欄不再洗（presetFingerprints）
//   (e) 決定性：同輸入兩次清洗恆同輸出
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/services/now/wall_room_classifier.dart';
import 'package:bridge_app/services/now/wall_room_columns.dart';

Map<String, String> _iv({
  String id = 'iv',
  String title = '幫我看看現在的畫面',
  String question = '橋，幫我看看現在的畫面上有什麼',
  String answer = '畫布上有三個節點，先處理左邊那個比較穩。',
  String rounds = '4',
}) =>
    {
      'id': id,
      'title': title,
      'question': question,
      'answer': answer,
      'rounds': rounds,
      'createdAt': '2026-12-08T10:00:00.000',
    };

void main() {
  group('[刀1] wallCleanInterviews 專訪頭卡髒磚閘', () {
    test('(a) tool_call 殘骸對話不成為專訪頭卡', () {
      final dirty = _iv(
        id: 'd1',
        question: '"tool_call>>> {"name":"terminal","arguments":{}}',
        answer: '好的我這就執行指令，請稍等一下。' '',
      );
      final clean = wallCleanInterviews([dirty]);
      expect(clean, isEmpty,
          reason: 'question 含 tool_call 殘骸＝該卡不出（活體 OCR 病根）');
    });

    test('(b) raw log 殘骸特徵集——answer/title 任一命中即攔', () {
      // answer 命中 tool_use
      expect(
          wallCleanInterviews([
            _iv(id: 'b1', answer: '執行 tool_use {"name":"read_file"} 完成')
          ]),
          isEmpty);
      // answer 命中 >>>（提示殼殘骸）
      expect(
          wallCleanInterviews([_iv(id: 'b2', answer: '>>> tool result here 繼續處理')]),
          isEmpty);
      // title 命中 tool_call
      expect(
          wallCleanInterviews([_iv(id: 'b3', title: 'tool_call 除錯紀錄對話')]),
          isEmpty);
      // Shows the template（英文模板殘骸）
      expect(
          wallCleanInterviews(
              [_iv(id: 'b4', answer: 'Shows the template for the next step')]),
          isEmpty);
    });

    test('(c) 乾淨卡照出＋髒卡清洗後乾淨卡遞補（fail-open 不破）', () {
      final out = wallCleanInterviews([
        _iv(id: 'dirty', question: 'tool_call>>> run terminal command'),
        _iv(id: 'clean1'),
        _iv(id: 'clean2', answer: '>>>'), // 短 answer 也是殘骸特徵
        _iv(id: 'clean3'),
      ]);
      // dirty 與 clean2 攔除；clean1/clean3 保留、順位不變
      expect(out.map((e) => e['id']).toList(), ['clean1', 'clean3']);
      // 全髒＝空表＝欄頭退回池選材（不出卡不留黑槽）
      expect(
          wallCleanInterviews([
            _iv(id: 'x', question: 'tool_call>>> a'),
            _iv(id: 'y', answer: 'tool_use b'),
          ]),
          isEmpty);
    });

    test('(c2) 乾淨短標題不誤殺（對話標題 <10 字是常態）', () {
      // 池端同款護欄：title 碎字判只在 >=10 字時生效
      final out = wallCleanInterviews([_iv(title: '修圖請教')]);
      expect(out, hasLength(1), reason: '短標題＝正常對話標題，不是碎字磚');
    });

    test('(e) 決定性——同輸入兩次清洗恆同', () {
      final input = [
        _iv(id: 'a1', question: 'tool_call>>> x'),
        _iv(id: 'a2'),
        _iv(id: 'a3', answer: ' Shows the template ok '),
      ];
      expect(wallCleanInterviews(input), equals(wallCleanInterviews(input)));
    });
  });

  group('[刀1] wallInterviewFingerprints 指紋登記', () {
    test('(d) 專訪指紋回填選材器——同指紋池磚他欄不再洗', () {
      final pool = <Map<String, dynamic>>[
        {'path': '/tmp/backup/對話全文_2026-12-07.md', 'ts': 30, 'kind': 'text'},
        {'path': '/tmp/now/普通筆記.md', 'ts': 10, 'kind': 'text'},
      ];
      final iv = _iv(
          question: '橋，幫我看看現在的畫面上有什麼',
          answer: '畫布上有三個節點，先處理左邊那個比較穩。');
      final fps = wallInterviewFingerprints([iv]);
      expect(fps, isNotEmpty, reason: '乾淨專訪卡必有指紋');

      // 池磚內容前 200 字＝問句+答句（模擬同篇對話的備份檔全文開頭，
      // wallContentFingerprint 取前 200 字歸一化——同前綴＝同指紋）
      final convText = '${iv['question']}\n${iv['answer']}';
      final textCache = {
        '/tmp/backup/對話全文_2026-12-07.md': convText,
        '/tmp/now/普通筆記.md': '這是一篇普通筆記，內容足夠長可以通過閘。',
      };
      final out = wallRoomSelect(pool, textCache,
          presetFingerprints: fps);
      var total = 0;
      for (final r in kWallRoomColumns) {
        total += out[r]!.bricks.length;
      }
      expect(total, 1,
          reason: '專訪卡已上牆→同指紋備份磚攔除，只剩普通筆記一磚');
      expect(out['heartMind']!.bricks, isEmpty,
          reason: '對話備份磚歸心腦欄，指紋登記後被攔');
    });

    test('(d2) 無 preset＝舊行為不變（同指紋池磚照舊全牆一次）', () {
      final convText = '橋，幫我看看現在的畫面上有什麼\n畫布上有三個節點。';
      final pool = <Map<String, dynamic>>[
        {'path': '/tmp/backup/a_2026-12-07.md', 'ts': 30, 'kind': 'text'},
        {'path': '/tmp/backup/b_2026-12-07.md', 'ts': 20, 'kind': 'text'},
      ];
      final out = wallRoomSelect(pool, {
        '/tmp/backup/a_2026-12-07.md': convText,
        '/tmp/backup/b_2026-12-07.md': convText,
      });
      var total = 0;
      for (final r in kWallRoomColumns) {
        total += out[r]!.bricks.length;
      }
      expect(total, 1, reason: '指紋去重內建不變（同指紋全牆一次）');
    });
  });
}
