// write_export_file 工具——指定路徑寫檔（Blue 令 2026-11-30，T2 工作流實戰缺口）
//
// 病例（T2-1 22:27）：agent 想把週摘要存到 ~/Documents/bridge_exports/，
// 查證後宣判——create_document 無路徑參數、run_terminal 白名單無寫檔指令
// （cat/ls/grep/find/git/dart/flutter/wc 而已）。它誠實紅字停在邊界，
// 但這是引擎側缺口不是 agent 缺陷：使用者要「真的拿到檔案」。
//
// 設計（安全邊界）：
// - 只准寫 `~/Documents/bridge_exports/`（匯出家）底下的相對路徑
// - 檔名不得含 .. 或絕對路徑（防逃逸）
// - 寫後回讀驗證（檔案存在＋size）——「寫成功≠驗證成功」鐵律
// - 不覆蓋既有檔案除非 overwrite:true（預設拒絕——寧紅字）

import 'dart:io';

import '../agent_tool.dart';

class WriteExportFileTool extends AgentTool {
  WriteExportFileTool();

  static final Directory _root =
      Directory('${Platform.environment['HOME']}/Documents/bridge_exports');

  @override
  String get name => 'write_export_file';

  @override
  String get description =>
      '把文字內容寫成檔案到匯出家（~/Documents/bridge_exports/）底下。'
      '每週摘要、報告、匯出物落地用。只收相對路徑（例：weekly_chat_summary_2026-11-23.md）'
      '——寫入後會回讀驗證檔案真的存在。';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
        AgentToolParamSpec(
          name: 'relativePath',
          description: '相對於匯出家的檔名（可含子資料夾，會自動建立）。',
          required: true,
        ),
        AgentToolParamSpec(
          name: 'content',
          description: '檔案完整文字內容。',
          required: true,
        ),
        AgentToolParamSpec(
          name: 'overwrite',
          description: '既有檔案要不要覆蓋（預設 false＝拒絕覆蓋，紅字回報）。',
          required: false,
        ),
      ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final rel = args['relativePath']?.toString() ?? '';
    final content = args['content']?.toString() ?? '';
    final overwrite = args['overwrite']?.toString() == 'true';

    if (rel.isEmpty) {
      return AgentToolResult.failure('relativePath 不可空。');
    }
    if (content.isEmpty) {
      return AgentToolResult.failure('content 不可空（空檔案沒有意義）。');
    }
    // 防逃逸：絕對路徑／.. 一律拒
    if (rel.startsWith('/') || rel.contains('..')) {
      return AgentToolResult.failure(
          '相對路徑不可含絕對路徑或 ..（安全邊界：只能寫匯出家底下）。');
    }

    try {
      if (!_root.existsSync()) _root.createSync(recursive: true);
      final target = File('${_root.path}/$rel');
      if (target.existsSync() && !overwrite) {
        return AgentToolResult.failure(
            '檔案已存在：$rel。要覆蓋請帶 overwrite:true。');
      }
      // 子資料夾自動建立
      final dir = target.parent;
      if (!dir.existsSync()) dir.createSync(recursive: true);
      target.writeAsStringSync(content);

      // [寫成功≠驗證成功] 回讀驗證——消費者將來讀的那條面
      final exists = target.existsSync();
      final size = exists ? target.lengthSync() : 0;
      if (!exists || size == 0) {
        return AgentToolResult.failure(
            '寫入後回讀驗證失敗：$rel 不存在或 0 byte。');
      }
      return AgentToolResult.success(
          '已寫入並驗證：~/Documents/bridge_exports/$rel'
          '（$size bytes）。');
    } catch (e) {
      return AgentToolResult.failure('寫入失敗：$e');
    }
  }
}
