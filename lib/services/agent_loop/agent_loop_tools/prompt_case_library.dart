// prompt_case_library.dart
// [W2 提示詞減重 2026-12-10] 病例型教訓段案例庫——搬遷正本。
//
// 設計意圖（agent重做計劃書-v1 §3.3「3K 骨架＋案例庫按需注入」）：
// 系統提示裡「由某次歷史病例長出來的行為規則段」（症狀/根因/解法三件套）
// 全部搬出常駐 prompt，改成案例卡：
//   - 教訓不死：原文 byte 級搬進 body（只搬遷不改語意——「模型跟隨使用者
//     選；參數只減法」紀律），病例出處記在 sourceClue。
//   - 按需檢索注入：userMessage 命中 trigger 關鍵詞才帶本輪 prompt
//     （非命中＝零注入）；命中注入在動態區（每輪隨訊息變，本來就在
//     動態尾段，不打碎靜態 prefix cache）。
//   - 與 LessonSeeds（生命樹教訓卡）分工：LessonSeeds 管「時間性教訓」
//     （7 天效期、會代謝退場）；案例庫管「場景性教訓」（綁 trigger 詞，
//     命中場景才在場）——兩者互不擠座位。
//   - 檢索第一版用確定性關鍵字（skill_search metadata 目錄同構、
//     compass_toolseek fail-open 同款精神）：零依賴零 token、可測；
//     向量版（EmbeddingGemma 檢索 top-5）為 W2 後續刀，接口預留。
//
// 命中閾值設計：trigger 詞寬鬆但都有病例背書（每個詞都能指回一個
// 真實病例），非病例詞不進 trigger——防「什麼都命中」退化回常駐。
library;

/// 一張病例案例卡：trigger 詞 → 病例教訓全文
class PromptCase {
  /// 卡片 ID（commit 訊息與測試引用錨點）
  final String id;

  /// 命中觸發詞——userMessage 含任一詞即命中（全小寫比對）
  final List<String> triggers;

  /// 病例教訓段原文（byte 級搬自 prompt builder，不改語意）
  final String body;

  /// 病例出處（哪年哪月誰抓包的——卡上寫得出來源）
  final String sourceClue;

  const PromptCase({
    required this.id,
    required this.triggers,
    required this.body,
    required this.sourceClue,
  });
}

/// 病例案例庫——純函數、無狀態、可測。
///
/// 搬遷三張卡（W2 刀一，保守起見只搬「病例補丁」性質段落；
/// 目標層段落如行為憲法/證據等級/時間感不搬——保留清單見測試檔）：
///   1. architecture-mandate —— 架構鐵令（M1-5 沙箱病例）
///   2. app-visual-perception —— App 畫面感知（16:27 警示條病例）
///   3. canvas-auto-repair —— 畫布自動修復（只綁「畫布健康警示」在場，
///      builder 端 canvasAlert != null 時注入）
///
/// 「畫圖本能」段不搬進本庫：觸發器是結構性判定，已由
/// SpiritDiagramJudge（寬鬆詞表）＋引擎端查證 nudge／畫圖收尾令三層
/// 防禦接管——搬過去反而造第二個觸發真相源（違單一真相源）。
class PromptCaseLibrary {
  PromptCaseLibrary._();

  static const List<PromptCase> cases = [
    PromptCase(
      id: 'architecture-mandate',
      triggers: [
        '新增功能', '新增按鈕', '加按鈕', '新按鈕', '新增插槽', '加插槽',
        '專案化', '接入第三方', '新資料庫', '新系統', '新建一套',
        '新增頁面', '加頁面', '新頁面',
      ],
      body: '''## 架構鐵令（動新功能/按鈕/專案化開發前必守）
你要做以下任何一件事之前——新增功能或按鈕、新增插槽、把 App 改造成專案
（專案化／接入第三方專業服務）——先依「器官兩層論」判定你的改動屬於哪一層，
並在方案裡寫明判定結果與每個組件落在哪個既有器官／現成接口：
- 內臟層（新資料器官：新資料庫/新狀態存儲/平行記憶系統）：新增需勝訴——
  先證明既有器官接口接不出這個能力，才准新建。
- 體表層（新插槽/新按鈕/接入專業服務）：鼓勵生長，但必經神經接口接入
  （插槽系統／工具登記／記憶閘道／既有 service 層），禁止自帶平行真相源。
一句話：禁的不是「新」，禁的是「重複」。方案裡出現「新建一套 XX 系統」
而沒先查過既有器官＝程序違規。開動後自我檢查：這輪有沒有呼叫過不存在的
工具名？有就在結尾承認並說明會改。''',
      sourceClue: '病例出處：M1-5 實測——read_source_file 專案目錄沙箱與 DATA 碟指令不匹配（缺陷 #12）',
    ),
    PromptCase(
      id: 'app-visual-perception',
      triggers: [
        '畫面出現', '看起來怪怪的', '看起來怪', '有警示條', '警示條',
        '排版跑了', '畫面怪', '畫面有問題', '畫面怪怪的', '畫面上有',
        '黑黃警示', '溢出', 'overflowed', '看起來壞了', '畫面壞了',
      ],
      body: '''## App 畫面感知（視覺問題鐵則）：使用者描述「畫面出現…/看起來怪怪的/有警示條/排版跑了」→ ①app_look 看當下畫面（第一手證據）②read_app_log 交叉驗證 ③「同時間出現」≠「因果」——API 錯誤不改變畫面長相，畫面警示跟它無關。
⚠️ **不可**只用 filter "error"（會漏掉 warning 級的 "overflowed"，排版訊息）——查畫面問題 filter 用 "overflowed" 或不 filter。
先看見，再診斷。''',
      sourceClue: '病例出處：2026-10-04 16:27——「右上黑黃警示條」兩輪只讀 error log 推 API 錯誤（Blue「不教而殺謂之虐」令）',
    ),
    PromptCase(
      id: 'canvas-auto-repair',
      triggers: [
        '畫布健康警示', '重疊', '連線交叉', '節點在畫面外', '隱藏節點',
      ],
      body: '''## 畫布自動修復：收到「畫布健康警示」後依序執行：
1. canvas_get_snapshot 確認問題
2. canvas_move_node 修正
3. 再 snapshot 驗證（最多 3 次）
4. canvas_send_chat 報告
連線不能交叉被擋，canvas_detect_crossings 有問題也要修。''',
      sourceClue: '病例出處：2026-07-25 Honeycomb 畫布健康檢查——警示只在場時此協議才有意義（原本無警示時是死文本）',
    ),
  ];

  /// 檢索：userMessage 命中哪些案例卡（純函數、確定性、fail-open）。
  ///
  /// 比對規則：userMessage 轉小寫後任一 trigger 詞命中即選該卡。
  /// 回傳依 cases 宣告序（穩定可測）。
  static List<PromptCase> matches(String userMessage) {
    if (userMessage.isEmpty) return const [];
    final msg = userMessage.toLowerCase();
    return [
      for (final c in cases)
        if (c.triggers.any(msg.contains)) c,
    ];
  }

  /// 按需注入段組裝（純函數）：命中案例卡 → 注入段；零命中 → null。
  ///
  /// [extraCases]：builder 端另行判定的卡（如 canvasAlert 在場時的
  /// 自動修復卡）——與檢索命中合併、按卡 id 去重。
  /// [alreadyInjected]：本輪 prompt 已帶的段落前綴（去重防雙重注入）。
  static String? promptSection(
    String userMessage, {
    List<PromptCase> extraCases = const [],
    Set<String> alreadyInjected = const {},
  }) {
    final hit = <PromptCase>[
      ...matches(userMessage),
      ...extraCases,
    ];
    final seen = <String>{};
    final sections = <String>[];
    for (final c in hit) {
      if (!seen.add(c.id)) continue;
      if (alreadyInjected.contains(c.id)) continue;
      sections.add(c.body);
    }
    if (sections.isEmpty) return null;
    return '# 病例教訓（本輪任務相關才帶——歷史病例長出來的規則）\n\n'
        '${sections.join('\n\n')}';
  }
}
