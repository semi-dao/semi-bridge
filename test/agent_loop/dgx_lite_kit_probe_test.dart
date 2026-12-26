// dgx_lite_kit_probe_test.dart
// [刀D 2026-12-26 dgx 全面功能] 配備面量測真測（A 刀第一步：先量再修）。
//
// 病例（event_ledger rowid 746，2026-12-26 22:07 活體考卷）：
//   「用終端機列出 ~/Downloads 最近修改的 5 個檔案，各標註修改時間」
//   → 模型誠實拒答「我沒有辦法真的幫你跑終端機指令」。
//
// 主 session 假說：run_terminal 分數 <0.5 落選 → kit 沒它 → 拒答正確。
// 但 causal_ledger id=21239（tool_search_shadow，同一 turn_id）記：
//   「挑了 78 個 [desktop_files、run_terminal、write_export_file]」
// → run_terminal 是 top1，kit 有 78 把——kit 不是太薄，是太肥。
//
// 本測試用**真 EG2 端點**（127.0.0.1:18890，EmbeddingService 唯一血型路）
// 跑 topToolsFor，把所有活躍工具的分數排序印出來＋驗 kit 大小。
// EG2 不在時整組 skip（標記 skip，不失敗——量測測不該因環境紅）。
//
// 用法：flutter test test/agent_loop/dgx_lite_kit_probe_test.dart
// 輸出看「[刀D 量測]」開頭的 print 行。

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bridge_app/services/agent_loop/agent_tool_registry.dart';
import 'package:bridge_app/services/agent_loop/agent_loop_tools/tool_seek_tool.dart';
import 'package:bridge_app/services/brain_container/embedding/embedding_service.dart';
import 'package:bridge_app/services/bridge_action_executor.dart';

void main() {
  // 不綁 TestWidgetsFlutterBinding——它的 HttpOverrides 會把所有
  // HttpClient 呼叫換成回 400 的 mock（flutter_test 預設行為），真 EG2
  // 連線直接被掐死。本測試純量測、不碰 widget，用 HttpOverrides.global =
  // null 明確還原真網路。
  HttpOverrides.global = null;
  TestWidgetsFlutterBinding.ensureInitialized();
  // ensureInitialized 後 binding 又裝回 mock client——再壓一次。
  HttpOverrides.global = null;

  const caseMsg = '用終端機列出 ~/Downloads 最近修改的 5 個檔案，各標註修改時間';
  const chatMsg = '今天心情不好';
  const eg2Endpoint = EmbeddingService.eg2Endpoint; // http://127.0.0.1:18890

  Future<bool> eg2Alive() async {
    try {
      // 探活走 /models（回應含模型檔名 embeddinggemma-2）——新版
      // llama-server /props 不帶 model_path，改以 /v1/models 判。
      final req = await HttpClient()
          .getUrl(Uri.parse('$eg2Endpoint/v1/models'))
          .timeout(const Duration(seconds: 2));
      final res = await req.close().timeout(const Duration(seconds: 2));
      final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 2));
      return body.contains('embeddinggemma-2');
    } catch (_) {
      return false;
    }
  }

  /// 真 EG2 嵌入函式——與 Eg2Backend.embedTexts 同協議（POST /embeddings
  /// content:[str]），直接注入 EmbeddingService.debugQueryEmbedOverride，
  /// 讓 topToolsFor 走真向量（不是 fallback 關鍵字計數）。
  Future<List<double>> realEg2(String q) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5)
      ..userAgent = 'bridge-eg2-client/1.0';
    final req = await client.postUrl(Uri.parse('$eg2Endpoint/embeddings'));
    req.headers.contentType = ContentType.json;
    final clamped = q.length > 700 ? q.substring(0, 700) : q;
    req.write(jsonEncode({'content': [clamped]}));
    final res = await req.close().timeout(const Duration(seconds: 60));
    final body = await res.transform(utf8.decoder).join();
    client.close();
    final decoded = jsonDecode(body);
    final List<dynamic> list;
    if (decoded is Map<String, dynamic>) {
      list = decoded['data'] as List<dynamic>? ?? [];
    } else if (decoded is List) {
      list = decoded;
    } else {
      throw StateError('EG2 回應格式異常');
    }
    var emb = (list.first as Map<String, dynamic>)['embedding'] as List<dynamic>;
    if (emb.isNotEmpty && emb.first is List) emb = emb.first as List<dynamic>;
    return emb.map((e) => (e as num).toDouble()).toList();
  }

  group('[刀D 量測] topToolsFor 真 EG2 分數表', () {
    late bool alive;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      alive = await eg2Alive();
      if (alive) {
        EmbeddingService.instance.resetEmbedQueryRunsForTest();
        EmbeddingService.debugQueryEmbedOverride = realEg2;
      }
    });

    tearDown(() {
      EmbeddingService.debugQueryEmbedOverride = null;
      EmbeddingService.instance.resetEmbedQueryRunsForTest();
    });

    test('病例句：各工具分數表＋kit 大小（量測實據）', () async {
      if (!alive) {
        markTestSkipped('EG2 端點 $eg2Endpoint 不在——量測需要真嵌入');
        return;
      }
      final registry = AgentToolRegistry.withDefaults(
        bridgeActionExecutor: BridgeActionExecutor(),
        brainContainerService: null,
      );
      final seek = CompassToolSeekTool(registry);
      await seek.warmup();

      final kit = await seek.topToolsFor(caseMsg, relativeBand: 0.05);
      final names = kit.map((t) => t.name).toList();
      // ignore: avoid_print
      print('[刀D 量測] 病例句 kit 大小=${kit.length}');
      // ignore: avoid_print
      print('[刀D 量測] kit 前 10=${names.take(10).join(", ")}');
      // ignore: avoid_print
      print('[刀D 量測] run_terminal 在 kit: ${names.contains("run_terminal")}');
      // 量 kit 描述總長（＝塞進 lite prompt 的「配備區」字數）
      final kitChars = kit.map((t) => t.toFullDescription().length).fold<int>(0, (a, b) => a + b);
      // ignore: avoid_print
      print('[刀D 量測] kit toFullDescription 總字數=$kitChars');

      // ── 分數表（量測核心）：對每個活躍工具算 cosine，排序印出 ──
      final qv = await EmbeddingService.instance.embedQuery(caseMsg);
      final rows = <MapEntry<String, double>>[];
      for (final t in registry.active) {
        if (t.name == seek.name) continue;
        final tv = await realEg2('${t.name}：${t.description}');
        var dot = 0.0, na = 0.0, nb = 0.0;
        final len = qv.length < tv.length ? qv.length : tv.length;
        for (var i = 0; i < len; i++) {
          dot += qv[i] * tv[i];
          na += qv[i] * qv[i];
          nb += tv[i] * tv[i];
        }
        final cs = (na == 0 || nb == 0) ? 0.0 : dot / (math.sqrt(na) * math.sqrt(nb));
        rows.add(MapEntry(t.name, cs));
      }
      rows.sort((a, b) => b.value.compareTo(a.value));
      // ignore: avoid_print
      print('[刀D 量測] ── 病例句分數表（EG2 cosine，N=${rows.length}）──');
      for (var i = 0; i < rows.length; i++) {
        final inKit = names.contains(rows[i].key);
        // ignore: avoid_print
        print('[刀D 量測] ${i.toString().padLeft(2)} ${rows[i].key.padRight(28)} '
            '${rows[i].value.toStringAsFixed(3)}${inKit ? "  ← kit" : ""}');
      }
      final inKitScores = rows.where((r) => names.contains(r.key)).map((r) => r.value).toList();
      if (inKitScores.isNotEmpty) {
        // ignore: avoid_print
        print('[刀D 量測] kit 分數範圍=${inKitScores.first.toStringAsFixed(3)}'
            '~${inKitScores.last.toStringAsFixed(3)}');
      }
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('純聊天句：kit 不應膨脹（安全網不觸發的基線）', () async {
      if (!alive) {
        markTestSkipped('EG2 端點不在');
        return;
      }
      final registry = AgentToolRegistry.withDefaults(
        bridgeActionExecutor: BridgeActionExecutor(),
        brainContainerService: null,
      );
      final seek = CompassToolSeekTool(registry);
      await seek.warmup();
      final kit = await seek.topToolsFor(chatMsg, relativeBand: 0.05);
      // ignore: avoid_print
      print('[刀D 量測] 聊天句 kit 大小=${kit.length} '
          '(${kit.map((t) => t.name).join(", ")})');
      // 聊天句分數分佈（決定相對門檻 gap 用）
      final qv = await EmbeddingService.instance.embedQuery(chatMsg);
      final scores = <double>[];
      for (final t in registry.active) {
        if (t.name == seek.name) continue;
        final tv = await realEg2('${t.name}：${t.description}');
        var dot = 0.0, na = 0.0, nb = 0.0;
        final len = qv.length < tv.length ? qv.length : tv.length;
        for (var i = 0; i < len; i++) {
          dot += qv[i] * tv[i];
          na += qv[i] * qv[i];
          nb += tv[i] * tv[i];
        }
        scores.add((na == 0 || nb == 0) ? 0.0 : dot / (math.sqrt(na) * math.sqrt(nb)));
      }
      scores.sort((a, b) => b.compareTo(a));
      // ignore: avoid_print
      print('[刀D 量測] 聊天句分數 top1=${scores.first.toStringAsFixed(3)} '
          'top5=${scores[4].toStringAsFixed(3)} top10=${scores[9].toStringAsFixed(3)} '
          'min=${scores.last.toStringAsFixed(3)}');
    }, timeout: const Timeout(Duration(minutes: 5)));
  });
}
