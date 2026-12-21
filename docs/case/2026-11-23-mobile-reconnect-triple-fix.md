# 手機重連修復戰報｜2026-11-23（Blue 報案 → 三層病因 → 驗收通過）

## 病症時間線（Blue 報案）
1. 5G 實境出門測試 OK，但重連要等 2 次逾時失敗才能連上
2. 之後完全連不上；WiFi 開著重掃 QR「失敗兩次後成功」；關 WiFi 後再也連不上
3. WiFi 再開也連不回（Blue 感覺要重掃 QR——實際 token 沒失效）
4. 新版裝上手機後：**WiFi 開關切換、5G 直連全部正常**（Blue 2026-11-23 驗收 ✅）

## 三層病因（本案精髓：一個症狀、三個獨立缺陷）

### 病因一：重連狀態機對「網路恢復」全聾（主因）→ commit `ac5332f9`
- 出門 5G 輪完 30 次重連上限 → `_setError('已達最大重連次數，請手動重連')` 停機
- 狀態機只認自己的 timer 鏈；WiFi 回來沒有任何喚醒路徑 → 永遠離線
- **修三刀**：
  1. 30 次上限後不死透——降頻慢連（60s 一發，`_slowRetryArmed`）
  2. `onNetworkReachableAgain()`——重置 attempts＋解除慢連＋立刻重連（雙防呆）
  3. `mobile_home_screen` 掛 `WidgetsBindingObserver`——resume 即喚醒
- 測試：28/28 全綠（mobile_bridge_client + sticky_endpoint + connection_ladder）

### 病因二：macOS 防火牆擋新 binary 的入站連線 → 系統層修復（非 commit）
- 正典本尊 `~/Developer/bridge_app` **從不在防火牆清單**（清單裡只有外接碟舊副本）
- 每次 debug rebuild 簽章都變 → 防火牆視為未知未簽章 App → 手機→Mac 8790 入站全被擋
- **修**：`socketfilterfw --add` + `--unblockapp`（sudo）→ `Incoming connection is permitted` ✅
- ⚠️ **每次 flutter build macos 後可能要重加**——已列為 build 流程待辦

### 病因三：iOS 14+ debug build 不能從主畫面啟動 → 部署模式修正
- 第一次裝了 debug 版 → Blue 點開只見 Flutter 的黑底白字說明頁
- **修**：改 `flutter build ios --profile`（可從主畫面開、效能近正式版）→ devicectl 安裝 ✅
- **教訊**：手機端日常部署一律用 profile（或 release），debug 只留在開發工具啟動

## 診斷方法存檔（可重用）
- 桌面端健檢三件套：`lsof -iTCP:8790`（gateway 活著）＋本機 WebSocket 探針送 hello（`{'type':'hello','payload':{'deviceToken':...}}`，注意 token 要包在 payload 裡）＋ `log show --predicate 'process=="bridge_app"'`（系統日誌找 KNOWN APP FLOW）
- 防火牆查法：`socketfilterfw --listapps`（注意：--listapps 對某些條目顯示不全，用 `--getappblocked <path>` 單查才準）

## 遺留待辦（非本案範圍，已記錄）
1. happy-eyeballs 並行候選嘗試（現為 8s 序列輪替，「失敗兩次才連上」的體感來源）
2. connectivity_plus 即時網路事件（現為 resume 觸發；App 開著不切換也能喚醒）
3. build macos 腳本自動重加防火牆
4. QR 候選帶 secured+temporary 雙 v6 位址評估（temporary 已被 LanIpDetector 排除，風險低）

## 相關 commit
- `afb51175` docs: 手機端已復活為 v6 直連形態（殭屍敘事消滅）
- `ac5332f9` fix(mobile): 重連狀態機不再對網路恢復全聾（三刀）
- 檔案：`lib/services/mobile_bridge_client.dart`、`lib/screens/mobile_home_screen.dart`
