// SlotPreviewPanel — 右側插槽預覽欄（Blue 令 2026-11-30）
//
// 病例：插槽 Runner 是全螢幕路由——開一次圖表要「插槽頁→網頁工具→開啟」
// 三層導航，離開後回不去。Blue：像 Codex/Claude 的 artifact 欄，對話視窗
// 最右手邊拉出預覽欄。
//
// 規格（Blue 拍板）：
// - 三態：收最小（44px 貼右側欄）／預設寬（420px）／滿版（約 70% 寬）
// - 欄內操作插槽（WebView 嵌入，走 SlotAssetServer http:// 通道）
// - 隨時切回左邊跟 Agent 討論——欄是並排，不搶走對話
//
// 通道生命週期：本欄開著＝SlotWebBridge 通道在（跟 SlotRunnerScreen
// 同一套 attach/detach——誰開著誰綁定，後綁者贏）。

import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/foundation.dart' show Factory;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../services/slots/slot_registry.dart';
import '../services/slots/slot_web_bridge.dart';
import '../services/slots/slot_asset_server.dart';
import '../theme/bridge_design_system.dart';
import '../theme/tier.dart';
import '../theme/tier_style.dart';

/// 預覽欄三態
enum SlotPreviewState { collapsed, normal, maximized }

class SlotPreviewPanel extends StatefulWidget {
  const SlotPreviewPanel({
    super.key,
    this.initialSlotId,
    this.onClose,
  });

  /// 開欄時要預覽的插槽（null＝顯示空狀態＋插槽選擇器）
  final String? initialSlotId;
  final void Function()? onClose;

  @override
  State<SlotPreviewPanel> createState() => SlotPreviewPanelState();
}

class SlotPreviewPanelState extends State<SlotPreviewPanel> {
  SlotPreviewState _state = SlotPreviewState.normal;
  String? _slotId;
  InAppWebViewController? _controller;
  bool _loaded = false;
  String? _error;

  static const double _railWidth = 44;
  static const double _normalWidth = 420;

  @override
  void initState() {
    super.initState();
    _slotId = widget.initialSlotId;
  }

  // [實錾修正 2026-11-30] FutureBuilder 的 future 必須快取——
  // 每次 build 新建 future 會退回 waiting→spinner→WebView 被移出樹→
  // dealloc 連環殺（面板永遠空白）。openSlot 時換 future。
  Future<String?>? _urlFuture;
  Future<String?>? _urlFutureFor(String slotId) {
    return _urlFuture ??= _resolveUrl(
        SlotRegistry.instance.getById(slotId) ??
        (throw StateError('插槽不存在: $slotId')));
  }

  @override
  void dispose() {
    if (_slotId != null) SlotWebBridge.instance.detach(_slotId!);
    SlotAssetServer.instance.detach();
    super.dispose();
  }

  /// 外部開欄（例如 Agent 出圖後自動掛預覽）
  void openSlot(String slotId) {
    if (!mounted) return;
    setState(() {
      _slotId = slotId;
      _loaded = false;
      _error = null;
      _urlFuture = null; // 插槽換人：重解 URL
      if (_state == SlotPreviewState.collapsed) {
        _state = SlotPreviewState.normal;
      }
    });
  }

  void _cycleState() {
    setState(() {
      _state = switch (_state) {
        SlotPreviewState.collapsed => SlotPreviewState.normal,
        SlotPreviewState.normal => SlotPreviewState.maximized,
        SlotPreviewState.maximized => SlotPreviewState.collapsed,
      };
    });
  }

  Future<String?> _resolveUrl(SlotRecord record) async {
    final slotDir =
        Directory('${SlotRegistry.instance.slotsDir.path}/$_slotId');
    final entry = record.entryHtmlPath;
    if (entry == null || entry.isEmpty) return null;
    final entryFile = File('${slotDir.path}/$entry');
    if (!entryFile.existsSync()) return null;
    final entryRel = entry.startsWith('/') ? entry.substring(1) : entry;
    final httpBase = await SlotAssetServer.instance.attach(slotDir);
    return httpBase != null
        ? '$httpBase$entryRel'
        : 'file://${entryFile.absolute.path}';
  }

  @override
  Widget build(BuildContext context) {
    final ds = BridgeDSColors.of(context);

    // 收最小：只留貼右側的欄
    if (_state == SlotPreviewState.collapsed) {
      return _buildRail(ds);
    }

    final record = _slotId == null
        ? null
        : SlotRegistry.instance.getById(_slotId!);

    final panel = Container(
      decoration: BoxDecoration(
        color: ds.surfaceElevated,
        border: Border(left: BorderSide(color: ds.borderSubtle, width: 1)),
      ),
      child: Column(
        children: [
          _buildHeader(ds, record),
          Expanded(child: _buildBody(ds, record)),
        ],
      ),
    );

    if (_state == SlotPreviewState.maximized) {
      // 滿版：欄吃絕大部分（Expanded flex 3），對話留 flex 1
      return Expanded(flex: 3, child: panel);
    }
    return SizedBox(width: _normalWidth, child: panel);
  }

  Widget _buildRail(BridgeDSColors ds) {
    return SizedBox(
      width: _railWidth,
      child: Container(
        decoration: BoxDecoration(
          color: ds.surfaceElevated,
          border: Border(left: BorderSide(color: ds.borderSubtle, width: 1)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 8),
            IconButton(
              tooltip: '攤開預覽欄',
              icon: Icon(Icons.chevron_left, size: 20, color: ds.textSecondary),
              onPressed: () => setState(
                  () => _state = SlotPreviewState.normal),
            ),
            const SizedBox(height: 4),
            RotatedBox(
              quarterTurns: 1,
              child: Text(
                '插槽預覽',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TierStyle.of(context, Tier.cardCaption)
                    .toTextStyle()
                    .copyWith(color: ds.textTertiary),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BridgeDSColors ds, SlotRecord? record) {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          Icon(Icons.extension_outlined, size: 16, color: ds.textTertiary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              record?.userLabel ?? '插槽預覽',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TierStyle.of(context, Tier.cardBody)
                  .toTextStyle()
                  .copyWith(color: ds.textPrimary, fontWeight: FontWeight.w600),
            ),
          ),
          // 三態切換：收最小 → 預設 → 滿版 循環
          _headerIcon(
            ds,
            tooltip: switch (_state) {
              SlotPreviewState.collapsed => '攤開',
              SlotPreviewState.normal => '滿版',
              SlotPreviewState.maximized => '收到最小',
            },
            icon: switch (_state) {
              SlotPreviewState.collapsed => Icons.chevron_left,
              SlotPreviewState.normal => Icons.open_in_full,
              SlotPreviewState.maximized => Icons.chevron_right,
            },
            onPressed: _cycleState,
          ),
          if (widget.onClose != null) ...[
            _headerIcon(ds,
                tooltip: '關閉預覽欄',
                icon: Icons.close,
                onPressed: widget.onClose),
          ],
        ],
      ),
    );
  }

  Widget _headerIcon(BridgeDSColors ds,
      {required String tooltip, required IconData icon, VoidCallback? onPressed}) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        visualDensity: VisualDensity.compact,
        icon: Icon(icon, size: 16, color: ds.textSecondary),
        onPressed: onPressed,
      ),
    );
  }

  Widget _buildBody(BridgeDSColors ds, SlotRecord? record) {
    if (record == null) {
      return _buildEmpty(ds);
    }
    if (record.entryHtmlPath == null || record.entryHtmlPath!.isEmpty) {
      return _hint(ds, '這個插槽還沒安裝內容（無 HTML 入口）。');
    }
    return FutureBuilder<String?>(
      future: _urlFutureFor(_slotId!),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return Center(
              child: CircularProgressIndicator(color: ds.accentMiro));
        }
        final url = snap.data;
        if (url == null) {
          return _hint(ds, '入口檔案不存在或資產站起不來。');
        }
        return Stack(
          children: [
            InAppWebView(
              key: ValueKey('preview-$_slotId'),
              initialUrlRequest: URLRequest(url: WebUri('about:blank')), // 真正載入走 onWebViewCreated loadUrl（實錾活路）
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                transparentBackground: false,
                supportZoom: true,
              ),
              gestureRecognizers: {
                Factory<OneSequenceGestureRecognizer>(
                    () => EagerGestureRecognizer()),
              },
              onWebViewCreated: (c) {
                _controller = c;
                // [實錾修正 2026-11-30] initialUrlRequest 對 http:// 在本面板
                // 實測不渲染（Runner 走的是 onWebViewCreated 後 loadUrl 的
                // 路徑才活）——照 Runner 的活路走：建立後主動 loadUrl。
                snap.data != null
                    ? c.loadUrl(
                        urlRequest: URLRequest(url: WebUri(snap.data!)))
                    : null;
                final sid = _slotId;
                if (sid != null) {
                  // [通道生命週期] 本欄開著＝slot_invoke 通道在
                  SlotWebBridge.instance.attach(
                    sid,
                    (js) async =>
                        (await c.evaluateJavascript(source: js))?.toString(),
                    screenshotter: () async {
                      try {
                        return await c.takeScreenshot();
                      } catch (e) {
                        debugPrint('[SlotPreview] takeScreenshot 失敗: $e');
                        return null;
                      }
                    },
                  );
                }
              },
              onLoadStop: (c, u) {
                if (mounted) setState(() => _loaded = true);
                final themeName =
                    Theme.of(context).brightness == Brightness.dark
                        ? 'dark'
                        : 'light';
                c.evaluateJavascript(
                    source: 'document.documentElement.dataset.theme = '
                    '"$themeName";');
              },
              onReceivedError: (c, req, e) {
                if (mounted && !_loaded) {
                  setState(() => _error = '載入失敗：${e.description}');
                }
              },
            ),
            if (!_loaded && _error == null)
              Positioned.fill(
                child: ColoredBox(
                  color: ds.surfaceElevated,
                  child: Center(
                      child:
                          CircularProgressIndicator(color: ds.accentMiro)),
                ),
              ),
            if (_error != null)
              Positioned.fill(
                child: ColoredBox(
                    color: ds.surfaceElevated,
                    child: Center(child: _hint(ds, _error!))),
              ),
          ],
        );
      },
    );
  }

  Widget _buildEmpty(BridgeDSColors ds) {
    // 沒綁插槽：列出 running 的 Tier1 網頁插槽讓使用者挑
    final slots = SlotRegistry.instance.all
        .where((s) =>
            s.status == SlotStatus.running &&
            !s.sourceRepo.startsWith('skill://'))
        .toList();
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text('挑一個插槽掛到預覽欄：',
            style: TierStyle.of(context, Tier.cardBody)
                .toTextStyle()
                .copyWith(color: ds.textSecondary)),
        const SizedBox(height: 8),
        ...slots.map((s) => ListTile(
              dense: true,
              leading:
                  Icon(Icons.extension_outlined, size: 18, color: ds.accentBlue),
              title: Text(s.userLabel,
                  style: TierStyle.of(context, Tier.cardBody)
                      .toTextStyle()
                      .copyWith(color: ds.textPrimary)),
              onTap: () => openSlot(s.id),
            )),
      ],
    );
  }

  Widget _hint(BridgeDSColors ds, String text) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Text(
        text,
        style: TierStyle.of(context, Tier.cardBody)
            .toTextStyle()
            .copyWith(color: ds.textSecondary),
      ),
    );
  }
}
