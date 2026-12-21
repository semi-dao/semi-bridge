// 此刻牆（報紙化）· 全域 token 真相源
// 來源：《此刻牆重製-結構還原-Claude-20261209.md》§B0（kimi.html 原稿 CSS 提取）
// 鐵則：字級/色值/字距 em 全部照結構還原文檔的數字，不自創。
// letterSpacing = em × fontSize（B0 通式）。
import 'package:flutter/painting.dart';

/// 「此刻牆」報紙化外殼的唯一尺寸/色彩真相源。
///
/// 所有 token 為 static const——工單 B/C/D 的卡片必須從這裡取值，
/// 不得在卡內私寫色值或字級（施工規格 §0）。
abstract final class WallPaperTheme {
  // ---- B0 色彩 token ----
  /// paper：主文字（近乎米白）
  static const Color paper = Color(0xFFEEE9DC);

  /// paper-soft：次級文字（label / 內文）
  static const Color paperSoft = Color(0xFFC7CCC4);

  /// muted：輔助文字（期數 / meta）
  static const Color muted = Color(0xFF8F9E9E);

  /// sage：鼠尾草綠（導航點 / 前綴數字 01 02 04 06 / footer 圓點）
  static const Color sage = Color(0xFFA9C3AE);

  /// ember：暖橙（鐘擺 / 靈魂導航點、前綴數字 03 05）
  static const Color ember = Color(0xFFE49A72);

  /// line：卡邊框 1px
  static const Color line = Color(0x24E2E9DE); // rgba(226,233,222,.14)

  /// line-strong：masthead 下邊線
  static const Color lineStrong = Color(0x47E2E9DE); // rgba(226,233,222,.28)

  /// 卡底預設
  /// [Blue 12-12 令] 卡底＝陀飛輪時鐘夜色（06070F 同值）
  static const Color cardFill = Color(0xFF06070F);

  /// wall 底 135° 漸層三色標
  /// [Blue 12-12 令] 三色統一＝陀飛輪夜色 06070F（漸層退平，光暈層保留質感）
  static const Color wallGradientTop = Color(0xFF06070F);
  static const Color wallGradientMid = Color(0xFF06070F);
  static const Color wallGradientBottom = Color(0xFF06070F);

  /// wall 左上冷光暈 rgba(63,96,99,.14)
  static const Color wallGlowCold = Color(0x243F6063);

  /// wall 右下暖光暈 rgba(120,86,61,.09)
  static const Color wallGlowWarm = Color(0x1778563D);

  /// wall 外框 1px rgba(223,230,218,.09)（kimi.html .wall border）
  static const Color wallBorder = Color(0x17DFE6DA);

  // ---- B0 字級表（固定 px，不隨視窗縮放）----
  static const double heroTitle = 30; // [12-09 Blue 令] 56→30：與其他欄位標題同字級（=mastheadH1）
  static const double time = 40; // ×2.86（clock / reader h2）
  static const double mastheadH1 = 30; // ×2.14
  static const double soulTitle = 25; // ×1.79
  static const double doorTitle = 24; // ×1.71
  static const double mindBridgeTitle = 23; // ×1.64
  static const double heroPage = 18; // ×1.29
  static const double igNote = 17; // ×1.21
  static const double storyBody = 15; // ×1.07
  static const double base = 14; // ×1.0（label/caption/meta/其餘）

  // ---- B0 字距（em）----
  static const double lsLabel = 0.13; // label .13em
  static const double lsCaption = 0.05; // caption .05em
  static const double lsMeta = 0.06; // meta .06em
  static const double lsKicker = 0.16; // kicker .16em
  static const double lsHeroTitle = 0.055; // hero title .055em
  static const double lsStoryTitle = 0.035; // story-title .035em
  static const double lsBody = 0.025; // body .025em
  static const double lsBrand = 0.12; // masthead h1 .12em
  static const double lsBrandSub = 0.16; // AT THIS MOMENT .16em
  static const double lsNavWord = 0.12; // 六詞導航 .12em
  static const double lsEdition = 0.06; // 日期/期數 .06em

  // ---- masthead / footer / 板結構尺寸（§A1 / §A4）----
  static const double mastheadHeight = 56; // 三欄 1fr auto 1fr，gap 24
  static const double mastheadGap = 24;
  static const double brandGap = 13; // 「此刻牆」與 AT THIS MOMENT 間距
  static const double navGap = 20; // 六詞導航詞距
  static const double navDotSize = 4; // 導航圓點
  static const double navDotGap = 7; // 圓點右距
  static const double footerHeight = 22; // 上邊線 line、上方 margin 10
  static const double footerTopMargin = 10;

  /// wall 內距 `22 26 16`（A1）
  static const EdgeInsets wallPadding = EdgeInsets.fromLTRB(26, 22, 26, 16);

  /// masthead 與 board 之間 16（A1）
  static const double boardTopGap = 16;

  // ---- board 網格（§A1：24×18 grid、gap 12）----
  static const double gridGap = 12;
  static const int gridColumns = 24;
  static const int gridRows = 18;

  // ---- span 表（line→實際格，§A1）----
  // hero c1/11 r1/19：10×18；door c11/18 r1/9：7×8；clock c18/25 r1/6：7×5；
  // mini c18/25 r6/9：7×3；mind c11/17 r9/15：6×6；soul c17/25 r9/15：8×6；
  // bridge c11/25 r15/19：14×4
  static const int heroCols = 10, heroRows = 18;
  static const int doorCols = 7, doorRows = 8;
  static const int clockCols = 7, clockRows = 5;
  static const int miniCols = 7, miniRows = 3;
  static const int mindCols = 6, mindRows = 6;
  static const int soulCols = 8, soulRows = 6;
  static const int bridgeCols = 14, bridgeRows = 4;

  // ---- 卡片通用（§A3）----
  static const double cardRadius = 8; // [Blue 12-12 八刷令] 倒圓角 3→8（七格四角）
  static const double cardBorderWidth = 1; // 邊框 1px line
  static const double cardClipRadius = 3;

  // ---- 通用字體 fallback（B0）----
  /// serif：Songti TC → Noto Serif CJK TC → PMingLiU（標題/時間/頁碼）
  static const List<String> serifFamilyFallback = [
    'Songti TC',
    'Noto Serif CJK TC',
    'PMingLiU',
  ];

  /// sans：PingFang TC → Microsoft JhengHei → Noto Sans CJK TC（label/內文/meta）
  static const List<String> sansFamilyFallback = [
    'PingFang TC',
    'Microsoft JhengHei',
    'Noto Sans CJK TC',
  ];

  // ---- em → px 換算 helper（B0 通式：letterSpacing = em × fontSize）----

  /// 字距換算：em 值 × 字級 = letterSpacing（px）。
  static double emToPx(double em, double fontSize) => em * fontSize;

  /// label 字距（.13em × 14）
  static double get labelLetterSpacing => emToPx(lsLabel, base);

  /// caption 字距（.05em × 14）
  static double get captionLetterSpacing => emToPx(lsCaption, base);

  /// meta 字距（.06em × 14）
  static double get metaLetterSpacing => emToPx(lsMeta, base);

  /// kicker 字距（.16em × 14）
  static double get kickerLetterSpacing => emToPx(lsKicker, base);

  /// hero 標題字距（.055em × 56）
  static double get heroTitleLetterSpacing => emToPx(lsHeroTitle, heroTitle);

  /// story-title 字距（.035em × fontSize）
  static double storyTitleLetterSpacing(double fontSize) =>
      emToPx(lsStoryTitle, fontSize);

  /// body 字距（.025em × fontSize）
  static double bodyLetterSpacing(double fontSize) => emToPx(lsBody, fontSize);

  /// masthead h1 字距（.12em × 30）
  static double get mastheadH1LetterSpacing => emToPx(lsBrand, mastheadH1);

  /// AT THIS MOMENT 字距（.16em × 14）
  static double get brandSubLetterSpacing => emToPx(lsBrandSub, base);

  /// 六詞導航字距（.12em × 14）
  static double get navWordLetterSpacing => emToPx(lsNavWord, base);

  /// 日期/期數字距（.06em × 14）
  static double get editionLetterSpacing => emToPx(lsEdition, base);
}
