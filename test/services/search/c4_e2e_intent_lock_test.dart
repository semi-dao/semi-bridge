// c4_e2e_intent_lock_test.dart
// [向量庫補完計劃 §C4 2026-12-20] 端對端意圖鎖＋3 顆（案卷回歸鎖②）。
//
// A1 分類器既有黃金題不動，此處補「問句→注入組裝分派」端對端面：
//   ① decision_history 問句 → 分派決策史策略：retrieve limit 放大 5→10
//     ＋時間軸格式化器與原版同構（speaker= 出處戳必要語法 spike 001）。
//   ② blind_spot 問句 → 基底注入＋drift 顯著議題旁證附加（源碼鎖＋
//     DB-free/活盤兩種環境下契約皆字串降級、優雅回基底）。
//   ③ 逃生門 fail-quiet → 全鏈對極端問句永不擲錯、降回現行路徑契約
//     （比照 L2136 分層注入先例）。
// 誠實邊界：真 DB 在場時召回內容差異（舊條真的撈進來）屬裝機活體驗證，
// 本測在 DB-free 環境驗「分派與格式化的結構正確性」，不假裝驗召回內容。
import 'dart:io';

import 'package:bridge_app/services/brain_container/brain_container_service.dart';
import 'package:bridge_app/services/search/chat_injection_route.dart';
import 'package:bridge_app/services/search/memory_search_facade.dart';
import 'package:bridge_app/services/search/memory_intent_classifier.dart';
import 'package:flutter_test/flutter_test.dart';

/// 測試輔助：讀源碼做結構鎖（flutter test 執行於專案根，相對路徑可用）。
class _Src {
  static String facade() => _read('lib/services/search/memory_search_facade.dart');
  static String route() => _read('lib/services/search/chat_injection_route.dart');
  static String _read(String rel) {
    final f = File(rel);
    return f.existsSync() ? f.readAsStringSync() : '';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('意圖鎖①：decision_history 問句 → 分派決策史策略（limit 放大＋時間軸格式化同構）',
      () async {
    const q = '之前竹構溫室是怎麼決定拱型的';
    expect(MemorySearchFacade.instance.classifyIntent(q),
        MemoryIntent.decisionHistory);
    // 端對端：assemble 經非 fact 分支不炸、回傳字串契約成立（DB-free 降空）。
    final out = await ChatInjectionRoute.instance.assemble(userMessage: q);
    expect(out, isA<String>());
    // 結構鎖：決策史支路 retrieve limit 放大 5→10。
    expect(
        RegExp(r'retrieve\(\s*query:\s*query,\s*limit:\s*10\s*\)')
            .hasMatch(_Src.facade()),
        isTrue,
        reason: 'decision_history 策略必須 retrieve limit 放大 5→10');
    // 格式化同構鎖：決策史支路的拼接式與 brain_container_service 原版
    // getFormattedContext 逐字同構（「記憶 N（時間｜speaker=）」語法）。
    final orig = RegExp(
            r"buffer\.write\('記憶 \$\{i \+ 1\}（\$when｜speaker=")
        .hasMatch(_readSrc('lib/services/brain_container/brain_container_service.dart'));
    final mine = RegExp(
            r"buffer\.write\('記憶 \$\{i \+ 1\}（\$\{e\.when\}｜speaker=")
        .hasMatch(_Src.facade());
    expect(orig && mine, isTrue,
        reason: '決策史支路注入格式必須與原版同構（speaker= 出處戳必要語法 spike 001）');
  });

  test('意圖鎖②：blind_spot 問句 → 基底注入＋drift 顯著議題旁證（缺失優雅降回基底）',
      () async {
    const q = '我有沒有漏了什麼沒考慮到的';
    expect(MemorySearchFacade.instance.classifyIntent(q),
        MemoryIntent.blindSpot);
    final out = await ChatInjectionRoute.instance.assemble(userMessage: q);
    expect(out, isA<String>());
    // 源碼鎖：旁證走 A5 drift 報告現成落盤檔（significant_topics），零重算。
    expect(_Src.facade(), contains('significant_topics'));
    expect(_Src.facade(), contains('DriftObserverService'));
    // 環境面：drift 報告在場時旁證附加生效、不在場時＝基底逐字（兩者皆字串）。
    final base =
        await BrainContainerService.instance.getFormattedContext(q);
    if (File(DriftReportPathForTest.value()).existsSync()) {
      expect(out.contains('漂移顯著議題') || out == base, isTrue,
          reason: '報告在場→附加旁證；無顯著議題→降回基底，二者必居其一');
    } else {
      expect(out, base, reason: '報告缺失→blind_spot 降回基底契約');
    }
  });

  test('意圖鎖③：逃生門 fail-quiet——全鏈對極端問句永不擲錯，降回現行路徑契約',
      () async {
    // 空/噪声/超長問句全鏈走一遍不擲錯（fact→直通；分類炸→直通）。
    for (final q in ['', '   ', '？', '之前\n怎麼', 'x' * 5000]) {
      final out = await ChatInjectionRoute.instance.assemble(userMessage: q);
      expect(out, isA<String>());
    }
    // assemble 內部雙層逃生門（分類層＋策略層各自 try/catch fail-quiet）。
    expect('catch'.allMatches(_Src.route()).length, greaterThanOrEqualTo(2),
        reason: '逃生門需分類層＋策略層各自包 try/catch（比照 L2136 fail-quiet 先例）');
    // 契約面：非 fact 策略＝基底（getFormattedContext）＋只加不改——本測環境
    // getFormattedContext 降空（DB 未開），故輸出必須「空基底或基底＋附加」
    // 二者之一，絕無獨立於基底的新内容、絕不擲錯。
    final base =
        await BrainContainerService.instance.getFormattedContext('之前怎麼決定的');
    final out = await MemorySearchFacade.instance
        .contextForIntent(query: '之前怎麼決定的', intent: MemoryIntent.blindSpot);
    expect(out == base || (base.isEmpty && out.startsWith('⚠ 漂移顯著議題')), isTrue,
        reason: '策略失敗/無旁證時須逐字降回基底（fail-quiet 契約）');
  });
}

/// drift 報告路徑（比照 DriftObserverService.reportPath 的測試安全版——
/// 只算路徑不讀檔不觸 DB）。
class DriftReportPathForTest {
  static String value() {
    final dir = Platform.environment['BRIDGE_BRAIN_STATE'] ??
        '${Platform.environment['HOME']}/Library/Application Support/farm.test.bridgeApp/brain_state';
    return '$dir/drift_report_v1.json';
  }
}

String _readSrc(String rel) {
  final f = File(rel);
  return f.existsSync() ? f.readAsStringSync() : '';
}
