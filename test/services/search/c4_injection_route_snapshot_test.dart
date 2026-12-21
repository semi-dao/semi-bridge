// c4_injection_route_snapshot_test.dart
// [向量庫補完計劃 §C4 2026-12-20] 快照鎖——fact 路零行為漂移的結構性鎖。
//
// 案卷回歸鎖①「10 條事實類問句改前/改後 contextMemory 組裝逐字相等」的
// 務實達成方式（兩層合體，DB-free 可跑）：
//   層1（源碼鎖）：ChatInjectionRoute.assemble 的 fact 分支必須「原樣直調
//     BrainContainerService.instance.getFormattedContext(userMessage)」——
//     即組裝語意＝改前那一行，不存在任何加工。源碼漂了此鎖紅。
//   層2（函數級直通斷言）：facade.contextFormatted 是 getFormattedContext
//     的純直通（contextFormatted(q) ≡ getFormattedContext(q)，同單例同
//     參數）；且 contextForIntent(fact) ≡ contextFormatted ≡ 原版。
//     DB 未初始化環境下兩者同降空字串——「逐字相等」在無 DB 環境＝同为空，
//     在有 DB 環境由「同一實作同一物件」結構保證（retrieve 只被調一次）。
//   層3（10 條問句的分派面）：事實類問句全部走 fact 分支（不觸新策略碼）。
// 端對端真值面（DB 在場逐字比對）屬裝機活體驗證，另立於回報，不在單測假裝。
import 'dart:io';

import 'package:bridge_app/services/brain_container/brain_container_service.dart';
import 'package:bridge_app/services/search/chat_injection_route.dart';
import 'package:bridge_app/services/search/memory_intent_classifier.dart';
import 'package:bridge_app/services/search/memory_search_facade.dart';
import 'package:flutter_test/flutter_test.dart';

/// 剝行註解（// 起首到行尾），讓源碼鎖的 Regex 只對代碼本體匹配。
String _stripComments(String src) =>
    src.split('\n').map((l) {
      final i = l.indexOf('//');
      return i < 0 ? l : l.substring(0, i);
    }).join('\n');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 10 條事實類問句（繁中，覆蓋各場景；分類器必須全部判 fact）。
  const factQueries = [
    'bge-m3 是多少維',
    '竹構溫室拱型寬幾米',
    'DGX Spark 記憶體多大',
    '魚菜共生案的合作夥伴是誰',
    'bridge_app 用的什麼框架',
    '宜蘭禮拜堂在哪個縣市',
    'qwen3.8 是哪家公司出的',
    '農場日記都幾點輸出',
    '總備份放在哪個碟',
    'VoiceKey 的熱鍵是哪個鍵',
  ];

  test('層3：10 條事實類問句全走 fact 分支（零新策略碼觸及）', () {
    for (final q in factQueries) {
      expect(MemorySearchFacade.instance.classifyIntent(q),
          MemoryIntent.fact,
          reason: '「$q」應判 fact——漏判即快照鎖失效（會觸及新策略路）');
    }
  });

  test('層1 源碼鎖：assemble fact 分支＝原樣直調 getFormattedContext(userMessage)',
      () {
    final src = _stripComments(
        File('lib/services/search/chat_injection_route.dart').readAsStringSync());
    // fact 分支的直接呼叫形狀（改前 chat_controller 那一行的等價物）。
    expect(
        RegExp(
                r'intent\s*==\s*null\s*\|\|\s*intent\s*==\s*MemoryIntent\.fact\s*\)\s*\{\s*return\s+BrainContainerService\.instance\.getFormattedContext\(\s*userMessage\s*\)\s*;')
            .hasMatch(src),
        isTrue,
        reason: 'fact 分支必須逐字直調 getFormattedContext(userMessage)，'
            '不得插入任何加工/換路');
    // 全檔只能出現這 2 處 getFormattedContext 呼叫（fact 路＋逃生門降路），
    // 多一個注入點＝漂移嫌疑。
    expect('getFormattedContext'.allMatches(src).length, 2);
  });

  test('層1b 源碼鎖：chat_controller 注入觸點經 ChatInjectionRoute（非旁路直呼）',
      () {
    final src = _stripComments(
        File('lib/controllers/chat_controller.dart').readAsStringSync());
    // _runAgentLoopIfNeeded 注入組裝點的直呼原味必須已收進路由（該方法內
    // 不再殘留 getFormattedContext 直呼——L8634 retrieve 去重路等其他段不受管）。
    final loopBody = src.substring(
        src.indexOf('Future<AgentLoopResult?> _runAgentLoopIfNeeded'));
    expect(loopBody.contains('ChatInjectionRoute.instance'), isTrue);
    expect(loopBody.contains('getFormattedContext'), isFalse,
        reason: '注入組裝點若旁路直呼＝C4 接線斷（快照鎖的源頭）');
  });

  test('層2 函數級直通：contextFormatted(fact 路) ≡ 原版 getFormattedContext（DB 未開環境同降空）',
      () async {
    for (final q in factQueries.take(3)) {
      final viaFacade = await MemorySearchFacade.instance.contextFormatted(q);
      final direct =
          await BrainContainerService.instance.getFormattedContext(q);
      // DB 未初始化環境：同為空字串＝逐字相等；DB 在場環境：純直通同一實作。
      expect(viaFacade, direct, reason: '「$q」fact 路組裝結果漂移');
    }
    // contextForIntent 誤傳 fact ＝ 同直通（防誤用兜底不換路）。
    for (final q in factQueries.take(2)) {
      expect(
          await MemorySearchFacade.instance
              .contextForIntent(query: q, intent: MemoryIntent.fact),
          await BrainContainerService.instance.getFormattedContext(q));
    }
  });

  test('assemble fact 問句＝與原版直呼逐字相等（DB 未開環境）', () async {
    for (final q in factQueries) {
      expect(await ChatInjectionRoute.instance.assemble(userMessage: q),
          await BrainContainerService.instance.getFormattedContext(q),
          reason: '「$q」經路由後注入組裝漂移（fact 路零漂移硬要求）');
    }
  });
}
