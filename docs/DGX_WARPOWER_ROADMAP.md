# DGX 戰力開發路線圖（2026-11-09 調研產出）

> 調研員：小葵（Hermes subagent）。主線硬體：DGX Spark spark-f043（GB10 Grace Blackwell、121.7GiB 統一記憶體、3.7T NVMe、Ubuntu 24.04 ARM aarch64、CUDA 13.0、Driver 580.178）。
> 現況基準：Qwen3.8-FlashNext 走 YSLAB 食譜容器，3 並發實測 44 tok/s；Ollama qwen3:32b 11 tok/s；bge-m3 嵌入已上線。
> 鐵則：以下每項附**實際查到的來源 URL**；查不到的已明說，未編造任何數字。

---

## 一、核心發現（先看這五條）

1. **同款模型的社群頂級食譜已存在**：`salient-data/qwen38-next-dgx-recipe`（NVIDIA 官方 NVFP4 checkpoint，同一張 GB10 單機）實測 **1 串流 median 67.5 tok/s、6 串流批次聚合 90.7 tok/s**、GSM8K 99/100、131K needle 20/20、262K context、vision+tool calling 可用。我們目前 44 tok/s@3 併發——換食譜等於 **+50~100% 戰力，零硬體成本**。
   來源：https://forums.developer.nvidia.com/t/six-weeks-optimizing-qwen3-8-flash-next-on-one-dgx-spark-67-5-tok-s-median-decode-80-on-structured-work-reproducible-recipe-with-raw-data/385463
   食譜 repo：https://github.com/salient-data/qwen38-next-dgx-recipe
2. **NVFP4 是 GB10 的正解量化格式**：同模型 FP8 vs NVFP4 對測（Qwen3.8-27B，vLLM、16 併發）NVFP4 全面 **+29~34% 吞吐、TPOT -20~25%、KV cache 用量 ~15%→~5.6%、模型 30.9GB→23.4GB**。
   來源：https://forums.developer.nvidia.com/t/qwen3-8-27b-on-dgx-spark-using-vllm-nvfp4-vs-fp8-performance/380258
   NVIDIA 官方 NVFP4 說明（≤1% 精度衰減 vs FP8）：https://developer.nvidia.com/blog/introducing-nvfp4-for-efficient-and-accurate-low-precision-inference
3. **NVFP4 MoE 後端有社群加速鏡像**：Avarok `dgx-vllm`（MARlin NVFP4 MoE backend + FlashInfer）Qwen3-Next-80B-NVFP4 + 投機解碼 **60–110 tok/s**（baseline 42）；已公開發布，作者與 NVIDIA 合作併入官方 community image 中。注意作者自註「WAIT FOR STABILIZATION」。
   來源：https://forums.developer.nvidia.com/t/we-unlocked-nvfp4-on-the-dgx-spark-20-faster-than-awq/361163 、https://github.com/Avarok-Cybersecurity/dgx-vllm
4. **引擎選擇共識（Spark 上）**：vLLM 是單機多併發 agent 流量的正解（continuous batching、GB10 支援最成熟）；TensorRT-LLM 在 Spark 上被記憶體頻寬抹平優勢且容器支援較弱（載入 28 分鐘級）；SGLang 在「多 agent 共享同一前綴（系統提示/文件）」場景有優勢，論壇有人實測 Spark 上 SGLang 比 llama.cpp/vLLM 都快（gpt-oss-120B 單用戶 ~13%、~52 tok/s）。
   來源：https://medium.com/@michael.hannecke/the-race-car-in-the-parking-garage-which-inference-engine-wins-on-the-dgx-spark-a7e5fad7ce98 、https://forums.developer.nvidia.com/t/inference-best-results-on-spark-not-llama-cpp-not-vllm-sgland/357175 、https://blog.kubesimplify.com/day-5-local-llm-inference-engines-wrappers-and-what-to-pick
5. **NVIDIA 官方有現成 Hermes Agent × DGX Spark playbook**（終端連本地 vLLM、可掛 Telegram），還有 Arm 官方的「DGX Spark 持久 agent 完整學習路徑」（orchestration＋本地推理＋語意記憶＋工作區認知）。這是把 DGX 從「草稿工蜂」升級成「agent 主權推理後端」的官方路線圖。
   來源：https://build.nvidia.com/spark/hermes-agent 、https://learn.arm.com/learning-paths/laptops-and-desktops/dgx_persistent_agent

---

## 二、第一層：立即可用（本週）

### 1. 換裝 salient-data NVFP4 食譜（最高性價比的一刀）
- **做法**：clone repo → `preflight.sh / download.sh / build.sh / launch.sh / verify.sh`（全部 pin digest、附 provenance）。需 ~200GB 磁碟（我們 3.7T 無壓力）、~100GiB 空 memory、HF 對 nvidia checkpoint 的存取權。載入 ~11 分鐘（跟現行 YSLAB 食譜同量級）。
- **已知坑**（論坛實測回報）：載入慢＋FP16→FP32 警告屬正常；有人遇 `w2_weight_scale_inv` AttributeError（MTP），該食譜自帶 `FP8_PB_WO` alias 修補。
- **預期收益**：單串流 44→~67 tok/s（+50%）；6 串流聚合 90.7 tok/s（現況 3 併發 44 → 吞吐約翻倍）；上下文 262K；JSON/HTML 結構化輸出可達 77–80 tok/s（對我們的 batch 生成任務最划算）。
- **來源**：同上核心發現 1。
- **對照組（低延遲 fallback）**：`Saren-Arterius/qwen3.8-Flash-DGX-AutoRound`（AutoRound W4A16 hybrid，快約 20%，品質 Pass^5 低 10.8pp）——tool-eval-bench 92 情境對測數據在上述論壇原 PO 第二則回覆。

### 2. 把蜂巢從「按需啟動」改「常駐＋多串流」
- **依據**：Spark 的吞吐來自 batching 而非單 kernel（vLLM continuous batching 勝出論證見核心發現 4）；社群實測「C1=50 → C4=120 tok/s（122B）」級別的近線性擴展。載入 11 分鐘是最大敵人——常駐化就是把這 11 分鐘從每次任務成本變成零。
- **做法**：蜂巢容器 systemd/restart=always 常駐（或利用 GPU 記憶體佔用低時讓 bge-m3 共存的方案，見第 5 項）；agent 端改批量送件。
- **來源**：https://www.reddit.com/r/LocalLLM/comments/1uh25ti/dgx_spark_vllm_2x_nvfp4_models_for_an_internal_ai （社群併發實測）、https://d-central.tech/vllm-on-dgx-spark （「vLLM 何時贏 Ollama：2+ 併發用戶、RAG 批次 ingest、同機 embedding+chat」）

### 3. 官方 playbooks 直接抄作業
- **Hermes Agent × 本地 vLLM playbook**（30 分鐘，Docker）：https://build.nvidia.com/spark/hermes-agent
- **DGX Spark playbooks 總庫**（官方，持續更新）：https://github.com/NVIDIA/dgx-spark-playbooks ；build.nvidia.com/spark 目錄（2026-10 更新）含：細調、多節點 NCCL、ComfyUI、AI agents、Hermes、NVFP4 量化實作（「比 FP16 省 ~3.5× 記憶體、精度接近 FP8，再用 OpenAI 相容端點驗證」）。https://build.nvidia.com/spark
- **預期收益**：把我們已發明的輪子對上官方支援路徑，減少自架食譜的獨有坑。

### 4. NGC / NIM 官方軟體通道盤點
- NGC DGX Spark collection（2026-03-16 更新）：AI Enterprise 版含 Multi-LLM NIM、Nemotron-3-Nano-30B-A3B、Nemotron-Nano-9B-v2、Llama-3.1-8B、Qwen3-32B 五個 NIM；開發用 NGC Personal API key 免費（Developer Program，上限 16 GPU）。
- 官方 User Guide NGC 章（2026-09-10 更新）：https://docs.nvidia.com/dgx/dgx-spark/ngc.html ；總目錄：https://docs.nvidia.com/dgx/dgx-spark/index.html ；catalog：https://catalog.ngc.nvidia.com/orgs/nvidia/collections/dgx-spark ；授權實務解讀：https://eurokommerz.at/blog/nvidia-ai-enterprise-for-dgx-spark
- **預期收益**：NIM Multi-LLM 是一鍵多模型服務化（含 OpenAI 相容端點）；即使不用 AI Enterprise 授權，開發用免費通道就夠我們實驗。

### 5. 嵌入/重排機器常駐化（bge-m3 + reranker）
- 社群配方：`vllm serve BAAI/bge-m3 --runner pooling --gpu-memory-utilization 0.0x` 與 bge-reranker-base（實例配方 gpu_mem 0.015、max_len 512）——**極輕量，可與主模型共存**（論壇原話「BGE-M3 containers sip resources… coexisting comfortably alongside vLLM/Qwen3-80B on one Spark」）。EmbeddingGemma-2 對測結論：與 bge-m3 差不多，但 bge-m3 贏在「可從 vLLM 常駐服務」。
- **來源**：https://forums.developer.nvidia.com/t/which-embedding-model-is-best-to-run-on-single-spark-for-rag/379652 、https://forums.developer.nvidia.com/t/running-embeddinggemma2-on-dgx-spark/385373 、https://forums.developer.nvidia.com/t/building-local-hybrid-llms-on-dgx-spark-that-outperform-top-cloud-models/359569 、vLLM embed 官方文件：https://docs.vllm.ai/en/latest/models/pooling_models/embed
- **預期收益**：農場知識庫 RAG／Bridge App 記憶嵌入全部本地化，雲端 embedding 開銷歸零；OpenAI 相容 `/v1/embeddings` 直接接現有管線。

### 6. CES 2026 官方軟體更新確認（先查 firmware 版本再說）
- NVIDIA 官方宣称 CES 2026 更新後關鍵工作負載**最高 2.5×** 於首發、影片工作 8×；Llama.cpp MoE 平均 +35%。https://developer.nvidia.com/blog/new-software-and-model-optimizations-supercharge-nvidia-dgx-spark 、https://www.storagereview.com/news/nvidia-dgx-spark-achieves-2-5x-performance-and-8x-video-speed-in-ces-2026-enterprise-update 、論壇公告：https://forums.developer.nvidia.com/t/dgx-spark-playbooks-update-jan-2026/358247
- ⚠️ **反面警訊（必須知道）**：2026-03-20 那次更新曾把 FE 版 GPU 從 2400MHz 壓到 750MHz（訓練 -50%），屬 USB PD firmware 一次性問題。https://forums.developer.nvidia.com/t/latest-update-20mar-2026-on-nvidia-spark-fe-caps-gpu-performance/364166 ——**印证我們「nvidia/cuda/dgx 更新只報備不動手」政策是對的**；更新後必跑 tok/s 基準再確認。

---

## 三、第二層：短期（本月）

### 7. 兩台 Spark 集群（雙蜂巢）→ 更大模型＋更高併發
- 社群已驗證路徑：2× Spark vLLM 跑 Qwen3.8-Flash-Next NVFP4（含需要的 patch）：https://forums.developer.nvidia.com/t/qwen3-8-flash-next-nvfp4-on-2x-dgx-spark-recipe-benchmarks-and-the-patch-it-needs-to-load/382634 ；1/2/4 台官方 quant 對測（單串流 peak 64 tok/s）：https://forums.developer.nvidia.com/t/qwen3-8-flash-next-on-1-2-and-4-dgx-sparks-with-nvidias-official-nvfp4-quant-64-tok-s-peak-single-stream/382476 ；3 台三食譜全記錄：https://forums.developer.nvidia.com/t/qwen3-8-flash-next-on-3-dgx-sparks-3-recipes-full-debugging-journey-final-reproducible-setup/385316
- ⚠️ **已知地雷**：TP=2 有「一節點掉線另一節點 GPU 100% 卡死」案例（36 回覆長串）：https://forums.developer.nvidia.com/t/two-spark-cluster-with-vllm-using-tensor-parallel-size-2-causes-one-node-to-drop-while-the-others-gpu-goes-100-forever/358755 ；NCCL 頻寬機器間 ~35% 差異案例：https://forums.developer.nvidia.com/t/one-of-four-dgx-sparks-shows-35-lower-nccl-bandwidth-cant-figure-out-why/363175 。官方多節點 playbook（NCCL）在 build.nvidia.com/spark。
- **預期收益**：解鎖 GLM-5.3-Flash-FP4（166GB，現單台裝不下、已躺硬盘）與更大 checkpoint；或乾脆「一台大模型＋一台高併發工蜂」分業，比 TP 集群穩。

### 8. 多模型分工常駐（工蜂池常態化）
- 社群現成方案「Spark-inference：30 分鐘讓 3 個專職模型同時跑（資安＋編碼＋編排）」：https://forums.developer.nvidia.com/t/spark-inference-run-3-specialized-models-simultaneously-on-your-dgx-spark-cybersecurity-coding-orchestration-30-min-setup/（經 forum 列表頁 https://forums.developer.nvidia.com/t/dgx-spark-playbooks-update-jan-2026/358247 的 related 清單檢索到，標題與回覆數 4/1705 views 已確認存在；**實際內容未逐字展開讀取**，落地前先開連結核對）。
- 社群「DGX as API server + Hermes 編排」的生產 pattern（論壇 Use Cases for OpenClaw/Hermes 串，多家實測：DGX 純推理＋Hermes 獨立 VM 編排＋多 agent 派工）：https://forums.developer.nvidia.com/t/use-cases-for-openclaw-hermes/369109
- 多 agent OpenClaw 雙 agent 共用一個 Ollama 後端（資源上限隔離防餓死）＋公開 repo：https://www.magnusmccune.com/blog/multi-agent-openclaw-dgx-spark 、repo multiclaw-dgx-spark。
- **預期收益**：小模型（qwen3-vl、qwen3:32b）繼續做快速工蜂，NVFP4 大蜂巢做高品質工蜂，嵌入常駐做知識層——三層戰力同時在线。

### 9. LoRA 微調管線（把「調教」變成 DGX 本職工作）
- 官方 playbook：LLaMA-Factory（2026-10-14 更新，Qwen3 LoRA 現成 config）：https://build.nvidia.com/spark/llama-factory 、https://github.com/NVIDIA/dgx-spark-playbooks/blob/main/nvidia/llama-factory/README.md ；NeMo、Unsloth 版也在 build.nvidia.com/spark 目錄。
- Unsloth 官方 DGX Spark 指南：QLoRA 4-bit gpt-oss-120b 僅用 ~68GB 統一記憶體：https://unsloth.ai/docs/blog/fine-tuning-llms-with-nvidia-dgx-spark-and-unsloth ；第三方實測配方（NGC pytorch 25.11＋手compile triton/xformers for SM121）：https://blog.openzeka.com/en/local-model-fine-tuning-with-unsloth-on-dgx-spark
- PyTorch 官方全參微調 Llama-3.1-8B 教學：https://pytorch.org/blog/unlock-reasoning-in-llama-3-1-8b-via-full-fine-tuning-on-nvidia-dgx-spark
- ⚠️ 教訓：MoE+LoRA+vLLM 訓練-服務一體目前**不通**（社群實測「MoE + LoRA + vLLM does not work for training and serving SOTA models」，50GB+ 需自管記憶體）：https://sparktastic.hashnode.dev/training-a-lora-with-unsloth-on-dgx-spark ；有人踩到微調慢 40 小時的坑（設定的問題大於硬體）：https://forums.developer.nvidia.com/t/nvidia-spark-dgx-gb10-fine-tune-slow-time-problem-urgent-help/361703
- **預期收益**：用我們自己的 bridge_app 修 bug 資料／農場知識／繁中語料餵 LoRA → 「山門若水專精模型」，這才是别人拿不走的複利資產。
- **註記**：論壇出現「Qwen3.5 on DGX Spark 无损 7.67× LoRA / 8.35× Full FT 加速 (sm_121a)」線索帖（https://forums.developer.nvidia.com/t/lossless-7-67x-lora-8-35x-full-ft-speedup-for-qwen3-5-on-dgx-spark-gb10-sm_121a/ 經 related 列表可見標題，**內文未讀取**），值得追。

### 10. 量化自製能力：ModelOpt PTQ（拿我們自己的資料校準）
- 官方 NVFP4 技術文（兩級 micro-block scaling、≤1% 衰減、TensorRT Model Optimizer / LLM Compressor 工作流）：https://developer.nvidia.com/blog/introducing-nvfp4-for-efficient-and-accurate-low-precision-inference
- DGX Spark 上自己做量化的教戰（NVFP4 vs FP8 vs GGUF vs AWQ 決策樹＋Llama-70B 記憶體表）：https://spark.enverge.ai/blog/quantize-llms-on-dgx-spark
- 社群提醒：NVFP4 是資料敏感的 static 量化，「用自家領域資料自己 quant 可能贏過通用 quant」——GB10 本身就是好的量化工作站（Avarok 串中作者原話）。
- **預期收益**：對「沒有現成 NVFP4 checkpoint」的模型（例如未來的候選工蜂）保有自主量化產線。

### 11. 官方 Multi-LLM-NIM / NIM on Spark 服務化評估
- CES 2026 更新明列 NIM on Spark（https://www.storagereview.com/news/nvidia-dgx-spark-achieves-2-5x-performance-and-8x-video-speed-in-ces-2026-enterprise-update ）；NGC collection 含 Multi-LLM NIM（見第 4 項）。
- **預期收益**：一套官方支援的多模型服務框架替代手刻 docker，適合「Bridge App 後端正式出貨」形態。

---

## 四、第三層：值得實驗

### 12. SGLang 前綴共享路線（agent 團隊的隐藏紅利）
- 理論＋實測：多 agent 共享系統提示/文件時 KV 重用，H100 級實測 +29%（https://theaiengineer.substack.com/p/vllm-vs-ollama-vs-sglang-vs-tensorrt ）；Spark 上有人實測 SGLang 全局最快（https://forums.developer.nvidia.com/t/inference-best-results-on-spark-not-llama-cpp-not-vllm-sgland/357175 ）；但 vLLM 內建 prefix caching 在「重複同文件」場景已 0.07s 回應，LMCache 加值有限（https://blog.kubesimplify.com/day-5-local-llm-inference-engines-wrappers-and-what-to-pick ）。
- **實驗設計**：用我們蜂群的真實 prompt 分佈（共享工具說明＋各自任務）對測 vLLM(prefix cache on) vs SGLang(RadixAttention)，A/B 同一 40-prompt harness（salient 食譜附的 bench_categories.py 可復用）。

### 13. 投機解碼加料（MTP/EAGLE-3）
- 官方 Jan-2026 playbook 更新已收 EAGLE-3 範例（GPT-OSS-120B）：https://forums.developer.nvidia.com/t/dgx-spark-playbooks-update-jan-2026/358247 ；NVFP4+spec decode 60-110 tok/s（Avarok，見核心發現 3）；salient 食譜自帶 MTP（最多 4 draft tokens）。
- **實驗**：在我們的任務組合（代碼生成 vs 散文）上量 MTP 增益曲線——論壇數據顯示結構化輸出增益最大（77–80 tok/s）。

### 14. Flutter/Dart 分析與 batch 任務上 DGX —— **可行性：部分可行，誠實說**
- **查證結果**：**沒有任何查到的資料聲稱 DGX Spark 跑 Flutter/Dart 工具的專屬加速**（GPU 對 dart analyze 無幫助，这是 CPU 工作）。可行性建立在「它是台 20 核級 ARM64 Ubuntu 伺服器」上：
  - `flutter analyze` / `dart analyze` 是純 CLI，官方文（https://dart.dev/tools/analysis ）與各 CI 服務（Bitrise 等 https://docs.bitrise.io/en/bitrise-ci/testing/testing-flutter-apps/running-the-dart-analyzer-on-bitrise ）都走同一路徑——Linux arm64 上 Flutter SDK 有官方 linux-arm64 發行件，CLI 分析/單元測試（`flutter test`）可無頭執行。
  - **桌面 integration test** 在 headless Docker 是公認痛点（https://stackoverflow.com/questions/74522613/run-flutter-integration-tests-for-linux-desktop-in-docker ），正解是 `flutter drive -d web-server` 無頭 WebView（https://docs.flutter.dev/testing/integration-tests ）或非 headless VM。DGX 有桌面 session（Chromium snap 已裝），理論可跑，但**未見社群在 GB10 上做 Flutter 桌面測試的先例**——如要採用，視為自闖路。
  - 真正價值：**把「agent 生成代碼 → analyze → test → 回饋」迴圈放在 DGX 本地**，與推理同機零延遲（Hermes playbook 的 agentic workflow 場景，https://build.nvidia.com/spark 的 "Run AI Agents" 卡）。
- **預期收益**：中等。GPU 不沾光，省的是 Mac mini 的 CPU 排程與網路往返；對「夜間 batch：全 repo analyze＋萬級測試」有實質意義。

### 15. 1M context 單機實驗
- MiaAI_lab 食譜線索：「Qwen3.8-Flash-Next NVFP4 for 1× DGX Spark — 1M context, vision/video, 37 tok/s C1」：https://forums.developer.nvidia.com/t/miaai-lab-new-qwen3-8-flash-next-nvfp4-recipe-for-1x-dgx-spark-1m-context-vision-video-37-tok-s-c1/382446 （標題與數據在論壇列表確認；內文未逐字讀取）。
- **用途猜想**：整顆農場知識庫/整個 codebase 一次進上下文。「速度換 context」是否划算需實測（37 tok/s 對長輸出偏慢）。

### 16. 多節點 NCCL / 4 台抱團
- 官方 multi-node playbook（NCCL，2026-10-15 更新）：https://build.nvidia.com/spark ；4 台實測帖見第 7 項。屬於「等 GLM-5.3 vLLM 支援上線後」的後手棋，暫時觀望（看門狗 cron 49bc4cafd8cc 已在盯）。

### 17. 語音/多模態副產品線
- CES 2026 更新含多模態推理與影片工作 8× 加速（見第 6 項來源）；ComfyUI playbook 在 build.nvidia.com/spark。對 LUMI IP 產圖／影片線與 Bridge Voice 是順手提的戰力。

---

## 五、風險與反面清單（查證到的，一律先當真）

| 風險 | 來源 | 對策 |
|---|---|---|
| NVFP4 kernel 支援參差：有人控訴 NVIDIA 旗艦 NVFP4 模型在 Spark TRT-LLM 上比 GGUF 還慢（70B：TRT-LLM < GGUF Q4 的 4.6-4.9 tok/s） | https://forums.developer.nvidia.com/t/nvfp4-on-dgx-spark-gb10-is-broken-i-bought-9-of-these-for-this-feature-requesting-nvidias-official-roadmap-and-response/367082 | 走 vLLM（MARlin/FlashInfer 後端）而非 TRT-LLM 跑 NVFP4；先跑食谱附的 verify.sh 兩題已知答案 |
| 2026-03-20 firmware 更新腰斩 GPU 時脈（一次性） | https://forums.developer.nvidia.com/t/latest-update-20mar-2026-on-nvidia-spark-fe-caps-gpu-performance/364166 | 已內建「nvidia/dgx 更新只報備」政策＋更新後跑 tok/s 基準 |
| 多機 TP=2 卡死／NCCL 頻寬異態 | 第 7 項兩帖 | 先分業後集群；集群前跑官方 NCCL playbook 校驗 |
| 社群鏡像未 stabilization（Avarok 作者自註） | https://github.com/Avarok-Cybersecurity/dgx-vllm | 只在實驗機分支試；正式蜂巢用 pin digest 的食譜 |
| 雙模型併跑記憶體爭搶（vLLM 貪吃） | https://www.reddit.com/r/LocalLLM/comments/1uh25ti/dgx_spark_vllm_2x_nvfp4_models_for_an_internal_ai | 嚴控 gpu-memory-utilization＋嵌入用 0.015-0.05 級配额 |
| 載入 11 分鐘是系統性成本（TensorRT-LLM 更甚 ~28 分鐘） | 核心發現 4 來源 | 常駐化＋保溫（warmup requests，salient launch.sh 自帶） |

## 六、查不到／不確定（誠實聲明）
- **「Qwen3.8-FlashNext 模型专属的官方 NVIDIA 調教指南」**：不存在單獨文檔；最接近的是 build.nvidia.com/spark 的 NVFP4 實作卡＋論壇官方確認的 checkpoint 帖（https://forums.developer.nvidia.com/t/nvidia-official-qwen3-8-flash-next-checkpoint-for-single-dgx-spark/385994 、主討論串 327 回覆 https://forums.developer.nvidia.com/t/qwen3-8-flash-next/381228 ）。
- **DGX 跑 Flutter/Dart 的社群先例**：無（見第 14 項，已全部標明為推導而非實測）。
- 第 8、9、15 項中三帖只確認標題/存在於 related 列表，內文未逐字讀取，已逐帖標註。
- 「六週調教帖」的 67.5 tok/s 是**作者自己的 Spark**；与我们機器的差異需落地後實測驗證（他們也示範了交叉復測法：跑別人食譜對齊基準）。

## 七、建議執行順序（一句話版）
本週：換 salient 食譜→常駐化→bge-m3 嵌入常駐→官方 Hermes playbook 對齊；本月：雙機分業＋LoRA 專精模型產線＋ModelOpt 自量化；實驗：SGLang 前綴戰、1M context、MTP 增益曲線、Flutter batch 上機。每一步都以「同一 40-prompt harness 前後對測」驗收，拒絕憑感覺升級。
