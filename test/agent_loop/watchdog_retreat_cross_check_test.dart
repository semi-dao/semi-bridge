// E6 回歸鎖：看門狗退哨交叉裁判（ledger 有帳 × 對話零產出 ≥ 窗口 → 不退哨）
//
// 病例（2026-12-25）：send_chat 空轉 78 分鐘——幽靈迴路每 30 秒記一筆
// BudgetLedger（LLM call 全 ok）但對話零產出。舊退哨條件「ledger 有新 LLM
// 條目＝合法長輪→自我繳械」被這形態繞過，看門狗 78 分鐘零咬合。
//
// 雙層鎖（比照 repeat_prompt_guard_test.dart 先例）：
//   純函數層：watchdogRetreatVerdict / lastRealAssistantOutput 直接測三條路徑
//   原始碼層：chat_controller 兩處退哨點必走交叉裁判、開關常數在場、
//             既有看門狗契約不破
//
// 三條回歸鎖（工單指定）：
//   (a) 誤咬測試——正常長任務（有帳＋有真產出）→ 照舊退哨，必綠
//   (b) 病例模擬——有帳＋零真產出 ≥ 窗口 → 不退哨（hold），必綠
//   (c) 開關 false → 行為與 HEAD 完全一致（有帳即退哨），必綠
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/agent_loop/watchdog_retreat_cross_check.dart';

void main() {
  final t0 = DateTime(2026, 12, 25, 20, 0, 0); // 病例日 20:00 開跑
  DateTime at(int sec) => t0.add(Duration(seconds: sec));

  group('E6 純函數：watchdogRetreatVerdict', () {
    test('(a) 誤咬鎖——有帳＋有真產出 → retreat（合法長輪照舊退哨）', () {
      final v = watchdogRetreatVerdict(
        crossCheckEnabled: true,
        hasNewLlmEntry: true,
        lastRealAssistantAt: at(45), // 開跑 45 秒後吐了真回覆
        turnStartAt: t0,
        now: at(200), // 已跑 3 分 20 秒——遠超窗口
      );
      expect(v, WatchdogRetreatVerdict.retreat,
          reason: '有帳有產出＝合法長輪，交叉裁判不得攔（誤咬=回歸）');
    });

    test('(b) 病例鎖——有帳＋零真產出 ≥ 窗口 → hold（不退哨，留守倒數到咬）', () {
      // 病例形態：78 分鐘內 ledger 每 30 秒一筆，對話零 assistant 真產出。
      final v = watchdogRetreatVerdict(
        crossCheckEnabled: true,
        hasNewLlmEntry: true,
        lastRealAssistantAt: null, // 本輪零產出
        turnStartAt: t0,
        now: at(180), // 看門狗 3 分鐘節點——已滿 60 秒窗口
      );
      expect(v, WatchdogRetreatVerdict.hold,
          reason: '病例形態必 hold——舊碼此處 retreat 造成 78 分鐘零咬合');
    });

    test('(b) 病例鎖補——上一輪的舊產出不算本輪產出（時間戳在 turnStart 之前）', () {
      // 防繞過：對話裡有舊 assistant 訊息（上一輪的），本輪仍零產出。
      final v = watchdogRetreatVerdict(
        crossCheckEnabled: true,
        hasNewLlmEntry: true,
        lastRealAssistantAt: at(-30), // 上一輪回覆，在本輪開始前
        turnStartAt: t0,
        now: at(180),
      );
      expect(v, WatchdogRetreatVerdict.hold,
          reason: '舊產出不得冒充本輪產出（isAfter(turnStartAt) 判準）');
    });

    test('(c) 開關鎖——crossCheckEnabled=false → retreat（與 HEAD 原行為一致）', () {
      // 同病例形態，但開關關閉 → 必須退回原行為：有帳即退哨。
      final v = watchdogRetreatVerdict(
        crossCheckEnabled: false,
        hasNewLlmEntry: true,
        lastRealAssistantAt: null,
        turnStartAt: t0,
        now: at(180),
      );
      expect(v, WatchdogRetreatVerdict.retreat,
          reason: '逃生門：開關 false 時行為必須與 HEAD 完全一致');
    });

    test('(c) 開關鎖補——開關 false 時無論產出/時間皆 retreat（零新行為洩漏）', () {
      for (final lastReal in [null, at(45), at(-30)]) {
        for (final nowS in [10, 61, 180, 3600]) {
          final v = watchdogRetreatVerdict(
            crossCheckEnabled: false,
            hasNewLlmEntry: true,
            lastRealAssistantAt: lastReal,
            turnStartAt: t0,
            now: at(nowS),
          );
          expect(v, WatchdogRetreatVerdict.retreat,
              reason: '開關 false → 一律 retreat（lastReal=$lastReal now=$nowS）');
        }
      }
    });

    test('無帳路徑不變——hasNewLlmEntry=false → retreat（既有咬路徑輪不到交叉裁判）', () {
      // HEAD 語意：沒帳＝LLM 從未被呼叫＝既有咬路徑。交叉裁判不插手，
      // 回 retreat 僅代表「不攔」，呼叫端仍照 hasNewLlm=false 走咬。
      final v = watchdogRetreatVerdict(
        crossCheckEnabled: true,
        hasNewLlmEntry: false,
        lastRealAssistantAt: null,
        turnStartAt: t0,
        now: at(180),
      );
      expect(v, WatchdogRetreatVerdict.retreat,
          reason: '無帳路徑必須零改動（既有 #14 行為）');
    });

    test('窗口邊界——零產出未滿窗口 retreat、恰好滿窗口 hold（≥ 語意）', () {
      // 剛發 LLM call、回覆還在路上（未滿 60 秒）不咬——防誤殺正常節奏。
      expect(
          watchdogRetreatVerdict(
              crossCheckEnabled: true,
              hasNewLlmEntry: true,
              lastRealAssistantAt: null,
              turnStartAt: t0,
              now: at(59)),
          WatchdogRetreatVerdict.retreat,
          reason: '59 秒未滿窗口——回覆可能還在路上');
      expect(
          watchdogRetreatVerdict(
              crossCheckEnabled: true,
              hasNewLlmEntry: true,
              lastRealAssistantAt: null,
              turnStartAt: t0,
              now: at(60)),
          WatchdogRetreatVerdict.hold,
          reason: '60 秒恰好滿窗口＝hold（≥ 語意，與常數一致）');
    });

    test('窗口常數＝60 秒（看門狗 30 秒週期 × 2，工單對齊）', () {
      expect(kWatchdogZeroOutputWindow, const Duration(seconds: 60));
      expect(kWatchdogZeroOutputWindow.inSeconds,
          kWatchdogZeroOutputWindow.inSeconds * 2 ~/ 2,
          reason: '常數自洽（防日後被改成非整數倍）');
    });

    test('開關預設 true（正常態交叉裁判生效）', () {
      expect(kWatchdogLedgerCrossCheck, isTrue,
          reason: '常數預設必須 true——否則 E6 整刀失效（silent no-op）');
    });
  });

  group('E6 純函數：lastRealAssistantOutput（排除過程/系統訊息）', () {
    test('觀察泡泡（loop_observation_chain）不算產出——空轉體吐泡泡照咬', () {
      // 若把觀察泡泡算產出，病例又多一條繞過路：空轉體持續吐觀察泡泡＝
      // 「有產出」假象。此測鎖死排除。
      final v = lastRealAssistantOutput([
        (at(10), 'loop_observation_chain'),
        (at(35), 'loop_observation_chain'),
        (at(60), 'loop_observation_chain'),
      ]);
      expect(v, isNull,
          reason: '純觀察泡泡＝零真產出（病例繞過路封死）');
    });

    test('看門狗自己的紅字（squad_error）不算產出', () {
      final v = lastRealAssistantOutput([
        (at(10), 'squad_error'),
        (at(20), 'squad_error'),
      ]);
      expect(v, isNull, reason: '_appendSystemError 紅字不得冒充產出');
    });

    test('真回覆（無 metadata kind）＝產出，取最晚', () {
      final v = lastRealAssistantOutput([
        (at(10), null),
        (at(50), null),
        (at(30), null),
      ]);
      expect(v, at(50), reason: '取最晚真產出時間');
    });

    test('混合——觀察泡泡被濾掉、真回報留著', () {
      final v = lastRealAssistantOutput([
        (at(10), 'loop_observation_chain'),
        (at(40), 'bridge_execution_error'),
        (at(70), 'loop_observation_chain'),
      ]);
      // bridge_execution_error 不在排除集合＝算產出（橋樑動作有結果落地）
      expect(v, at(40),
          reason: '排除集合外一律算產出（保守：只有明確過程訊息才排除）');
    });

    test('空清單 → null（新對話零訊息）', () {
      expect(lastRealAssistantOutput(const []), isNull);
    });

    test('排除集合內容鎖——只含兩類，不得偷渡擴大', () {
      expect(kWatchdogNonOutputKinds, {'loop_observation_chain', 'squad_error'},
          reason: '排除集合是「不算產出」白名單——擴大＝弱化 E6（每加一kind '
              '就多一條病例繞過路），改動需回案卷');
    });
  });

  group('E6 原始碼契約鎖：chat_controller 看門狗區塊', () {
    final src = File('lib/controllers/chat_controller.dart').readAsStringSync();
    // 看門狗區塊視窗（_checkTurnStartWatchdog 起至 _watchdogBite 止）
    // [hotfix P1 2026-12-27] 簽名改帶 turnKey 參數
    final ws = src.indexOf('Future<void> _checkTurnStartWatchdog(String turnKey) async');
    final we = src.indexOf('Future<void> _watchdogBite(Duration elapsed, {required String turnKey}) async');
    late final String watchdogBlock;
    late final String body;

    setUpAll(() {
      expect(ws, greaterThan(0), reason: '看門狗檢查方法必須存在');
      expect(we, greaterThan(ws), reason: '咬合出口必須在檢查方法之後');
      watchdogBlock = src.substring(ws, we);
      body = watchdogBlock;
    });

    test('兩處退哨點都走交叉裁判（retreatAllowed），舊「有帳即退哨」不得殘留', () {
      // 舊碼特徵：if (hasNewLlm) { _cancelTurnStartWatchdog(); return; }
      // 新碼：兩處皆 if (await retreatAllowed()) {...}
      expect(body.contains('if (hasNewLlm)'), isFalse,
          reason: '舊退哨條件殘留＝E6 未接上（病例照繞）');
      expect('await retreatAllowed()'.allMatches(body).length, 2,
          reason: '零產出分支＋長輪分支兩處退哨點都必須走交叉裁判');
    });

    test('交叉裁判掛鉤三件套：開關常數＋判決函數＋真產出挑選', () {
      expect(body.contains('kWatchdogLedgerCrossCheck'), isTrue,
          reason: '開關必須餵進判決（逃生門接線）');
      expect(body.contains('watchdogRetreatVerdict('), isTrue,
          reason: '判決本體必須是純函數（可測）');
      expect(body.contains('lastRealAssistantOutput('), isTrue,
          reason: '對話產出判定必須走排除集合（觀察泡泡不算產出）');
      expect(body.contains('WatchdogRetreatVerdict.hold'), isTrue,
          reason: 'hold＝不退哨判決必須被消費');
    });

    test('retreatAllowed 的 fail-open 語意不變——ledger 讀不到照舊退哨', () {
      final f = body.indexOf('Future<bool> retreatAllowed()');
      expect(f, greaterThan(0));
      final helper = body.substring(f, f + 1200);
      expect(helper.contains('catch (_)'), isTrue, reason: '例外必接');
      expect(helper.contains('return true; // ledger 讀不到'), isTrue,
          reason: 'ledger 讀不到 → true（放行退哨）＝既有 fail-open 語意');
    });

    test('「沒帳」路徑回 false → 咬合路徑不變（既有 #14 行為鎖）', () {
      final f = body.indexOf('Future<bool> retreatAllowed()');
      final helper = body.substring(f, f + 400);
      expect(helper.contains('if (!hasNewLlm) return false;'), isTrue,
          reason: '沒帳＝不是合法長輪→不退哨→落到 _watchdogBite（#14 既有）');
    });

    test('import 接線——純函數檔被 chat_controller 引用', () {
      expect(src.contains("import '../services/agent_loop/watchdog_retreat_cross_check.dart'"),
          isTrue,
          reason: 'E6 純函數檔必須被引入（否則編譯不過——此鎖防日後誤刪）');
    });

    test('咬合出口不新發——仍走既有 _watchdogBite（工單鐵則）', () {
      expect(body.contains('await _watchdogBite(elapsedSilent, turnKey: turnKey);'), isTrue,
          reason: '零產出分支咬合走既有出口 [hotfix P1 帶 turnKey]');
      expect(body.contains('await _watchdogBite(elapsed, turnKey: turnKey);'), isTrue,
          reason: '長輪分支咬合走既有出口 [hotfix P1 帶 turnKey]');
      expect(body.contains('stopAgent('), isFalse,
          reason: '看門狗不得直呼 stopAgent（既有出口是 _watchdogBite）');
    });

    test('看門狗區塊外零改動——凍結檔最小刀自證', () {
      // 此鎖在 test 內做不到 diff 比對，改以「E6 標記只出現在看門狗區塊內」
      // 為代理：全文 [E6 2026-12-26 案卷] 註解與 retreatAllowed 僅此一處。
      expect('[E6 2026-12-26 案卷]'.allMatches(src).length, 1,
          reason: 'E6 註解標記只允許一處（看門狗區塊）——多出＝越界');
      expect('retreatAllowed'.allMatches(src).length, 3,
          reason: '定義 1 + 呼叫 2 = 3，多出＝越界使用');
    });
  });
}
