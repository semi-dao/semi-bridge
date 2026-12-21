// [向量庫補完計劃 §A1 2026-12-19] facade 意圖策略層標籤面單測。
//
// 誠實邊界：本測只驗「標籤在執行鏈上正確流動」——searchWithIntent 的
// 召回內容＝search() 原體（過渡態設計），不驗召回差異（A3/A4 未落地，
// 無差異可驗）。DB 未初始化環境下 search 召回降空/降路不影響標籤斷言。
import 'package:bridge_app/services/search/memory_search_facade.dart';
import 'package:bridge_app/services/search/memory_intent_classifier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('classifyIntent 直通分類器（facade 入口收口）', () {
    expect(MemorySearchFacade.instance.classifyIntent('之前怎麼決定的'),
        MemoryIntent.decisionHistory);
    expect(MemorySearchFacade.instance.classifyIntent('我有沒有漏了什麼'),
        MemoryIntent.blindSpot);
    expect(MemorySearchFacade.instance.classifyIntent('今天天氣如何'),
        MemoryIntent.fact);
  });

  test('searchWithIntent 回傳物件帶正確 intent 標籤（空 query 不炸）', () async {
    final fact = await MemorySearchFacade.instance
        .searchWithIntent(query: 'bge-m3 是多少維');
    expect(fact.intent, 'fact');
    expect(fact.isFact, isTrue);

    final empty =
        await MemorySearchFacade.instance.searchWithIntent(query: '   ');
    expect(empty.intent, 'fact');
  });
}
