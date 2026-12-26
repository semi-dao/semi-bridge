# Spike 002：CLM（Context Language Models）對照實驗

> 起源：2026-10-13 Blue 丟 facebookresearch/context-language-models 問「對我們 app agent 有幫助嗎」。
> 論文：arXiv 2609.37725（Meta Superintelligence Labs + UW + MIT）。
> 結論方向：**借設計不抄 code**（repo 是 CC BY-NC 4.0 非商用；ContextBench 資料集 Apache-2.0 ✓）。

## 問題

`lib/services/agent_loop/agent_loop.dart` L624-670（2026-07-19）的 conversation history 硬截斷：
messages > 16 → 中間訊息壓成一行摘要（工具結果留 80 字、assistant 留 60 字）+ 最近 8 則。

CLM 論文的核心批判正是這種 harness 固定閥值摘要：「摘要寫下時沒人知道哪個舊細節等等會重要」。

## 實驗設計

| 相 | 內容 | 成本 |
|---|---|---|
| Phase 1 | L624 截斷邏輯 1:1 移植 Python，跑 ContextBench kv_store 64 件（8 關卡×8 seed），量「查詢值存活率」 | 零 LLM 呼叫 |
| Phase 2 | 最小 CLM 形狀：context 即檔案＋OFFLOAD/READ_STORE 兩動作＋機械預算 6000 字，模型=E4B@18789（本地） | 本地 LLM |

kv_store 任務：LLM 收 130~16000 筆 SET 之後被查詢舊值——測的就是「context 管理策略保不保得住舊資訊」。

## 結果

### Phase 1（L624 硬截斷，64 件全跑）

- 不截斷 recall：**100%**
- L624 硬截斷 recall：**0.0%**（64/64 件全部滅團，8 個關卡全軍覆沒）
- 字符量 50M → 42 萬（-99%）
- 死因：查詢值本體 ~150 字/筆，截斷只留工具名+80 字——值必然蒸發。且真實 agent_loop 是「邊跑邊截」，長任務中途的關鍵讀取照樣死。

### Phase 2（CLM 形狀，R130 全 8 件）

| 配置 | recall | 備註 |
|---|---|---|
| L624 硬截斷（Phase 1） | **0.0%** | 64/64 全滅 |
| CLM 形狀 × E4B（本地@18789） | **65.1%**（125/192） | 5/8 滿分；2 件沒做 offload 觸發 overflow；1 件抄寫失敗 |
| CLM 形狀 × GLM-5.3（z.ai coding 端點） | **90.1%**（173/192） | 6/8 滿分；seed45 23/24、seed47 6/24 |

條件：機械預算 6000 字（任務全文 28k，壓力 4.6×）；OFFLOAD/READ_STORE 兩動作。

**交叉發現**：
1. 兩模型掉分的都是 seed45/seed47 同兩件 → 任務難度變異（查詢集中在被壓縮區塊深處），非單一模型問題
2. **harness bug 教訓**：同一個 GLM-5.3，答題輪 max_tokens=1200 時只有 2.8%（思考前言吃光預算、READ_STORE 被截斷），改成 4000＋ terse 指示後 90%。CLM 成敗 = 模型能力 × 環境設計，工具層輸出預算要一起設計
3. E4B 失敗模式 = context 自覺不穩（該 offload 沒 offload）；GLM 失敗模式 = 邊際抄寫錯（值找得到、抄錯或少抄）。機械保底（overflow 後 store 仍在）兩模型都救得回部分分數

## 對 bridge_app 的接線含義

1. agent_loop 的截斷策略是已知最弱環節，CLM 形狀（context 檔＋offload/store＋按需讀回）是升級方向
2. TRIO 多 agent 線天然相接：論文明說多 agent = 多 context 檔案共存
3. 誠實邊界：Phase 2 的 OFFLOAD 是「模型決定」但 store 查回是字串匹配輔助——真正的「模型自己編輯 context」要接 App 的工具層才算數；此 spike 只證「形狀有效」，未證「E4B 能全自主」

## 檔案

- `phase1_truncation_recall.py` + `phase1_results.json`（64 件）
- `phase2_clm_file_edit.py` + `kv_r130.json` + `phase2_results.json`
