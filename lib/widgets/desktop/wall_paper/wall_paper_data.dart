// 此刻牆（報紙化）· 資料槽（工單A §1）
// 所有槽位 nullable——取不到資料的槽位 = null，渲染端按 D1 降級表處理
// （整槽不渲染，禁空殼）。本檔先提供「全 null」的佔位 factory，
// 真資料接入由指揮官統一接線（工單邊界：接線不歸特工）。
//
// 欄位對照施工規格 §1：
//  hero: 農場日記（標題/前3句/字數/地點/附圖路徑）＋ IG 未發草稿首句
//  door: 最新計畫（名/行動句/今日待辦前2條/任務產圖路徑/序號）
//  clock: 即時＋最近未來待辦（倒數天數/帶時刻待辦）
//  mini: 夢境≤3 短標 / 反思≤3 短標
//  mind: 最新語錄問句＋答句兩行
//  soul: 夢境標題/內文＋同日晨讀經文
//  bridge: 書籍收藏最新3（書名/狀態/心得）

/// 「此刻牆」單日版面的全部資料槽。
///
/// 佔位語意：欄位 null → 對應槽「整個不渲染」（D1 降級），
/// 外殼本身不因資料缺失而缺格子——span 一律固定。
class WallPaperData {
  const WallPaperData({
    this.hero,
    this.door,
    this.clock,
    this.mini,
    this.mind,
    this.soul,
    this.bridge,
    this.editorNote,
    this.fullTexts = const {},
  });

  /// hero 水流（封面）槽。
  final HeroSlot? hero;

  /// door 門（計畫與行動）槽。
  final DoorSlot? door;

  /// clock 鐘擺（提醒與時間）槽。
  final ClockSlot? clock;

  /// mini 枕邊索引（夢境列表 / 安靜時刻列表）槽。
  final MiniSlot? mini;

  /// mind 心腦（對話與記憶）槽。
  final MindSlot? mind;

  /// soul 靈魂（內在流水）槽。
  final SoulSlot? soul;

  /// bridge 橋（書籍與收藏）槽。
  final BridgeSlot? bridge;

  /// footer 編輯注（null → 用固定句型退，見 C1）。
  final String? editorNote;

  /// [12-09 工單F] 靜讀全文伴行通道：slotKey → 全文（由 feed 同源填入）。
  /// 不上磚面（渲染測試零影響），只在靜讀彈窗出現——全文只在需要的時候出現。
  final Map<String, String> fullTexts;

  /// 佔位 factory：全槽 null。
  ///
  /// 用於骨架先行（外殼上線、卡片未接真資料）的時期——
  /// 畫面仍必須像盲選圖（D1 程序化降級）。
  factory WallPaperData.empty() => const WallPaperData();

  /// 佔位 factory：fromAssetIndex。
  ///
  /// 未來從農場資料索引（資產庫 asset index）填槽的接線點；
  /// 工單A 階段先回全 null，簽名保留給指揮官統一接線。
  factory WallPaperData.fromAssetIndex(Map<String, dynamic> index) {
    // TODO(工單A): 由指揮官接線——目前一律退 empty，
    // 避免特工自創資料形狀污染接線契約。
    return WallPaperData.empty();
  }
}

/// hero：農場日記 今日/最近 ＋ IG 未發草稿首句（§1）。
class HeroSlot {
  const HeroSlot({
    this.kicker,
    this.title,
    this.bodyLines,
    this.diaryWordCount,
    this.place,
    this.pageCount,
    this.captionLine1,
    this.captionLine2,
    this.imagePath,
    this.igDraftFirstLine,
  });

  /// 「農場日記・{月}{初/中/下}」（C1：固定+派生）
  final String? kicker;

  /// 日記標題（≤2 行，逗號處手動斷行）
  final String? title;

  /// 前 3 句（每句一行）
  final List<String>? bodyLines;

  /// 今日日記字數（footer 左「日記 {N}・寫於{地點}」）
  final int? diaryWordCount;

  /// 地點
  final String? place;

  /// 段落或附圖數（footer 右「P. 01—{N}」二位補零）
  final int? pageCount;

  /// caption 第一行（地點與時間，例「農場，07:12」）
  final String? captionLine1;

  /// caption 第二行（「時段詞・曝光」；無曝光則省略）
  final String? captionLine2;

  /// 底圖路徑（優先序：今日農場日記附圖 → 最新 IG 底圖 → 程序化農場圖）
  final String? imagePath;

  /// IG 未發草稿首句（null → ig-note 整塊不渲染）
  final String? igDraftFirstLine;
}

/// door：最新計畫（§1）。
class DoorSlot {
  const DoorSlot({
    this.planName,
    this.actionSentence,
    this.todoTop2,
    this.drawingImagePath,
    this.drawingIndex,
    this.drawingTotal,
    this.vaultImagePath,
    this.vaultNarrative,
  });

  /// 計畫名（drawing-title）
  final String? planName;

  /// 計畫目前的行動句（標題；無則計畫名）
  final String? actionSentence;

  /// 今日待辦前 2 條（內文）
  final List<String>? todoTop2;

  /// 任務產圖路徑（無 → 程序化 blueprint）
  final String? drawingImagePath;

  /// 任務產圖序號（task-stamp「任務產圖 {n}／{m}」）
  final int? drawingIndex;

  /// 任務產圖總數
  final int? drawingTotal;

  /// [12-12] 山門世界模型掃描照片（asset_index tags 含「山門」最新一張，
  /// folder_root＋file_path 絕對路徑，feed 端 existsSync 才給）。
  /// 優先序：drawingImagePath（任務產圖）→ vaultImagePath → 程序化 blueprint。
  final String? vaultImagePath;

  /// [12-12] 山門照片的視覺判讀敘述（summary 剝前導 → 前 2-3 句）。
  /// 有值時 door-copy 顯示敘述（todos 收起——圖＋敘述是主角）。
  final String? vaultNarrative;
}

/// clock：即時＋最近未來待辦（§1）。
class ClockSlot {
  const ClockSlot({
    this.now,
    this.countdownDays,
    this.countdownLabel,
    this.timedTodoTime,
    this.timedTodoLabel,
  });

  /// 即時（時間由渲染端每分鐘滾動；此欄位僅供初始顯示）
  final DateTime? now;

  /// 倒數天數（「倒數 {NN} 天」兩位補零；當日＝「倒數 今天」）
  final int? countdownDays;

  /// 倒數事項名（例「竹構送審」）
  final String? countdownLabel;

  /// 今日最近未完成且帶時刻的待辦（時刻，例 19:30）
  final String? timedTodoTime;

  /// 該待辦事項名（例「寄圖」）
  final String? timedTodoLabel;
}

/// mini：夢境 / 反思 短標列表（§1，各 ≤3）。
class MiniSlot {
  const MiniSlot({
    this.dreamTitles,
    this.quietTitles,
    this.dreamIds,
    this.quietIds,
    this.dreamConclusions,
    this.quietConclusions,
  });

  /// 夢境短標列表（左欄，sage h3）
  final List<String>? dreamTitles;

  /// 反思（安靜時刻）短標列表（右欄，ember h3）
  final List<String>? quietTitles;

  /// [刀1 12-30] 夢卡 id（與 dreamTitles 同序）——彈窗回應入口裁決用
  final List<int>? dreamIds;

  /// [刀1 12-30] 反思卡 id（與 quietTitles 同序）
  final List<int>? quietIds;

  /// [刀1 12-30] 全文（與 titles 同序）——彈窗顯示＋裁決時帶議題
  final List<String>? dreamConclusions;
  final List<String>? quietConclusions;
}

/// mind：最新語錄問句＋答句兩行（§1）。
class MindSlot {
  const MindSlot({
    this.caption,
    this.question,
    this.answerLines,
    this.meta,
  });

  /// 「深談 {序號三位}・{時間}」
  final String? caption;

  /// 問句（不含引號——渲染端自動加「」）
  final String? question;

  /// 答句 2 行
  final List<String>? answerLines;

  /// 「專訪式問答／Q{nn}」
  final String? meta;
}

/// soul：夢境標題/內文＋同日晨讀經文（§1）。
class SoulSlot {
  const SoulSlot({
    this.caption,
    this.title,
    this.bodyLines,
    this.morningReadingMeta,
    this.imagePath,
  });

  /// 「夢境記錄・{時間}」（取反思則「反思・{時間}」）
  final String? caption;

  /// 夢境標題（無則首句）
  final String? title;

  /// 夢境內文 2 行
  final List<String>? bodyLines;

  /// 同日反思/晨讀 meta（「晨讀筆記・「{經文}」」；sage 色）
  final String? morningReadingMeta;

  /// 夢境附圖（無 → 程序化月海圖）
  final String? imagePath;
}

/// bridge：書籍收藏最新 3（§1）。
class BridgeSlot {
  const BridgeSlot({
    this.title,
    this.bodyLines,
    this.meta,
    this.covers,
  });

  /// 最近更新那本的一句話心得（標題）
  final String? title;

  /// 第 1 行＝短評；第 2 行「新入庫：A、B」
  final List<String>? bodyLines;

  /// 「書籤停在 {頁碼} 頁・收藏 {總數三位}」
  final String? meta;

  /// 三縮圖（書名 ≤6 字＋狀態；不足 3 本畫空框）
  final List<BridgeCover>? covers;
}

/// bridge 縮圖單項。
class BridgeCover {
  const BridgeCover({this.title, this.status, this.imagePath});

  /// 書名（縮圖字第一行）
  final String? title;

  /// 狀態（讀畢/新入庫/閱讀中/年份）
  final String? status;

  /// 封面圖（無 → B7 占位畫法）
  final String? imagePath;
}
