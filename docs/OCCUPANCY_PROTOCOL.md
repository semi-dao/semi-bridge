# 佔用鐵則（Occupancy Protocol）— 2026-10-22 立法

> 起源：M2 開發期間小葵連續數十次 activate/cliclick 搶佔 Blue 正在使用的前景視窗與滑鼠，
> 全程未預告。Blue 糾正後立法。適用於**一切** agent（Hermes、bridge_app 內建 agent、任何副手）。

## 鐵則

1. **任何會動焦點或游標的操作**（`activate`、`cliclick`、`osascript keystroke`、視窗移動）
   執行前**必須向 Blue 預告並獲得同意**——「我要搶焦點測試 30 秒，可以嗎？」
2. 純唯讀操作（window_map／screencapture／OCR／讀檔）不需預告。
3. 批次測試前報「**佔用中**」，結束喊「**釋放**」。
4. 結束必須還原：頁面狀態＋焦點還給測試前的前景 App。
5. 長批次（>3 次干擾操作）一次問准、批量跑，不逐輪搶。

## 為什麼

- Blue 的工作站不是機房。**我的驗證行為不能對使用者產生可見干擾**（與「診斷必背景化」同源）。
- eye-opening 產品本身賣點就是「不搶焦點」——開發紀律必須先於產品宣稱。
- 同份協議也存在 `~/Developer/eye-opening/docs/TESTING-PROTOCOL.md`（商品 repo 隨貨出廠）。

## App 內建時

未來 bridge_app 內建 agent 執行任何帶 `os` / `automation` 通道的操作前，
UI 應顯示佔用預告（「小橋需要借用滑鼠 30 秒」）＋同意按鈕。本文件為其規格依據。
