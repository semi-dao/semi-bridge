# EG2 嵌入伺服器 launchd 設定（T6⑤）

farm.semiwasabi.bridgeApp.eg2.plist——EG2 (embeddinggemma-2 Q8) 常駐 18890。

## 安裝（新機/重灌）
```bash
cp scripts/launchd/farm.semiwasabi.bridgeApp.eg2.plist ~/Library/LaunchAgents/
launchctl load ~/Library/LaunchAgents/farm.semiwasabi.bridgeApp.eg2.plist
```

## 前置
- LocalRuntime 已裝（runtime/bin/llama-server + models/eg2 gguf）
- App 首次啟動會安裝 LocalRuntime

## 為什麼常駐
K1 判斷、記憶檢索、工具向量（ToolSeek）全依賴 EG2 嵌入。
斷線 = EmbeddingService fallback（mock-fallback 拒入庫）——功能降級。
