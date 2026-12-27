# HANDOFF — 2026-08-05 SHORTNAME + LOCAL-PROVIDER FIX

> 交接日期：2026-08-05 14:38
> 前一階段：HANDOFF_2026-08-05-STEP3B-DYNAMIC-COLOR.md
> 本階段目標：對話泡泡底下顯示模型短名 + 修 AgentModelSelector 沒顯示「本地模型」選項

---

## 🎯 一句話定位

**兩個獨立小修**：
1. **本地模型短名** — 對話泡泡底下顯示 `gemma-4-e4b-q4` 而不是完整 GGUF 檔名
2. **AgentModelSelector 寫死 port 修掉** — 改成讀 runtime state 的 serverUrl，不再寫死 127.0.0.1:18789

---

## 📋 改動

### 1. 對話泡泡短名（local_model_runtime_service.dart）

加 `_resolveShortModelName(String?)` helper：
- 直接匹配 catalog id
- 模糊匹配 catalog fileName（去掉 .gguf）
- fallback：清掉 `-Q4_K_M`、`-Uncensored-HauhauCS-Aggressive`、`-Instruct` 後綴

4 處 `saveLocalModelName(modelName)` 改成 `saveLocalModelName(_resolveShortModelName(modelName)!)`：
- line 469 — `localServerAvailable` 內
- line 494 — `_withBridgeRuntimeHealth` 內
- line 581 — `detectAndSave` 內
- line 610 — `activateAsBrain` 內

### 2. AgentModelSelector 寫死 port（agent_model_selector.dart）

**之前**：
```dart
Future<bool> _isLocalModelRunning() async {
  ...
  final response = await dio.get('http://127.0.0.1:18789/v1/models');
}
```

**現在**：
```dart
Future<bool> _isLocalModelRunning() async {
  final state = await LocalModelRuntimeService().inspectBridgeRuntime();
  if (!state.running || state.serverUrl == null) return false;
  final endpoint = state.serverUrl!;
  ...
  final response = await dio.get('$endpoint/v1/models');
}
```

**原因**：macOS Swift code 內有兩種 server 啟動方式：
- `startLocalRuntimeServer` 用 port **18789**（主 server）
- `testLocalModel` 用 port **18799**（測試時避免衝突）

但 UI 之前寫死打 18789 — 如果 runtime 在 18799 跑（或寫錯了），UI 就誤判 local 沒在跑，把「本地模型」選項隱藏起來。

### 3. ChatResponse.fromJson model 欄位解析（api_service.dart）

**之前**：
```dart
factory ChatResponse.fromJson(Map<String, dynamic> json) {
  ...
  model: json['model']?.toString() ?? 'unknown',
}
```

**現在**：
```dart
factory ChatResponse.fromJson(Map<String, dynamic> json) {
  ...
  model: resolveShortModelName(json['model']?.toString()) ?? 'unknown',
}
```

**原因**：llama-server 的 OpenAI response 會把完整 GGUF 檔案路徑塞進 `model` 欄位：
```
"/Users/semiwasabi/Library/Application Support/Bridge/LocalRuntime/models/gemma-4-e4b-q4/Gemma-4-E4B-Uncensored-HauhauCS-Aggressive-Q4_K_M.gguf"
```

不是我們送出去的 `gemma-4-e4b`！**這是 llama-server 的 bug**（response.model 跟 request.model 不一致）。所以即使我把 request model 設成 short name，response 還是會回傳完整路徑。

修法：response 進來後用 `resolveShortModelName` 解析成 catalog 短 id。

### 4. resolveShortModelName top-level function（local_model_runtime_service.dart）

把原本是 instance method 的 `_resolveShortModelName` 抽成 top-level function，這樣 static method 像 `ChatResponse.fromJson` 也能呼叫：

```dart
String? resolveShortModelName(String? fileNameOrId) {
  // 處理：
  // - "/Users/.../Gemma-4-E4B-Uncensored-HauhauCS-Aggressive-Q4_K_M.gguf" → "gemma-4-e4b-q4"
  // - "Gemma-4-E4B-Uncensored-HauhauCS-Aggressive-Q4_K_M" → "gemma-4-e4b-q4"
  // - "gemma-4-e4b-q4" → "gemma-4-e4b-q4"

  // 1. 直接匹配 catalog id
  // 2. 從完整路徑擷取 basename 比對 catalog fileName
  // 3. fallback：清掉量化後綴跟授權/作者後綴
}
```

### 5. API 儀表板 panel 寬度（api_usage_dashboard.dart）

「警告量 1000 K tokens」chip 在 panel 寬 300 px 容器內 overflow。

**之前**：
```dart
width: 300,
```

**現在**：
```dart
width: 340, // 從 300 擴到 340
```

---

## 🚨 教訓

### 教訓 1：絕對不要寫死 URL 或 port
- `http://127.0.0.1:18789` 寫死 → 跨 port 切換就壞
- 永遠讀 `runtimeState.serverUrl`（runtime 動態回報的值）
- 對話泡泡 shortname 也是同理（用 catalog 對應而不是用檔名）

### 教術 2：debug 對話泡泡模型名稱時要看鏈
- 鏈：llama-server `/v1/models` → `_parseModels.models.first` → `_resolveShortModelName` → `saveLocalModelName` → `Message.model` → 對話泡泡
- 修鏈中任何一段都可能讓 shortname 失效

### 教訓 3：macOS Swift code 是 daemon 端
- runtime 啟動是 macOS side（Swift），不是 Dart side
- Swift 寫死 port 18789 是「主 server」邏輯
- Swift 寫死 port 18799 是「測試 server」邏輯
- 跨兩個 port 切換時 Dart 必須動態讀，不能寫死

### 教訓 4：debugPrint 跟 connection log 分開看
- Flutter `debugPrint` 在 macOS 不寫到 system log
- macOS system log 只有 `network connection` 跟 NSLog
- Debug 看 connection 用 `log stream --predicate 'process == "bridge_app"'`
- Debug 看 Dart code 用 `print`（但要走 stderr）

### 教訓 5：Build cache 是騙人的（再次強調）
- `flutter build macos --debug` 不一定重 build
- 必須 `rm -rf build/macos/Build/Products/Debug/bridge_app.app` 強制重 build
- 必須 `pkill -9 -f bridge_app` 完全關閉舊 process

### 教訓 6：vision 對 layout overflow 不靈
- Flutter 拋 `RIGHT OVERFLOWED BY 210 PIXELS` 是 layout error
- vision 看截圖不一定能讀到「overflow」字樣
- 但「RIGHT OVERFLOWED BY 210 PIXELS」這字會出現在畫面上（紅字）

---

## 🚧 未完成

1. **Step 3c：TierTheme 接到 MaterialApp**（同 STEP3B 文件）
2. **health check bug**：`_withBridgeRuntimeHealth` 的 8 次 retry + `Timer.periodic(3 秒)` 過度頻繁可能導致 race condition（沒完整修）
3. **對話泡泡短名驗證**：✅ 已完成 — `gemma-4-e4b-q4` 正確顯示
4. **API 儀表板 overflow 視覺 bug**：✅ 已修 — panel 寬度從 300 改成 340
5. **Swift `testLocalModel` bug**（剛發現）：測試流程會卡住 runtime-state.json 在「正在測試」狀態
   - 測試按鈕按下 → `testLocalModel` 把主 server terminate
   - 啟動臨時 server 在 port 18799
   - 測試結束 → terminate 臨時 server
   - **忘記把主 server 狀態更新回 JSON**（卡在「正在測試」訊息）
   - **修法**：測試結束後應該 persistLocalRuntimeState() 重新更新狀態

## 🔧 runtime-state.json 修復（手動）

如果 Swift code 卡在「正在測試」狀態，可以手動編輯 JSON：
```python
import json
path = "/Users/semiwasabi/Library/Application Support/Bridge/LocalRuntime/runtime-state.json"
with open(path) as f:
    state = json.load(f)
state["phase"] = "installed"
state["detail"] = "本地模型已安裝。按下方按鈕啟動 server。"
state["primaryCommand"] = "startServer"
state["primaryActionLabel"] = "啟動本地 server"
state["primaryActionEnabled"] = True
state.pop("serverUrl", None)
with open(path, "w") as f:
    json.dump(state, f, indent=2, ensure_ascii=False)
```

然後重開 App，UI 應該顯示「啟動本地 server」按鈕。

---

## 📂 存檔位置

**Blue 資料區**：
- `bridge_2026-08-05_SHORTNAME_build_done.png` — 剛剛 patch 完成後的 App 截圖

**專案內 HANDOFF**：
- `HANDOFF_2026-08-05-STEP3B-DYNAMIC-COLOR.md`（前一段）
- `HANDOFF_2026-08-05-SHORTNAME-LOCAL-PROVIDER-FIX.md`（本檔）

---

## 🎯 下一步（待 Blue 驗證）

1. **測試 agent_model_selector 修法** — 點模型選擇器看「本地模型」是否出現
2. **如果出現** → 選 local → 發一條訊息 → 看對話泡泡底下模型名稱是不是 `gemma-4-e4b-q4`
3. **如果不出現** → debug 為什麼 runtime state.serverUrl 還是 null 或 port 還是不對

---

— 小葵 2026-08-05 14:38