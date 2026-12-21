// wall_rules 工具——[2026-12-02 Blue 令] 此刻牆自然語言排版框架的 agent 手。
//
// 驗收標準（Blue 原話）：「小橋可以透過我們的自然語言調配出我們要的版面」。
// 分工：語意翻譯（自然語言→參數）由 agent 負責；本工具只管收參數、
// 校驗、寫盤、觸發即時重畫（NowWallRules 輪詢 notifyListeners）。
//
// 掛載範圍：桌面首頁的全域對話／NativeAgentLoop（此刻牆只在桌面端有意義）。
import 'dart:convert';

import '../../now/now_wall_rules.dart';
import '../agent_tool.dart';

class WallRulesTool extends AgentTool {
  WallRulesTool();

  @override
  String get name => 'wall_rules';

  @override
  String get description =>
      '讀取或調整「此刻牆」版面規則並即時重畫（layout/get/patch/reset/revert）。'
      '使用者用自然語言描述想要的版面時，先 layout 看現況，再 patch 交要改的參數。'
      '改動 2 秒內反映到畫面，不用重啟。${NowWallRules.schemaDoc}';

  @override
  List<AgentToolParamSpec> get paramSpecs => [
        AgentToolParamSpec(
          name: 'action',
          description: 'get=讀現況｜patch=套用參數（帶 rules 物件）｜'
              'reset=回預設基線｜revert=回上一次寫盤前的版本',
          required: true,
        ),
        AgentToolParamSpec(
          name: 'rules',
          description: 'patch 時的參數物件，只交要改的鍵，例：'
              '{"bigImageWidthMin":0.55,"smallImageCount":1,"memo":"圖再大"}',
          required: false,
        ),
      ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final action = (args['action'] ?? 'get').toString();
    switch (action) {
      case 'get':
        return AgentToolResult.success(
            '此刻牆現行規則：\n'
            '${const JsonEncoder.withIndent('  ').convert(NowWallRules.instance.toJson())}\n'
            '${NowWallRules.schemaDoc}');
      case 'patch':
        // [wall_rules ✗×10 修復 2026-12-04] q38n 常把 rules 丟成
        // JSON 字串（"rules": "{\"tourbillonSizeRatio\":0.7}"）而非物件——
        // 舊碼 is! Map 直接判死，連敗 10 次病例（懸浮窗「請繼續」輪）。
        // 容錯：字串就先 jsonDecode 再用，解不開才報錯。
        var rules = args['rules'];
        if (rules is String && rules.trim().isNotEmpty) {
          try {
            rules = jsonDecode(rules);
          } catch (_) {}
        }
        if (rules is! Map) {
          return AgentToolResult.failure(
              'patch 需要 rules 物件（只交要改的鍵）。${NowWallRules.schemaDoc}');
        }
        final before = NowWallRules.instance.toJson();
        final msg = await NowWallRules.patchAndSave(
            Map<String, dynamic>.from(rules));
        final after = NowWallRules.instance.toJson();
        final changed = before.entries
            .where((e) => '${after[e.key]}' != '${e.value}')
            .map((e) => '${e.key}: ${e.value} → ${after[e.key]}')
            .join('\n');
        return AgentToolResult.success(
            '$msg\n實際變更：\n${changed.isEmpty ? '（參數超出界內或被忽略，現況不變）' : changed}');
      case 'reset':
        final msg = await NowWallRules.patchAndSave(NowWallRules.defaults);
        return AgentToolResult.success('已回預設基線。$msg');
      case 'revert':
        final msg = await NowWallRules.revertToPrev();
        return msg == null
            ? AgentToolResult.failure('沒有上一版可回（只寫過一次盤）。')
            : AgentToolResult.success(msg);
      default:
        return AgentToolResult.failure(
            'action 不明：$action（可用：get/patch/reset/revert）');
    }
  }
}
