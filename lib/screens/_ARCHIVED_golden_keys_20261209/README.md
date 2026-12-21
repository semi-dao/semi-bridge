# golden_keys_screen 封存紀錄

- **封存日期**：2026-12-09（A2 執行，Blue 令「引用一絲是什麼？準備好收尾後再清除」）
- **來源**：全貌共識盤點-2026-11-26 列為「最大屍」（1915 行展示層孤島）
- **12-09 複核定讞**：
  - capability_center_screen 對 GoldenKeysScreen 的引用实為 L4 歷史註解（「取代 GoldenKeysScreen」），非程式碼
  - `/golden-keys` 路由（app.dart）實際 builder 回的是 CapabilityCenterScreen——舊址幽靈兼容，與本檔無關
  - bridge_desktop `case 'golden_keys'` 也只是導向系統設定頁，不 import 本檔
  - 即 production 對本檔**零真引用**，唯一引用者是同批封存的孤兒測試
- **處置**：本檔＋孤兒測試 git mv 進本目錄（歷史可 `git log --follow` 追溯）。
  舊 `/golden-keys` URL 與 `golden_keys` action 詞的用戶行為**零變化**（照走能力中心/系統設定）。
- **測試轉存**：`test_golden_keys_screen_test.dart`（原 test/golden_keys_screen_test.dart，5 測）
  轉存本目錄，`flutter test` 不再掃描（lib/ 下非測試路徑）。要複跑：
  `dart test` 殼或手動搬回 test/。
- **復活指北**：若金鑰匙功能要復活，先讀 capability_center_screen（現行正統）再決定是否啟屍。
