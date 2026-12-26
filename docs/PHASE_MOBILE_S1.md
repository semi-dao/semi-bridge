# Phase Mobile S1——復活之路（Semi-Bridge 手機版第一個 Sprint）

> **依據**：[BRIDGE_MOBILE_SPEC.md](BRIDGE_MOBILE_SPEC.md) v0.5（決策全閉合）
> **期間**：2026-10-31 起
> **目標**：手機↔桌面連線迴路復活——配對、TLS、session token、拍板回傳、斷線重連

## S1 範圍（依 SPEC §2/§6.1）

| # | 任務 | 對應 SPEC |
|---|---|---|
| S1-1 | `mobile_bridge_client` 重寫：TLS/TOFU + QR 解析沿用 + 重連/心跳邏輯參考重寫 | §6.1 殘檔回收判定 |
| S1-2 | 配對後發長期裝置 token（存 Keychain/Keystore）；重連憑 token 握手 | §2 #6（紅隊 #8） |
| S1-3 | 協議補 `confirmationRespond` 訊息型別（手機拍板回傳）——現有 push 只廣播不等待 | 紅隊 #10、小葵自查口子3 |
| S1-4 | 路由掛回 pairing screen（`app.dart` import 已存在，掛 route） | §6.1 |
| S1-5 | 桌面端 hello 擴充：token 簽發/驗證（pairing code 一次性；token 長期） | §2 #6 |

## 驗收鐵則（Sprint Definition of Done）

- [ ] 模擬器（iOS）掃 QR → hello 握手 → 拿 token → 連線 ready
- [ ] 殺 App 重開 → 憑 token 自動握手（不重掃 QR）
- [ ] token 錯誤/失效 → 明確錯誤訊息 + 引導重新配對（寧紅字不假成功）
- [ ] taskAwaitingConfirmation push → 手機 confirmationRespond → 桌面收到——拍板迴路閉合
- [ ] `flutter analyze` 零錯誤；協議三檔 8 測試 + 新增測試全綠
- [ ] 桌面 macOS build 不受影響（既有 8790 gateway 行為不改壞）

## 明確不在 S1（防 scope creep）

- 白名單轉發層（S2）、呼吸感首頁（S3）、真機側載（S4）
- APNs 推播、DDNS/出門連線（三層樓梯第 2 層以上）
- 農場版/Jetson 相關一切

## 陷阱提醒（沿用 AGENTS.md）

- 唯一正確專案路徑 `~/Developer/bridge_app`；禁止 open 其他 .app
- 每次修改前查 APP_ARCHITECTURE_MAP.md 快速導航
- subagent 宣稱完成必須主 session 親自驗證
- 埠以 QR payload 為真相源（目前 8790），禁 hardcode
