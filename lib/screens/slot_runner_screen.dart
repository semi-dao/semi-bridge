// Slot Runner Screen — C3 Tier 1 執行引擎的「運行」段
//
// WebView sandbox：載入插槽資料夾的 HTML 入口。
// 沙箱鐵則：
// - 只載本插槽資料夾（file:// 插槽目錄），不給其他檔案系統
// - JS 開（純網頁工具要跑），但外部資源載入由紅隊報告預先揭露
// - 導航限制：插槽內連結可走，跳出插槽資料夾的導航擋下
// - 崩潰隔離：webview 掛了只掛這個畫面，主程式活著（C4 看門狗補資源段）
//
// 誠實鐵則：入口檔案不存在 → 紅字，不白屏不假成功。

import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../services/slots/slot_registry.dart';
import '../services/slots/slot_resource_watchdog.dart';
import '../services/slots/slot_web_bridge.dart'; // [插槽行為化 v2] 軟通道綁定
import '../services/slots/slot_asset_server.dart'; // [插槽通道刀 2026-11-30]
import '../services/slots/slot_permission_gate.dart';
import '../theme/bridge_design_system.dart';
import '../theme/tier.dart';
import '../theme/tier_style.dart';

class SlotRunnerScreen extends StatefulWidget {
  final String slotId;
  const SlotRunnerScreen({super.key, required this.slotId});
  @override
  State<SlotRunnerScreen> createState() => _SlotRunnerScreenState();
}

class _SlotRunnerScreenState extends State<SlotRunnerScreen> {
  InAppWebViewController? _controller;
  bool _loaded = false;
  String? _error;
  String _url = '';

  // [C4] 看門狗接線
  int _jsErrorsThisTick = 0;
  Timer? _watchdogTimer;

  @override
  void initState() {
    super.initState();
    // 每 10 秒取樣一次行為（JS 錯誤風暴）
    _watchdogTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      final tripped = SlotResourceWatchdog.instance
          .sampleBehavior(widget.slotId, jsErrorsSinceLast: _jsErrorsThisTick);
      _jsErrorsThisTick = 0;
      if (tripped && mounted) Navigator.of(context).maybePop();
    });
  }

  @override
  void dispose() {
    _watchdogTimer?.cancel();
    // [插槽行為化 v2 2026-11-26] 軟通道除綁——Runner 關掉＝slot_invoke 通道亡
    SlotWebBridge.instance.detach(widget.slotId);
    // [插槽通道刀 2026-11-30] 資產站隨 Runner 關閉（生命週期對稱）
    SlotAssetServer.instance.detach();
    super.dispose();
  }

  /// [插槽通道刀 2026-11-30] 起本插槽資產站，換 http:// URL 重載 WebView。
  /// fail-open：站起不來（bind 失敗）維持 file://（行為＝刀前世界）。
  /// [實錾修正] WebView 的 initialUrlRequest 只在「建立」當下生效——第一幀
  /// 先用 file:// 建立了 WebView，之後 setState 換 URL 不會重載。正解：
  /// 記住 pending http URL，等 onWebViewCreated 拿到 controller 後主動
  /// loadUrl（站起得比 WebView 建立早時走同條路）。
  Future<void> _initSlotUrl(Directory slotDir, String entryRel) async {
    final httpBase = await SlotAssetServer.instance.attach(slotDir);
    if (httpBase == null) return;
    _pendingHttpUrl = '$httpBase$entryRel';
    if (mounted) setState(() {}); // 觸發重繪（initialUrlRequest 已無效，靠 loadUrl）
    final c = _controller;
    if (c != null) {
      try {
        await c.loadUrl(urlRequest: URLRequest(url: WebUri(_pendingHttpUrl!)));
      } catch (e) {
        debugPrint('[SlotRunner] http 重載失敗: $e');
      }
    }
  }

  String? _pendingHttpUrl;

  @override
  Widget build(BuildContext context) {
    final ds = BridgeDSColors.of(context);
    final record = SlotRegistry.instance.getById(widget.slotId);
    if (record == null) {
      return _scaffold(ds, const Text('找不到這個插槽'));
    }

    final slotDir = Directory(
        '${SlotRegistry.instance.slotsDir.path}/${widget.slotId}');
    final entry = record.entryHtmlPath;
    if (entry == null || entry.isEmpty) {
      return _scaffold(
          ds,
          _honestError(ds,
              '這個插槽還沒安裝內容（無 HTML 入口記錄）。請先在插槽管理頁完成安裝。'));
    }
    final entryFile = File('${slotDir.path}/$entry');
    if (!entryFile.existsSync()) {
      return _scaffold(ds,
          _honestError(ds, '入口檔案不存在：slots/${widget.slotId}/$entry\n'
              '可能被手動刪除或安裝中斷。解除安裝後重裝可修。'));
    }

    // [插槽通道刀 2026-11-30] file:// 載 SPA 的 ES module 被 WKWebView CORS
    // 封鎖（白畫面，小橋兩場考試卡點）→ 改走 127.0.0.1 短命 HTTP 站。
    // build 不能 async：第一幀用 fallback file:// URL 先上（畫面即刻有殼），
    // initState 的 _initSlotUrl 起站後 setState 換 http:// URL 重載（module 活）。
    if (_url.isEmpty) {
      final entryRel = entry.startsWith('/') ? entry.substring(1) : entry;
      _url = 'file://${entryFile.absolute.path}';
      _initSlotUrl(slotDir, entryRel);
    }

    return _scaffold(
      ds,
      Stack(
        children: [
          InAppWebView(
            initialUrlRequest: URLRequest(url: WebUri(_url)),
            initialSettings: InAppWebViewSettings(
              javaScriptEnabled: true,
              transparentBackground: false,
              // 沙箱：不讓 webview 開新視窗/跳外部 app
              supportZoom: true,
              allowsInlineMediaPlayback: true,
            ),
            gestureRecognizers: {
              Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
            },
            onWebViewCreated: (c) {
              _controller = c;
              // [插槽通道刀 2026-11-30] WebView 建立後：若資產站已起，
              // 主動從 file:// fallback 換載 http://（module script 命脈）。
              final pending = _pendingHttpUrl;
              if (pending != null) {
                c.loadUrl(urlRequest: URLRequest(url: WebUri(pending)));
              }
              // [插槽行為化 v2 2026-11-26] 軟通道綁定——agent 的 slot_invoke
              // 經此 controller 注指令＋回讀（Blue 拍板②：軟通道可接受）
              // [畫圖本能 Phase 1.2 2026-11-27] 加綁截圖器——slot_invoke
              // 渲染後快照插槽畫面，掛回對話泡泡預覽（失敗回 null＝fail-open）
              SlotWebBridge.instance.attach(
                widget.slotId,
                (js) async => (await c.evaluateJavascript(
                      source: js,
                    ))
                        ?.toString(),
                screenshotter: () async {
                  try {
                    return await c.takeScreenshot();
                  } catch (e) {
                    debugPrint('[SlotRunner] takeScreenshot 失敗: $e');
                    return null;
                  }
                },
              );
            },
            // 沙箱導航閘：只准插槽資料夾內導航（跳出插槽＝CANCEL）
            // [插槽通道刀 2026-11-30 實錾修正] 原判準只認 file:// 且用未解
            // 碼的 url.path 比對（'Application%20Support' vs 真實路徑帶空格
            // → 永遠 mismatch → 連自己插槽的入口都被 CANCEL → 轉圈到死）。
            // 新判準：①http://127.0.0.1:資產站埠（本插槽資產站）放行
            // ②file:// 解碼後落在 slotDir 內放行。
            shouldOverrideUrlLoading: (c, req) async {
              final url = req.request.url;
              final baseUrl = SlotAssetServer.instance.servingUrl;
              final isAssetStation = (url?.isScheme('http') ?? false) &&
                  baseUrl != null &&
                  url.toString().startsWith(baseUrl);
              final decodedPath = Uri.decodeFull(url?.path ?? '');
              final inSlot = (url?.isScheme('file') ?? false) &&
                  decodedPath.startsWith(slotDir.path);
              if (!isAssetStation && !inSlot) {
                debugPrint('[SlotRunner] 跳出插槽的導航：$url');
                // [C4] 權限執行閘：對外導航看 network 權限（記主權帳）
                final allowed = await SlotPermissionGate.instance
                    .checkNavigation(
                        slotId: widget.slotId, url: url.toString());
                if (!allowed) {
                  // 餵看門狗：被權限擋下的也算異常行為（風暴計數）
                  SlotResourceWatchdog.instance
                      .reportBlockedNavigation(widget.slotId);
                  if (SlotResourceWatchdog.instance.tripped
                      .containsKey(widget.slotId)) {
                    if (mounted) Navigator.of(context).maybePop();
                  }
                  return NavigationActionPolicy.CANCEL;
                }
                return NavigationActionPolicy.ALLOW;
              }
              return NavigationActionPolicy.ALLOW;
            },
            // [C4] JS 錯誤風暴取樣（每 tick 餵看門狗）
            onConsoleMessage: (c, msg) {
              if (msg.messageLevel == ConsoleMessageLevel.ERROR) {
                _jsErrorsThisTick++;
              }
            },
            onLoadStop: (c, url) {
              if (mounted) setState(() => _loaded = true);
              // [Blue 提議 2026-10-06] 插槽深淺色與 App 同步：
              // 業界慣例 data-theme="dark|light"（mermview 等工具遵循），
              // 沒遵循的工具不受影響（多設一個 dataset 無副作用）。
              final themeName =
                  Theme.of(context).brightness == Brightness.dark
                      ? 'dark'
                      : 'light';
              c.evaluateJavascript(source:
                  'document.documentElement.dataset.theme = "'
                  '\$themeName";');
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
                  child: CircularProgressIndicator(color: ds.accentMiro),
                ),
              ),
            ),
          if (_error != null)
            Positioned.fill(child: ColoredBox(color: ds.surfaceElevated, child: Center(child: _honestError(ds, _error!)))),
        ],
      ),
    );
  }

  Widget _scaffold(BridgeDSColors ds, Widget body) {
    final record = SlotRegistry.instance.getById(widget.slotId);
    return Scaffold(
      backgroundColor: ds.canvas,
      appBar: AppBar(
        backgroundColor: ds.surfaceElevated,
        title: Text(
          record?.userLabel ?? '插槽',
          style: TierStyle.of(context, Tier.appHeadline)
              .toTextStyle()
              .copyWith(color: ds.textPrimary, fontSize: 16),
        ),
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: ds.textPrimary, size: 20),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: body,
    );
  }

  Widget _honestError(BridgeDSColors ds, String msg) {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, size: 48, color: ds.accentRed),
          const SizedBox(height: 16),
          Text(
            msg,
            textAlign: TextAlign.center,
            style: TierStyle.of(context, Tier.bodyPrimary)
                .toTextStyle()
                .copyWith(color: ds.accentRed, height: 1.6),
          ),
        ],
      ),
    );
  }
}
