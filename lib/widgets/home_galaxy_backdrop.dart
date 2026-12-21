// home_galaxy_backdrop.dart
// [2026-12-11 Blue 令] 首頁滿版底層＝大腦圖譜 3D 星系即時畫面。
// 「把紅線圈出的深灰色圓形層（滿版）刪掉，整個 App 首頁滿版底層崁入
//  我們 App 大腦 3D 星系圖譜的 three.js 網頁即時畫面（純畫面可以自轉
//  就好，不要有大腦圖譜裡的標題說明/設定按鈕/預覽功能…）」
//
// 做法：直接載官方 /galaxy 頁（同大腦圖譜一條真相源，零複製），URL 帶
// ?clean=1（v323 現成旗標：圖例/設定鈕/FPS/提示列全部不建——旗標進源頭，
// 動態重建打不死的那套防線天然適用）＋&app=1（App 模式：頁面跳過自己
// 那套 hover 心跳/獨立視窗鏈）。自轉=頁面 spin.on 出廠 true，天生在轉。
//
// 界線設計（誠實）：
// · 這是「背景層」：手勢歸上層 Flutter 內容（Stack hit-test：上層卡片吸點擊，
//   webview 只收縫隙空白處的事件）。EagerGestureRecognizer 是 macOS
//   platform view 進合成器的必要註冊（缺它整頁透明看不見——12-11 三棒實驗實錘）；
//   頁面端 drag 手勢照常（空白處拖曳=轉星系，屬背景彩蛋，不影響卡片互動）。
// · 指紋章：與 GalaxyWebView（大腦圖譜頁）分離的子元件，不掛圖例 bar、
//   不掛 hover 注入、不掛 fps 監視——純畫面，Blue 原話。
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';

class HomeGalaxyBackdrop extends StatefulWidget {
  const HomeGalaxyBackdrop({super.key, this.brightness = '0', this.onLoaded});

  /// [12-18 白閃第五刀] webview 首幀就緒回報——遮簾等它掀（不等固定 700ms），
  /// 根治「載入時快時慢=50% 掀簾過早白閃」race。
  final VoidCallback? onLoaded;

  /// [12-17 淺色宇宙刀·A 方案白紙星圖] '1'=淺色模式（URL 帶 &light=1，
  /// galaxy.html 源頭旗標切白底宇宙）。'0'/預設=深色（現況零變）。
  final String brightness;

  /// [v326 視差橋] 首頁內容層的 MouseRegion 把滑鼠座標注注入頁面
  /// （卡片擋住處 webview 收不到 pointermove——同 v242 hover 橋教訓）。
  static InAppWebViewController? webController;
  static int _lastPush = 0;
  static void pushHover(double x, double y) {
    final c = webController;
    if (c == null) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastPush < 40) return; // 節流同 v242（25fps 夠平滑）
    _lastPush = now;
    c.evaluateJavascript(
        source: 'window.__bgHover && window.__bgHover(${x.toInt()}, ${y.toInt()});');
  }

  @override
  State<HomeGalaxyBackdrop> createState() => _HomeGalaxyBackdropState();
}

class _HomeGalaxyBackdropState extends State<HomeGalaxyBackdrop> {
  String? _url;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void didUpdateWidget(covariant HomeGalaxyBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    // [12-17 淺色宇宙刀] 主題深淺翻轉（低頻操作）→ 重組 URL 重載（藍方拍板可接受）
    if (oldWidget.brightness != widget.brightness) {
      _failed = false;
      _init();
    }
  }

  Future<void> _init() async {
    var token = '';
    try {
      // 比照 GalaxyWebView 正法：getApplicationSupportDirectory（sandbox 安全）
      // ⚠️ token 原串直入 URL（官方元件不 encode——encodeComponent 會把
      // token 裡的 +/= 轉義，server 端 parse 對不上＝401 紅哨兵根因）
      final dir = await getApplicationSupportDirectory();
      token = (await File('${dir.path}/mcp_token').readAsString()).trim();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      // clean=1（v323）：UI 淨空。bg=1（v326）：背景層三件套——慢轉×0.35、
      // 首幀淡入、滑鼠視差（Blue 12-11 拍板 2+3+4）
      // light=1（12-17 A 方案白紙星圖）：淺色主題→白底宇宙（源頭旗標法）
      _url = 'http://localhost:8420/galaxy?token=$token&clean=1&bg=1'
          '&light=${widget.brightness}'
          '&cb=${DateTime.now().millisecondsSinceEpoch}';
    });
  }

  @override
  Widget build(BuildContext context) {
    // 失敗/URL 未備好＝退回下層單色 canvas 保險絲，首頁永不白版
    if (_failed || _url == null) return const SizedBox.shrink();
    final url = _url!;
    return IgnorePointer(
      // 背景層永不吸手勢：所有互動歸上層 Flutter 內容
      ignoring: true,
      child: InAppWebView(
        initialUrlRequest: URLRequest(url: WebUri(url)),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          // ⚠️ 對齊官方 v248：transparentBackground=false。預設 true 時
          // macOS WKWebView 走透明合成，WebGL canvas alpha 疊不出來＝
          // 「載入成功但整頁全透明看不見」根因（官方星系頁實證會畫的設定）
          transparentBackground: false,
          // 背景層不需要音訊解鎖（無互動源＝自然靜音）
          mediaPlaybackRequiresUserGesture: true,
        ),
        // [除錯實驗·三棒] 官方唯一剩餘差異=EagerGestureRecognizer
        // （macOS platform view 註冊 hit-test 才進合成器的疑兇）
        gestureRecognizers: {
          Factory<OneSequenceGestureRecognizer>(
            () => EagerGestureRecognizer(),
          ),
        },
        onLoadStop: (_, __) {
          // [12-18 白閃第五刀] 頁面載完（含 galaxy.html 首幀）才通知掀簾
          widget.onLoaded?.call();
        },
        onLoadError: (_, __, ___, ____) => setState(() => _failed = true),
        onReceivedError: (_, __, ___) => setState(() => _failed = true),
        onWebViewCreated: (c) => HomeGalaxyBackdrop.webController = c, // [v326] 視差橋
      ),
    );
  }
}
