import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/material.dart';

import '../../theme/bridge_design_system.dart';
import '../../theme/tier.dart';
import '../../theme/tier_style.dart';
// [2026-11-23 骨牌牆陀飛輪格] 第一頁第③排左格＝粒子陀飛輪錶面（v65 移植）
// [2026-11-24 病1根除] 舊姊妹線靜態 TourbillonDial（tourbillon_painter.dart）
// 在此檔的引用已全數移除；_DataBrick fallback 也不再畫錶面（改誠實佔位）。
// 全檔 TourbillonDialWidget 唯一使用點＝第一頁③排左正方錶面格。
//（角度純函數由 tourbillon_dial_widget.dart 自行 import，本檔不再碰 painter。）
import 'tourbillon_dial_widget.dart';

// ═══════════════════════════════════════════════════
// 🀫 骨牌牆——SPEC §8.8/8.8a/8.8b（2026-11-12 Blue 拍板）
//
// 四種磚：
//   ① hero 大格（滿寬）＝最新內容（§8.8b 新鮮度恆贏）
//   ② 矮長條（~62% 文＋38% 圖，或反向）
//   ③ 小方格 2～3 格（次要圖/時刻卡混排）
//   ④ 資料矮條（滿寬，巡查數據）
// 滿版：填滿至 tab bar 呼吸空隙，禁止大區域純底色。
// 無中線：列分割點刻意不對齊（sha256 決定列內比例）。
// ═══════════════════════════════════════════════════

/// 牆的內容模型（一格＝一面牆）。
class DominoWallContent {
  /// hero 圖（最新）——base64 或 bytes
  final Uint8List? heroImage;
  final String heroCaption;

  /// 矮長條句子
  final String quote;
  final String quoteSource;

  /// [2026-11-24 調4 Blue 令] 檔案卡白話標題（front matter title／首個 # 標題／
  /// 檔名去底線化 fallback）＋檔案建立（modified）日期時間字串。空＝不顯示該行。
  final String quoteTitle;
  final String quoteTime;

  /// 矮長條小圖（可空＝純文字條）
  final Uint8List? stripImage;

  /// 小方格圖組（次要）
  final List<Uint8List> minis;
  final List<String> miniTags;

  /// 時刻卡（小方格之一）
  final String momentTitle;
  final String momentDetail;

  /// 資料矮條
  final String dataValue;
  final String dataLabel;

  /// [2026-11-21 此刻頁收尾·C] 資料磚縮圖（可空）——非空時 _DataBrick 顯示
  /// 縮圖（cover＋左下角「N 頁」小標籤），空＝fallback 原 value/label 文字模式。
  final Uint8List? dataThumb;

  /// [此刻頁 v2] 磚對應的 vault 路徑（點開檢視用）＋點開回呼。
  final String heroPath;
  final String stripPath;
  final List<String> miniPaths;
  final String quotePath;
  /// [2026-11-24 病2] VAULT 縮圖磚對應的 vault 路徑（有 path 才掛點開手勢，
  /// 誠實）。空＝無縮圖可開（fallback 文字/佔位模式本就無圖可開）。
  final String dataThumbPath;
  final ValueChanged<String>? onImageTap; // 圖磚點開（傳 path → 全圖檢視）
  final ValueChanged<String>? onTextTap; // 文字磚點開（傳 path → 全文檢視）

  /// [2026-11-22 陀飛輪+夢磚] 最近夢境結論卡（gateway dreamList 帶入，
  /// 全牆共用一份、不在每頁 slice）。每筆：conclusion/decision/createdAt。
  /// 空＝時刻磚不顯示夢列（fail-open 誠實空）。
  final List<Map<String, String>> dreams;

  /// [2026-11-23 骨牌牆陀飛輪格] true＝此牆屬第一頁（index 0）：第③排改為
  /// 左陀飛輪錶面格（flex 2）＋右夢境內容磚（flex 1，不畫 minis）；
  /// false＝現狀（minis×n＋時刻卡）完全不變。
  final bool isFirstChildPage;

  const DominoWallContent({
    this.heroImage,
    this.heroCaption = '',
    this.quote = '',
    this.quoteSource = '',
    this.quoteTitle = '',
    this.quoteTime = '',
    this.stripImage,
    this.minis = const [],
    this.miniTags = const [],
    this.momentTitle = '',
    this.momentDetail = '',
    this.dataValue = '',
    this.dataLabel = '',
    this.dataThumb,
    this.heroPath = '',
    this.stripPath = '',
    this.miniPaths = const [],
    this.quotePath = '',
    this.dataThumbPath = '',
    this.onImageTap,
    this.onTextTap,
    this.dreams = const [],
    this.isFirstChildPage = false,
  });
}

class DominoWall extends StatelessWidget {
  final DominoSlotInfo slot;
  final DominoWallContent content;

  /// [2026-12-02 Blue 桌面版令] 桌面端比例獨立檔：第一頁③排（陀飛輪方格）
  /// 上限改由牆高比例決定（手機=牆寬 66% 正方形，桌面牆較寬→原式爆高把
  /// hero 擠扁）。true＝桌面（③排封頂牆高 42%，留白給 hero／②排呼吸）。
  /// 手機端預設 false＝完全不變。
  final bool desktop;

  const DominoWall(
      {super.key, required this.slot, required this.content, this.desktop = false});

  /// sha256(YYYYMMDD|k) → 穩定隨機源（列分割點不對齊用）
  static int _hashSeed(String dateKey, int k, String salt) {
    final d = crypto.sha256
        .convert(utf8.encode('$dateKey|$k|$salt'))
        .toString()
        .substring(0, 8);
    return int.parse(d, radix: 16);
  }

  @override
  Widget build(BuildContext context) {
    final seed = _hashSeed(slot.dateKey, slot.k, 'wall');
    // 列內分割比例：0.60~0.65 浮動（黃金 ±抖動）——刻意列間不對齊
    final splitA = 0.60 + (seed % 60) / 1000; // 第一長條分割
    final splitB = 0.38 + ((seed >> 8) % 50) / 1000; // 第二長條（反向）
    final miniCount = content.minis.length;
    // [2026-11-24 此刻頁兩病·病2] 第一頁右欄統一分割線（Blue 藍線：右側三格
    // 同寬對齊）——②右 strip、③右夢磚、⑤右 VAULT 磚共用同一条分割線：
    // 三排右格寬一律 34%。②/③以左權重 0.66 表達；⑤的右權重直接是 0.34。
    // 非第一頁維持 sha256 隨機分割（splitA/splitB）完全不變。
    const fpRightFrac = 0.34; // 右欄統一寬度比（第一頁限定）
    final fpSplitL = content.isFirstChildPage ? 1 - fpRightFrac : splitA;
    //（fpSplitR 退役：11-24 病3 後 ⑤ 排只存在於非第一頁分支，直接用 splitB。）

    // [2026-11-17 v2 修] 拆掉 SingleChildScrollView(AlwaysScrollable)——
    // 牆高=視口高永不真的滾動，但 AlwaysScrollable 會在手勢競技場搶縱向拖，
    // 外層 PageView（縱向翻頁）翻不了頁。下拉重抓已由外層 RefreshIndicator 掛。
    return LayoutBuilder(builder: (context, constraints) {
      final wallH = constraints.maxHeight;
      final wallW = constraints.maxWidth;
      // [2026-11-24 病3] 第一頁第③排正方格化：高＝左欄寬（66%×(牆寬-7)）
      // → 圓錶面撐滿正方格（Blue 設計令）。封頂下限 172（小螢幕降為近正方）、
      // 上限牆高-260（hero 至少留 ~170px，牆總高不變由 hero Expanded 自動吸收）。
      double row3H = (wallW - 7) * (1 - fpRightFrac);
      final row3Cap = (wallH - 260).clamp(172.0, 1e9).toDouble();
      if (row3H > row3Cap) row3H = row3Cap;
      // [2026-12-02 Blue 桌面版令·二修] 時鐘盡量滿版：封頂 42%→60%。
      if (desktop) {
        final deskCap = wallH * 0.60;
        if (row3H > deskCap) row3H = deskCap;
      }

      // [此刻頁 v2] 磚點開回呼包殼（有路徑有才掛手勢）
      Widget tapWrap(String path, bool isImage, Widget child) {
        final cb = isImage ? content.onImageTap : content.onTextTap;
        if (cb == null || path.isEmpty) return child;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => cb(path),
          child: child,
        );
      }

      return SizedBox(
        height: wallH,
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ① hero：最新內容（§8.8b）
          Expanded(
            flex: 42,
            child: tapWrap(
              content.heroPath,
              true,
              _HeroBrick(
                image: content.heroImage,
                caption: content.heroCaption,
                fresh: true,
              ),
            ),
          ),
          const SizedBox(height: 7),
          // ③ 大格列（第一頁）／②矮長條（非第一頁）順序依 isFirstChildPage 分岔。
          // [2026-11-24 調5 Blue 令] 第一頁：錶面大方塊（含右夢境/VAULT 縱列）
          // 置頂——排在 hero 之後、②排檔案卡之前，「其他格順移下來」。
          // 非第一頁順序完全不動（hero→②→③→⑤）。
          if (content.isFirstChildPage) ...[
            // [2026-11-23 骨牌牆陀飛輪格] 第一頁（isFirstChildPage）改版：
            // 左格＝陀飛輪錶面、右格＝夢境內容磚（不畫 minis）。
            // [2026-11-24 病3] 第一頁大改（Blue 設計令）：③/④ 兩排合併成一個
            // 高＝左欄寬（66%×(牆寬-7)）的大方塊——左格＝正方形錶面格（圓面
            // 撐滿、放到最大）；右欄 34% 對齊 fpRightFrac：上＝夢境磚（吃剩餘
            // 高度）、下＝VAULT 資料磚（80px，原④排右維持）。原④排左
            // _SlotInfoBrick 直刻橫向欄全刪——該空間全給錶面。②排另加高
            // （88→116），牆總高由 hero（唯一 Expanded）自動吸收不變。
            SizedBox(
              height: row3H,
              child: Row(
                children: [
                  Expanded(
                    flex: ((1 - fpRightFrac) * 1000).round(),
                    child: const TourbillonDialWidget(),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    flex: (fpRightFrac * 1000).round(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _MomentBrick(
                            title: content.momentTitle,
                            detail: content.momentDetail,
                            dreams: content.dreams,
                          ),
                        ),
                        const SizedBox(height: 7),
                        // [2026-11-24 病2] VAULT 磚：有縮圖 path 才掛點開手勢
                        // （沿用 _openImageView，誠實）。
                        SizedBox(
                          height: 80,
                          child: tapWrap(
                            content.dataThumbPath,
                            true,
                            _DataBrick(
                              value: content.dataValue,
                              label: content.dataLabel,
                              thumb: content.dataThumb,
                              // 縮圖模式左下角小標籤：「· N 頁」尾段（無則整個 label）
                              badge: content.dataLabel.contains('·')
                                  ? content.dataLabel.split('·').last.trim()
                                  : content.dataLabel,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 7),
          ],
          // ② 矮長條：文（62%）＋圖（38%）
          // [2026-11-24 病2] 第一頁分割線改走 fpSplitL（右欄統一 34%）
          // [2026-11-24 病3] 第一頁加高 88→116：③排正方格化＋④排左SlotInfo
          // 刪除釋出的垂直空間由 hero(Expanded)＋此排共同吸收（牆總高不變）。
          SizedBox(
            height: content.isFirstChildPage ? 116 : 88,
            child: Row(
              children: [
                Expanded(
                  flex: (fpSplitL * 1000).round(),
                  child: tapWrap(
                    content.quotePath,
                    false,
                    _QuoteBrick(
                      text: content.quote,
                      source: content.quoteSource,
                      title: content.quoteTitle,
                      time: content.quoteTime,
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  flex: ((1 - fpSplitL) * 1000).round(),
                  child: tapWrap(
                    content.stripPath,
                    true,
                    _ImageBrick(image: content.stripImage),
                  ),
                ),
              ],
            ),
          ),
          // 非第一頁：③小方格列＋⑤資料矮條列原樣順移在②之後（完全不動）。
          if (!content.isFirstChildPage) ...[
            const SizedBox(height: 7),
            SizedBox(
              height: 132,
              child: Row(
                children: [
                  for (var i = 0; i < miniCount && i < 3; i++) ...[
                    if (i > 0) const SizedBox(width: 7),
                    Expanded(
                      child: tapWrap(
                        i < content.miniPaths.length
                            ? content.miniPaths[i]
                            : '',
                        true,
                        _MiniBrick(
                          image: content.minis[i],
                          tag: i < content.miniTags.length
                              ? content.miniTags[i]
                              : '',
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 7),
                  // [2026-11-20 此刻頁三刀·刀②] 時刻卡改吃真內容（momentTitle/momentDetail），
                  // 原 hardcode 死文案降級為 fallback（空字串時才顯示）。
                  Expanded(
                    child: _MomentBrick(
                      title: content.momentTitle,
                      detail: content.momentDetail,
                      dreams: content.dreams,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 7),
            // ⑤ 第二矮長條（反向：圖 38%＋文 62%）——用 slot 資訊（時間數學可視化）
            SizedBox(
              height: 80,
              child: Row(
                children: [
                  Expanded(
                    flex: ((1 - splitB) * 1000).round(),
                    child: _SlotInfoBrick(slot: slot),
                  ),
                  const SizedBox(width: 7),
                  // [2026-11-20 此刻頁三刀·刀③] 資料矮條改吃 content.dataValue/dataLabel，
                  // 原「同步中…」降級 fallback。
                  Expanded(
                    flex: (splitB * 1000).round(),
                    child: tapWrap(
                      content.dataThumbPath,
                      true,
                      _DataBrick(
                        value: content.dataValue,
                        label: content.dataLabel,
                        thumb: content.dataThumb,
                        badge: content.dataLabel.contains('·')
                            ? content.dataLabel.split('·').last.trim()
                            : content.dataLabel,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 4),
        ],
        ),
      );
    });
  }
}

/// 格資訊（牆外層組好傳入——避免 widget 依賴 engine）。
class DominoSlotInfo {
  final int k;
  final int total;
  final String sourceLabel;
  final String windowLabel;
  final String dateKey;

  /// [2026-11-20 此刻頁三刀·刀③] 此格時間窗內的資產數（池 modified 計數）。
  /// null＝尚未計算／不適用（不顯示這行，誠實不編數字）。
  final int? slotAssetCount;

  /// [2026-12-02 Blue 令] 此格時間窗內的「內容」——最多 2 條資產白話標題。
  /// 原下方長條塊只顯示「第 k/22 格＋時間窗＋件數」純元資訊，Blue 抓包
  /// 「僅顯示第幾格、並未放入內容」。空清單＝此格無內容可顯示（誠實留空）。
  final List<String> preview;

  const DominoSlotInfo({
    required this.k,
    required this.total,
    required this.sourceLabel,
    required this.windowLabel,
    required this.dateKey,
    this.slotAssetCount,
    this.preview = const [],
  });
}

// ── 磚元件 ──────────────────────────────────────

class _HeroBrick extends StatelessWidget {
  final Uint8List? image;
  final String caption;
  final bool fresh;

  const _HeroBrick({this.image, required this.caption, this.fresh = false});

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.borderSubtle),
        color: colors.surfaceElevated,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (image != null)
            Image.memory(
              image!,
              fit: BoxFit.cover,
              opacity: const AlwaysStoppedAnimation(.94),
            )
          else
            Center(
              child: Icon(
                Icons.image_outlined,
                size: 42,
                color: colors.textTertiary,
              ),
            ),
          if (caption.isNotEmpty)
            Align(
              alignment: Alignment.bottomLeft,
              child: Container(
                // [2026-12-02 檔名溢位修 Blue 令] 原 Container 寬包內容：
                // Stack+Align 下 Row 無寬約束→Expanded 失效，長檔名把漸層條
                // 撐出磚框（手機長條塊實測溢出）。改全寬→ellipsis 正常生效。
                width: double.infinity,
                padding: const EdgeInsets.only(
                  left: 14,
                  right: 14,
                  top: 26,
                  bottom: 11,
                ),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black87],
                  ),
                ),
                child: Row(
                  children: [
                    if (fresh)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Icon(
                          Icons.fiber_new_outlined,
                          size: 14,
                          color: colors.accentYellow,
                        ),
                      ),
                    Expanded(
                      child: Text(
                        caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TierStyle.of(
                          context,
                          Tier.cardCaption,
                        ).toTextStyle().copyWith(color: colors.textPrimary),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _QuoteBrick extends StatelessWidget {
  final String text;
  final String source;

  /// [2026-11-24 調4 Blue 令] 白話標題（front matter/首個 # 標題/檔名語意）
  /// ＋檔案建立日期時間（pool item modified）。空字串＝不顯示該行。
  final String title;
  final String time;

  const _QuoteBrick({
    required this.text,
    required this.source,
    this.title = '',
    this.time = '',
  });

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    // [2026-11-24 調4] 佈局：標題行（粗）→ 內文預覽 → 底部日期時間小字；
    // 卡片上下留白收緊（原 alignment center＋寬鬆 Column 改頂對齊小 padding）。
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        color: colors.surfaceElevated,
        border: Border.all(color: colors.borderSubtle),
      ),
      alignment: Alignment.center,
      // [2026-12-02 桌面此刻牆] ClipRect 兜底＋內文行數收 2：②排固定高
      // 116px，桌面字級下「標題1＋內文3＋日期1」=5 行超出約 21px（手機窄版
      // 字級恰好不超，桌面實測 RENDER_FLEX OVERFLOWED，Blue 版面令截圖抓包）。
      // 原設計註釋本意即「前兩行」（744 行出處），3 行是調 4 加標題時放大。
      child: ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title.isNotEmpty) ...[
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TierStyle.of(context, Tier.cardTitle)
                    .toTextStyle()
                    .copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 3),
            ],
            Text(
              text,
              maxLines: title.isEmpty ? 3 : 2,
              overflow: TextOverflow.ellipsis,
              style: TierStyle.of(
                context,
                Tier.cardBody,
              ).toTextStyle().copyWith(fontWeight: FontWeight.w300),
            ),
            if (time.isNotEmpty || source.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                // 底部小字：日期時間（調4）＋來源（既有），同一行省垂直空間
                time.isNotEmpty
                    ? (source.isNotEmpty ? '$time · $source' : time)
                    : source,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TierStyle.of(
                  context,
                  Tier.cardCaption,
                ).toTextStyle().copyWith(color: colors.textTertiary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ImageBrick extends StatelessWidget {
  final Uint8List? image;

  const _ImageBrick({this.image});

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: colors.borderSubtle),
        color: colors.surfaceElevated,
      ),
      clipBehavior: Clip.antiAlias,
      child: image != null
          ? Image.memory(
              image!,
              fit: BoxFit.cover,
              opacity: const AlwaysStoppedAnimation(.88),
            )
          : Icon(Icons.image_outlined, color: colors.textTertiary),
    );
  }
}

class _MiniBrick extends StatelessWidget {
  final Uint8List? image;
  final String tag;

  const _MiniBrick({this.image, this.tag = ''});

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: colors.borderSubtle),
        color: colors.surfaceElevated,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (image != null)
            Image.memory(
              image!,
              fit: BoxFit.cover,
              opacity: const AlwaysStoppedAnimation(.86),
            )
          else
            Center(
              child: Icon(
                Icons.image_outlined,
                size: 26,
                color: colors.textTertiary,
              ),
            ),
          if (tag.isNotEmpty)
            Align(
              alignment: Alignment.bottomLeft,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black87,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    tag,
                    style: TierStyle.of(
                      context,
                      Tier.cardCaption,
                    ).toTextStyle().copyWith(fontSize: 9),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 時刻卡小方格——暖金調（視覺稿定案）
/// [2026-11-20 此刻頁三刀·刀②] 改吃 content.momentTitle/momentDetail 真內容；
/// 空字串降級顯示原 hardcode 文案（fallback，骨架 §8.8a 不動）。
/// [11-24 Blue 令] 夢境詳情卡：彈窗內每則一卡——標題（內容萃取）＋日期＋
/// 摘要一行；點擊展開全文（conclusion 完整）＋處置。再點收合。
class _DreamDetailCard extends StatefulWidget {
  final Map<String, String> d;
  const _DreamDetailCard({required this.d});
  @override
  State<_DreamDetailCard> createState() => _DreamDetailCardState();
}

class _DreamDetailCardState extends State<_DreamDetailCard> {
  bool _expanded = false;

  static String _dreamDateLabel(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return '';
    final local = dt.toLocal();
    return '${local.year}年${local.month}月${local.day}日';
  }

  static String _decisionLabel(String d) => switch (d) {
        'maintain' => '維持（maintain）',
        'propose' => '提議（propose）',
        'escalate_to_user' => '上呈拍板（escalate）',
        _ when d.isNotEmpty => d,
        _ => '—',
      };

  static String _firstLine(String conclusion, {int lines = 1}) {
    final kept = <String>[];
    for (final raw in conclusion.split('\n')) {
      final l = raw.trim();
      if (l.isEmpty) continue;
      kept.add(l);
      if (kept.length >= lines) break;
    }
    return kept.join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    final conclusion = widget.d['conclusion'] ?? '';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _expanded = !_expanded),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _dreamDateLabel(widget.d['createdAt'] ?? ''),
              style: TierStyle.of(context, Tier.cardCaption)
                  .toTextStyle()
                  .copyWith(color: colors.textTertiary),
            ),
            const SizedBox(height: 4),
            Text(
              _expanded
                  ? conclusion
                  : _firstLine(conclusion) +
                      (conclusion.contains('\n') ? ' …（點開全文）' : ''),
              style: TierStyle.of(context, Tier.cardBody).toTextStyle(),
            ),
            const SizedBox(height: 4),
            Text(
              '處置：${_decisionLabel(widget.d['decision'] ?? '')}',
              style: TierStyle.of(context, Tier.cardCaption)
                  .toTextStyle()
                  .copyWith(color: colors.textTertiary),
            ),
          ],
        ),
      ),
    );
  }
}

class _MomentBrick extends StatelessWidget {
  final String title;
  final String detail;

  /// [2026-11-22 陀飛輪+夢磚] 最近夢境（gateway dreamList）——第一則上磚列，
  /// 全數（≤2 則）進點開彈窗。
  final List<Map<String, String>> dreams;

  const _MomentBrick({
    this.title = '',
    this.detail = '',
    this.dreams = const [],
  });

  Future<void> _openDreams(BuildContext context) async {
    final colors = BridgeDSColors.of(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => Container(
        // 同款 modal 風格（_openTextView 的 _TextSheet：圓角上緣＋SafeArea）
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(sheetCtx).size.height * 0.72,
        ),
        decoration: BoxDecoration(
          color: colors.surfaceElevated,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        ),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '🌙 最近的夢',
                  style: TierStyle.of(sheetCtx, Tier.cardTitle)
                      .toTextStyle()
                      .copyWith(color: colors.accentYellow),
                ),
                const SizedBox(height: 10),
                for (final (i, d) in dreams.indexed) ...[
                  if (i > 0) const SizedBox(height: 12),
                  // [11-24 Blue 令] 每則可點開——點擊切換全文/摘要（磚面只看到
                  // 一行，彈窗點該則才展開完整結論）
                  _DreamDetailCard(d: d),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _dreamDateLabel(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return '';
    final local = dt.toLocal();
    return '${local.year}年${local.month}月${local.day}日';
  }

  /// [11-24 Blue 令] 標題=夢的內容萃取（非日期）：
  /// 「深夢想到：…」「[已用於白天·升級] 深夢想到：…」等前綴全剝掉，
  /// 取清完後第一句（截 18 字＋…）。
  static String _dreamHeadline(String conclusion) {
    var s = conclusion.trim();
    // 剝前綴鏈：[已用於白天·升級]、[...]、深夢想到：
    s = s.replaceFirst(RegExp(r'^(\[[^\]]*\]\s*)*'), '');
    s = s.replaceFirst(RegExp(r'^深夢想到[:：]\s*'), '');
    // 編號開頭（1. / 一、）也剝——標題要的是「那句話」
    s = s.replaceFirst(RegExp(r'^[0-9一二三四五六七八九十]+[.、．]\s*'), '');
    // 取第一個標點前或 18 字
    final cut = RegExp(r'[。．，,！!？?：:；;\n]').firstMatch(s);
    if (cut != null && cut.start <= 18) s = s.substring(0, cut.start);
    if (s.isEmpty) return '最近的一場夢';
    s = s.trim();
    return s.length > 18 ? '${s.substring(0, 18)}…' : s;
  }

  /// [11-24] 日期短版（11/24）——磚內小字用。
  static String _dreamDateShort(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return '';
    final local = dt.toLocal();
    return '${local.month}/${local.day}';
  }

  /// [2026-11-23 夢境磚] 磚標題＝夢境日期頭（如「11月23日的夢」，不帶年）。
  static String _dreamTitle(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return '最近的夢';
    final local = dt.toLocal();
    return '${local.month}月${local.day}日的夢';
  }

  /// [2026-11-23 夢境磚] conclusion 前兩行（空行不計），磚 detail 用。
  static String _dreamDetail(String conclusion, {int lines = 2}) {
    final kept = <String>[];
    for (final raw in conclusion.split('\n')) {
      final l = raw.trim();
      if (l.isEmpty) continue;
      kept.add(l);
      if (kept.length >= lines) break;
    }
    return kept.join('\n');
  }

  static String _decisionLabel(String d) => switch (d) {
        'maintain' => '維持（maintain）',
        'propose' => '提議（propose）',
        'escalate_to_user' => '上呈拍板（escalate）',
        _ when d.isNotEmpty => d,
        _ => '—',
      };

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    // [2026-11-23 夢境磚] Blue 令：有夢→直接寫夢境標題與內容；「時 刻」＋
    // 「本格 k＝…」那套只在無夢時 fallback。點開彈窗（_openDreams）不動。
    // [2026-11-24 調3 Blue 令] 三改：
    //  ① 多則夢境標題：列表化顯示最近 2-3 則（每則＝日期標題行＋一行內容
    //     預覽）——不再只顯示第一則。資料源 dreams（home_screen 已收 limit 3，
    //     且無新夢時保留舊值不清空＝「無新夢停留之前的夢」由資料層保證）。
    //  ② 紙片上下空白壓到最少：padding 12→10/8、行距 4→2、內容預覽行收緊。
    //  ③ 無夢 fallback 保留（永不顯示空狀態）。
    final hasDream = dreams.isNotEmpty;
    Widget brick = Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        color: colors.accentYellow.withValues(alpha: 0.08),
        border: Border.all(color: colors.accentYellow.withValues(alpha: 0.35)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasDream)
            // 多則夢境列表：標題行（內容萃取）＋一行內容預覽＋日期小字，
            // 點開走 _openDreams。
            for (final (i, d) in dreams.take(3).indexed) ...[
              if (i > 0) const SizedBox(height: 4),
              Text(
                _dreamHeadline(d['conclusion'] ?? ''),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TierStyle.of(context, Tier.cardTitle)
                    .toTextStyle()
                    .copyWith(fontSize: 13),
              ),
              const SizedBox(height: 2),
              Text(
                '${_dreamDateShort(d['createdAt'] ?? '')} · ${_dreamDetail(d['conclusion'] ?? '', lines: 1)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TierStyle.of(context, Tier.cardCaption)
                    .toTextStyle()
                    .copyWith(color: colors.textTertiary, height: 1.2),
              ),
            ]
          else ...[
            // 無夢 fallback（永不空狀態）：時刻文案常駐
            Text(
              title.isNotEmpty ? title : '時 刻',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TierStyle.of(context, Tier.cardTitle).toTextStyle(),
            ),
            const SizedBox(height: 2),
            Text(
              detail.isNotEmpty ? detail : '時針與分針又相遇了一次',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TierStyle.of(context, Tier.cardCaption)
                  .toTextStyle()
                  .copyWith(color: colors.textTertiary),
            ),
          ],
        ],
      ),
    );
    if (dreams.isNotEmpty) {
      brick = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openDreams(context),
        child: brick,
      );
    }
    return brick;
  }
}

/// 格資訊條（時間數學可視化——第 k/22 格＋時間窗）
class _SlotInfoBrick extends StatelessWidget {
  final DominoSlotInfo slot;

  const _SlotInfoBrick({required this.slot});

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        color: colors.surfaceElevated,
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            // [2026-12-02 Blue 令] 元資訊收一行（格序＋時間窗），釋出行給
            // 內容預覽——下方長條塊「僅顯示第幾格」的病根就是三行全是元資訊。
            '第 ${slot.k} / ${slot.total} 格 · ${slot.sourceLabel} · ${slot.windowLabel}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TierStyle.of(
              context,
              Tier.cardCaption,
            ).toTextStyle().copyWith(letterSpacing: 1.5),
          ),
          // [2026-12-02 Blue 令] 此格時間窗內的內容（最多 2 條白話標題）。
          // 有內容顯示內容；無內容退回「此格資產 N 件」元資訊（誠實不編）。
          if (slot.preview.isNotEmpty) ...[
            const SizedBox(height: 4),
            for (final p in slot.preview.take(2))
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Text(
                  p,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TierStyle.of(context, Tier.cardCaption)
                      .toTextStyle()
                      .copyWith(color: colors.textSecondary),
                ),
              ),
          ] else if (slot.slotAssetCount != null) ...[
            const SizedBox(height: 3),
            Text(
              '此格資產 ${slot.slotAssetCount} 件',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TierStyle.of(
                context,
                Tier.cardCaption,
              ).toTextStyle().copyWith(color: colors.textTertiary),
            ),
          ],
        ],
      ),
    );
  }
}

/// 資料矮條——藍調（巡查數據）
/// [2026-11-20 此刻頁三刀·刀③] 改吃 content.dataValue/dataLabel 真數據；
/// 空值降級顯示原「同步中…」（fallback，骨架 §8.8a 不動）。
/// [2026-11-21 此刻頁收尾·C] thumb 非空→縮圖磚模式：圖 fit cover 圓角同其他磚、
/// 左下角「N 頁」小標籤（Tier.cardCaption＋半透明底）；空→原 value/label 文字模式。
class _DataBrick extends StatelessWidget {
  final String value;
  final String label;
  final Uint8List? thumb;
  final String badge;

  const _DataBrick({this.value = '', this.label = '', this.thumb, this.badge = ''});

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    // 縮圖模式：圖＋左下角小標籤（§8.8a 80px 矮條骨架由父層 SizedBox 控制，不動）
    if (thumb != null && thumb!.isNotEmpty) {
      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: colors.accentBlue.withValues(alpha: 0.3)),
          color: colors.surfaceElevated,
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.memory(
              thumb!,
              fit: BoxFit.cover,
              opacity: const AlwaysStoppedAnimation(.88),
            ),
            if (badge.isNotEmpty)
              Align(
                alignment: Alignment.bottomLeft,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      // 半透明底：token 化（BridgeDS.darkPanel ＋ alpha），禁裸黑
                      color: BridgeDS.darkPanel.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      badge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TierStyle.of(
                        context,
                        Tier.cardCaption,
                      ).toTextStyle().copyWith(
                            color: colors.textPrimary,
                          ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }
    // [2026-11-24 病1根除] thumb=null（縮圖尚未落地／全池無已快取圖）→ 誠實
    // 載入佔位：蓝調底＋VAULT 圖示＋label/value 小字，**不畫任何錶面**。
    // 病根：舊 fallback 掛 TourbillonDialWidget（矮條內直徑=磚高-8 的小錶面）
    // ——dataThumb 非同步落地前右下 VAULT 磚先閃一顆小錶面、落地後被縮圖取代
    // ＝Blue 看到的「重開 App 右下角小錶面閃爍」。全牆唯一錶面＝③排左正方
    // 錶面格（Blue 11-24 令），VAULT 磚永不畫錶面。
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        color: colors.accentBlue.withValues(alpha: 0.07),
        border: Border.all(color: colors.accentBlue.withValues(alpha: 0.3)),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: Icon(
              Icons.folder_outlined,
              size: 22,
              color: colors.accentBlue.withValues(alpha: 0.5),
            ),
          ),
          // label（池資訊）左上角小字
          if (label.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 0, 0),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TierStyle.of(context, Tier.cardCaption)
                    .toTextStyle()
                    .copyWith(color: colors.textTertiary, letterSpacing: 1),
              ),
            ),
          if (value.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 6, 10, 0),
              child: Align(
                alignment: Alignment.topRight,
                child: Text(
                  value,
                  maxLines: 1,
                  style: TierStyle.of(context, Tier.cardCaption)
                      .toTextStyle()
                      .copyWith(color: colors.accentBlue),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
