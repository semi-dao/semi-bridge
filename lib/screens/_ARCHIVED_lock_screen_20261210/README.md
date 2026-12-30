# lock_screen 封存紀錄

- **封存日期**：2026-12-10（[A6] 切片4，Blue 令）
- **為什麼退役**：自建密碼鎖頁（App 內第二層身分）被 **OS 層認證** 取代——
  `SystemAuthService`（lib/services/system_auth_service.dart）包 LAContext
  （Touch ID／登入密碼）。核心原則（Blue 原話）：**不自建密碼體系**——
  家庭成員各自登陸自己的系統帳號，權限隔離由 OS 保證，App 不發明第二層身分。
  敏感操作（金鑰庫寫入／付款／vault 打包／除痕／SemiDAO 簽名）改為
  「確認內容 → 系統框蓋章 → 執行」的現證閘（validDuration=zero 零記憶閘）。
- **案卷**：`/Volumes/DATA/農場資料庫/Blue資料區/作戰室/BRIDGE/系統層認證綁定-案卷-v1.md`
- **處置**：git mv 進本目錄（歷史可 `git log --follow` 追溯；比照
  A2 golden_keys 封存慣例，import 相對路徑已補深一層 `../` → `../../`
  讓 analyzer 零 error）。`/lock` 路由與 import 一併拆除——全庫 grep
  零導航入口（無 `go('/lock')` 呼叫），拆除＝零用戶行為變化。
- **依賴屍體**（封存檔 import 但本體仍在 lib/，未跟著退役——誠實清單）：
  - `services/auth_service.dart`（passcode 自建密碼體系）——**封存時點零活體
    caller 定讞**（全庫 grep 僅本封存檔 import），已是孤兒；另案處置
    （本切片不擴刀）。
  - `widgets/adaptive_scaffold.dart`、`services/companion_store.dart`（有其他活體 caller）
- **復活指北**：若未來要 App 層鎖頁（例如共用帳號情境），先讀
  `system_auth_service.dart` 與案卷 §三——大概率結論是「不該復活，
  OS 層已蓋全」。
