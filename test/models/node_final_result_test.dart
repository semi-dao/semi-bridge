// [12-09 刀A·結果即節點] 終態結果模型測試
// 鎖三件事：
// 1. 回寫純函數（writeToParams/clearFromParams/fromParams roundtrip）
// 2. nodeFinalResultFromExecution 的型別判定（四型）
// 3. 寧降級不假成功（壞結構→null、空 payload→null、失敗→null）
import 'package:flutter_test/flutter_test.dart';

import 'package:bridge_app/models/entity_graph/node_final_result.dart';

void main() {
  group('NodeFinalResult 回寫純函數', () {
    test('writeToParams→fromParams roundtrip（text 型）', () {
      final params = <String, dynamic>{'label': '交付', 'displayMode': 'text'};
      final written = NodeFinalResult.writeToParams(
        params,
        kind: NodeResultKind.text,
        payload: '這是一份報告全文。',
        completedAt: DateTime(2026, 12, 9, 14, 32),
      );
      // 原 map 不被動到
      expect(params.containsKey('_finalResult'), isFalse);
      final r = NodeFinalResult.fromParams(written);
      expect(r, isNotNull);
      expect(r!.kind, NodeResultKind.text);
      expect(r.payload, '這是一份報告全文。');
      expect(r.completedLabel, '12-09 14:32');
      expect(r.kindLabel, '文字結果');
    });

    test('writeToParams→fromParams roundtrip（image 型，b64+url）', () {
      final written = NodeFinalResult.writeToParams(
        const {},
        kind: NodeResultKind.image,
        payload: '主圖',
        imageB64: 'QUJD', // 'ABC'
        imageUrl: 'https://example.com/a.png',
      );
      final r = NodeFinalResult.fromParams(written)!;
      expect(r.kind, NodeResultKind.image);
      expect(r.imageB64, 'QUJD');
      expect(r.imageUrl, 'https://example.com/a.png');
    });

    test('writeToParams→fromParams roundtrip（web/file 型）', () {
      final web = NodeFinalResult.fromParams(NodeFinalResult.writeToParams(
        const {},
        kind: NodeResultKind.web,
        payload: '<html><body>hi</body></html>',
      ))!;
      expect(web.kind, NodeResultKind.web);

      final file = NodeFinalResult.fromParams(NodeFinalResult.writeToParams(
        const {},
        kind: NodeResultKind.file,
        payload: '輸出檔案',
        filePath: '/tmp/out.png',
      ))!;
      expect(file.kind, NodeResultKind.file);
      expect(file.filePath, '/tmp/out.png');
    });

    test('clearFromParams 清除', () {
      final written = NodeFinalResult.writeToParams(
        {'label': 'x'},
        kind: NodeResultKind.text,
        payload: 'y',
      );
      final cleared = NodeFinalResult.clearFromParams(written);
      expect(cleared.containsKey('_finalResult'), isFalse);
      expect(NodeFinalResult.fromParams(cleared), isNull);
    });

    test('寧降級不假成功——壞結構/未知 kind/空內容一律 null', () {
      expect(NodeFinalResult.fromParams(const {}), isNull);
      expect(NodeFinalResult.fromParams({'_finalResult': 'not-a-map'}),
          isNull);
      expect(
          NodeFinalResult.fromParams(const {
            '_finalResult': {'kind': 'unknown-kind', 'payload': 'x'},
          }),
          isNull);
      // 空組合（無 payload 無圖無檔）＝沒結果
      expect(
          NodeFinalResult.fromParams(const {
            '_finalResult': {'kind': 'text', 'payload': ''},
          }),
          isNull);
      // 時間壞掉照樣給結果
      final badTime = NodeFinalResult.fromParams(const {
        '_finalResult': {
          'kind': 'text',
          'payload': 'ok',
          'completedAt': 'not-a-date',
        },
      })!;
      expect(badTime.completedLabel, '');
    });
  });

  group('nodeFinalResultFromExecution 型別判定', () {
    test('失敗 → null（不回寫）', () {
      expect(
          nodeFinalResultFromExecution(
              success: false, output: 'whatever'),
          isNull);
    });

    test('有圖 b64 → image', () {
      final r = nodeFinalResultFromExecution(
        success: true,
        output: '生成完成',
        imageB64: 'QUJD',
      )!;
      expect(r.kind, NodeResultKind.image);
    });

    test('有圖 URL → image', () {
      final r = nodeFinalResultFromExecution(
        success: true,
        output: '生成完成',
        imageUrl: 'https://example.com/x.png',
      )!;
      expect(r.kind, NodeResultKind.image);
    });

    test('明確 filePath → file', () {
      final r = nodeFinalResultFromExecution(
        success: true,
        output: '已存檔',
        filePath: '/Users/x/bridge_media_store/a.png',
      )!;
      expect(r.kind, NodeResultKind.file);
    });

    test('output 內嵌「路徑: /…」→ file（引擎鏈慣例）', () {
      final r = nodeFinalResultFromExecution(
        success: true,
        output: '圖片已存檔\n路徑: /Users/x/bridge_media_store/img_001.png\n共 1 張',
      )!;
      expect(r.kind, NodeResultKind.file);
      expect(r.filePath, '/Users/x/bridge_media_store/img_001.png');
    });

    test('HTML 文字 → web', () {
      final html =
          '<!doctype html><html><body><div>hi</div><section>a</section></body></html>';
      final r = nodeFinalResultFromExecution(success: true, output: html)!;
      expect(r.kind, NodeResultKind.web);
    });

    test('一般文字 → text；超長 payload 截斷不炸', () {
      final r = nodeFinalResultFromExecution(
          success: true, output: '這是一段普通的報告文字。')!;
      expect(r.kind, NodeResultKind.text);

      final long = 'a' * 70000;
      final r2 = nodeFinalResultFromExecution(success: true, output: long)!;
      expect(r2.payload, ''); // 超長寧可空（inline 顯示仍有現行 fallback）
    });

    test('inlinePayload 截斷（>800 字加刪節號）', () {
      final long = 'x' * 900;
      final written = NodeFinalResult.writeToParams(
        const {},
        kind: NodeResultKind.text,
        payload: long,
      );
      final r = NodeFinalResult.fromParams(written)!;
      expect(r.inlinePayload.length, lessThan(long.length));
      expect(r.inlinePayload.endsWith('…'), isTrue);
    });
  });
}
