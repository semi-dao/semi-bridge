// [向量庫補完計劃 §A1 2026-12-19] 意圖分類器黃金題——三種意圖各 ≥3 條繁中例句。
// 純 Dart 單測：分類器零依賴（免嵌入免模型免 DB），不需要 setUp/tearDown。
import 'package:bridge_app/services/search/memory_intent_classifier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const classifier = MemoryIntentClassifier();

  MemoryIntent of(String q) => classifier.classify(q);

  group('決策史意圖（decision_history）', () {
    test('「之前是怎麼決定的」時間＋決策動詞', () {
      expect(of('我們之前是怎麼決定用 SQLite 的？'),
          MemoryIntent.decisionHistory);
    });
    test('「為什麼選」直接決策回溯', () {
      expect(of('為什麼選 bge-m3 不選其他嵌入模型'),
          MemoryIntent.decisionHistory);
    });
    test('「當初為什麼要選」', () {
      expect(of('當初為什麼要選 DGX Spark'), MemoryIntent.decisionHistory);
    });
    test('「上次怎麼拍板的」', () {
      expect(of('上次我們怎麼拍板的'), MemoryIntent.decisionHistory);
    });
    test('「當時怎麼說的」回溯舊結論', () {
      expect(of('當時我是怎麼說的來著'), MemoryIntent.decisionHistory);
    });
    test('英語 how did we decide', () {
      expect(of('how did we decide on the vector dimension'),
          MemoryIntent.decisionHistory);
    });
  });

  group('盲區意圖（blind_spot）', () {
    test('「有沒有遺漏」漏族有無句式', () {
      expect(of('我有沒有遺漏什麼地方'), MemoryIntent.blindSpot);
    });
    test('「還有什麼該知道的」補集詢問', () {
      expect(of('還有什麼我該知道的嗎'), MemoryIntent.blindSpot);
    });
    test('「我漏了哪些」漏族＋疑問詞', () {
      expect(of('我漏了哪些風險嗎'), MemoryIntent.blindSpot);
    });
    test('「盲區」語彙直接出現', () {
      expect(of('有沒有什麼盲區是我沒看到的'), MemoryIntent.blindSpot);
    });
    test('「還有哪些我沒想到」', () {
      expect(of('還有哪些是我沒想到的'), MemoryIntent.blindSpot);
    });
    test('英語 what else', () {
      expect(of('what else should I consider'), MemoryIntent.blindSpot);
    });
  });

  group('事實意圖（fact，預設）', () {
    test('純事實問句', () {
      expect(of('bge-m3 是多少維'), MemoryIntent.fact);
    });
    test('日常近鄰問句', () {
      expect(of('小橋昨天說了什麼'), MemoryIntent.fact);
    });
    test('農場事實問句', () {
      expect(of('農場日記裡拱的尺寸是多少'), MemoryIntent.fact);
    });
    test('空字串預設事實', () {
      expect(of(''), MemoryIntent.fact);
      expect(of('   '), MemoryIntent.fact);
    });
  });

  group('優先級與邊界', () {
    test('盲區＋決策史同時命中 → 取盲區（漏的訴求較強）', () {
      expect(of('我們當時有沒有漏掉什麼？順便說說怎麼決定的'),
          MemoryIntent.blindSpot);
    });
    test('IntentAwareSearchResult 標籤字串與枚舉一致', () {
      final r = IntentAwareSearchResult(
        intent: MemoryIntent.decisionHistory.value,
        intentEnum: MemoryIntent.decisionHistory,
        results: const [],
        query: '之前怎麼決定的',
      );
      expect(r.intent, 'decision_history');
      expect(r.isDecisionHistory, isTrue);
      expect(r.isFact, isFalse);
      expect(MemoryIntent.fromValue('blind_spot'), MemoryIntent.blindSpot);
      expect(MemoryIntent.fromValue('垃圾值'), MemoryIntent.fact);
    });
  });
}
