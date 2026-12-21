// [小葵 2026-12-10] 全域測試防呆——「測試絕不碰真庫」從慣例升級為強制
//
// 起因：卡住偵測 shadow 落地後，agent_loop 測試（alpha/beta 合成序列）
// 經生產接線把 35 筆假帳寫進真實 causal_ledger.db。根因＝CausalLedger
// singleton 未 initialize 時 record() 惰性走 defaultDbPath（真庫）。
// R4 教訓（cognitive_wound_test 註解）早已存在，但靠每個測試自律；
// 此檔讓所有 test/*.dart 執行前先全域改道暫存庫，一勞永逸。
//
// 注意：需要「故意測真庫行為」的測試（如 causal_ledger_test 自己
// initialize(dbPath:)）不受影響——它們的顯式注入優先於此預先改道？
// 不——singleton 先到先得：causal_ledger_test 的 setUp 若發現 _db 已開
// 會直接沿用暫存庫，其後 initialize(dbPath:) 因 `if (_db != null) return`
// 被跳過。故該測試若斷言「寫入路徑=我給的 dbPath」需自行 resetForTest()。
import 'dart:io';

import 'package:bridge_app/services/causal/causal_ledger_service.dart';

Future<void> testExecutable(Future<void> Function() testMain) async {
  final tmp = Directory.systemTemp.createTempSync('bridge_ledger_isolation_');
  CausalLedger.instance.resetForTest();
  await CausalLedger.instance.initialize(dbPath: '${tmp.path}/isolated.db');
  // 暫存庫留給 OS 回收即可（macOS 重啟自清）；不顯式刪，避免與
  // WAL 檔案關閉競態。
  await testMain();
}
