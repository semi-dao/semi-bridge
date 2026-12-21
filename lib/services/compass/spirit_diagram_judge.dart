// spirit_diagram_judge.dart
// 🧭 羅盤精靈視覺結構性判定 — 第二刀：精靈提權畫圖表工具
// （Blue 拍板 2026-11-27 方案：決策交羅盤精靈，agent 不用自己判斷
// 「何時該畫圖」——精靈=工具管家單一真相源）
//
// 背景（畫圖本能戰線第八輪閉環後的觸發鏈改造）：
//   舊鏈：agent_loop 的 _analysisIntent 詞表 + 畫圖收尾令 nudge——
//   詞表追不完新句式、nudge 是亡羊補牢。
//   新鏈：每輪 userMessage 先進精靈做視覺結構性判定（本地確定性：
//   詞表 regex 匹配，不依賴模型自由心證）→ 命中 → 畫圖表工具卡
//   提權（canvas_add_diagram 完整用法醒目注入）遞給 agent。
//
// 判定寬鬆是設計意圖（Blue 拍板）：名詞側獨立命中即提權，蓋住
// _analysisIntent 追不到的句式（「把這攤開來看」「這中間的關係是什麼」）。
// 動詞側「畫/繪」仍須搭配圖字（防「畫一隻貓」類生圖請求誤提結構圖）。
//
// 對齊 11-26 拍板「prompt 只注一句、精靈遞工具」正統設計
// （slot_spirit.dart 同款紀律）：判定邏輯全收本檔，agent_loop 只留掛縫。
// fail-open 全包：判定掛了＝回未命中＝照舊走 _analysisIntent 詞表，零回歸。

import 'package:flutter/foundation.dart';

/// 精靈一輪判定的產出
class SpiritDiagramVerdict {
  /// 本輪是否該畫圖表（提權畫圖表工具卡）
  final bool shouldDraw;

  /// 提權注入文本（shouldDraw=false 時恆為 null）
  final String? promptHint;

  const SpiritDiagramVerdict._(this.shouldDraw, this.promptHint);

  const SpiritDiagramVerdict.no() : this._(false, null);

  factory SpiritDiagramVerdict.yes() => const SpiritDiagramVerdict._(
        true,
        '\n\n---\n\n# 🧭 羅盤精靈提示（本輪）\n'
        '本輪適合畫結構圖：查證後用 canvas_add_diagram 出 Mermaid，'
        '別只用文字描述結構。',
      );
}

/// 羅盤精靈的視覺結構性判定（純靜態、本地確定性、fail-open 全包）
class SpiritDiagramJudge {
  SpiritDiagramJudge._();

  /// 結構名詞——語意上「有結構可看」。獨立命中即提權（寬鬆設計意圖）。
  static final RegExp _structuralNouns = RegExp(
    r'依賴|相依|關係|關聯|關連|架構|結構|流程|圖表|鏈路|圖譜|拓撲|拓扑'
    r'|演進|狀態|層次|階層|脈絡|骨架|全貌|比較|對照|盤根',
  );

  /// 結構動詞——「把隱藏結構攤到人前」類動作，獨立命中即提權。
  /// 刻意不含「畫/展示」（見 _drawDiagram：須搭配圖字防誤觸）。
  static final RegExp _structuralVerbs = RegExp(
    r'攤開|铺開|鋪開|拆開|拆开|拆解|分解|條列|拉出|梳理|盤點|盤整|釐清'
    r'|檢視|稽核|看懂|看穿|條理',
  );

  /// 畫圖動詞——「畫/繪 × 圖」近距共現（同 _analysisIntent 该款，
  /// 但此處只是補充通道：名詞側「圖表/結構圖」等已由 _structuralNouns 覆蓋）
  static final RegExp _drawDiagram = RegExp(r'(畫|绘|繪).{0,6}圖');

  /// 一輪判定入口：userMessage → 該不該把畫圖表工具卡提權遞給 agent。
  ///
  /// 判定規則（本地確定性，無 LLM、無網路）：
  ///   ① 結構名詞命中（獨立命中，寬鬆）→ 提權
  ///   ② 結構動詞命中（獨立命中）→ 提權
  ///   ③ 畫×圖近距共現 → 提權
  ///   ④ 三者皆無（純聊天）→ 零提權、零注入
  ///
  /// fail-open：任何異常回傳未命中（agent_loop 側照舊走 _analysisIntent）。
  static SpiritDiagramVerdict judge(String userMessage) {
    try {
      if (userMessage.trim().isEmpty) return const SpiritDiagramVerdict.no();
      if (_structuralNouns.hasMatch(userMessage) ||
          _structuralVerbs.hasMatch(userMessage) ||
          _drawDiagram.hasMatch(userMessage)) {
        return SpiritDiagramVerdict.yes();
      }
      return const SpiritDiagramVerdict.no();
    } catch (e) {
      debugPrint('[SpiritDiagramJudge] 判定異常（fail-open 未命中）: $e');
      return const SpiritDiagramVerdict.no();
    }
  }
}
