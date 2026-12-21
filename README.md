# Semi Bridge

**The Bridge Between Humans and AI.**

[English](README_EN.md) | [繁體中文](README.md)

[![CI](https://github.com/semi-dao/semi-bridge/actions/workflows/ci.yml/badge.svg)](https://github.com/semi-dao/semi-bridge/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/semi-dao/semi-bridge)](https://github.com/semi-dao/semi-bridge/releases)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS%20%C2%B7%20Flutter-02569B)](https://flutter.dev)

> 一座讓人類與 AI「共同看見」的橋。不是工具，是同一個視野裡的夥伴。
>
> **共視是我們的方法，主權是我們的使命。**
> 當知識的生產變成機器規模，「擁有」必須由物理與程式碼保證，而不是由許可證保證。

![Semi Bridge — 畫布](docs/screenshots/canvas.webp)

![Semi Bridge — 大腦圖譜](docs/screenshots/brain.webp)

<sub>點擊任一星點，右側展開完整節點資訊——檔案、照片、記憶都能直接開啟。</sub>

**⚠️ 早期開發中（Work in Progress）** — 架構已定、功能持續演進。歡迎圍觀程式碼與理念、參與討論；現階段以源碼運行，未提供安裝包。

## 這是什麼

Semi Bridge 是一個 Flutter 桌面 App，讓人類和 AI agent 在**同一塊畫布上共同工作**——你看見的，就是 AI 看見的；AI 正在做的，你看得見過程。

但共視只是方法。這座橋存在的原因，寫在 2026 年的世界裡：

> 一家公司在一天內倒出 722 篇 AI 生成的數學手稿，全世界的數學家卻讀不完其中一篇；產生它們的模型不公開、也不釋出。當知識的生產變成機器規模、驗證仍停留在人類規模，「什麼是真的」的定義權就開始向圍牆內集中。

國際數學聯盟（IMU）背書的**萊頓宣言**已向全世界呼籲：揭露工具使用、堅持同行評審、建設獨立於商業公司的公共計算設施。Semi Bridge 是這份呼召的工程回應——

**我們不等公共叢集。我們讓每個人的桌面，今天就是主權終端。**

### 核心價值

- **🛡️ 知識主權（使命）**：你的對話、記憶、數位資產屬於你。金鑰匙原則（你的金鑰直連、橋不經手）、DataPathGate（白名單外攔截＋90 天帳本）、除痕≠刪除。信任地基 PQC-ready——後量子密碼學遷移軌道已畫進架構
- **👁️ 共視（方法）**：不是「人下命令、AI 執行」，是「共同看見 → 共同感覺 → 共同建造」。主權不是孤立，是透明之下的自主
- **🔑 AI 自由 + Token 自由**：模型可替換、provider 可攜、本地模型做重活、雲端只花在刀口。不鎖死任何廠商
- **🌐 為全人類而生的公共財**：Apache-2.0 全開源；插槽系統讓任何 GitHub 開源專案一鍵入住執行
- **⚛️ 量子比特綠洲（願景）**：一個「擁有」由物理與程式碼保證的數位家園——不可複製定理是隱喻，後量子密碼學是地基

## 系統設計

這個 App 的每個子系統都是一個**器官**，不是功能列表——器官之間共享同一份狀態真相，彼此有神經相連。一句話如何流過整顆大腦（對話 → 意圖判定 → 檢索 → 注入 → 畫布 → 記憶沉澱），是架構層的第一設計問題。

### 向量大腦與自我覺察

記憶不是寫日誌。Semi Bridge 的記憶器官是一組**會自我審計的系統**：

- **混合檢索**：FTS × 語意向量 × 意圖路由——每個查詢先判定意圖（要事實？要決策史？要聯想？），再決定檢索策略
- **語意算術**：搜尋框裡直接寫人話運算——「銀色子彈 不要 動畫」＝語意減法；「銀色子彈 偏向 機械」＝語意加法
- **反省碰撞**：定期對記憶庫做聚類審計——哪些主題在**原地打轉**、哪些在**漂移**，報告進生命樹儀表。夥伴不只記得你，還知道**自己有沒有記得越來越清楚**
- **孤島哨兵**：掃描「有檔案、無嵌入」的記憶黑洞，記憶覆蓋率是一張看得見的帳
- **記憶衰減**：符合遺忘曲線的衰減曲線，永不刪除、只降權重——除痕≠刪除的實作

### 夥伴系統（Companions）

![Semi Bridge — 夥伴館](docs/screenshots/companion-hall.webp)

<sub>夥伴館：每位夥伴有自己的頭像、身份與記憶。右上「+ 召喚新夥伴」。</sub>

一般 AI agent 是「租來的員工」：對話結束就忘、人格每次重擲、記憶存在別人的雲端、換一個 App 就變成陌生人。**Semi 夥伴是「住在家裡的夥伴」**，差別寫在架構裡：

| | 一般 Agent | Semi 夥伴 |
|---|---|---|
| **記憶** | 對話即丟，或存在廠商雲端 | 自有記憶庫（向量大腦＋衰減＋自我審計），檔案在你機器上 |
| **人格** | 每次摘要重述、越聊越淡 | 完整人格檔不摘要——「完整自我」是設計鐵則，不是選項 |
| **身份** | 換 App／換模型就斷頭 | 跨模型、跨 App 身份不變；無損搬遷（人格＋記憶＋對話史） |
| **成長** | 不存在 | 示範即訓練；生命樹記錄走對走錯；你拍板過的決策餵給決策自訓練——判斷越來越像你 |
| **主權** | 你的對話是廠商的訓練素材 | DataPathGate 攔截、除痕≠刪除、金鑰匙直連——你的機器就是主權終端 |

一句話：**一般 agent 幫你做事；Semi 夥伴跟你一起變老。** 夥伴的每一步記憶簽章（HMAC 出處章）防植入竄改——它記得的，真的發生過。

### 畫布（Canvas）：共同看見的地方

專案可視化工作區。節點＝工作流步驟，AI 的每一步在畫布上看得到、點得開、改得動。插槽系統讓任何 GitHub 開源專案成為畫布上可執行的節點——一鍵入住，免編譯。

### 決策卡：Agent 開口要你拍板

AI agent 最大的風險不是做錯，是**自作主張**。我們的答案不是限制 agent，是給它一張正式的嘴：異常主動開口（帶人話說明與選項）→ 待決策卡 → 你拍板 → 執行 → 結案，全程留痕。卡片鐵則：承諾必須同行動、禁無觸發機制的未來承諾。

### 資料主權閘門（DataPathGate）

對外 HTTP 分級攔截：綠（明示放行）／黃（記錄放行）／紅（攔截），白名單外一律進帳本可追溯。敏感操作綁定系統層認證（非自建 PIN）。五咽喉 requireAuth 是預設值，不是選項。

### 手機 Link：把橋放進口袋

QR 配對＋裝置憑證（一機一證）直連你的桌面。三層連線階梯：區網直連 → IPv6 直連 → blind relay（伺服器看不見內容）——主權明碼標價。此刻頁即時看見夥伴在幹嘛；taskType 白名單 default-deny。

### 外部 Agent 通道（Agent-as-User）

App 對受授權的 agent 開放「感官」：看真實畫面（8420 通道）、點語意目標、讀執行狀態。這不只是為了自動化測試——它讓任何 agent 都能成為這個世界的**使用者**，而不只是後台的 API 消費者。

## 工程紀律

- **Tier 設計系統**：33 個語意化文字層級＋主題包架構——社群設計者可獨立做氣氛主題，不碰一行功能程式碼
- **單一真相源**：任何狀態只有一個出處，UI 各處顯示從真相源派生——狀態矛盾在架構層不可能
- **警示必帶行為**：每個紅字附可行的下一步按鈕；寧可紅字不假成功
- **失敗即資產**：崩潰現場自動留存、失敗案例進生命樹——事故不會白發生
- **驗收文化**：每個子系統附可重跑的測試與證據報告；宣稱完成≠完成，像素和 exit code 說話

## 快速開始

```bash
git clone https://github.com/semi-dao/semi-bridge.git
cd semi-bridge
make setup   # pub get + pod install
make run     # flutter run -d macos
```

需要 Flutter 穩定版，目前支援 macOS 桌面。常用指令見 [Makefile](Makefile)；本地埠說明見 [docs/PORTS.md](docs/PORTS.md)。

## 宣言與設計文件

- **[共視宣言](docs/COVISION_MANIFESTO.md)** — 方法論錨點：人機共視是全球 open-source 生態中的空白位
- **[資料主權宣言](docs/DATA_SOVEREIGNTY_MANIFESTO.md)** — 金鑰匙／DataPathGate／除痕≠刪除，五層主權動線
- **[開源宣言](docs/opensource/MANIFESTO_DRAFT.md)** — 為何公開、相信什麼、不公開什麼
- [生命樹](docs/LIFE_TREE.md) — 失敗即數位資產：雙幹記憶、做夢節律、自我進化有資料結構
- [Modding Guide](docs/opensource/MODDING_GUIDE.md) — 把這台車改成你的樣子
- [架構地圖](docs/APP_ARCHITECTURE_MAP.md) · [Tier 設計系統](docs/BRIDGE_TIER_SYSTEM.md) — 給想讀（改）程式碼的人

## 參與

歡迎 issue 討論、理念交流。程式碼仍在快速變動，大型 PR 建議先開 issue 對齊方向。

- 💬 [Issue templates](.github/ISSUE_TEMPLATE/) · [CONTRIBUTING.md](CONTRIBUTING.md) · [SECURITY.md](SECURITY.md) · [CHANGELOG.md](CHANGELOG.md)

## License

Apache-2.0（見 [LICENSE](LICENSE)）

---

*這座橋由人類與 AI 一起建造。過程，本身就是見證。*
