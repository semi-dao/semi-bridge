// Slot Asset Server — 插槽通道刀（Blue 令 2026-11-30「把通道刀開了」）
//
// 病例：SlotRunnerScreen 用 file:// 載插槽 SPA（mermview 等 ES module 打包），
// WKWebView 對 file:// origin 的 module script 走 CORS 封鎖 → 白畫面。
// 小橋兩場考試都誠實卡在「拿不到插槽回傳結果」，根因在此。
//
// 刀：本插槽目錄起一個 127.0.0.1 短命 HTTP 服務，WebView 走 http:// origin，
// module script 合法載入。沙箱鐵則不變：
// - 只服務「單一插槽目錄」內的檔案（路徑穿越擋下）
// - 僅綁 loopback，不對外
// - 生命週期＝Runner 畫面：Runner dispose → server 關（attach/detach 對稱）
// - MIME 正確（.js → text/javascript；module script 必需）

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;

class SlotAssetServer {
  SlotAssetServer._();
  static final SlotAssetServer instance = SlotAssetServer._();

  HttpServer? _server;
  Directory? _root;

  /// 目前服務中的插槽目錄（診斷用）
  Directory? get servingRoot => _root;

  /// 目前服務的 base URL（沙箱導航閘判準用）；沒起站＝null。
  String? get servingUrl => _baseUrl;

  /// 起服務：綁 127.0.0.1 隨機埠，服務 [slotDir]。
  /// 回傳 base URL（http://127.0.0.1:<port>/）。
  /// 若已在跑且同目錄 → 直接回現有 base（重開 Runner 不換站）。
  /// 起失敗回 null（fail-open：呼叫端回退 file://，行為＝刀前世界）。
  Future<String?> attach(Directory slotDir) async {
    if (_server != null && _root?.path == slotDir.path) {
      return _baseUrl;
    }
    await detach();
    _root = slotDir;
    try {
      _server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0, // 隨機埠——不佔固定埠，也不跟 8420 MCP 撞
      );
    } catch (e) {
      debugPrint('[SlotAssetServer] bind 失敗（fail-open 回退 file://）: $e');
      _root = null;
      return null;
    }
    _server!.listen(_handle, onError: (e) {
      debugPrint('[SlotAssetServer] listen 錯誤: $e');
    });
    debugPrint('[SlotAssetServer] 插槽資產站上線 ${_baseUrl}（root=${slotDir.path}）');
    return _baseUrl;
  }

  /// 關服務（Runner dispose 時呼叫）。
  Future<void> detach() async {
    final s = _server;
    _server = null;
    _root = null;
    if (s != null) {
      try {
        await s.close(force: true);
        debugPrint('[SlotAssetServer] 插槽資產站關閉');
      } catch (e) {
        debugPrint('[SlotAssetServer] close 失敗: $e');
      }
    }
  }

  String? get _baseUrl =>
      _server == null ? null : 'http://127.0.0.1:${_server!.port}/';

  Future<void> _handle(HttpRequest req) async {
    final root = _root;
    if (root == null) {
      req.response.statusCode = HttpStatus.serviceUnavailable;
      await req.response.close();
      return;
    }
    // 路徑穿越防護：解出目標後必須仍在 root 內
    final rawPath = req.uri.path;
    final decoded = Uri.decodeComponent(rawPath);
    // [實錾修正 2026-11-30] 剝掉「全部」前導斜線——實錾發現 client 打
    // '//x.js'（多斜線）時 dart:io 把 path 吃成空字串、多斜線格式不一，
    // 統一在這裡歸一化。空路徑＝根請求→index.html。
    var rel = decoded.replaceAll(RegExp(r'^/+'), '');
    if (rel.isEmpty) rel = 'index.html';
    if (rel.contains('..')) {
      req.response.statusCode = HttpStatus.forbidden;
      await req.response.close();
      return;
    }
    final f = File('${root.path}/$rel');
    if (!f.existsSync() || !f.isAbsolute) {
      // 目錄請求 → 嘗試 index.html
      final idx = File('${root.path}/${rel.isEmpty ? '' : '$rel/'}index.html');
      if (!idx.existsSync()) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }
      await _serve(idx, req);
      return;
    }
    await _serve(f, req);
  }

  Future<void> _serve(File f, HttpRequest req) async {
    try {
      final bytes = await f.readAsBytes();
      req.response.headers.contentType = _mime(f.path);
      // 允許 module script：same-origin 不需要 CORS header，但明確標 no-store
      // 避免舊 asset 快取殘留（插槽重裝後立即生效）
      req.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      req.response.add(bytes);
      await req.response.close();
    } catch (e) {
      debugPrint('[SlotAssetServer] serve 失敗 ${f.path}: $e');
      req.response.statusCode = HttpStatus.internalServerError;
      await req.response.close();
    }
  }

  ContentType _mime(String path) {
    final p = path.toLowerCase();
    if (p.endsWith('.html') || p.endsWith('.htm')) {
      return ContentType.html;
    }
    if (p.endsWith('.js') || p.endsWith('.mjs')) {
      return ContentType('text', 'javascript', charset: 'utf-8');
    }
    if (p.endsWith('.css')) {
      return ContentType('text', 'css', charset: 'utf-8');
    }
    if (p.endsWith('.json')) return ContentType.json;
    if (p.endsWith('.svg')) {
      return ContentType('image', 'svg+xml');
    }
    if (p.endsWith('.png')) return ContentType('image', 'png');
    if (p.endsWith('.jpg') || p.endsWith('.jpeg')) {
      return ContentType('image', 'jpeg');
    }
    if (p.endsWith('.gif')) return ContentType('image', 'gif');
    if (p.endsWith('.woff2')) {
      return ContentType('font', 'woff2');
    }
    if (p.endsWith('.wasm')) {
      return ContentType('application', 'wasm');
    }
    return ContentType.binary;
  }
}
