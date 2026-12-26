# 待辦開單 — 刀②③⑥ 顯示三件套（2026-12-24）

刀②③⑥落地的同時，依「查無可讀面→開單不自己動凍結檔」原則立以下兩單。
`lib/controllers/chat_controller.dart` 受凍結法約束（Blue 12-10 立法），
以下兩案都要走「立案→主 session 派特攻」路線，禁散兵游勇順手改。

## 單1【刀②】controller 暴露 retry 欄位（比照 OpenCode session.retry.scheduled 語意）

- 現況（查證 2026-12-24）：重試狀態全在 chat_controller private 欄位
  （`_retryCount` :445、`_turnStartRetryCount` :275），路徑為
  「onShowError SnackBar + delay 2s + 遞迴 sendMessage」（:9345/:9361/:397），
  UI 讀不到 attempt/下次重試時間。
- 現行過渡：渲染層 UI 鏡像（error 泡泡指紋＋3s 視窗倒數），
  見 `lib/screens/desktop/widgets/chat_display_triad.dart` 軌道二。
- 目標：assistant 訊息 metadata 寫入 `retry: {attempt:int, retryAtMs:int}`
  （比照 OpenCode message-updater.ts:421-429 draft.retry 語意），
  或暴露 `retryState` ValueNotifier。渲染層軌道一已預留接面
  （hasRetryMetadata/retryCountdownLabel 欄位優先），落地即自動升級、
  鏡像軌道自然退位，零渲染層改動。
- 觸點：chat_controller.dart 重試三處（:9345 DioException、:9361 catch、
  :397 _watchdogBite）＋ Message metadata 面。回歸鎖：重試一次→泡泡
  metadata 帶 retry；成功回覆→欄位清除或不再渲染。

## 單2【刀⑥】AgentLoop 暴露插嘴 queue 唯讀視圖

- 現況（查證 2026-12-24）：回應中送＝插嘴路徑（chat_controller :8027），
  訊息立即落盤成 `kind:'interrupt'` 泡泡，並 `injectUserMessage` 進
  `AgentLoop._userMessageQueue`（agent_loop.dart:220，private
  Queue<String>，無 getter；drain 在每輪 LLM 呼叫前 :1237）。
- 現行過渡：UI 層「送出即本地鏡像」chip＋落盤收編＋TTL 5 分鐘修剪，
  見 chat_display_triad.dart queuedMirror* 純函數＋panel dock。
  ⚠️ 鏡像時效註記：現行插嘴是「立即落盤＋queue 等下一輪」，所以鏡像
  chip 通常在下一幀 notifyListeners 即被收編消失——dock 實際出現窗口短。
  這是誠實行為（訊息確實已送達，只有「尚未被回合整合」一段可主張）。
- 目標：`AgentLoop.pendingUserMessages`（List<String> 唯讀視圖）＋
  chat_controller 轉接 getter。落地後 dock 改讀真 queue（chip 生命週期
  ＝queue 內待 drain 期間，與 OpenCode rows.ts 未認領 sent request 語意
  對齊），鏡像軌道退位。
- 觸點：agent_loop.dart（非凍結檔，但屬 agent loop 核心，建議比照派工）
  ＋chat_controller 一行 getter（凍結法：需案卷編號或 [hotfix] 標記）。

## 刀③無需開單的說明

reasoning/thinking 內容現行不單獨鋪全文（查證：reasoning_content 只在
api_service stream 內消費，完成後整包當回覆或走 MonologueGuard fallback
路徑；盤上無獨立 thinking 區塊）。刀③作用面＝既有思考鏈泡泡
（loop_observation_chain），完成收攏＋跑動 spinner 全在渲染層完成。
metadata.reasoning 欄位為預留接面（現全庫零寫入者），未來 reasoning
若獨立入 metadata，刀③渲染自動適用，無需另外開單。
