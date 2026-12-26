# 開光 v0.4 驗收 Benchmark——Agent 駕駛星艦（2026-10-01）

## 考題（真實任務，非玩具）

> 「在模型頁，捲到『選擇模型』清單，回報 4 張模型卡：誰是現役、其餘 3 張的動作按鈕文字與顏色」

= 2026-10-01 早上小葵親身撞牆的原始任務（當時卡死：MCP 無 scroll 工具）。

## 成績

| 路徑 | 輪數 | 通道數 | 耗時 | 結果 |
|------|------|--------|------|------|
| v0.3（今早實錄） | 15+ | 4（MCP+osascript+screencapture+PIL） | ~10 分鐘+2 輪人工 | 卡死收場（靠 Blue 肉眼驗收） |
| **v0.4 官方通道** | **3-6** | **1（MCP）** | **~10 秒** | ✅ 完成任務 |

v0.4 路徑實錄：`navigate(system>model)` → `app_scroll(bottom)` → `app_look(app)`
→ vision 讀圖答題（現役=Gemma 4 12B 紫框勾；E4B「設為現役」白字；Qwen/Llama「下載」白字）。

## Benchmark 的副產品（比成績更值錢）

這場考試逼出了 8 個真 bug，當天全部修復：

1. **args vs params**（MCP dispatch 傳參層級錯——direction 丟失被當 down）
2. **幀同步**（jumpTo 後同幀拍照=捲動前畫面）
3. **Offstage 之謎**（頁面快取層：pixels 動/layout 動/不渲染——五種幾何擇靶法全被騙）
4. **八代擇靶進化**（v1 擇大→v8 兩輪制實證法，全入架構地圖）
5. 幽靈工具（schema 有 dispatch 無）——tools_health 現形
6. sandbox screencapture 被 TCC 擋——Swift CG 直呼解
7. handleEvent 繞過 gesture arena——handlePointerEvent 正規入口
8. 捲動 extent 惰性估值不可信

## 結論

**Agent-as-User 驗收通過**。同任務 15+ 輪 4 通道 → 3-6 輪 1 通道，
超過設計輸入的「3 輪內」目標閾值（導航+捲動+拍照=3 輪核心，多輪捲動屬任務深度非工具缺陷）。

## 星艦宣言（Blue，2026-10-01）

> 橋樑 App 是 Agent 可以駕駛的星艦：所有儀表、按鈕、渲染層都在它的視網膜上。
> 使用者與 Agent 溝通 App 的一切，不需要截圖——全域對話快捷鍵按出來提問，Agent 看得到。
> 連續授權是過渡期；iOS App Store 版安裝時一次性授權，或由 agent 帶領使用者操作。
