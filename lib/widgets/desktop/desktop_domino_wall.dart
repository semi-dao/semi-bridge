import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../services/now/now_content.dart';
import '../../services/now/now_wall.dart';
import '../../services/now/now_wall_rules.dart';
import '../../services/now/wall_room_classifier.dart';
import '../../services/now/wall_room_columns.dart';
import '../../theme/bridge_design_system.dart';
import '../home/home_calendar_card.dart';
import '../mobile/tourbillon_dial_widget.dart';

/// [2026-12-08 五環節版位落地·刀三] 牆字級恆定鎖——此刻牆（paper 模式
/// 共用磚：_articleTile/_titleBar/_sectionCard 等）所有 Text 字級一律
/// ≥14.0pt。讀不到字的磚寧可少排一行（ellipsis/clip），絕不縮小字體。
/// FittedBox scaleDown 在牆磚路徑已除名：縮小效果＝行數變少，不是字變小。
const double kWallMinFont = 14.0;

/// [2026-12-02 Blue 細胞化令] 桌面此刻牆引擎 v2——從「橫向層架」改「細胞自然生長」：
///
///   ┌────方────┬──標──┐        頂排：陀飛輪正方格置頂（規則1）＋右縫＝扁標題條
///   │ 陀飛輪   │ 標 ║ │
///   │（正方）  │ 標 ║ │        主區：一張大圖（寬 45~65%，cover 裁切）＝規則「圖要大」
///   ├─────大圖─────┼─小─┬─小┤   右欄：2 顆小正方圖＋標題條補縫＝「一大圖＋2~3小圖」
///   │   大  圖     │小圖│小圖│   同圖連續 = 同格連續呈現（開圖即全尺寸預覽）
///   │             ├─標條─┴──┤
///   └─────────────┴──標條───┘   文字＝標題式小橫條（扁、短、1~2 檔併條）
///
/// 規則對帳：
///   1 陀飛輪至頂正方 ✓  2 圖格（小圖）正方、大圖 cover 盡量大 ✓
///   3 文字扁短標題條：同型別只要足夠大小（點開預覽＝深度在詳情頁）✓
///   4 隨機決定性（日+頁種子）：大圖寬度／頂排右欄配置隨機 ✓
///   5 長條縫→標題條、方形縫→小圖 ✓  6 零「第幾格」字樣 ✓
///   ★細胞化：圖片不橫跨水平分割線——大圖是單一細胞，不跨排。
class DesktopDominoWall extends StatelessWidget {
  const DesktopDominoWall({
    super.key,
    required this.files,
    required this.imageCache,
    required this.textCache,
    required this.seedKey,
    this.withTourbillon = false,
    this.onImageTap,
    this.onTextTap,
    this.dreams = const [],
    this.reflections = const [],
    this.onDreamTap,
    this.onReflectionTap,
    this.pendulums = const [],
    this.onPendulumTap,
    this.flowCard,
    this.onFlowTap,
    this.interviews = const [],
    this.onInterviewTap,
    this.visionCache = const {},
    this.calendarBuilder,
  });

  final List<Map<String, dynamic>> files;
  final Map<String, Uint8List> imageCache;
  final Map<String, String> textCache;
  /// [2026-12-08 圖磚三級 fallback] path → vision 判讀原文（panel 掃描期
  /// 批次預載，照 textCache 既有 pattern——引擎渲染期零 IO）。
  final Map<String, String> visionCache;
  final String seedKey;
  final bool withTourbillon;
  final ValueChanged<String>? onImageTap;
  final ValueChanged<String>? onTextTap;

  /// [12-07 雜誌化·刀乙] 頂排右欄夢境專欄卡素材（panel 預先萃取、傳入
  /// 引擎——引擎維持純組裝不做 IO，與檔頭聲明一致）。空＝不出卡。
  final List<Map<String, String>> dreams;

  /// [12-07 雜誌化·刀丙] 反思簡訊卡素材（同上，panel 預先萃取）。
  /// 空＝不出卡（fail-open 版位讓給圖磚）。
  final List<Map<String, String>> reflections;

  /// [2026-12-08 五環節版位落地·刀一] 鐘擺簡訊條素材（panel 預先萃取：
  /// pickRecentPendulums——腦庫 pendulums 房間近期 2~4 條，label/text/
  /// createdAtMs）。空＝整條不出（fail-open：受保護版位不可歸零≠硬湊，
  /// 無資料就是不出，不留空槽）。
  final List<Map<String, String>> pendulums;

  /// [刀一] 鐘擺條點擊＝開現成詳情（比照夢境/反思卡 Dialog 模式）。
  final ValueChanged<List<Map<String, String>>>? onPendulumTap;

  /// [2026-12-08 五環節版位落地·刀2] 心流驚喜卡（panel 後台檢索後的
  /// top-1 冷檔近鄰素材：id/content/createdAtMs/speakerName/
  /// createdAtLabel/score）。null＝檢索無命中＝整格不出（fail-open：
  /// 受保護版位「不可歸零≠硬湊」——查無就消失，不留黑槽）。
  /// 引擎純組裝零 IO（素材萃取全在 panel），與 dreams/reflections 同款。
  final Map<String, String>? flowCard;

  /// [刀2] 心流卡點擊＝開現成詳情（比照鐘擺/夢境卡 Dialog 模式）。
  final ValueChanged<Map<String, String>?>? onFlowTap;

  /// [2026-12-08 五環節版位落地·刀5] 橋專訪素材（panel 預先萃取：
  /// pickBridgeInterviews——conversations.json 起承轉合偵測的訪談候選
  /// question/answer/title/rounds/createdAt）。空＝不出卡（fail-open：
  /// 一週≤3 篇稀缺閘在萃取器；引擎端每面 page seed 只選 1）。
  /// 引擎純組裝零 IO，與 dreams/reflections/flowCard 同款。
  final List<Map<String, String>> interviews;

  /// [刀5] 橋專訪卡點擊＝開現成詳情（比照鐘擺/夢境卡 Dialog 模式）。
  final ValueChanged<List<Map<String, String>>>? onInterviewTap;

  /// [Blue 12-29 令·刀一] 鐘擺欄行事曆建造器（測試注入用——預設建
  /// `HomeCalendarCard(fill: true)`，會讀活體 store；測試傳假 builder 免碰）。
  /// 引擎端只負責把 builder 放進 Expanded 吃滿欄體。
  final Widget Function()? calendarBuilder;

  /// [12-07 雜誌化·刀乙] 夢境卡點擊＝開現成詳情（手機版走 _openDreams
  /// bottom sheet；桌面比照 _openText Dialog 模式，路由現成不自創頁）。
  final ValueChanged<List<Map<String, String>>>? onDreamTap;

  /// [12-07 雜誌化·刀丙] 反思卡點擊＝開現成詳情（同夢境卡）。
  final ValueChanged<List<Map<String, String>>>? onReflectionTap;

  @override
  Widget build(BuildContext context) {
    // [2026-12-02 Blue 自然語言排版框架] 全部尺寸/配置讀 NowWallRules
    // （盤上真相源，agent 經 wall_rules 工具改→輪詢重畫，零重啟）
    final R = NowWallRules.instance;
    // [Blue 12-29 令·刀一] roomColumns 制：鐘擺欄＝行事曆，不靠 feed——
    // 空池不再整牆 shrink（否則行事曆跟著消失）；六欄照常、其餘五欄
    // 走既有 fail-open 骨架磚。其他版面制空池行為不變。
    if (files.isEmpty && R.layoutMode != 'roomColumns') {
      return const SizedBox.shrink();
    }
    final gap = R.gapPx;
    final images = <Map<String, dynamic>>[];
    final texts = <Map<String, dynamic>>[];
    // 分流走共用真相源（kind 欄位＋副檔名 fallback，與手機版同款）
    for (final f in files) {
      if (wallIsTextFile(f)) {
        texts.add(f);
      } else {
        images.add(f);
      }
    }
    // 決定性洗牌
    var h = 2166136261;
    for (final c in seedKey.codeUnits) {
      h = ((h ^ c) * 16777619) & 0x7FFFFFFF;
    }
    int rand([int? max]) {
      h ^= h << 13;
      h &= 0x7FFFFFFF;
      h ^= h >> 17;
      h ^= h << 5;
      h &= 0x7FFFFFFF;
      return max == null ? h : h % max;
    }

    // [2026-12-08 報紙令·刀四 時間軸新→舊順取] 餵紙牆前不再全池洗牌
    // （shuffle 會打亂「池已按 modified 新→舊排好」的時間軸）。改：
    //   paper → 順池序直取（最新素材優先上牆），僅 cursor rng 派生 ±2 位
    //   決定性微移（防機械感），其他模式保留洗牌（決定性）不動。
    // seedKey 雜湊照舊（微移種子＋layout 切分抖動源）。
    if (R.layoutMode == 'paper' || R.layoutMode == 'roomColumns') {
      _paperNudge(images, rand());
      _paperNudge(texts, rand());
    } else {
      images.shuffle(math.Random(rand()));
      texts.shuffle(math.Random(rand()));
    }
    final cursor = _Cursor(images: images, texts: texts);

    return LayoutBuilder(builder: (context, constraints) {
      final colors = BridgeDSColors.of(context);
      final W = constraints.maxWidth;
      final H = constraints.maxHeight;
      if (W < 120 || H < 120) return const SizedBox.shrink();

      // ── [2026-12-08 六房欄位化·刀2-5] 六房欄位版面（每頁六欄一欄一房）──
      // 整頁接管：頂排時鐘照舊（p==0），其餘版面=六垂直欄（欄序 kWallRoomColumns
      // ×欄寬配比 kWallRoomWidths）。欄內磚走報紙制 BSP（_paperRegion 欄內版）
      // ＋五環節卡歸欄（水流頭條→水流欄頂…心流驚喜→靈魂欄）。fail-open：
      // 該房 0 料→整欄降級房間骨架文字磚，絕不空黑欄。
      if (R.layoutMode == 'roomColumns') {
        return _roomColumnsLayout(
            context: context, W: W, H: H, colors: colors, rand: rand);
      }

      // ── [2026-12-09 雜誌版面·刀1] magazine 模式：報紙 guillotine 切割 ──
      // 左45%：封面大圖＋2~3文字磚｜右55%：一圖一文pair/雙小格/長條
      // ＋六房頂欄。切點=固定基準+magazineSplits 需求微調（白名單內）。
      if (R.layoutMode == 'magazine') {
        return _magazineLayout(
            context: context, W: W, H: H, colors: colors, rand: rand);
      }

      // 游標於此重置——外層若同幀重跑 build 仍得同版面（決定性）
      cursor.reset();

      // ── 頂排：陀飛輪（正方）＋右欄標題條 ──
      var topH = 0.0;
      final top = <Widget>[];
      if (withTourbillon && cursor.hasText()) {
        // [2026-12-07 五輪令·縫對齊刀] 時鐘磚高＝左卡第二行底對齊：
        // 左卡行週期＝磚高180＋縫8＝188pt，第二行底＝帶頂+368、縫底=376。
        // 右牆 chrome＝NowWallPanel 牆頭列 20＋頁 padding 2＝22 →
        // 時鐘磚高 346 → 時鐘底＝帶頂+22+346=帶頂+368＝左第二行底。
        // 時鐘磚下方 gap 8 → 牆主區頂＝帶頂+376＝左第三行頂——縫貫穿左右
        // ＋主區與第三行也對齊（雙重對齊，Blue 12-07 全螢幕實拍指認）。
        // 磚寬沿用左卡兩格寬 320（156×2+8）；鐘面本身仍正方：
        // TourbillonDialWidget 用 AspectRatio(1:1) 置中，320×346 只是
        // 外層容器（磚＝容器，鐘面＝方）。
        // H 防護：牆高不足（<346+60）時鐘讓位（不畫頂排），絕不壓縮主區到爆。
        const side = 320.0;
        const sideH = 346.0; // 對齊等式：22+346=368=180×2+8-0（左第二行底）
        if (H > sideH + 60) {
          topH = sideH;
          final restW = W - side - gap;
          top.add(SizedBox(
            height: topH,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // [2026-12-07 六輪令] 殼=320×320 正方形靠頂（Blue：磚非正方形
                // 導致殼被拉長、鐘面上下露殼底色=「邊框」）。Row stretch 給
                // tight h=346 會把 SizedBox(320) enforce 回 346（測試實錘
                // dialRect=320×346）→ 外層吃行高、內層 Align 頂置放正殼。
                // 殼下 26px＝自然縫，主區頂仍 T+376 對齊等式不動。
                SizedBox(
                  width: side,
                  height: topH,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: side,
                      height: side,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                              color: BridgeDSColors.of(context).surfaceElevated,
                              border: Border.all(
                                  color: BridgeDSColors.of(context).borderSubtle)),
                          child: const TourbillonDialWidget(),
                        ),
                      ),
                    ),
                  ),
                ),
                if (restW > 150) ...[
                  SizedBox(width: gap),
                  // [12-07 四輪令·刀A] 頂排右欄標題條改「內容寬」：
                  // 每條寬=標題字數×字級+padding（上限 restW），不再 Expanded
                  // 吃全寬（Blue「尾巴拉很長」根因）。右側剩餘縫隙塞小圖磚。
                  // [12-07 雜誌化·刀乙/丙] 專欄卡群（夢境欄＋反思簡訊）＝
                  // 固定「驚喜版位」：卡排在標題條左側（雜誌專欄＝開版第一眼），
                  // 之後才是原刀A 標題條+塞縫圖磚。版位規則讀 sectionSlots。
                  Expanded(
                    child: _topRightWithSections(
                        restW: restW, height: sideH, gap: gap, cursor: cursor,
                        textCache: textCache, imageCache: imageCache,
                        onImageTap: onImageTap, onTextTap: onTextTap,
                        colors: colors),
                  ),
                ],
              ],
            ),
          ));
        } // H > side + 60
      }

      // ── [2026-12-08 五環節·刀4 水流頭條] 頂排與主區之間的跨欄敘事條 ──
      // 報紙報頭式（非大圖，避開單幅大圖禁令）：「這幾天，生活這樣流——」
      // ＋最新 3 條文字磚白話標題順排＋時間標記。料=cursor 順池序頭3條
      // （新→舊，不搶主區料：takeTexts 走正規消耗，主區自動從第4條續）。
      // fail-open：文字池不足 2 條或槽關 → 整條不出不留黑槽。
      final slotFlowHead = NowWallRules.instance.sectionSlots['headline'];
      if ((slotFlowHead == null || slotFlowHead.enabled) &&
          cursor.texts.length - cursor._t >= 2) {
        final headlineItems = cursor.takeTexts(3);
        if (headlineItems.length >= 2) {
          final headH = 44.0;
          topH += headH + gap;
          top.add(Padding(
            padding: EdgeInsets.only(top: top.isEmpty ? 0 : gap, bottom: 0),
            child: SizedBox(
              height: headH,
              child: _headlineBar(
                  items: headlineItems,
                  textCache: textCache,
                  colors: colors,
                  onTextTap: onTextTap),
            ),
          ));
        } else {
          // 取了但要不出＝放回游標（決定性冪等：回退計數重畫一致）
          cursor.giveBackTexts(headlineItems.length);
        }
      }

      // ── 主區：依規則模式 ══
      final mainH = H - topH - (top.isEmpty ? 0 : gap);
      final main = <Widget>[];
      if (R.layoutMode == 'bubble' && mainH > 90) {
        // [12-02 Blue 泡泡令] 隨機細胞=BSP 切分樹：圖片吃大細胞（淺層不
        // 再切），文字往深層裂成扁葉圍繞在圖片細胞周圍。同种子同版面。
        main.add(SizedBox(
          height: mainH,
          child: ClipRect(
              child: _bubbleRegion(
              depth: 0,
              W: W,
              H: mainH,
              gap: gap,
              cursor: cursor,
              imageCache: imageCache,
              textCache: textCache,
              rng: rand,
              colors: colors,
              onImageTap: onImageTap,
              onTextTap: onTextTap)),
        ));
      } else if (R.layoutMode == 'paper' && mainH > 90) {
        // [2026-12-08 Blue 報紙令] 報紙 BSP 分形排版：0.618 交替切分、
        // 無單幅大圖（頂層恆切分）、面積遞減自然產生大中小階層。
        // 視窗放大＝切更深＝細胞變多不變肥（尺寸錨定精神的報紙版）。
        main.add(SizedBox(
          height: mainH,
          child: ClipRect(
              child: _paperRegion(
              depth: 0,
              W: W,
              H: mainH,
              gap: gap,
              cursor: cursor,
              imageCache: imageCache,
              textCache: textCache,
              rng: rand,
              colors: colors,
              onImageTap: onImageTap,
              onTextTap: onTextTap)),
        ));
      } else if (mainH > 90) {
        final big = cursor.takeImage();
        if (big != null) {
          // 大圖寬 45~65% 隨機；右欄放不下（<170）→大圖吃全寬
          final bigW = (W * (R.bigImageWidthMin + rand(((R.bigImageWidthMax - R.bigImageWidthMin) * 100).round() + 1) / 100))
                  .clamp(W * R.bigImageWidthMin, W * R.bigImageWidthMax);
          final rightW = W - bigW - gap;
          main.add(SizedBox(
            height: mainH,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: rightW < 170 ? W : bigW,
                  height: mainH,
                  child: _BigImage(
                      bytes: imageCache[big['path'] as String? ?? ''],
                      name: wallImageTitle(
                          (big['path'] as String? ?? '').split('/').last,
                          visionCache[big['path'] as String? ?? ''],
                          wallImageModified(big)),
                      onTap: () => onImageTap?.call(big['path'] as String? ?? '')),
                ),
                if (rightW >= 170 && R.smallImageCount > 0) ...[
                  SizedBox(width: gap),
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // 小正方圖×2（規則5：方形縫→圖）
                            if (cursor.hasImage())
                              SizedBox(
                                  height: math.min(rightW / 2 + 4, mainH * 0.40),
                                  child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        _smallSquare(cursor, imageCache, onImageTap),
                                        SizedBox(width: gap),
                                        if (cursor.hasImage())
                                          _smallSquare(cursor, imageCache, onImageTap)
                                        else
                                          Expanded(
                                              child: _titleStack(cursor,
                                                  textCache, onTextTap, colors)),
                                      ])),
                            if (cursor.hasText()) ...[
                              SizedBox(height: gap),
                              Expanded(
                                  child: _titleStack(
                                      cursor, textCache, onTextTap, colors)),
                            ] else if (!cursor.hasImage())
                              const Spacer(),
                          ])),
                ],
              ],
            ),
          ));
        } else {
          // 無圖頁：兩欄標題條補滿（扁短）
          main.add(SizedBox(
            height: mainH,
            child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                      flex: 3,
                      child: _titleStack(cursor, textCache, onTextTap, colors)),
                  SizedBox(width: gap),
                  Expanded(
                      flex: 2,
                      child: _titleStack(cursor, textCache, onTextTap, colors)),
                ]),
          ));
        }
      }

      // ── 尾縫保鏢：游標還剩素材→標題條補一條（規則4填滿，永不黑洞）──
      final usedH = (top.isEmpty ? 0 : topH + gap) + (main.isEmpty ? 0 : mainH);
      if (H - usedH - gap > 40 && cursor.hasText()) {
        main.add(SizedBox(height: gap));
        main.add(SizedBox(
            height: 56,
            child: _titleBar(cursor.takeTexts(3), textCache, onTextTap, colors)));
      }

      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ...top,
        if (!top.isEmpty && !main.isEmpty) SizedBox(height: gap),
        ...main,
      ]);
    });
  }

  // ═══════════════════════════════════════════════════════════════
  // [2026-12-08 六房欄位化·刀2-5] 六房欄位版面
  // ═══════════════════════════════════════════════════════════════

  /// 房間標記 icon（現有 Material 圖標——零新造裝飾，BridgeDS 語彙）。
  static final Map<String, IconData> _roomIcons = {
    'stream': Icons.water_outlined,
    'doors': Icons.meeting_room_outlined,
    'pendulums': Icons.schedule_outlined,
    'heartMind': Icons.forum_outlined,
    'fraile': Icons.nights_stay_outlined,
    'bridges': Icons.auto_stories_outlined,
  };

  /// 欄頂房間標記（icon＋顯示名，定高 26——跨欄水平線對齊，同報紙欄頭）。
  Widget _roomHeader(String room, BridgeDSColors colors) {
    return SizedBox(
      height: 26,
      child: Row(children: [
        Icon(_roomIcons[room] ?? Icons.apps_outlined,
            size: 15, color: colors.textTertiary),
        const SizedBox(width: 5),
        // [刀2 溢出修] 超窄欄（配比 12%×超窄窗）：欄頭文字也走 Flexible
        // ellipsis——40px 寬欄不再爆黃黑條（結構性零警示條原則）。
        Flexible(
          child: Text(
            kWallRoomLabels[room] ?? room,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: kWallMinFont,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.2,
                color: colors.textSecondary),
          ),
        ),
      ]),
    );
  }

  /// [刀C] 房間骨架文字磚（fail-open）：房間名＋一句白話說明。
  /// 該房 0 料時整欄唯一內容——絕不空黑欄、絕不崩潰。版面制＝磚殼
  /// （surfaceElevated＋borderSubtle 同 _articleTile 語彙）。
  Widget _roomSkeletonBrick(String room, double W, BridgeDSColors colors) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: SizedBox(
        width: W,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: DecoratedBox(
            decoration: BoxDecoration(
                color: colors.surfaceElevated,
                border: Border.all(color: colors.borderSubtle)),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(kWallRoomLabels[room] ?? room,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: kWallMinFont,
                          fontWeight: FontWeight.w700,
                          color: colors.textSecondary)),
                  const SizedBox(height: 6),
                  Text(
                    kWallRoomBlurbs[room] ?? '',
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: kWallMinFont,
                        height: 1.35,
                        color: colors.textTertiary),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════
  // [2026-12-09 雜誌版面·刀1] magazine 模式——報紙 guillotine 切割
  // ═══════════════════════════════════════════════════════════════

  /// [刀1] magazine 骨架退化磚——高度自適應（與 _roomSkeletonBrick 定差：
  /// 雜誌磚槽高由切點決定，矮窗槽可低至 ~26pt；定高骨架磚塞矮槽必爆）。
  /// 槽高 <56 → 單行房名條；≥56 → 房名＋一句白話。字級恆 14（kWallMinFont
  /// 死守——縮窗=內容變少非字變小，禁 FittedBox）。
  Widget _magazineSkeletonBrick(String room, BridgeDSColors colors) {
    return LayoutBuilder(builder: (context, c) {
      final h = c.maxHeight;
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: DecoratedBox(
          decoration: BoxDecoration(
              color: colors.surfaceElevated,
              border: Border.all(color: colors.borderSubtle)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: h < 56
                ? Center(
                    child: Text(
                      kWallRoomLabels[room] ?? room,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: kWallMinFont,
                          fontWeight: FontWeight.w600,
                          color: colors.textTertiary),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(kWallRoomLabels[room] ?? room,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: kWallMinFont,
                              fontWeight: FontWeight.w700,
                              color: colors.textSecondary)),
                      const SizedBox(height: 4),
                      Flexible(
                        child: Text(
                          kWallRoomBlurbs[room] ?? '',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: kWallMinFont,
                              height: 1.3,
                              color: colors.textTertiary),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      );
    });
  }

  /// [刀1] magazine 版面主體：一面報紙，固定切點模板樹＋需求微調。
  ///
  /// 結構（案卷 §1-§3 摘要）：
  ///   ┌────────────頂欄：六房房名小標列────────────┐
  ///   ┌────左45%────┬──────────右55%──────────────┐
  ///   │ 封面大圖磚  │ 上段：一圖一文橫 pair       │
  ///   │ （~60%高）  ├────────┬────────┬───────────┤
  ///   ├────────────┤ 中段：雙小格 │            │
  ///   │ 文字磚 2~3  ├────────┴────────┴───────────┤
  ///   │ （_articleTile）│ 下段：橫貫長條           │
  ///   └────────────┴────────────────────────────┘
  /// - 每頁一個支配焦點：封面＝次大磚 2.5~3 倍面積（面積比由切點保證）。
  /// - 字級 ≥14 死守（kWallMinFont：磚內建恆定，縮窗=內容變少非字變小）。
  /// - fail-open：0 料房整槽讓位給有料房（magazineRoomPriority），
  ///   不空槽黑區；全空→骨架磚照畫。
  /// - 確定性：選材 wallRoomSelect 純函數＋magazineSplits seedKey 派生。
  Widget _magazineLayout({
    required BuildContext context,
    required double W,
    required double H,
    required BridgeDSColors colors,
    required int Function([int]) rand,
  }) {
    final gap = NowWallRules.instance.gapPx;
    // ── 選材：pool → 六房磚列（髒磚閘＋跨欄指紋去重內建）──
    final cleanInterviews = wallCleanInterviews(interviews);
    final feeds = wallRoomSelect(files, textCache,
        presetFingerprints: wallInterviewFingerprints(cleanInterviews));
    // ── 切點求解：固定基準＋需求微調（白名單 [0.38,0.52] 死守）──
    final roomDemand = {
      for (final r in kWallRoomColumns) r: feeds[r]!.bricks.length,
    };
    final splits = magazineSplits(seedKey.hashCode, roomDemand);
    final leftW = W * splits[0];

    // 每房取磚游標：讓位制——本房磚用盡→依序借下游有料房磚（fail-open
    // 不空槽：0 料房的槽讓有料房多出）。借法與 roomColumns 同款：池序
    // 新→舊，純順序零隨機。
    final roomQ = <String, List<Map<String, dynamic>>>{};
    for (final r in kWallRoomColumns) {
      roomQ[r] = [
        for (final f in feeds[r]!.bricks)
          if (wallIsTextFile(f)) f
      ];
    }
    final roomImgs = <String, List<Map<String, dynamic>>>{};
    for (final r in kWallRoomColumns) {
      roomImgs[r] = [
        for (final f in feeds[r]!.bricks)
          if (!wallIsTextFile(f)) f
      ];
    }
    // 讓位序列：有料房依房序（magazineRoomPriority 已保序）
    final priority = magazineRoomPriority(roomDemand);
    Map<String, dynamic>? takeTextFor(String room) {
      final q = roomQ[room];
      if (q != null && q.isNotEmpty) return q.removeAt(0);
      // 讓位：借第一個還有磚的有料房
      for (final pr in priority) {
        final pq = roomQ[pr];
        if (pq != null && pq.isNotEmpty) return pq.removeAt(0);
      }
      return null;
    }
    Map<String, dynamic>? takeImageFor(String room) {
      final q = roomImgs[room];
      if (q != null && q.isNotEmpty) return q.removeAt(0);
      for (final pr in priority) {
        final pq = roomImgs[pr];
        if (pq != null && pq.isNotEmpty) return pq.removeAt(0);
      }
      return null;
    }

    // ══ 頂欄：六房房名小標列（_roomHeader 循環）══
    final topBar = Row(
      children: [
        for (var i = 0; i < kWallRoomColumns.length; i++) ...[
          if (i > 0) SizedBox(width: gap),
          Expanded(child: _roomHeader(kWallRoomColumns[i], colors)),
        ],
      ],
    );

    // ══ 左欄：封面大圖磚（上 ~60%）＋2~3 文字磚（下）══
    // [自抓刀·尺寸數學] 頂欄高＝26（_roomHeader 定高）＋縫 gap。左欄體高
    // bodyAreaH＝H−26−gap；封面 coverH＝bodyAreaH×coverH 比（0.50~0.70 白
    // 名單）；左下磚區＝Expanded 吃剩（H 不夠 3 磚 → 磚數降級 3→2→1，
    // 縮窗=內容變少非字變小——字級 ≥14 死守）。
    final bodyAreaH = H - 26 - gap;
    final leftChildren = <Widget>[];
    final coverF = takeImageFor('stream') ?? takeImageFor('doors') ??
        takeImageFor('heartMind');
    final coverH = bodyAreaH * splits[2];
    leftChildren.add(SizedBox(
      height: coverH,
      child: coverF == null
          ? _magazineSkeletonBrick('stream', colors)
          : _SquareImage(
              bytes: imageCache[coverF['path'] as String? ?? ''],
              name: wallImageTitle(
                  (coverF['path'] as String? ?? '').split('/').last,
                  visionCache[coverF['path'] as String? ?? ''],
                  wallImageModified(coverF)),
              onTap: () =>
                  onImageTap?.call(coverF['path'] as String? ?? '')),
    ));
    // 左下文字磚（_articleTile 直用；0 料→骨架磚；磚數隨高降級）
    leftChildren.add(SizedBox(height: gap));
    leftChildren.add(Expanded(
      child: LayoutBuilder(builder: (context, c) {
        // 3 磚＋2 縫最小 ~136pt（磚 ≥40）；不夠 → 2 磚；再不夠 → 1 磚。
        final availH = c.maxHeight;
        var nBricks = 3;
        if (availH < 3 * 40 + 2 * gap) nBricks = 2;
        if (availH < 2 * 40 + gap) {
          nBricks = 1;
        }
        if (availH < 40) {
          nBricks = 0;
        }
        if (nBricks == 0) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < nBricks; i++) ...[
              if (i > 0) SizedBox(height: gap),
              Expanded(
                child: () {
                  final f = takeTextFor('stream') ?? takeTextFor('doors') ??
                      takeTextFor('bridges');
                  if (f == null) {
                    return _magazineSkeletonBrick(
                        kWallRoomColumns[i.clamp(0, 5)], colors);
                  }
                  return _articleTile(
                      f: f, textCache: textCache, onTap: onTextTap,
                      colors: colors);
                }(),
              ),
            ],
          ],
        );
      }),
    ));

    // ══ 右欄：上 pair／中雙小格／下長條 ══
    // [自抓刀] 右欄實寬＝W−左欄−縫（原寫 W*splits[1] 多算縫會爆）；
    // 三段定高扣縫分配（和恆=體高，下段 Expanded 吃尾差＝零溢出）。
    final rightRealW = (W - leftW - gap).clamp(0.0, W);
    final rightBodyH = H - 26 - gap;
    final segTop = (rightBodyH - 2 * gap) * splits[3];
    final segMid = (rightBodyH - 2 * gap) * splits[4];
    final pairTextW = rightRealW * splits[6];

    // 上段：一圖一文橫 pair（圖左 ~55%，文右=splits[6]）
    final pairImgF = takeImageFor('heartMind') ?? takeImageFor('stream');
    final pairTxtF = takeTextFor('heartMind') ?? takeTextFor('doors');
    final pairTop = Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: pairImgF == null
            ? _magazineSkeletonBrick('heartMind', colors)
            : _SquareImage(
                bytes: imageCache[pairImgF['path'] as String? ?? ''],
                name: wallImageTitle(
                    (pairImgF['path'] as String? ?? '').split('/').last,
                    visionCache[pairImgF['path'] as String? ?? ''],
                    wallImageModified(pairImgF)),
                onTap: () =>
                    onImageTap?.call(pairImgF['path'] as String? ?? '')),
      ),
      SizedBox(width: gap),
      SizedBox(
        width: pairTextW,
        child: pairTxtF == null
            ? _magazineSkeletonBrick('heartMind', colors)
            : _articleTile(
                f: pairTxtF, textCache: textCache, onTap: onTextTap,
                colors: colors),
      ),
    ]);

    // 中段：雙小格（左小圖、右小文 or 夢境卡——五環節素材非池磚）
    final smallImgF = takeImageFor('pendulums') ?? takeImageFor('doors');
    final slotCfg = NowWallRules.instance.sectionSlots;
    final dreamSlot = slotCfg['dream'];
    final showDreamCard = dreamSlot != null &&
        dreamSlot.enabled &&
        dreams.isNotEmpty;
    final midLeft = smallImgF == null
        ? _magazineSkeletonBrick('pendulums', colors)
        : _SquareImage(
            bytes: imageCache[smallImgF['path'] as String? ?? ''],
            name: wallImageTitle(
                (smallImgF['path'] as String? ?? '').split('/').last,
                visionCache[smallImgF['path'] as String? ?? ''],
                wallImageModified(smallImgF)),
            onTap: () =>
                onImageTap?.call(smallImgF['path'] as String? ?? ''));
    final midRight = showDreamCard
        ? _sectionCard(
            tag: '夢境欄',
            accent: colors.accentYellow,
            d: dreams[_cardIndexFor(seedKey, 'dream', dreams.length)],
            maxW: double.infinity,
            colors: colors)
        : (() {
            final f = takeTextFor('fraile') ?? takeTextFor('pendulums');
            if (f == null) {
              return _magazineSkeletonBrick('fraile', colors);
            }
            return _articleTile(
                f: f, textCache: textCache, onTap: onTextTap, colors: colors);
          })();

    // 下段：橫貫長條（橋書架磚列；0 料→讓位给有料房文字磚）
    // [自抓刀] 正確取法：單次呼叫取磚（呼叫兩次會重複取錯序）。
    final shelf2 = <Map<String, dynamic>>[];
    for (var i = 0; i < 3; i++) {
      final f = takeTextFor('bridges');
      if (f != null) shelf2.add(f);
    }
    final botBar = shelf2.isEmpty
        ? _magazineSkeletonBrick('bridges', colors)
        : _headlineBar(
            items: shelf2,
            textCache: textCache,
            colors: colors,
            onTextTap: onTextTap);

    // 組版
    return ClipRect(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          topBar,
          SizedBox(height: gap),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: leftW,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: leftChildren,
                  ),
                ),
                SizedBox(width: gap),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: segTop,
                        child: pairTop,
                      ),
                      SizedBox(height: gap),
                      SizedBox(
                        height: segMid,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: midLeft),
                            SizedBox(width: gap),
                            Expanded(child: midRight),
                          ],
                        ),
                      ),
                      SizedBox(height: gap),
                      Expanded(
                        child: botBar,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// [刀2] 六房欄位版面主體。結構：
  ///   ┌─時鐘 320─┬─────────── 其餘五欄 ───────────────┐
  ///   │  陀飛輪   │水流│門│鐘擺│心腦│靈魂│橋│          │
  ///   └──────────┴─────┴──┴────┴────┴────┴──┘
  /// - p==0 頂排時鐘照舊（320×346 對齊等式不動——六房刀不碰頂排紅線），
  ///   時鐘下方區域＝水流欄（水流欄寬配比 25% 由剩餘寬分配）。
  /// - 每欄＝欄頭標記（26pt）＋欄體（BSP 報紙制 _paperRegion 欄內版）。
  /// - fail-open：該房 0 料→骨架磚；池全空→六欄全骨架磚（正常渲染）。
  /// - 決定性：選材走 wallRoomSelect 純函數（零隨機）；欄內 BSP rng 由
  ///   共用 rand（seedKey 派生）＋每欄種子偏移（欄序×質數）——同 seed 同版。
  Widget _roomColumnsLayout({
    required BuildContext context,
    required double W,
    required double H,
    required BridgeDSColors colors,
    required int Function([int]) rand,
  }) {
    final gap = NowWallRules.instance.gapPx;
    // ── [刀B] 選材：pool → 六房欄列（髒磚閘＋跨欄指紋去重內建）──
    // [刀1 收尾] 專訪頭卡清洗（髒磚閘兜底）先跑，其內文指紋回填選材器
    // （presetFingerprints）——頭卡已上牆的對話內容，池磚在他欄不再洗。
    final cleanInterviews = wallCleanInterviews(interviews);
    final feeds = wallRoomSelect(files, textCache,
        presetFingerprints: wallInterviewFingerprints(cleanInterviews));

    // 頂排時鐘（p==0 照舊；時鐘下方＝水流欄上半）
    final top = <Widget>[];
    final hasClock = withTourbillon && H > 346 + 60;
    if (hasClock) {
      const side = 320.0;
      top.add(SizedBox(
        width: side,
        height: 346.0,
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: side,
            height: side,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: DecoratedBox(
                decoration: BoxDecoration(
                    color: colors.surfaceElevated,
                    border: Border.all(color: colors.borderSubtle)),
                child: const TourbillonDialWidget(),
              ),
            ),
          ),
        ),
      ));
    }

    // ── 欄寬分配：kWallRoomWidths 配比 ×可用寬（扣時鐘＋縫）──
    // 每欄下限 64（可讀下限；超窄窗縮到不可讀→欄位制讓位直欄退化＝骨架磚
    // 仍可讀）。flex 製：欄寬由 Flex 常數保證配比（整數化誤差 <1%×欄）。
    final usedTopW = hasClock ? 320.0 + gap : 0.0;
    final bodyW = (W - usedTopW).clamp(0.0, W);
    final cols = <Widget>[];
    final colRooms = kWallRoomColumns;
    for (var ci = 0; ci < colRooms.length; ci++) {
      final room = colRooms[ci];
      final wRatio = kWallRoomWidths[room] ?? (1.0 / colRooms.length);
      final colW = bodyW * wRatio;
      // 欄種子偏移：每欄獨立 rng 流（同 seed 同版；跨欄不共享游標序）
      var h = 2166136261;
      final sk = '$seedKey|room|$room';
      for (final c in sk.codeUnits) {
        h = ((h ^ c) * 16777619) & 0x7FFFFFFF;
      }
      int colRand([int? max]) {
        h ^= h << 13;
        h &= 0x7FFFFFFF;
        h ^= h >> 17;
        h ^= h << 5;
        h &= 0x7FFFFFFF;
        return max == null ? h : h % max;
      }

      // 欄頭：房間標記（26pt 定高）
      final header = _roomHeader(room, colors);
      final feed = feeds[room]!;

      // ── [Blue 12-29 令·刀一] 鐘擺欄整欄＝行事曆（Expanded 填滿）──
      // 行事曆不靠 feed（資料源＝schedule_store＋畫布 schedule 節點，與
      // 牆磚池無關）→ 不論該房有料/零料都走這條，先於骨架分支。
      // 欄體 Expanded 吃滿欄高；卡體 fill 版寬高撐滿（見 HomeCalendarCard）。
      if (room == 'pendulums') {
        cols.add(SizedBox(
          width: colW,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: calendarBuilder?.call() ??
                      const HomeCalendarCard(fill: true),
                ),
              ),
            ],
          ),
        ));
        continue;
      }

      // ── [刀D] fail-open：0 料→骨架磚 ──
      // [Blue 12-29 令·刀二配套] 骨架磚改為「欄體替代品」而非整欄提早
      // continue：心腦欄 0 料時，夢境/反思卡（不靠 feed）仍要掛欄頭——
      // 原本 continue 會連五環節卡一起跳過（實機 0 料＝卡消失）。
      final skeleton = !feed.hasMaterial;

      // ── 有料：欄體 BSP 報紙制（_paperRegion 欄內直排）──
      // 游標：欄內素材序列（池序新→舊，wallRoomSelect 已保序）。
      final cursor = _Cursor(
          images: [
            for (final f in feed.bricks)
              if (!wallIsTextFile(f)) f
          ],
          texts: [
            for (final f in feed.bricks)
              if (wallIsTextFile(f)) f
          ],
      );

      // ── [刀B續] 五環節卡歸欄 ──
      // 水流頭條→水流欄頂（頂排時鐘右欄即水流欄頭）；門輪播→門欄頂；
      // 鐘擺條→鐘擺欄頂；橋專訪→心腦欄頭卡；心流驚喜→靈魂欄。
      // 卡體全部 SizedBox(height:卡高) 限高——欄體（Expanded）永不被卡片
      // 擠壓（欄內 Column：header＋卡群(定高)＋Expanded 欄體＝零溢出）。
      final slotCfg = NowWallRules.instance.sectionSlots;
      bool slotOn(String k) {
        final s = slotCfg[k];
        return s == null || s.enabled;
      }
      final headCard = <Widget>[];
      // 水流頭條（headline 槽）：欄頂窄條（同 _headlineBar 樣式，欄內版）
      if (room == 'stream' &&
          slotOn('headline') &&
          cursor.texts.length >= 2) {
        headCard.add(_headlineBar(
            items: cursor.takeTexts(3),
            textCache: textCache,
            colors: colors,
            onTextTap: onTextTap));
      }
      // 門輪播（dream 槽）：[Blue 12-29 令·刀二] 夢境欄卡已移往心腦欄頭
      // （「牆上只在心腦欄出現一次」）——門欄頭不再掛夢境卡，欄頂讓給磚體。
      // 鐘擺條（pendulum 槽）：[Blue 12-29 令·刀三] 鐘擺欄整欄已是行事曆，
      // 走馬條與行事曆「即將提醒」重複 → 欄頭走馬條除名（不留空壳）。
      // 心腦欄頭卡＝橋專訪（bridge 槽；conversations.json 專訪源）
      // [刀1 收尾] 使用清洗後的 cleanInterviews（髒磚閘過濾 tool_call
      // 殘骸；全髒＝空表→不出卡，欄頭退回池選材 fail-open）。
      if (room == 'heartMind' &&
          slotOn('bridge') &&
          cleanInterviews.isNotEmpty) {
        final iv =
            cleanInterviews[_cardIndexFor(seedKey, 'bridge', cleanInterviews.length)];
        headCard.add(SizedBox(
          height: 170,
          child: _bridgeTile(
            d: iv,
            maxW: double.infinity,
            colors: colors,
            tapList: cleanInterviews,
          ),
        ));
      }
      // [Blue 12-29 令·刀二] 夢境欄卡＋反思（安靜時刻）卡歸心腦欄頭——
      // 夢境＝潛意識的聲音、反思＝自省的文字，語意上屬「對話與記憶」；
      // 掛在橋專訪之後（專訪每面≤1 為主，夢/反思為輔）。受 sectionSlots
      // dream/reflection 槽閘（槽關＝不出卡，fail-open 讓位欄體）。
      if (room == 'heartMind' && slotOn('dream') && dreams.isNotEmpty) {
        final d = dreams[_cardIndexFor(seedKey, 'dream', dreams.length)];
        headCard.add(SizedBox(
          height: 150,
          child: _sectionCard(
            tag: '夢境欄',
            accent: colors.accentYellow,
            d: d,
            maxW: double.infinity,
            colors: colors,
          ),
        ));
      }
      if (room == 'heartMind' && slotOn('reflection') && reflections.isNotEmpty) {
        final r =
            reflections[_cardIndexFor(seedKey, 'reflection', reflections.length)];
        headCard.add(SizedBox(
          height: 130,
          child: _sectionCard(
            tag: '安靜時刻',
            accent: colors.accentBlue,
            d: r,
            maxW: double.infinity,
            colors: colors,
          ),
        ));
      }
      // 靈魂欄：心流驚喜（flow 槽）置頂
      if (room == 'fraile' && slotOn('flow') && flowCard != null) {
        headCard.add(SizedBox(
          height: 130,
          child: _flowTile(
            d: flowCard!,
            maxW: double.infinity,
            colors: colors,
          ),
        ));
      }

      // ── [Blue 12-29 令·刀二配套] 欄頭高度預算閘 ──
      // 欄結構＝header(26)＋定高卡群＋Expanded 欄體；卡群總高（含每卡
      // 上下 4+4 縫）若吃滿欄高，欄體被擠成 0 甚至負值＝RenderFlex
      // overflow。心腦欄現掛三卡（專訪 170＋夢境 150＋反思 130＝450＋縫
      // 24＝474）——矮牆（H<620）必爆。規則：卡群上限＝欄高−26−最小欄體
      // 120；超出由「後加的先收」（反思→夢境→專訪）順序收卡，主卡保留
      // 最久。牆高 ≥ 644 三卡全出、< 644 收反思、< 470 收夢境、< 294 連
      // 專訪也收（欄體回歸純磚，fail-open 不硬塞）。
      final headBudget = H - 26 - 120;
      while (headCard.isNotEmpty) {
        var used = 0.0;
        for (final c in headCard) {
          used += ((c is SizedBox) ? (c.height ?? 0) : 0.0) + 8;
        }
        if (used <= headBudget) break;
        headCard.removeLast();
      }

      cols.add(SizedBox(
        width: colW,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            ...[
              for (final c in headCard) Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 4),
                  child: c),
            ],
            Expanded(
              child: skeleton
                  // 零料：欄體＝房間骨架磚（fail-open，絕不空黑欄）
                  ? Align(
                      alignment: Alignment.topCenter,
                      widthFactor: 1.0,
                      child: _roomSkeletonBrick(room, colW, colors),
                    )
                  : ClipRect(
                      // [12-08 矮窗overflow刀] 原 H:600 佔位值在矮扁窗（欄實高~336）
                      // 與實約束不符→_paperRegion 內部按 H 算 SizedBox 高>實高必爆。
                      // 改 LayoutBuilder 餵實高，任何視窗高度都一致。
                      child: LayoutBuilder(builder: (context, c) => _paperRegion(
                        depth: 1, // 欄內直入 depth1（欄體恆縱切首刀＝欄寬已定）
                        W: colW,
                        H: c.maxHeight.isFinite ? c.maxHeight : 600,
                        gap: gap,
                        cursor: cursor,
                        imageCache: imageCache,
                        textCache: textCache,
                        rng: colRand,
                        colors: colors,
                        onImageTap: onImageTap,
                        onTextTap: onTextTap,
                      )),
                    ),
            ),
          ],
        ),
      ));
    }

    // ── 組版：時鐘區＋六欄 Row ──
    // 時鐘在左（頂排高度），其餘六欄從時鐘右側排起（水流欄吃時鐘右縫，
    // 時鐘下方空間由水流欄體向下延伸——欄 Row 全高，時鐘疊在欄區左側）。
    final wall = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasClock) ...[
          ...top,
          SizedBox(width: gap),
        ],
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var ci = 0; ci < cols.length; ci++) ...[
                if (ci > 0) SizedBox(width: gap),
                Expanded(
                  // flex 配比：欄寬=配比×1000（整數 flex，比例精確到 0.1%）
                  flex: ((kWallRoomWidths[colRooms[ci]] ?? 0.15) * 1000)
                      .round()
                      .clamp(80, 400),
                  child: cols[ci],
                ),
              ],
            ],
          ),
        ),
      ],
    );
    return ClipRect(child: wall);
  }

  /// [12-07 四輪令·刀A] 頂排右欄：標題條「內容寬」堆疊＋右側縫隙塞小圖磚。
  ///
  /// ┌──320──┬─條1(內容寬)─┬─方圖─┐
  /// │陀飛輪 │ 標題標題      │ 圖磚 │  條垂直堆疊，每條寬=自己最長標題
  /// │(固定) │ 標題          │      │  ×字級＋padding（≤restW，不 Expanded
  /// └───────┴─────────────┴──────┘  拉全寬＝Blue「尾巴拉很長」根除）。
  /// 欄寬=最寬那條；右側剩餘縫隙 ≥150px 且還有圖 → 塞一顆正方小圖磚
  /// （規則5：方形縫→圖）。縫隙不夠 → 條欄置中吃 restW（右留白）。
  Widget _topRightWithSections({
    required double restW,
    required double height,
    required double gap,
    required _Cursor cursor,
    required Map<String, String> textCache,
    required Map<String, Uint8List> imageCache,
    required BridgeDSColors colors,
    required ValueChanged<String>? onImageTap,
    required ValueChanged<String>? onTextTap,
  }) {
    // ── [12-07 雜誌化·刀乙/丙] 專欄卡（固定版位）──
    // 卡寬＝內容寬（標題字數×字級＋padding，上限 restW×0.42），每欄獨立
    // 一張卡、垂直排（夢境欄在上、反思簡訊在下），出卡順序＝DSL 面頻率。
    // everyPages 語意：0-indexed 面號 % everyPages == 0（面0、2、4…）。
    // 註：1-indexed 字面語意（第2、4、6面）在現行結構下＝反思卡永不出現
    // （頂排僅第0面存在，withTourbillon p==0 五輪定案）→ 試點卡不可見＝
    // 違背本刀目的。故落地為 0-indexed，首面即出、行為可見可驗。
    final page = int.tryParse(seedKey.split('|').last) ?? 0;
    final slotDream = NowWallRules.instance.sectionSlots['dream'];
    final slotRefl = NowWallRules.instance.sectionSlots['reflection'];
    final slotPend = NowWallRules.instance.sectionSlots['pendulum'];
    // [2026-12-08 五環節版位落地·刀2] 心流驚喜位——槽 DSL（everyPages=2 稀缺）
    final slotFlow = NowWallRules.instance.sectionSlots['flow'];
    final cards = <Widget>[];
    var cardsW = 0.0;
    if (slotDream != null &&
        slotDream.enabled &&
        dreams.isNotEmpty &&
        page % slotDream.everyPages == 0) {
      final d = dreams[_cardIndexFor(seedKey, 'dream', dreams.length)];
      final c = _sectionCard(
        tag: '夢境欄',
        accent: colors.accentYellow,
        d: d,
        maxW: (restW * 0.42).clamp(150.0, 280.0),
        colors: colors,
      );
      cards.add(c);
      cardsW += _cardContentWidth(d, 280.0);
    }
    if (slotRefl != null &&
        slotRefl.enabled &&
        reflections.isNotEmpty &&
        page % slotRefl.everyPages == 0) {
      final d =
          reflections[_cardIndexFor(seedKey, 'reflection', reflections.length)];
      final c = _sectionCard(
        tag: '安靜時刻',
        accent: colors.accentBlue,
        d: d,
        maxW: (restW * 0.42).clamp(150.0, 280.0),
        colors: colors,
      );
      cards.add(c);
      cardsW += _cardContentWidth(d, 280.0);
    }
    // ── [2026-12-08 五環節版位落地·刀2] 心流驚喜位（破格引文卡）──
    // panel 後台檢索好的 top-1 冷檔近鄰（flowCard null＝無命中＝整格
    // 不出，不留黑槽——fail-open 鐵則）。不規則落點＝seed 派生插入位置
    // （_cardIndexFor('flow') 決定 flow 卡在卡群中的位置），同面同 seed
    // 重畫一致（決定性）；破格感由 _flowTile 不對稱邊角表達。
    if (slotFlow != null &&
        slotFlow.enabled &&
        flowCard != null &&
        page % slotFlow.everyPages == 0) {
      final c = _flowTile(
        d: flowCard!,
        maxW: (restW * 0.42).clamp(160.0, 300.0),
        colors: colors,
      );
      // seed 派生插入位：同 seedKey 落點一致，不同面自然錯位
      cards.insert(_cardIndexFor(seedKey, 'flow', 3).clamp(0, cards.length), c);
      cardsW += _flowContentWidth(flowCard!);
    }
    // ── [2026-12-08 五環節版位落地·刀5] 橋專訪（大字引文卡）──
    // conversations.json 起承轉合偵測的訪談候選（panel 已萃取、一週≤3
    // 篇稀缺閘已過）；引擎端每面 page seed 只選 1（_cardIndexFor 決定
    // 該面出哪篇——每面≤1 鐵則）。無候選＝整格不出不留黑槽（fail-open）。
    final slotInterview = NowWallRules.instance.sectionSlots['bridge'];
    if (slotInterview != null &&
        slotInterview.enabled &&
        interviews.isNotEmpty &&
        page % slotInterview.everyPages == 0) {
      final iv =
          interviews[_cardIndexFor(seedKey, 'bridge', interviews.length)];
      final c = _bridgeTile(
        d: iv,
        maxW: (restW * 0.46).clamp(200.0, 340.0),
        colors: colors,
      );
      cards.add(c);
      cardsW += _bridgeContentWidth(iv);
    }
    // ── [2026-12-08 五環節版位落地·刀一] 鐘擺簡訊條（窄條走馬欄）──
    // 紅色系小條（accentRed 語色系）：卡群下方一條窄行（高 32 定高），
    // 每期 2~4 條擺錘簡訊一行式「色點＋label＋白話日期」水平排。
    // 決定性：顯示哪幾條＝_cardIndexFor 派生（同 seedKey 同結果）。
    // fail-open 鐵則：pendulums 空/槽關/everyPages 不滿 → 整條不出
    // （連 slot 高都不佔——不留黑槽）。
    final pendulumBar = (slotPend != null &&
            slotPend.enabled &&
            pendulums.isNotEmpty &&
            page % slotPend.everyPages == 0)
        ? _pendulumTicker(colors: colors)
        : null;
    // 無卡可出（素材空/槽關）→ 原刀A 行為不變（fail-open：版位讓給條+圖）
    if (cards.isEmpty) {
      if (pendulumBar != null) {
        // 鐘擺條獨立出場：貼齊時鐘磚右欄頂部（spaceEvenly 無卡可配，
        // 其餘高度走原 _topRightFill 補滿——版位不讓牆開天窗）。
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
                height: 32,
                width: restW,
                child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: pendulumBar)),
            SizedBox(height: gap),
            Expanded(
              child: _topRightFill(
                  restW: restW,
                  height: height - 32 - gap,
                  cursor: cursor,
                  textCache: textCache,
                  imageCache: imageCache,
                  onImageTap: onImageTap,
                  onTextTap: onTextTap,
                  colors: colors),
            ),
          ],
        );
      }
      return _topRightFill(
          restW: restW, height: height, cursor: cursor,
          textCache: textCache, imageCache: imageCache,
          onImageTap: onImageTap, onTextTap: onTextTap,
          colors: colors);
    }
    // 有卡：卡群排左，其餘寬度走原 _topRightFill（restW 扣掉卡群佔寬）
    final remW = (restW - cardsW - gap * cards.length).clamp(0.0, restW);
    if (remW < 150) {
      // 剩太窄塞不下條欄 → 卡群等寬鋪滿右欄＋尾端補縫磚（12-08 黑洞刀：
      // 舊版卡群置中＝上下黑帶＝「像壞了」；改為卡撑滿高度、剩餘尾縫補一張
      // 決定性圖磚，牆永遠填滿——分形零空白原则的過渡implementation）
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final c in cards) ...[
            Expanded(child: c),
            SizedBox(height: gap),
          ],
          if (pendulumBar != null) ...[
            SizedBox(height: 32, child: pendulumBar),
            SizedBox(height: gap),
          ],
          Expanded(
            flex: 1,
            child: _topRightFill(
                restW: restW, height: height * 0.35, cursor: cursor,
                textCache: textCache, imageCache: imageCache,
                onImageTap: onImageTap, onTextTap: onTextTap,
                colors: colors),
          ),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // [12-08 尺寸矩陣刀] 卡群高度分配：舊 spaceEvenly 只均分「剩餘」，
        // 卡自然高總和 > 容器高（視窗拉大→四卡全出）＝overflow 172px（Blue
        // 拉大窗口抓包，尺寸矩陣測試復現）。改 Expanded 等分：卡高恆等於
        // 容器高份額，裝不下的內容由卡內 SingleChildScrollView 誠實裁。
        SizedBox(
          width: cardsW + gap * (cards.length - 1),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final c in cards) ...[
                Expanded(child: c),
                if (c != cards.last) SizedBox(height: gap),
              ],
              if (pendulumBar != null) ...[
                SizedBox(height: gap),
                SizedBox(height: 32, child: pendulumBar),
              ],
            ],
          ),
        ),
        SizedBox(width: gap),
        Expanded(
          child: _topRightFill(
              restW: remW, height: height, cursor: cursor,
              textCache: textCache, imageCache: imageCache,
              onImageTap: onImageTap, onTextTap: onTextTap,
              colors: colors),
        ),
      ],
    );
  }

  /// [2026-12-08 五環節·刀4] 水流頭條敘事條（報紙報頭式跨欄窄條）：
  /// 左端敘事引子＋最新文字磚白話標題順排（·分隔，overflow ellipsis）。
  /// 標題=plainFileTitle（內容為王令）；時間標記=最新一條白話日期。
  Widget _headlineBar({
    required List<Map<String, dynamic>> items,
    required Map<String, String> textCache,
    required BridgeDSColors colors,
    required ValueChanged<String>? onTextTap,
  }) {
    final latest = items.first;
    final dateLabel = _colloquialWallDate(wallImageModified(latest));
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTextTap?.call(items.first['path'] as String? ?? ''),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: colors.surfaceElevated,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: Row(
          children: [
            Text('這幾天，生活這樣流 ——',
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary)),
            const SizedBox(width: 10),
            Expanded(
              child: Row(
                children: [
                  for (var i = 0; i < items.length && i < 3; i++) ...[
                    if (i > 0)
                      Text(' · ',
                          style: TextStyle(
                              fontSize: 14, color: colors.textTertiary)),
                    Flexible(
                      child: Text(
                          plainFileTitle(
                              textCache[items[i]['path'] as String? ?? ''],
                              (items[i]['path'] as String? ?? '')
                                  .split('/')
                                  .last),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: colors.textSecondary)),
                    ),
                  ],
                ],
              ),
            ),
            if (dateLabel.isNotEmpty) ...[
              const SizedBox(width: 10),
              Text(dateLabel,
                  style: TextStyle(fontSize: 14, color: colors.textTertiary)),
            ],
          ],
        ),
      ),
    );
  }

  /// 決定性選卡：種子=日期+欄位+槽（同頁同素材下每次選同一張，不閃跳）
  int _cardIndexFor(String seedKey, String slot, int len) {
    if (len <= 1) return 0;
    var h = 2166136261;
    for (final c in '$seedKey|$slot'.codeUnits) {
      h = ((h ^ c) * 16777619) & 0x7FFFFFFF;
    }
    return h % len;
  }

  /// 卡內容寬估算（同刀A 標題條邏輯：字數×字級＋padding，上限 maxW）
  /// [刀三] 字級 13→14pt 同步（標題渲染已是 14）。
  double _cardContentWidth(Map<String, String> d, double maxW) {
    final t = dreamHeadline(d['conclusion'] ?? '');
    return (t.length * kWallMinFont + 48).clamp(150.0, maxW);
  }

  /// [2026-12-08 五環節版位落地·刀一] 鐘擺簡訊條（窄條走馬欄）：
  /// 一條紅色系窄行，每條訊息一行式「●色點＋label＋白話日期」。
  ///
  ///   ┌────────────────────────────────────────┐
  ///   │ ● 急迫感 11/30  ● 恐懼與焦慮 11/28  …  │  高 32 定高（卡群下窄條）
  ///   └────────────────────────────────────────┘
  ///
  /// - 色點：6px 圓點（accentRed）＋間距 6 → label（14pt 白）＋
  ///   白話日期（14pt 白38 小字）——[刀三] 牆字級恆定鎖 ≥14。
  /// - 決定性：同 seedKey 下顯示條目順序＝傳入序（panel 已新→舊），
  ///   條目選取在 panel/引擎層都走 seed 派生（同牆重畫一致）。
  /// - 點擊＝onPendulumTap 詳情（比照夢境/反思卡）。
  /// - fail-open：pendulums 空 → 呼叫端已擋（本方法不處理空表——
  ///   「無資料整條不出」鐵則在呼叫端實現，勿出空壳）。
  Widget _pendulumTicker({required BridgeDSColors colors}) {
    final items = <Widget>[];
    for (var i = 0; i < pendulums.length && i < 4; i++) {
      final p = pendulums[i];
      final label = p['label'] ?? '';
      final dateShort = pendulumDateShort(p['createdAtMs'] ?? '');
      if (label.isEmpty) continue;
      items.add(Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: colors.accentRed,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: kWallMinFont,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  color: Colors.white)),
          if (dateShort.isNotEmpty) ...[
            const SizedBox(width: 6),
            Text(dateShort,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: kWallMinFont, color: Colors.white38)),
          ],
        ],
      ));
    }
    if (items.isEmpty) return const SizedBox.shrink();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onPendulumTap == null ? null : () => onPendulumTap!(pendulums),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: DecoratedBox(
          decoration: BoxDecoration(
              color: colors.surfaceElevated,
              border: Border.all(
                  color: colors.accentRed.withValues(alpha: 0.45))),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0) const SizedBox(width: 12),
                  items[i],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// [2026-12-08 五環節版位落地·刀2] 心流驚喜卡寬估算（同
  /// _cardContentWidth 邏輯：引文頭條字數×字級＋padding，上限 maxW）。
  double _flowContentWidth(Map<String, String> d, [double maxW = 300.0]) {
    final t = flowHeadline(d['content'] ?? '');
    return (t.length * kWallMinFont + 56).clamp(160.0, maxW);
  }

  /// [2026-12-08 五環節版位落地·刀2] 心流驚喜位磚本體（_flowTile）：
  /// 破格引文卡——「每期 1 格冷檔近鄰的意外呼應」。破格樣式＝四角
  /// radius 不對稱（16/2/16/2：左上右下圓、右上左下幾乎直角＝手工
  /// 貼報感）；破格引子標題「咦？其實⋯⋯」（驚訝式破題，Blue
  /// 「像人一樣驚訝」的精神）；語系＝紫（accentPurple，與夢境黃/反思
  /// 藍/鐘擺紅互補）。內容＝冷檔記憶引文（flowHeadline 第一句）＋
  /// 白話日期（M/d，createdAtLabel 引擎直供；缺→pendulumDateShort
  /// 前備）。點擊＝onFlowTap 詳情（比照鐘擺/夢境卡 Dialog 模式）。
  ///
  /// 決定性：無任何隨機源（素材/位置全由 seed 派生）——同面同 seed
  /// 重畫恆一致。fail-open：呼叫端已擋 null（本方法不處理無資料）。
  Widget _flowTile({
    required Map<String, String> d,
    required double maxW,
    required BridgeDSColors colors,
  }) {
    final headline = flowHeadline(d['content'] ?? '');
    // 日期＝引擎 createdAtLabel 優先（M/d 白話）；缺→createdAtMs 前備
    var dateShort = d['createdAtLabel'] ?? '';
    if (dateShort.isEmpty) dateShort = pendulumDateShort(d['createdAtMs'] ?? '');
    final speaker = d['speakerName'] ?? '';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onFlowTap == null ? null : () => onFlowTap!(flowCard),
      child: SizedBox(
        width: maxW,
        child: ClipRRect(
          // 破格四角：左上 16 右上 2 右下 16 左下 2（對角呼應＝不對稱破格）
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(2),
            bottomRight: Radius.circular(16),
            bottomLeft: Radius.circular(2),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
                color: colors.surfaceElevated,
                border: Border.all(
                    color: colors.accentPurple.withValues(alpha: 0.55),
                    width: 1.2)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 破格引子標題（[刀三] 14pt 恆定鎖；紫語系）
                  Text('咦？其實⋯⋯',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: kWallMinFont,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.4,
                          color: colors.accentPurple)),
                  const SizedBox(height: 6),
                  // 引文本體＝冷檔記憶第一句（內容為王）
                  Text(headline,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: kWallMinFont,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: Colors.white)),
                  if (dateShort.isNotEmpty || speaker.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text(
                      [
                        if (speaker.isNotEmpty) speaker,
                        if (dateShort.isNotEmpty) dateShort,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: kWallMinFont, color: Colors.white38),
                    ),
                  ],
                ],
              
             )
              )
            ),
          ),
        ),
      ),
    );
  }

  /// [2026-12-08 五環節版位落地·刀5] 橋專訪寬估算（問句長字數×大字級＋
  /// padding，上限 maxW；對照小欄寬度預留 60）。
  double _bridgeContentWidth(Map<String, String> d, [double maxW = 340.0]) {
    final q = d['question'] ?? '';
    return (q.length * 18.0 + 76).clamp(200.0, maxW);
  }

  /// [2026-12-08 五環節版位落地·刀5] 橋專訪磚本體（_bridgeTile）：
  /// 大字引文卡——「一句人話問句＋一句最佳金句答＋對照小欄」。
  ///
  ///   ┌──────────────────────────┐
  ///   │ 橋專訪                 Q │  欄頭 tag（14 w600 藍綠）＋問句大字
  ///   │ 這陣子最想弄明白什麼？   │  （18 w700 白＝引文主體·每面僅此一張）
  ///   │ ──────                  │
  ///   │ 「先把證據釘住再說。」   │  金句答（16 w500 白，引號包）
  ///   │ 對話「幫我看現在的畫面」 · 12/4 · 34 輪 │  對照小欄（14 白38）
  ///   └──────────────────────────┘
  ///
  /// - 字級：問句 18pt（textHeading 級語意）、答句 16pt（card.heroTitle
  ///   級語意）、小欄 14pt＝kWallMinFont 恆定鎖；禁 FittedBox（裝不下
  ///   走 maxLines＋ellipsis，字不縮小——刀三鐵則）。
  /// - 語系＝accentNavy 藍（與夢境黃/反思藍/鐘擺紅/心流紫互補可辨）。
  /// - 決定性：素材由 slot 派生（_cardIndexFor），磚內零隨機源。
  /// - 點擊＝onInterviewTap 詳情（比照鐘擺/夢境卡 Dialog 模式）。
  /// - fail-open：interviews 空＝呼叫端已擋（本方法不處理無資料）。
  Widget _bridgeTile({
    required Map<String, String> d,
    required double maxW,
    required BridgeDSColors colors,
    List<Map<String, String>>? tapList,
  }) {
    final question = d['question'] ?? '';
    final answer = d['answer'] ?? '';
    final title = d['title'] ?? '';
    final dateShort = dreamDateShort(d['createdAt'] ?? '');
    final rounds = d['rounds'] ?? '';
    // [刀1 收尾] 詳情清單＝清洗後的專訪清單（髒卡不進詳情 Dialog）
    final list = tapList ?? interviews;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onInterviewTap == null ? null : () => onInterviewTap!(list),
      child: SizedBox(
        width: maxW,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: DecoratedBox(
            decoration: BoxDecoration(
                color: colors.surfaceElevated,
                border: Border.all(
                    color: colors.accentNavy.withValues(alpha: 0.55),
                    width: 1.2)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      // [Blue 12-29 令·刀二配套] Flexible+ellipsis：超窄心腦欄
                      // （700 寬窗 × 12% ≈ 79px，扣內距後 ≈ 22px）下「橋專訪」
                      // 3 字硬塞會把 Row 撐爆 39px——裁字不爆條。
                      Flexible(
                        child: Text('橋專訪',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: kWallMinFont,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 1.4,
                                color: colors.accentNavy)),
                      ),
                      const SizedBox(width: 6),
                      Text('Q',
                          style: TextStyle(
                              fontSize: kWallMinFont,
                              fontWeight: FontWeight.w700,
                              color: colors.accentNavy
                                  .withValues(alpha: 0.8))),
                    ],
                  ),
                  const SizedBox(height: 7),
                  // 問句大字＝引文主體（textHeading 級 18pt；每面僅此一張）
                  Text(question,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 18.0,
                          height: 1.3,
                          fontWeight: FontWeight.w700,
                          color: Colors.white)),
                  if (answer.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    // 分隔短線（引文卡的問答分界，accentNavy 38% 淡）
                    Container(width: 34, height: 2, color: colors.accentNavy.withValues(alpha: 0.38)),
                    const SizedBox(height: 6),
                    // 金句答（card.heroTitle 級 16pt；引號包＝引文語感）
                    Text('「$answer」',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 16.0,
                            height: 1.3,
                            fontWeight: FontWeight.w500,
                            color: Colors.white)),
                  ],
                  // 對照小欄：對話標題·日期·輪數（14pt 恆定鎖）
                  if (title.isNotEmpty || dateShort.isNotEmpty || rounds.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      [
                        if (title.isNotEmpty) '對話「$title」',
                        if (dateShort.isNotEmpty) dateShort,
                        if (rounds.isNotEmpty) '$rounds 輪',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: kWallMinFont, color: Colors.white38),
                    ),
                  ],
                ],
              
             )
              )
            ),
          ),
        ),
      ),
    );
  }

  /// [雜誌化·刀乙/丙] 專欄卡本體：卡頭分類標籤（Tier 樣式小字）＋標題
  /// （=夢境/反思內容萃取第一句，Blue 內容為王令）＋日期小字。
  /// 內容直接來自 LifeTreeStore（不經 vault 檔案路徑）＝白名單內（比照
  /// now_content 手機版夢磚先例，dreamHeadline 萃取共用同源）。
  Widget _sectionCard({
    required String tag,
    required Color accent,
    required Map<String, String> d,
    required double maxW,
    required BridgeDSColors colors,
  }) {
    final headline = dreamHeadline(d['conclusion'] ?? '');
    final dateShort = dreamDateShort(d['createdAt'] ?? '');
    final isDream = tag == '夢境欄';
    final VoidCallback? onTap = isDream
        ? (onDreamTap == null ? null : () => onDreamTap!(dreams))
        : (onReflectionTap == null ? null : () => onReflectionTap!(reflections));
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: maxW,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: DecoratedBox(
            decoration: BoxDecoration(
                color: colors.surfaceElevated,
                border: Border.all(color: colors.borderSubtle)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 卡頭分類標籤（[刀三] 10→14pt 恆定鎖——牆磚最小字也 ≥14）
                  Text(tag,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: kWallMinFont,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.2,
                          color: accent)),
                  const SizedBox(height: 6),
                  // 標題=內容萃取第一句（內容為王）。[刀三] 13→14pt。
                  Text(headline,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: kWallMinFont,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: Colors.white)),
                  if (dateShort.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    // 日期降小字（Blue 令）。[刀三] 9→14pt（恆定鎖）。
                    Text(dateShort,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: kWallMinFont, color: Colors.white38)),
                  ],
                ],
              
             )
              )
            ),
          ),
        ),
      ),
    );
  }

  Widget _topRightFill({
    required double restW,
    required double height,
    required _Cursor cursor,
    required Map<String, String> textCache,
    required Map<String, Uint8List> imageCache,
    required BridgeDSColors colors,
    required ValueChanged<String>? onImageTap,
    required ValueChanged<String>? onTextTap,
  }) {
    // height＝頂排高（＝時鐘邊長）：右欄縫隙圖磚邊長上限（方形縫→方圖，
    // 不超過時鐘磚＝視覺齊）
    final rows = <Widget>[];
    var stackW = 0.0; // 條欄寬＝最寬一條（不是各條寬總和——條是垂直堆疊）
    while (cursor.hasText() &&
        rows.length < NowWallRules.instance.maxTitleBarsPerStack) {
      final n = 1 +
          cursor.rngPick(NowWallRules.instance.textFilesPerBarMax - 1);
      final group = cursor.takeTexts(n);
      if (group.isEmpty) break;
      // 內容寬＝條內最長標題字數×字級（[刀三] 標題 14pt 全寬近似）＋水平
      // padding 20＋時間小字預留 50；下限 120（太窄不可讀）、上限 restW
      var best = 0;
      for (final f in group) {
        final t = plainFileTitle(textCache[f['path'] as String? ?? ''],
            (f['path'] as String? ?? '').split('/').last);
        if (t.length > best) best = t.length;
      }
      final w = (best * kWallMinFont + 20 + 50).clamp(120.0, restW);
      if (w > stackW) stackW = w;
      rows.add(SizedBox(width: w, child: _titleBar(group, textCache, onTextTap, colors)));
    }
    if (rows.isEmpty) {
      // 沒文字可排：縫隙全給圖（方形縫→圖）
      if (cursor.hasImage() && restW >= 150) {
        return _gapSquare(cursor, imageCache, onImageTap);
      }
      return const SizedBox.shrink();
    }
    // 條欄：Align 寬鬆化（把 tight maxW 鬆成 loose——內容寬 SizedBox 才有
    // 效；不鬆的話緊約束會強制條回到全寬）；Column start＋Expanded 毝條＝
    // 各用各內容寬＋等高均分父高（同舊 spaceEvenly 感）
    final Widget stack = SizedBox(
      width: stackW,
      child: ClipRect(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final r in rows)
              Expanded(child: Align(alignment: Alignment.centerLeft, widthFactor: 1.0, child: r)),
          ],
        ),
      ),
    );
    final rem = restW - stackW;
    if (rem >= 150 && cursor.hasImage()) {
      // 右側縫隙塞小圖磚（方形縫→圖，規則5）——方形邊長≤min(rem-gap, height)
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          stack,
          SizedBox(width: 8),
          Expanded(
            child: _gapSquare(cursor, imageCache, onImageTap,
                maxSide: height),
          ),
        ],
      );
    }
    // 縫隙不夠塞圖（或沒圖）→ 只鋪條欄（寬=最寬條，右側自然留白）
    return Align(
      alignment: Alignment.centerLeft,
      widthFactor: 1.0,
      child: stack,
    );
  }

  /// 縫隙正方圖磚：方形縫→圖磚（aspect 1:1 cover），邊長≤maxSide，置中
  Widget _gapSquare(_Cursor cursor, Map<String, Uint8List> imageCache,
      ValueChanged<String>? onTap, {double maxSide = double.infinity}) {
    final f = cursor.takeImage();
    if (f == null) return const SizedBox.shrink();
    final p = f['path'] as String? ?? '';
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxSide,
          maxHeight: maxSide,
        ),
        child: AspectRatio(
          aspectRatio: 1.0,
          child: _SquareImage(
              bytes: imageCache[p],
              name: wallImageTitle(
                  p.split('/').last, visionCache[p], wallImageModified(f)),
              onTap: () => onTap?.call(p)),
        ),
      ),
    );
  }

  /// BSP 泡泡細胞遞迴：淺層大細胞給圖（大圖=單一細胞不再切），
  /// 其余切到文字扁葉。切線長邊優先、比例隨機（決定性種子）。
  Widget _bubbleRegion({
    required BridgeDSColors colors,
    required int depth,
    required double W,
    required double H,
    required double gap,
    required _Cursor cursor,
    required Map<String, Uint8List> imageCache,
    required Map<String, String> textCache,
    required int Function([int]) rng,
    required ValueChanged<String>? onImageTap,
    required ValueChanged<String>? onTextTap,
  }) {
    // 2) 停刀條件：夠深／細胞太小／沒素材 → 文字葉（空則收合）
    //    [12-07 四輪令·刀B] 尺寸錨定：目標細胞尺寸＝預設窗（1280→牆寬約
    //    700px、H≈380-520）時 BSP 葉細胞的實測尺寸——圖細胞邊長約
    //    ≤340、文字細胞寬 ≤300 高 ≤160（量基準版面所得常數）。
    //    達標（大於上限）就繼續切＝視窗變大遞迴多一層→細胞變多不變肥；
    //    低於最小（W<170 && H<120 原停刀線）＝已到可讀下限，停。
    final imgMax = 480.0, txtWMax = 300.0, txtHMax = 160.0;
    // imgMax＝340×√2（面積對半切的最近常數解：細胞大於 340 邊長的 √2 倍
    // 才再切一刀——切完面積減半、邊長×0.71，落回 340 附近。誤差一圈
    // ≤√2，遠優於舊版「窗寬×1.5→細胞寬×1.5」）。
    final isImgCell = cursor.hasImage() &&
        W > 185 && H > 125 && rng() % 100 < (depth == 0
            ? 0
            : (depth == 1 ? 78 : (depth == 2 ? 55 : 30)));
    if (isImgCell && (W > imgMax || H > imgMax)) {
      // 圖細胞會被放太大 → 先切再讓子層領圖（恆定磚核心）。
      // （fall through 到 3) 切分，imgChance 消耗掉的那次 rng 照算。）
    } else if (isImgCell) {
      final f = cursor.takeImage();
      if (f != null) {
        final p = f['path'] as String? ?? '';
        return _BigImage(
            bytes: imageCache[p],
            name: wallImageTitle(
                p.split('/').last, visionCache[p], wallImageModified(f)),
            onTap: () => onImageTap?.call(p));
      }
    }
    final small = W < 170 && H < 120;
    if (depth >= 7 ||
        small ||
        (W < txtWMax && H < txtHMax) ||
        (!cursor.hasImage() && !cursor.hasText())) {
      return _titleStack(cursor, textCache, onTextTap, colors);
    }
    // 3) 切分：長邊優先下刀（75%），比例 34~66 隨機
    //    [12-07 四輪令·刀B 安全欄] 該軸扣縫後須能給兩子各 ≥60 最小可讀寬
    //    ——否則換軸切；兩軸都切不動 → 文字葉。根治「短邊連切→子細胞
    //    尺寸為負→clamp(0,負) 炸」（depth 放深到 7 後的必然病）。
    final canCutW = W - gap > 120;
    final canCutH = H - gap > 120;
    if (!canCutW && !canCutH) {
      return _titleStack(cursor, textCache, onTextTap, colors);
    }
    final cutAlongLong = rng() % 100 < 75;
    var vertical = W >= H ? cutAlongLong : !cutAlongLong;
    if (vertical && !canCutW) vertical = false;
    if (!vertical && !canCutH) vertical = true;
    final f1 = 34 + rng() % 33; // 34~66
    final f2 = 100 - f1;
    final child1 = vertical
        ? _bubbleRegion(
            depth: depth + 1, W: W * f1 / 100 - gap, H: H, gap: gap,
            cursor: cursor, imageCache: imageCache, textCache: textCache,
            rng: rng, colors: colors, onImageTap: onImageTap, onTextTap: onTextTap)
        : _bubbleRegion(
            depth: depth + 1, W: W, H: H * f1 / 100 - gap, gap: gap,
            cursor: cursor, imageCache: imageCache, textCache: textCache,
            rng: rng, colors: colors, onImageTap: onImageTap, onTextTap: onTextTap);
    final child2 = vertical
        ? _bubbleRegion(
            depth: depth + 1, W: W * f2 / 100 - gap, H: H, gap: gap,
            cursor: cursor, imageCache: imageCache, textCache: textCache,
            rng: rng, colors: colors, onImageTap: onImageTap, onTextTap: onTextTap)
        : _bubbleRegion(
            depth: depth + 1, W: W, H: H * f2 / 100 - gap, gap: gap,
            cursor: cursor, imageCache: imageCache, textCache: textCache,
            rng: rng, colors: colors, onImageTap: onImageTap, onTextTap: onTextTap);
    // [12-02 泡泡欄紅字0.189px修] 整數 flex 切分有分數尾差→
    // 改精確小數尺寸（第一段＝比例×總長−半縫，第二段＝剩餘全部，
    // 總和恆等於母尺寸＝結構性零溢出），ClipRect 雙保險。
    if (vertical) {
      final w1 = (W * f1 / 100 - gap / 2).clamp(0.0, W - gap);
      return ClipRect(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: w1, child: child1),
        SizedBox(width: gap),
        Expanded(child: child2),
      ]));
    }
    final h1 = (H * f1 / 100 - gap / 2).clamp(0.0, H - gap);
    return ClipRect(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(height: h1, child: child1),
      SizedBox(height: gap),
      Expanded(child: child2),
    ]));
  }

  /// [2026-12-08 Blue 報紙令·刀一] 報紙 BSP 分形排版遞迴——對照 _bubbleRegion
  /// 結構改，但靈魂不同：**無單幅大圖**（頂層 depth0 恆為切分、圖機率 0），
  /// 切分比恆 0.618（黃金比）＋種子抖動 ±4%、切向隨深度交替（偶=縱切左右、
  /// 奇=橫切上下）——面積每刀 ×φ 遞減＝大中小階自然湧現：
  ///
  ///   ┌─────────┬───────┐  depth0 縱切 0.618/0.382
  ///   │  大圖    │ 文章  │  左＝大細胞（再切出超大圖+中圖）
  ///   │（depth2 ├───────┤  右＝小細胞（橫切→文章磚+小圖）
  ///   │  40%）  │ 小圖  │  尾細胞全落 _articleTile／_titleStack
  ///   └─────────┴───────┘
  ///
  /// 規則對帳（報紙令 8 條）：
  ///   1 r=0.618 固定＋抖動 ±4%（rng 派生，同 seed 同版面）
  ///   2 切向交替：depth 偶=縱、奇=橫（消機械感）
  ///   3 續切：圖細胞較長邊>380 或文字細胞寬>300/高>170 → 續切（上限 depth7）
  ///   4 圖機率隨深度：d0=0 d1=55% d2=40% d3+=25%；文字恆可入任何深度
  ///   5 同刀兩側都拿圖→一側強制轉文字（0.618/0.382 面積比自動 ≥2× 尺寸差）
  ///   6 fail-open：圖位沒圖→文字補；都沒→收合零殘影
  ///   7 決定性：一切隨機走 rng()/cursor（照 _bubbleRegion 模式）
  ///   8 葉子渲染 reuse 現成磚（圖=_SquareImage、文字=_articleTile）
  ///   9 [第0刀] 圖機率＝imageAreaRatio 反推（0.50 基準=原 55/40/25 曲線）
  ///   10 [刀四] 取材順池序（新→舊）＋±2 位決定性微移（不打亂時間軸）
  /// [2026-12-08 五環節版位落地·第0刀] paper 圖機率＝imageAreaRatio 面積
  /// 反推：基準 0.50 映射原拍板曲線 d1=55/d2=40/d3+=25（行為零漂移），
  /// 比例線性縮放後 clamp 0~90。d0 恆 0（無單幅大圖軍令不破）。
  static int _paperImageChance(int depth) {
    if (depth == 0) return 0;
    final ratio = NowWallRules.instance.imageAreaRatio;
    final scale = ratio / 0.50; // 0.40→0.8x | 0.50→1.0x | 0.80→1.6x
    final base = depth == 1 ? 55 : (depth == 2 ? 40 : 25);
    return (base * scale).round().clamp(0, 90);
  }

  Widget _paperRegion({
    required BridgeDSColors colors,
    required int depth,
    required double W,
    required double H,
    required double gap,
    required _Cursor cursor,
    required Map<String, Uint8List> imageCache,
    required Map<String, String> textCache,
    required int Function([int]) rng,
    required ValueChanged<String>? onImageTap,
    required ValueChanged<String>? onTextTap,
  }) {
    // ── 7) 素材雙斷：都沒→收合零殘影（fail-open 兜底）──
    if (!cursor.hasImage() && !cursor.hasText()) {
      return const SizedBox.shrink();
    }

    // ── 圖磚判定（規則4：深度機率；規則3：尺寸錨定續切）──
    // [2026-12-08 五環節版位落地·第0刀] 圖機率表不再硬編碼 55/40/25，
    // 改由規則盤 imageAreaRatio（0.40~0.80，預設 0.50）面積反推：
    //   基準＝0.50 → d1=55 d2=40 d3+=25（原拍板曲線，行為零漂移）
    //   比例↑ → 各深度機率等比放大（clamp 0~90：d0 恆 0＝無單幅大圖軍令不破）
    //   比例↓ → 等比縮小（0.40 → d1=44 d2=32 d3=20）
    // 面積正回饋：機率高→圖葉多→圖面積大，方向與參數一致。
    final imgChance = _paperImageChance(depth);
    // 圖細胞續切線（規則3）：較長邊>380 → 先切再讓子層領圖（恆定磚核心）
    const imgLongMax = 380.0;
    final longSide = math.max(W, H);
    final wantImage = cursor.hasImage() && rng() % 100 < imgChance;
    // [12-08 扁長刀·Blue 令「圖要接近原始比例」] 圖葉細胞長寬比 ≤2.3：
    // 過扁細胞（如 380×100 扁條）硬放圖=BoxFit.cover 絞碎原圖（Blue 抓包
    // 壓扁植物照）。超標→本細胞不落地圖，續切（可行性軸自動偏向切長邊）
    // 直到子細胞方正或材料下限；圖留游標給後續方正細胞（決定性不破）。
    final shortSide = math.max(math.min(W, H), 1.0);
    final leafRatioOk = longSide / shortSide <= 2.3;
    final isImgLeaf =
        wantImage && longSide <= imgLongMax && depth >= 2 && leafRatioOk;
    if (isImgLeaf) {
      final f = cursor.takeImage();
      if (f != null) {
        final p = f['path'] as String? ?? '';
        return _SquareImage(
            bytes: imageCache[p],
            name: wallImageTitle(
                p.split('/').last, visionCache[p], wallImageModified(f)),
            onTap: () => onImageTap?.call(p));
      }
      // 6) 圖位沒圖→fall through 到文字葉
    } else if (wantImage && longSide > imgLongMax && depth < 7) {
      // 圖細胞會被放太大 → 先切再讓子層領圖（恆定磚核心，照 _bubbleRegion）
    }

    // ── 文字葉停刀（規則3）：文字細胞寬≤300 且高≤170 → 文章磚收尾 ──
    const txtWMax = 300.0, txtHMax = 170.0;
    final noMaterial = !cursor.hasImage() && !cursor.hasText();
    final cutExhausted = depth >= 7;
    final tooSmall = W < 120 && H < 90; // 可讀下限（小於＝切了也沒人讀得到）
    final txtSmall = W <= txtWMax && H <= txtHMax;
    if (cutExhausted || tooSmall || txtSmall || noMaterial) {
      // 文字葉＝_articleTile（刀三報紙單篇磚）；沒文字→收合
      final f = cursor.hasText() ? cursor.takeTexts(1) : const <Map<String, dynamic>>[];
      if (f.isEmpty) return const SizedBox.shrink();
      return _articleTile(
          f: f.first, textCache: textCache, onTap: onTextTap, colors: colors);
    }

    // ── 2) 切向交替：depth 偶＝縱切（左右）、奇＝橫切（上下）──
    final vertical = depth % 2 == 0;
    // 刀軸可行性（照 _bubbleRegion 安全欄）：扣縫後兩子各 ≥60 最小可讀
    final canCutV = W - gap > 120;
    final canCutH = H - gap > 120;
    final cutV = vertical ? canCutV : (canCutH ? false : canCutV);
    final cutH = !cutV && canCutH;
    if (!cutV && !cutH) {
      // 兩軸都切不動 → 文字葉
      final f = cursor.hasText() ? cursor.takeTexts(1) : const <Map<String, dynamic>>[];
      if (f.isEmpty) return const SizedBox.shrink();
      return _articleTile(
          f: f.first, textCache: textCache, onTap: onTextTap, colors: colors);
    }

    // ── 1) 切分比：0.618 固定＋種子抖動 ±4%（0.578~0.658）──
    final r = 0.618 + (rng() % 9 - 4) / 100.0; // 0.578..0.658
    final f1 = r;
    final f2 = 1.0 - r;
    final verticalCut = cutV;

    // ── 5) 同刀兩側都拿圖 → 一側強制轉文字（尺寸差≥2× 鐵則）──
    // 報紙節奏鐵則：同一刀的兩個子細胞不得都落圖葉（兩圖並排尺寸近似＝
    // 機械感來源）。0.618/0.382 切分下面積比恆 1/φ vs 1/φ²（≥2.6×），
    // 「大中小漸進」靠兩側不同型別自然湧現——兩側都想拿圖時，右側（小側）
    // 強制走文字：_NoImageCursor 讓該子樹第一層 hasImage()=false，
    // 落文字葉（_articleTile）。子孫層恢復正常（包一層即解）。
    final leftW = verticalCut ? W * f1 : W;
    final leftH = verticalCut ? H : H * f1;
    final rightW = verticalCut ? W * f2 : W;
    final rightH = verticalCut ? H : H * f2;
    // 兩側都將落 _SquareImage 葉（尺寸達標＋還有圖）→ 觸發強制
    final bothWantImage = cursor.hasImage() && depth >= 2 &&
        math.max(leftW, leftH) <= 380 &&
        math.max(rightW, rightH) <= 380;
    final rightDenyImage = bothWantImage;

    Widget buildChild(double w, double h, {required bool denyImage}) {
      return _paperRegion(
          depth: depth + 1, W: w, H: h, gap: gap,
          cursor: _NoImageCursor(cursor, denyImage),
          imageCache: imageCache, textCache: textCache,
          rng: rng, colors: colors, onImageTap: onImageTap, onTextTap: onTextTap);
    }

    final child1 = buildChild(leftW - (verticalCut ? gap / 2 : 0),
        leftH - (verticalCut ? 0 : gap / 2),
        denyImage: false);
    final child2 = buildChild(rightW, rightH, denyImage: rightDenyImage);

    // [12-02 泡泡欄紅字0.189px修 同款] 精確小數尺寸：第一段＝比例×總長−半縫、
    // 第二段＝剩餘全部（總和恆等於母尺寸＝結構性零溢出），ClipRect 雙保險。
    if (verticalCut) {
      final w1 = (W * f1 - gap / 2).clamp(0.0, W - gap);
      return ClipRect(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: w1, child: child1),
        SizedBox(width: gap),
        Expanded(child: child2),
      ]));
    }
    final h1 = (H * f1 - gap / 2).clamp(0.0, H - gap);
    return ClipRect(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(height: h1, child: child1),
      SizedBox(height: gap),
      Expanded(child: child2),
    ]));
  }

  /// [2026-12-08 Blue 報紙令·刀三] 報紙單篇磚——「單一文章有標題跟裡面的
  /// 一些字，像真的報紙」：
  ///
  ///   ┌────────────────────┐
  ///   │ 標題（13 w700，1行）│
  ///   │ 摘錄正文 N 行 11.5  │  N=(高-標題-日期)/行高20
  ///   │ （11.5 灰白、軟換行）│  clamp 1..6、ellipsis 收尾
  ///   │            12/7 午 │  右下日期小字（白話日期）
  ///   └────────────────────┘
  ///
  /// - 正文=fullText 去Frontmatter/#標記後首段前 160 字
  /// - 裝不下一行正文→退化 _titleBar 式純標題（既有邏輯借形）
  /// - 點擊=onTextTap(path) 現成；樣式 surfaceElevated/borderSubtle（禁新色）
  Widget _articleTile({
    required Map<String, dynamic> f,
    required Map<String, String> textCache,
    required ValueChanged<String>? onTap,
    required BridgeDSColors colors,
  }) {
    final path = f['path'] as String? ?? '';
    final fullText = textCache[path];
    final fileName = path.split('/').last;
    // [2026-12-08 Blue 令] .json 已從 kWallTextExts 除名不入牆，原「帳單人話刀」
    // 萃取分支隨之退役（不留死碼）。標題走 plainFileTitle 原路徑。
    final title = plainFileTitle(fullText, fileName);
    // 日期小字：白話日期（與 wallImageTitle ②同款「M/D 時段」標籤，來源=modified/ts）
    final dateShort = _colloquialWallDate(wallImageModified(f));
    // 正文摘錄：strip frontmatter/#標記 → 首段 → 前 160 字
    final excerpt = _articleExcerpt(fullText);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap?.call(path),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: DecoratedBox(
          decoration: BoxDecoration(
              color: colors.surfaceElevated,
              border: Border.all(color: colors.borderSubtle)),
          child: LayoutBuilder(builder: (context, c) {
            // 容量硬算（[刀三] 14pt 版）：標題 1 行（14 w700 ≈行高18）＋日期行
            // （14pt ≈行高18）＋垂直 padding 14 → 正文 N 行（行高 20 向下
            // 取整 clamp 1..6）。裝不下一行正文→退化純標題（ellipsis 收尾）。
            const titleH = 18.0, dateH = 18.0, padV = 14.0, lineH = 20.0;
            final bodyH = c.maxHeight - titleH - dateH - padV;
            final n = (bodyH / lineH).floor().clamp(0, 6);
            if (n < 1 || excerpt.isEmpty) {
              // [刀三 字級鎖] 退化＝純標題一行：14pt 恆定＋ellipsis 收尾
              // （FittedBox scaleDown 已除名——字不縮小，裝不下就截斷）。
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Center(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: kWallMinFont,
                        fontWeight: FontWeight.w600,
                        color: Colors.white),
                  ),
                ),
              );
            }
            return Padding(
              padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: kWallMinFont,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          color: Colors.white)),
                  const SizedBox(height: 4),
                  Expanded(
                    child: Text(
                      excerpt,
                      maxLines: n,
                      overflow: TextOverflow.ellipsis,
                      // 軟換行：文字自己折（不硬切字元）。[刀三] 11.5→14pt 恆定。
                      style: const TextStyle(
                          fontSize: kWallMinFont,
                          height: 1.35,
                          color: Colors.white70),
                    ),
                  ),
                  if (dateShort.isNotEmpty)
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text(dateShort,
                          maxLines: 1,
                          // [刀三] 日期小字 9→14pt（恆定鎖：最小字也 ≥kWallMinFont）
                          style: const TextStyle(
                              fontSize: kWallMinFont, color: Colors.white38)),
                    ),
                ],
              ),
            );
          }),
        ),
      ),
    );
  }

  /// [刀三輔助] fullText → 報紙摘錄：剝 frontmatter、剝 markdown # 標記行、
  /// 取首個非空段落，前 160 字。null/空 → ''（磚退化純標題）。
  /// 純函數零 IO（同 plainFileTitle 精神——textCache 已在欄位）。
  String _articleExcerpt(String? fullText) {
    if (fullText == null) return '';
    var lines = fullText.split('\n');
    // 剝 frontmatter（--- ... ---）
    if (lines.isNotEmpty && lines.first.trim() == '---') {
      for (var i = 1; i < lines.length; i++) {
        if (lines[i].trim() == '---') {
          lines = lines.sublist(i + 1);
          break;
        }
      }
    }
    // 首個非空、非 # 標記、非表格/清單符號開頭的段落
    for (final raw in lines) {
      final l = raw.trim();
      if (l.isEmpty) continue;
      if (l.startsWith('#')) continue; // markdown 標題行（標題另有 plainFileTitle）
      // [2026-12-08] HTML 標籤殘骸攔除（<!DOCTYPE/<html/<meta 純標籤行不上磚）
      if (l.startsWith('<!') || l.startsWith('<?')) continue;
      if (RegExp(r'^<[a-zA-Z][^>]*>?$').hasMatch(l)) continue;
      if (RegExp(r'^[-*+>|]').hasMatch(l)) continue; // 清單/引用/表格殘骸
      // 行內 markdown 粗斜體標記剝除
      var t = l
          .replaceAll(RegExp(r'\*\*(.+?)\*\*'), r'$1')
          .replaceAll(RegExp(r'\*(.+?)\*'), r'$1')
          .replaceAll('`', '');
      t = t.trim();
      if (t.isEmpty) continue;
      return t.length > 160 ? '${t.substring(0, 160)}…' : t;
    }
    return '';
  }

  /// [刀三輔助] 白話日期（wallImageTitle ②同款「M/D 時段」標籤，供磚右下角）。
  /// 純函數；modified 無效 → 空字串（誠實不編日期）。
  String _colloquialWallDate(int? epochMs) {
    if (epochMs == null || epochMs <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs).toLocal();
    final md = '${dt.month}/${dt.day}';
    final h = dt.hour;
    if (h >= 5 && h < 11) return '$md 晨';
    if (h >= 11 && h < 14) return '$md 午';
    if (h >= 14 && h < 17) return '$md 午後';
    if (h >= 17 && h < 21) return '$md 晚';
    return md; // 夜間：只留日期
  }

  /// 標題條堆疊欄：扁、短、1~2 檔併條，等高均分吃滿父高
  Widget _titleStack(_Cursor cursor, Map<String, String> textCache,
      ValueChanged<String>? onTap, BridgeDSColors colors) {
    final bars = <Widget>[];
    while (cursor.hasText() && bars.length < NowWallRules.instance.maxTitleBarsPerStack) {
      final n = 1 + cursor.rngPick(NowWallRules.instance.textFilesPerBarMax - 1);
      final group = cursor.takeTexts(n);
      if (group.isEmpty) break;
      // spaceEvenly 自帶分佈間距——不再塞固定 gap（小細胞內 gap 之和可能超父高=溢出根因）
      bars.add(Expanded(child: _titleBar(group, textCache, onTap, colors)));
    }
    if (bars.isEmpty) return const SizedBox.shrink();
    // ClipRect：sub-pixel 尾差不顯示黃黑警示條（規則3精神）
    return ClipRect(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: bars));
  }

  /// 扁標題磚：1~2 檔標題×1行＋時間小字；高度由父決定（扁短、內容置中）
  Widget _titleBar(List<Map<String, dynamic>> group,
      Map<String, String> textCache, ValueChanged<String>? onTap,
      BridgeDSColors colors) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: DecoratedBox(
        decoration: BoxDecoration(
            color: colors.surfaceElevated,
            border: Border.all(color: colors.borderSubtle)),
        child: GestureDetector(
          onTap: () => onTap?.call(group.first['path'] as String? ?? ''),
          // 容量硬算（[刀三] 14pt 版）：扁條高度決定的條數
          // （標題14+時間14+距3≈34px/條），裝不下就少顯示幾檔——
          // 結構性零警示條（同六規則③精神）。
          child: LayoutBuilder(builder: (context, c) {
            const per = 34.0;
            final cap =
                ((c.maxHeight - 12) / per).floor().clamp(0, group.length);
            if (cap == 0) {
              // [刀三] 連一條都不夠→只画檔名一行：14pt 恆定＋ellipsis
              // （FittedBox scaleDown 已除名——字不縮小，裝不下就截斷）。
              final f0 = group.first;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                child: Text(
                  plainFileTitle(textCache[f0['path'] as String? ?? ''],
                      (f0['path'] as String? ?? '').split('/').last),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: kWallMinFont,
                      fontWeight: FontWeight.w600,
                      color: Colors.white),
                ),
              );
            }
            final items = group.take(cap);
            // [12-02 Blue 令「尾巴空白太多」] 每檔一行＝標題左＋時間右，
            // Row 橫向鋪滿整條（消除標題右側空白），不再上下兩行堆疊。
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final f in items)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            plainFileTitle(
                                textCache[f['path'] as String? ?? ''],
                                (f['path'] as String? ?? '')
                                    .split('/')
                                    .last),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: kWallMinFont,
                                height: 1.2,
                                fontWeight: FontWeight.w600,
                                color: Colors.white),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _when(f),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          // [刀三] 時間小字 9→14pt（恆定鎖）
                          style: const TextStyle(
                              fontSize: kWallMinFont, color: Colors.white38),
                        ),
                      ],
                    ),
                ],
              ),
            );
          }),
        ),
      ),
    );
  }

  Widget _smallSquare(_Cursor cursor, Map<String, Uint8List> imageCache,
      ValueChanged<String>? onTap) {
    final f = cursor.takeImage();
    if (f == null) return const SizedBox.shrink();
    final p = f['path'] as String? ?? '';
    return Expanded(
        child: _SquareImage(
            bytes: imageCache[p],
            name: wallImageTitle(
                p.split('/').last, visionCache[p], wallImageModified(f)),
            onTap: () => onTap?.call(p)));
  }
}

/// 大圖細胞：cover 裁切盡量大，右下角檔名小字
class _BigImage extends StatelessWidget {
  const _BigImage({required this.bytes, required this.name, this.onTap});
  final Uint8List? bytes;
  final String name;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: DecoratedBox(
          decoration: BoxDecoration(
              color: BridgeDSColors.of(context).surfaceElevated,
              border: Border.all(color: BridgeDSColors.of(context).borderSubtle)),
          child: bytes == null
              ? const Center(
                  child: Icon(Icons.image_outlined,
                      size: 28, color: Colors.white24))
              : Stack(fit: StackFit.expand, children: [
                  Image.memory(bytes!, fit: BoxFit.cover,
                      filterQuality: FilterQuality.medium, gaplessPlayback: true),
                  // [2026-12-08 三級 fallback ③] 空標題＝整條標題列不顯示
                  if (name.isNotEmpty)
                    Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: DecoratedBox(
                      decoration: const BoxDecoration(
                          gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, Color(0xAA000000)])),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(10, 18, 10, 7),
                        child: Text(name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 10.5, color: Colors.white70)),
                      ),
                    ),
                  ),
                ]),
        ),
      ),
    );
  }
}

/// 正方圖磚（小圖）
class _SquareImage extends StatelessWidget {
  const _SquareImage({required this.bytes, required this.name, this.onTap});
  final Uint8List? bytes;
  final String name;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: DecoratedBox(
          decoration: BoxDecoration(
              color: BridgeDSColors.of(context).surfaceElevated,
              border: Border.all(color: BridgeDSColors.of(context).borderSubtle)),
          child: bytes == null
              ? const Center(
                  child: Icon(Icons.image_outlined,
                      size: 22, color: Colors.white24))
              : Image.memory(bytes!, fit: BoxFit.cover,
                  filterQuality: FilterQuality.medium, gaplessPlayback: true),
        ),
      ),
    );
  }
}

/// [2026-12-08 報紙令·刀四 時間軸新→舊順取] ±2 位決定性微移：不吃全池
/// 洗牌（那會打亂「池已按 modified 新→舊排好」的時間軸），改用滑動
/// 視窗 greedy——位置 i 只能放原索引在 [i-2, i+2] 的元素，保證每個
/// 元素淨位移恆 ≤2（時間軸大勢保留：新的仍排前面），又有非機械感抖動。
/// 種子由 build() 的 seedKey 雜湊派生 → 同 seed 同結果（決定性）。
/// seed ≤0 或池 <3 → 恆等置換（純順池序，零微移）。
void _paperNudge(List<Map<String, dynamic>> list, int nudgeSeed) {
  if (list.length < 3 || nudgeSeed <= 0) return;
  final n = list.length;
  final rng = math.Random(nudgeSeed);
  final out = <Map<String, dynamic>>[];
  final window = <int>[]; // 已入窗未放置的原索引（升冪）
  var nextEnter = 0;
  for (var i = 0; i < n; i++) {
    while (nextEnter < n && nextEnter <= i + 2) {
      window.add(nextEnter++);
    }
    // 落後元素強制先放（原索引 ≤ i-2 再拖就超 ±2）：位移 i-o ≤ 2 ✓
    int pick;
    if (window.isNotEmpty && window.first <= i - 2) {
      pick = window.removeAt(0);
    } else if (window.isNotEmpty) {
      pick = window.removeAt(rng.nextInt(window.length));
    } else {
      pick = nextEnter < n ? nextEnter++ : i; // 視窗空（尾段）＝恆等
    }
    out.add(list[pick]);
  }
  list.setAll(0, out);
}

class _Cursor {
  _Cursor({required this.images, required this.texts});
  final List<Map<String, dynamic>> images;
  final List<Map<String, dynamic>> texts;
  int _i = 0, _t = 0;
  int taken = 0;
  void reset() {
    _i = 0;
    _t = 0;
    taken = 0;
  }
  bool hasImage() => _i < images.length;
  bool hasText() => _t < texts.length;
  Map<String, dynamic>? takeImage() => hasImage() ? images[_i++] : null;
  List<Map<String, dynamic>> takeTexts(int n) {
    final out = <Map<String, dynamic>>[];
    while (out.length < n && hasText()) {
      out.add(texts[_t++]);
      taken++;
    }
    return out;
  }

  /// [刀4輔助] 取用回退（頭條 fail-open 時吐回，決定性冪等：同 seed
  /// 重畫取用序一致）。
  void giveBackTexts(int n) {
    _t = (_t - n).clamp(0, texts.length);
    taken = (taken - n).clamp(0, taken);
  }

  /// 決定性隨機數（跟游標狀態走，跨呼叫不重覆）
  int rngPick(int max) {
    var s = _t * 2654435761 + _i * 97531 + 7919;
    s ^= s << 13;
    s ^= s >> 17;
    s ^= s << 5;
    return (s & 0x7FFFFFFF) % (max == 0 ? 1 : max);
  }
}

/// [2026-12-08 報紙令·規則5] 單刀圖禁用游標——包住真游標：本子樹這一層
/// hasImage()=false（圖機率判定直接走文字路），其餘一切（takeTexts/
/// takeImage/rngPick）照真游標（共用素材池、決定性不破）。
/// 用途：同一刀兩側都將落圖葉時，右側強制轉文字。
class _NoImageCursor extends _Cursor {
  _NoImageCursor(this._real, this.deny)
      : super(images: _real.images, texts: _real.texts);
  final _Cursor _real;
  final bool deny;
  @override
  bool hasImage() => deny ? false : _real.hasImage();
  @override
  Map<String, dynamic>? takeImage() =>
      deny ? null : _real.takeImage();
}

String _when(Map<String, dynamic> f) {
  final ts = f['ts'];
  if (ts is! int || ts <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  final now = DateTime.now();
  final diff = now.difference(d).inDays;
  if (diff == 0) return '今天';
  if (diff == 1) return '昨天';
  if (diff < 7) return '$diff 天前';
  return '${d.month}/${d.day}';
}

/// [2026-12-08 五環節版位落地·刀一] 鐘擺簡訊白話日期（createdAtMs → M/D）。
/// 純函數；無效值 → 空字串（誠實不編日期——條內日期小字直接缺席）。
String pendulumDateShort(String createdAtMs) {
  final ms = int.tryParse(createdAtMs);
  if (ms == null || ms <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
  return '${dt.month}/${dt.day}';
}
