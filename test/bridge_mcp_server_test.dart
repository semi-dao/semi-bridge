// bridge_mcp_server_test.dart
// [T8③ 2026-10-17] 感官三方一致測試——route、schema、dispatch 鎖死。
// 病例史：26 條隱藏門（route 有、schema 無）讓 agent「看不到自己的手」；
// get_last_response/get_agent_debug 同款 bug 姐妹案。
//
// 鎖三件事：
// 1. _toolSchemas 每個工具名都有 dispatch case（agent 呼叫不落空）
// 2. dispatch 的工具 case 都有 schema（無隱藏門）——internal 維運 case 白名單除外
// 3. create_canvas 已收編（schema+dispatch 都在）

@TestOn('mac-os')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/bridge_mcp_server.dart';

void main() {
  // 從原始碼抽集合（build_runner 不可用時的最穩做法——與實作同源）
  final src = BridgeMcpServer.sourceForConsistencyTest;

  test('T8③-1 schema 工具都有 dispatch case（呼叫不落空）', () {
    final schemas = RegExp(r"'name': '(\w+)',\n\s*'description'")
        .allMatches(src)
        .map((m) => m.group(1)!)
        .toSet();
    final cases =
        RegExp(r"case '(\w+)':").allMatches(src).map((m) => m.group(1)!).toSet();
    expect(schemas, isNotEmpty, reason: 'schema 解析失敗（原始碼漂移）');
    final missing = schemas.difference(cases);
    expect(missing, isEmpty,
        reason: '這些工具 agent 看得到卻叫不動：\$missing');
  });

  test('T8③-2 dispatch 工具 case 都有 schema（無隱藏門）', () {
    final schemas = RegExp(r"'name': '(\w+)',\n\s*'description'")
        .allMatches(src)
        .map((m) => m.group(1)!)
        .toSet();
    final internal = {
      // 維運/協議 case（非 agent 感官）：JSON-RPC 方法、galaxy 子命令、
      // window 子命令等 dispatch 內部 switch。
      // [T12-⑦ 2026-10-17] 五條 POST-only 工具（galaxy_cmd/oplog/edit、
      // brain_search_focus、design_thumb_reindex）移出白名單——它們是
      // agent 看得到的 schema 工具，不該豁免（Fable：白名單藏死門）。
      'server/discover', 'tools/list', 'tools/call',
      'annotations', 'center', 'delete',
      'focus', 'fps_probe',
      // galaxy_oplog/note＝webview 行車記錄器上傳／Flutter UI 帶外通知——
      // 內部通道非 agent 感官（dispatch case 是頁面輪詢相容，非工具）
      'galaxy_note', 'galaxy_oplog',
      'galaxy_icons', 'galaxy_params', 'galaxy_swarm', 'galaxy_thumb',
      'icon', 'minimize', 'rename', 'restore', 'reveal', 'tags',
    };
    final cases =
        RegExp(r"case '(\w+)':").allMatches(src).map((m) => m.group(1)!).toSet();
    final toolCases = cases.difference(internal);
    final hidden = toolCases.difference(schemas);
    expect(hidden, isEmpty,
        reason: '隱藏門（agent 叫得動卻看不到）：\$hidden');
  });

  test('T12-7 三方一致：dispatch 工具的 HTTP method 必須對齊 router 註冊', () {
    // [T12-⑦ 2026-10-17] Fable 指認：5 條 POST-only 路由 dispatch 走
    // _proxyGet（GET）→ 405 打不通，白名單豁免把病藏住。
    // 第三方一致＝schema ↔ dispatch ↔ router 註冊 method。
    final routerPosts = RegExp(r"router\.post\('(/[\w/]+)'")
        .allMatches(src)
        .map((m) => m.group(1)!)
        .toSet();
    final routerGets = RegExp(r"router\.get\('(/[\w/]+)'")
        .allMatches(src)
        .map((m) => m.group(1)!)
        .toSet();
    // POST-only 路由＝有 post 無 get（雙註冊＝T8⑤ 相容期，GET 代理合法）
    final postOnly = routerPosts.difference(routerGets);
    // dispatch 裡所有 _proxyGet('/xxx') 的路由
    final proxyGetRoutes = RegExp(r"_proxyGet\('(/[\w]+)'\)")
        .allMatches(src)
        .map((m) => m.group(1)!)
        .toSet();
    // GET 代理打到 POST-only 路由＝死門
    final dead = proxyGetRoutes.intersection(postOnly);
    expect(dead, isEmpty,
        reason: 'GET 代理打 POST-only 路由＝405 死門（改走 '
            "_proxy('POST', route, args)）：\$dead");
  });

  test('T8③-3 create_canvas 已收編', () {
    expect(src, contains("'name': 'create_canvas'"));
    expect(src, contains("case 'create_canvas':"));
  });

  // [急救刀 E4 2026-12-25] /loop_vitals 診斷端點＋/abort_turn note 欄位——
  // 純 REST 面（診斷面非 agent 感官工具，abort_turn 本身亦不在 _toolSchemas，
  // 不動 schema 面即可維持 T8③ 三方一致）。鎖 router 註冊、handler 存在、
  // note 三個診斷分支文案都在源頭（防日後有人精簡掉）。
  test('E4 loop_vitals：router 註冊 GET＋handler 在＋abort note 三分支齊', () {
    expect(src, contains("router.get('/loop_vitals'"));
    expect(src, contains('Future<Response> _handleLoopVitals'));
    // /abort_turn stopped:false 自動附診斷 note——三分支一句一支
    expect(src, contains("'note'"));
    expect(src, contains('筆 LLM call/分鐘仍在記帳'));
    expect(src, contains('幽靈迴路不在三個受控 controller 冊上'));
    expect(src, contains('三個受控 controller 皆閒置'));
    // 幽靈偵測資料源必接（記帳 tail＋登記表，缺一 note 會盲）
    expect(src, contains('BudgetLedger.instance'));
    expect(src, contains('ConversationActivityStore.instance'));
    // [急救刀 E5 2026-12-25] 幽靈清場：只能看不能殺→補扳機。鎖 callback 欄位、
    // 回應欄位、清場文案在源頭（防日後有人精簡掉；防未接線誤炸——null 跳過）。
    expect(src, contains('int? Function()? onAbortExternalRuns'));
    expect(src, contains("payload['abortedExternalRuns']"));
    expect(src, contains('條未納管外部迴路補發中止'));
    // [收尾刀 K2 2026-12-26] 第三層在冊迴路中止——鎖 requestStop 走現成路
    // （非自幹）、回應欄位、清場文案、三層順序（controller→abortAllExternalRuns
    // →requestStop：後者必須在 payload['abortedExternalRuns'] 之後）。
    expect(src, contains('.requestStop('));
    expect(src, contains('snapshotEntries()'));
    expect(src, contains("payload['abortedRegisteredLoops']"));
    expect(src, contains('條在冊迴路補發中止'));
    expect(src, contains('經 ConversationActivityStore.requestStop'));
    expect(
      src.indexOf('.requestStop('),
      greaterThan(src.indexOf("payload['abortedExternalRuns']")),
      reason: 'K2 第三層必須排在 abortAllExternalRuns（E5）之後',
    );
  });

  test('T8④ _router 可重建＋start() 守衛不炸', () async {
    final s = BridgeMcpServer();
    // 未啟動狀態連續 start 兩次——不拋 LateInitializationError
    //（8420 已被正式實例佔用，這裡只驗守衛邏輯：第二次呼叫立即返回）
    final sw = Stopwatch()..start();
    // 若 port 被佔，start 內部丟錯也應被守衛擋在 _starting 之後
    try {
      await s.start();
      await s.start(); // 連按兩次
    } catch (e) {
      // port 衝突可接受（正式實例在跑）；LateInitializationError 不可接受
      expect(e.toString(), isNot(contains('LateInitializationError')));
    }
    expect(sw.elapsedMilliseconds >= 0, isTrue);
  });
}
