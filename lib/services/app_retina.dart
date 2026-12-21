/// AppRetina — 全域視網膜
///
/// [教練 Agent 2026-08-22 使用者] 「無論我停在哪邊你都可以看得很清楚」——
/// 整個 App 的畫面（不只畫布）都包在 app.dart 根部的 RepaintBoundary
/// 裡。任何頁面：首頁、畫布、大腦圖譜、設定、對話——都能拍。
///
/// 與畫布視網膜（/screenshot、/render_layer）的關係：
/// - /render_layer：畫布渲染層的「向量版」（ActualSizeCache 直讀）
/// - /app_view：整個 App 的「像素版」（全域 RepaintBoundary）
/// - 未來：全 App 的結構化感知（widget 樹摘要）可再加

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/material.dart';

class AppRetina {
  AppRetina._();

  static final GlobalKey rootKey = GlobalKey();

  /// 拍前等一幀的等待上限。逾時情境（視窗被遮蔽/引擎暫停出幀/測試
  /// fake-async 幀不推進）降級直接拍現有層內容，不卡死拍照路徑。
  /// 測試可注入縮短（避免 AutomatedTestBinding 下 endOfFrame 永不到來）。
  static Duration freshFrameTimeout = const Duration(milliseconds: 800);

  /// 拍下整個 App 畫面（base64 PNG）
  ///
  /// 回傳 null 表示 App 尚未渲染。
  ///
  /// [freshOnly]（預設 true）：拍前先推進並等待一幀渲染完成，確保抓到
  /// 「當下畫面」而非「上次合成的層內容」。[RenderRepaintBoundary.toImage]
  /// 抓的是 boundary 層目前記錄的內容——若兩次拍照落在同一渲染幀之間、
  /// 或引擎暫停出幀（視窗遮蔽/背景節流），會拿到重複的舊幀（stale frame，
  /// 夜戰 2026-11-26 AppRetina 鑑識案）。freshOnly=false 可跳過等幀（快拍）。
  static Future<String?> capture({double pixelRatio = 1.5, bool freshOnly = true}) async {
    final ctx = rootKey.currentContext;
    if (ctx == null) return null;
    final ro = ctx.findRenderObject();
    if (ro is! RenderRepaintBoundary) return null;
    final boundary = ro;
    try {
      if (freshOnly) await _waitForNextFrame();
      final image = await boundary.toImage(pixelRatio: pixelRatio);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return null;
      image.dispose();
      return base64Of(byteData);
    } catch (_) {
      return null;
    }
  }

  /// 拍前推進一幀：ensureVisualUpdate 排幀 → endOfFrame 等它畫完。
  /// 逾時或 binding 不可用時降級（回傳即可，callers 繼續拍現有內容）。
  static Future<void> _waitForNextFrame() async {
    try {
      final binding = SchedulerBinding.instance;
      binding.ensureVisualUpdate();
      await binding.endOfFrame.timeout(freshFrameTimeout);
    } catch (_) {
      // 降級：拍上次合成幀——它是最新一次 paint 的結果，內容仍正確，
      // 只是不保證是「剛剛這一幀」。有圖 > 卡死。
    }
  }

  static String base64Of(ByteData data) {
    return base64Encode(data.buffer.asUint8List());
  }
}
