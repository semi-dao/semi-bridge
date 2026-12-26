// hermes_task_migration.dart
// [第二環方案B 2026-11-24 Blue 拍板] Hermes 任務 → 橋樑 App 一鍵鏡像遷移
//
// 三決策落點（Blue 2026-11-24 拍板，詳 /tmp/task_migration_spec.md §6）：
//   ① 載體＝畫布 schedule 節點（補完第一環斷掉的「pending→節點」最后一公里）
//   ② 方案B＝Hermes 續跑、Bridge 鏡像遙控——鏡像卡一律帶
//      props {mirrored:true, hermesJobId:<id>, executionEngine:'hermes'}
//      ＋ paused:true（鏡像不執行，零雙跑）
//      ✅ [P0-1 2026-12-02 已升級] schedule_engine.shouldFire 已補 paused 硬攔截
//      （引擎層閘：true/'true'/'1' 字串变體全擋；fireNow 手動▶不经此閘=人工放行）。
//      雙保險：執行權留在 Hermes 的約定 ＋ 引擎層硬閘。原「shouldFire 不看 paused」
//      註記自 ba54a458 起失實，退役。（J1 e291f8c1 daemon 側另有 paused/enabled 閘。）
//   ③ 原 job 保留不動（jobs.json 唯讀）；單條「真下架」是進階選項，
//      走 ScheduleRegistry.setJobEnabled 合法寫通道（只動 enabled/state 兩欄）
//
// 鐵則（承接第一環 hermes_migration_service.dart）：
//   - 掃描→勾選→逐項執行（進度回調）→報告 migration_report_v2.json，寧紅字不靜默
//   - 冪等：以 hermesJobId 為錨點，重跑＝UPDATE params，絕不新建第二份鏡像
//   - jobs.json 唯讀（唯一寫通道＝unmirror 的「真下架」復原，經 ScheduleRegistry）
//   - 路徑零 hardcode：jobs.json 走 ScheduleRegistry.jobsPath（override 可注入）
//
// 管線：
//   scan()      → 逐條分級（mirror/displayOnly/deactivate）＋ preflight（cron 可譯性試跑）
//   applyMirror → 專屬鏡像畫布上建 schedule→llm→output 三節點鏈（setCanvasProps 正規管線）
//   syncMirrors → 每 5min 用 ScheduleRegistry cache 刷新 nextRun/lastRun（漂移自癒）

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bridge_app/models/entity_graph/canvas_props.dart'; // CanvasEntry
import 'package:bridge_app/models/entity_graph/entity.dart';
import 'package:bridge_app/services/canvas_store.dart';
import 'package:bridge_app/services/digital_asset_registry_store.dart';
import 'package:bridge_app/services/entity_graph/entity_graph_service.dart';
import 'package:bridge_app/services/memory_store.dart';
import 'package:bridge_app/services/project_door_store.dart';
import 'package:bridge_app/services/schedule_registry.dart';
import 'package:flutter/foundation.dart';

/// 鏡像畫布固定標題（冪等錨點：重跑先按標題找回同一張畫布）
const String kTaskMirrorCanvasTitle = '任務面板（Hermes 鏡像）';

/// 單條 Hermes job 的遷移掃描結果
class TaskMigrationItem {
  final String jobId; // Hermes 12-hex id
  final String name;
  final String detail; // 排程人話＋執行形態
  final String disposition; // mirror | displayOnly | deactivate
  final String reason; // 處置原因（寧紅字——每條必有）
  final bool enabled; // jobs.json enabled
  final bool promptType; // 純 prompt 型（可鏡像的標的）
  final List<String> warnings; // 降級警告（工具面/推送通道等，標黃紅）
  final Map<String, dynamic>? translatedParams; // preflight 譯後的 schedule params
  final bool preflightOk; // cron/interval/once 可譯性
  bool selected; // 使用者勾選（預設=處置建議）

  /// applyMirror 成功後回填（進度報告與跳轉畫布用）
  String? scheduleNodeId;
  String? canvasId;

  TaskMigrationItem({
    required this.jobId,
    required this.name,
    required this.detail,
    required this.disposition,
    required this.reason,
    required this.enabled,
    required this.promptType,
    this.warnings = const [],
    this.translatedParams,
    this.preflightOk = false,
    this.selected = false,
  });
}

/// 第二環遷移報告（第一環同款 schema：逐項 done/failed/skipped＋原因，寧紅字）
class TaskMigrationReport {
  final DateTime executedAt;
  final List<({String id, String title, String disposition, String status, String note})>
      results;
  final int doneCount;
  final int failedCount;
  final int skippedCount;

  TaskMigrationReport({
    required this.executedAt,
    required this.results,
    required this.doneCount,
    required this.failedCount,
    required this.skippedCount,
  });

  Map<String, dynamic> toJson() => {
        'schema': 'bridge.task_migration.v2',
        'executedAt': executedAt.toIso8601String(),
        'engine': 'mirror(B)——Hermes 續跑，Bridge 鏡像不執行',
        'doneCount': doneCount,
        'failedCount': failedCount,
        'skippedCount': skippedCount,
        'results': [
          for (final r in results)
            {
              'id': r.id,
              'title': r.title,
              'disposition': r.disposition,
              'status': r.status,
              'note': r.note,
            },
        ],
      };
}

/// 第二環任務遷移服務——掃描 / 鏡像套用 / 漂移自癒同步
/// [graphFactory] 注入畫布圖層（測試用 in-memory EntityGraphService）。
/// [reportOverridePath] 報告輸出路徑注入（測試指暫存目錄，驗「寧紅字」落盤）。
class HermesTaskMigration {
  HermesTaskMigration({
    EntityGraphService Function()? graphFactory,
    String? reportOverridePath,
  })  : _graphFactory = graphFactory ?? _defaultGraph,
        _reportPath = reportOverridePath;

  final EntityGraphService Function() _graphFactory;
  final String? _reportPath;
  Timer? _syncTimer;

  static EntityGraphService _defaultGraph() =>
      EntityGraphService.withSqliteCanvasStore(
        memoryStore: MemoryStore(),
        doorStore: ProjectDoorStore(),
        assetStore: DigitalAssetRegistryStore(),
      );

  static String get _home =>
      Platform.environment['HOME'] ?? Directory.systemTemp.path;

  // ═══════════════════════════════════════════════════════════
  //  1. 掃描（唯讀 jobs.json——真檔禁寫）
  // ═══════════════════════════════════════════════════════════

  /// 讀 jobs.json（ScheduleRegistry 現成讀法，jobsPathOverride 模式）
  /// → 逐條分級＋preflight。不寫任何東西。
  Future<List<TaskMigrationItem>> scan() async {
    final items = <TaskMigrationItem>[];
    List<Map<String, dynamic>> jobs;
    try {
      final file = File(ScheduleRegistry.jobsPath);
      if (!file.existsSync()) {
        debugPrint('[TaskMigration] jobs.json 不存在：${ScheduleRegistry.jobsPath}');
        return items;
      }
      final decoded = jsonDecode(file.readAsStringSync());
      final raw = decoded is Map
          ? (decoded['jobs'] as List? ?? [])
          : (decoded as List? ?? []);
      jobs = raw.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    } catch (e) {
      // 寧紅字：讀不到就如實回報（回空清單，UI 顯示掃描失敗），不假成功
      debugPrint('[TaskMigration] 讀 jobs.json 失敗: $e');
      return items;
    }

    for (final j in jobs) {
      final id = j['id']?.toString() ?? '';
      final name = (j['name'] as String? ?? '(未命名)').trim();
      final enabled = j['enabled'] as bool? ?? true;
      final script = (j['script'] as String? ?? '').trim();
      final prompt = (j['prompt'] as String? ?? '').trim();
      final noAgent = j['no_agent'] == true;
      final deliver = j['deliver']?.toString() ?? '';
      final schedule = j['schedule'];

      // ── preflight：schedule 可譯性（cron 語法丟 matchCron 試跑 /
      //    interval→cron 轉換 / once 落地成絕對時間）
      final translated = translateSchedule(schedule);
      final preflightOk = translated != null;

      // ── 分級（沿用 hermes_migration_service.dart L204-216 處置規則）
      String disposition;
      String reason;
      final warnings = <String>[];
      final promptType = script.isEmpty && !noAgent && prompt.isNotEmpty;

      if (!enabled) {
        disposition = 'deactivate'; // 停用殭屍：清單可見但預設不勾
        reason = '已停用（jobs.json enabled=false），預設不遷';
      } else if (script.isNotEmpty || noAgent) {
        disposition = 'displayOnly'; // 看門狗／腳本型：不搬執行權，只搬顯示＋開關
        disposition = _infraDisposition(name);
        reason = script.isNotEmpty
            ? '綁 Hermes 腳本（$script），App 端無 script 執行器——鏡像不執行，僅顯示＋遙控開關'
            : 'no_agent 純腳本型——鏡像不執行，僅顯示＋遙控開關';
      } else if (!preflightOk) {
        disposition = 'displayOnly';
        reason = '排程語法超出 Bridge 解析器子集（preflight 紅字），僅顯示';
      } else {
        disposition = 'mirror'; // prompt 型＋語法可譯——一鍵鏡像標的（P0）
        reason = '生成型 prompt 任務，排程可直譯——鏡像進畫布（不執行）';
      }

      // 誠實降級標籤（第一環 SensitiveContentScanner 同款精神）
      final toolsets = (j['enabled_toolsets'] as List?) ?? const [];
      if (toolsets.isNotEmpty) {
        warnings.add('⚠️ 原任務限定工具面 ${toolsets.length} 項，鏡像端無法縮小工具面');
      }
      if (deliver.startsWith('discord:')) {
        warnings.add('⚠️ 推送走 Discord 頻道，App 端無此通道（產出改進資料夾）');
      } else if (deliver == 'origin') {
        warnings.add('△ 原推送回原對話，App 端語意轉「App 內通知＋對話串」');
      }

      items.add(TaskMigrationItem(
        jobId: id,
        name: name,
        detail: _scheduleDisplay(schedule) + (enabled ? '' : '（已停用）'),
        disposition: disposition,
        reason: reason,
        enabled: enabled,
        promptType: promptType,
        warnings: warnings,
        translatedParams: translated,
        preflightOk: preflightOk,
        // 預設勾＝建議鏡像的（處置=mirror）；僅顯示/停用不預勾
        selected: disposition == 'mirror',
      ));
    }

    // 排序：建議鏡像 → 僅顯示 → 停用
    int rank(TaskMigrationItem i) => switch (i.disposition) {
          'mirror' => 0,
          'displayOnly' => 1,
          _ => 2,
        };
    items.sort((a, b) => rank(a) != rank(b)
        ? rank(a).compareTo(rank(b))
        : a.name.compareTo(b.name));
    return items;
  }

  /// Hermes schedule → 畫布 schedule 節點 params（含落地測試）。
  /// null＝不可譯（preflight 紅字）。
  ///
  /// cron 型：丟 matchCron 試跑（語法子集：* , */n a-b；`7=0` 星期日歸零）。
  /// interval 型：轉 `*/N * * * *`（N≤59；>59 分鐘超出 5-field 支援 → 紅字）。
  /// once 型：run_at 落地成絕對 date＋time（相對 once 已在 jobs.json 落地為 run_at）。
  @visibleForTesting
  static Map<String, dynamic>? translateSchedule(Object? schedule) {
    if (schedule is! Map) return null;
    final kind = schedule['kind']?.toString();
    switch (kind) {
      case 'cron':
        var expr = schedule['expr']?.toString().trim() ?? '';
        if (expr.isEmpty) return null;
        final parts = expr.split(RegExp(r'\s+'));
        if (parts.length != 5) return null;
        // 語法子集硬檢查（枚舉每欄合法值集合——比探針法嚴：
        // 段若連一個合法值都定不出來＝超出解析器子集，紅字不鏡像）
        if (!_cronFieldsParsable(parts)) return null;
        // Hermes cron 的 7=星期日語意歸零（兩引擎解析器皆 0=Sunday，7 亦被
        // 欄位上界容忍但 range 內 7 永遠不中任何時刻——顯式轉 0 防漏觸發）
        if (parts[4].contains('7')) {
          parts[4] = parts[4]
              .split(RegExp(r','))
              .map((s) => s == '7' ? '0' : (s.replaceAll('-7', '-0')))
              .join(',');
          expr = parts.join(' ');
        }
        final hour = int.tryParse(parts[1]);
        final minute = int.tryParse(parts[0]);
        return {
          'scheduleType': 'cron',
          'cronExpr': expr,
          'time': '${(minute ?? 0).toString().padLeft(2, '0')}:'
              '${(hour ?? 0).toString().padLeft(2, '0')}', // 除錯顯示用
        };
      case 'interval':
        final minutes = (schedule['minutes'] as num?)?.toInt() ??
            (schedule['every'] as num?)?.toInt();
        if (minutes == null || minutes <= 0) return null;
        if (minutes > 59) {
          // 5-field cron 小時欄表達不了 60+ 分鐘間隔 → 落地為每小時（誠實標註）
          // 1h 整（60）可譯為 0 * * * *；其餘 >59 紅字
          if (minutes == 60) {
            return {'scheduleType': 'cron', 'cronExpr': '0 * * * *', 'time': '00:00'};
          }
          return null;
        }
        return {
          'scheduleType': 'cron',
          'cronExpr': '*/$minutes * * * *',
          'time': '00:00',
        };
      case 'once':
        final at = schedule['run_at'] ?? schedule['runAt'];
        final dt = DateTime.tryParse(at?.toString() ?? '');
        if (dt == null) return null;
        final local = dt.toLocal();
        return {
          'scheduleType': 'once',
          'date': '${local.year}-${local.month.toString().padLeft(2, '0')}-'
              '${local.day.toString().padLeft(2, '0')}',
          'time': '${local.hour.toString().padLeft(2, '0')}:'
              '${local.minute.toString().padLeft(2, '0')}',
        };
      default:
        return null;
    }
  }

  /// 枚舉式欄位解析（探針法全掛時的保險）：每欄都要能還原出非空值集合
  static bool _cronFieldsParsable(List<String> parts) {
    for (var i = 0; i < 5; i++) {
      final f = parts[i];
      final max = [59, 23, 31, 12, 7][i];
      if (f == '*') continue;
      for (final seg in f.split(',')) {
        if (seg == '*') continue;
        if (seg.startsWith('*/')) {
          if (int.tryParse(seg.substring(2)) == null) return false;
          continue;
        }
        if (seg.contains('-')) {
          final r = seg.split('-');
          if (r.length != 2) return false;
          final s = int.tryParse(r[0]), e = int.tryParse(r[1]);
          if (s == null || e == null || s > e || e > max) return false;
          continue;
        }
        final n = int.tryParse(seg);
        if (n == null || n < 0 || n > max) return false;
      }
    }
    return true;
  }

  /// 第一環處置規則延伸：Hermes 基礎設施關鍵詞（ZAI/看門狗/聯賽…）連「僅顯示」
  /// 都照給（方案 B 鏡像本來就不執行）——處置名稱沿用 displayOnly。
  static String _infraDisposition(String name) {
    const infra = ['ZAI', 'Kimi brotli', 'Cron 健檢', 'Session自動清理', '看門狗', '聯賽', '三家官方'];
    for (final k in infra) {
      if (name.contains(k)) return 'displayOnly'; // 觀星台口徑：僅顯示
    }
    return 'displayOnly'; // 腳本型一律僅顯示（無 script 執行器，§2.3 ❌ 缺口）
  }

  static String _scheduleDisplay(Object? schedule) {
    if (schedule is Map) {
      final kind = schedule['kind'];
      if (kind == 'cron') return schedule['expr']?.toString() ?? 'cron';
      if (kind == 'interval') {
        final m = schedule['minutes'] ?? schedule['every'];
        return '每 $m 分鐘';
      }
      if (kind == 'once') {
        return '一次性 ${schedule['run_at'] ?? schedule['runAt'] ?? schedule['display'] ?? ''}';
      }
      return schedule['display']?.toString() ?? kind?.toString() ?? '?';
    }
    return schedule?.toString() ?? '?';
  }

  // ═══════════════════════════════════════════════════════════
  //  2. 鏡像套用（冪等：hermesJobId 錨點，UPDATE 不新建）
  // ═══════════════════════════════════════════════════════════

  /// 逐項執行勾選的鏡像／僅顯示項目。
  /// [onProgress] 每完成一項回調（done/total/title）。
  /// 失敗如實入報告（寧紅字），單項失敗不中斷整批。
  Future<TaskMigrationReport> apply(
    List<TaskMigrationItem> items, {
    void Function(int done, int total, String title)? onProgress,
  }) async {
    final selected = items.where((i) => i.selected).toList();
    final results =
        <({String id, String title, String disposition, String status, String note})>[];
    var done = 0;
    for (final item in selected) {
      onProgress?.call(done, selected.length, item.name);
      try {
        final note = await applyMirror(item);
        results.add((
          id: item.jobId,
          title: item.name,
          disposition: item.disposition,
          status: 'done',
          note: note
        ));
      } catch (e) {
        results.add((
          id: item.jobId,
          title: item.name,
          disposition: item.disposition,
          status: 'failed',
          note: e.toString()
        ));
      }
      done++;
      onProgress?.call(done, selected.length, item.name);
    }

    final report = TaskMigrationReport(
      executedAt: DateTime.now(),
      results: results,
      doneCount: results.where((r) => r.status == 'done').length,
      failedCount: results.where((r) => r.status == 'failed').length,
      skippedCount: results.where((r) => r.status == 'skipped').length,
    );
    try {
      final f = File(_reportPath ??
          '$_home/Library/Application Support/<APP_SUPPORT_DIR>/migration_report_v2.json');
      await f.parent.create(recursive: true);
      await f.writeAsString(
          const JsonEncoder.withIndent('  ').convert(report.toJson()));
    } catch (e) {
      debugPrint('[TaskMigration] 報告寫檔失敗: $e');
    }
    return report;
  }

  /// 單一 job → 鏡像三節點鏈（schedule→llm→output）進「任務面板（Hermes 鏡像）」畫布。
  ///
  /// 冪等：先按 props.hermesJobId 找既有 schedule 鏡像節點——
  ///   有＝UPDATE params（排程/prompt/label，保留 paused 現值：使用者手動上/下線不被覆寫）
  ///   無＝新建三節點鏈＋depends 連線（正規管線 setCanvasProps＋addRelation）
  /// 鏡像卡一律：mirrored:true, hermesJobId, executionEngine:'hermes', paused:true。
  /// [takeOffline]＝進階「真下架」：鏡像建好后經 ScheduleRegistry 合法通道把原
  ///   Hermes job 轉 paused（回得去：unmirrorJob 可還原）。預設 false＝原 job 保留。
  Future<String> applyMirror(TaskMigrationItem item, {bool takeOffline = false}) async {
    final graph = _graphFactory();
    final params = item.translatedParams;

    // ── 冪等錨點：既有鏡像節點？
    final existing = await findMirrorNodes(graph);
    CanvasEntry? hit;
    for (final e in existing) {
      if (e.props.params['hermesJobId'] == item.jobId) {
        hit = e;
        break;
      }
    }

    late String canvasId;
    String? scheduleNodeId;
    String actionNote;

    if (hit != null) {
      // UPDATE（不新建）：只更新排程與標籤，paused 現值保留（使用者意圖優先）
      final hitProps = hit.props;
      canvasId = hitProps.canvasId ?? kTaskMirrorCanvasTitle;
      scheduleNodeId = hit.entity.id;
      final upd = Map<String, dynamic>.from(hitProps.params);
      if (params != null) {
        upd.addAll({for (final e in params.entries) e.key: e.value});
      }
      upd['title'] = item.name;
      upd['label'] = item.name;
      upd['mirrored'] = true;
      upd['hermesJobId'] = item.jobId;
      upd['executionEngine'] = 'hermes';
      await graph.setCanvasProps(hit.entity.id, hitProps.copyWith(params: upd));
      // 下游 llm prompt 同步更新（幂等重跑 prompt 改了要跟動）
      await _updateDownstreamLlm(graph, hit.entity.id, item);
      actionNote = '更新既有鏡像節點（冪等重跑，未新建）';
    } else {
      // ── 新建：專屬畫布（冪等：標題找已有）＋三節點鏈
      canvasId = await _ensureMirrorCanvas();
      final (sx, sy) = await _nextMirrorRow(graph, canvasId);

      final schedId = 'wf-mirror-${item.jobId}-s';
      final llmId = 'wf-mirror-${item.jobId}-l';
      final outId = 'wf-mirror-${item.jobId}-o';

      final slug = _slug(item.name);
      final base = Map<String, dynamic>.from(params ?? const {'scheduleType': 'daily', 'time': '09:00'});
      final schedParams = <String, dynamic>{
        ...base,
        'title': item.name,
        'label': item.name,
        'prompt': '',
        'outputFolder': 'schedule_outputs/$slug',
        // ── 方案B 身份三欄＋一律暫停（鏡像不執行、零雙跑鐵則）
        'mirrored': true,
        'hermesJobId': item.jobId,
        'executionEngine': 'hermes',
        'paused': true,
        'migratedFrom': 'hermes',
        'migratedAt': DateTime.now().toIso8601String(),
      };
      await graph.setCanvasProps(
        schedId,
        CanvasProps(
          x: sx, y: sy, canvasId: canvasId,
          nodeType: WorkflowNodeType.schedule,
          params: schedParams,
          ports: const [PortDef(name: 'output', dataType: PortDataType.text, isOutput: true)],
        ),
      );
      await graph.setCanvasProps(
        llmId,
        CanvasProps(
          x: sx + 320, y: sy, canvasId: canvasId,
          nodeType: WorkflowNodeType.llm,
          params: {
            'label': item.name,
            'prompt': item.promptType ? '' : '', // prompt 由鏡像同步帶（見下）
            'model': '',
          },
          ports: const [
            PortDef(name: 'input', dataType: PortDataType.any, isOutput: false),
            PortDef(name: 'output', dataType: PortDataType.text, isOutput: true),
          ],
        ),
      );
      await graph.setCanvasProps(
        outId,
        CanvasProps(
          x: sx + 640, y: sy, canvasId: canvasId,
          nodeType: WorkflowNodeType.output,
          params: {'label': '產出', 'displayMode': 'text'},
          ports: const [PortDef(name: 'input', dataType: PortDataType.any, isOutput: false)],
        ),
      );

      // 連線（depends + ports，同 canvas_controller.connect 正規格式）
      await graph.addRelation(EntityRelation(
        sourceId: schedId, targetId: llmId, type: RelationType.depends,
        dataType: PortDataType.text, sourcePort: 'output', targetPort: 'input',
      ));
      await graph.addRelation(EntityRelation(
        sourceId: llmId, targetId: outId, type: RelationType.depends,
        dataType: PortDataType.text, sourcePort: 'output', targetPort: 'input',
      ));

      // llm prompt 從 jobs.json 帶入（原 prompt 全文——完整工作指令書）
      await _writeLlmPrompt(graph, llmId, await _promptOfJob(item.jobId));

      actionNote = '新建鏡像三節點鏈（schedule→llm→output，一律暫停）';
    }

    item.scheduleNodeId = scheduleNodeId;
    item.canvasId = canvasId;

    // ── 進階「真下架」：原 Hermes job 經合法寫通道轉 paused（回得去）
    if (takeOffline) {
      await ScheduleRegistry.instance.setJobEnabled(item.jobId, false);
      actionNote += '；原任務已下架（可一鍵回準）';
    }

    // 鏡像卡刷新（nextRun/lastRun 帶回）＋漂移自癒
    await _stampMirrorStatus(graph, item.jobId);
    return actionNote;
  }

  /// 找全庫鏡像 schedule 節點（props.mirrored==true）
  Future<List<CanvasEntry>> findMirrorNodes(EntityGraphService graph) async {
    final entries = await graph.getCanvasNodes(canvasId: null);
    return entries
        .where((e) =>
            e.props.nodeType == WorkflowNodeType.schedule &&
            e.props.params['mirrored'] == true)
        .toList();
  }

  /// 鏡像同步（漂移自癒）：重讀 jobs.json（走 ScheduleRegistry cache，
  /// 預設 5min TTL）→ 比對每個鏡像卡：
  ///   nextRun：一律用 Hermes 端 next_run_at 覆寫（真相源在 Hermes）
  ///   paused：jobs.json enabled 反推（Hermes 端被 pause/resume → 鏡像跟齊）
  ///   lastRun：jobs.json last_status/last_run_at 蓋進鏡像 params 快照
  /// 回傳實際修改的鏡像卡數。
  Future<int> syncMirrors() async {
    final graph = _graphFactory();
    final mirrors = await findMirrorNodes(graph);
    if (mirrors.isEmpty) return 0;
    Map<String, Map<String, dynamic>> byId;
    try {
      final file = File(ScheduleRegistry.jobsPath);
      if (!file.existsSync()) return 0;
      final decoded = jsonDecode(file.readAsStringSync());
      final jobs = decoded is Map
          ? (decoded['jobs'] as List? ?? [])
          : (decoded as List? ?? []);
      byId = {
        for (final j in jobs.whereType<Map>())
          j['id']?.toString() ?? '': j.cast<String, dynamic>()
      };
    } catch (_) {
      return 0; // jobs.json 讀不到：靜默保留鏡像現值（下次 tick 再試）
    }
    var changed = 0;
    for (final m in mirrors) {
      final jobId = m.props.params['hermesJobId']?.toString();
      final job = jobId == null ? null : byId[jobId];
      if (job == null) continue; // 原 job 已被刪：鏡像保留並由報告紅字（掃描可見）
      final params = Map<String, dynamic>.from(m.props.params);
      final before = jsonEncode(params);
      // 漂移自癒：paused 跟齊 Hermes enabled（方案B 雙向漂移自癒鐵則）。
      // 例外：executionEngine 已切 'bridge' 的未來特例（方案A 漸進）不動。
      final engine = params['executionEngine']?.toString() ?? 'hermes';
      final enabled = job['enabled'] as bool? ?? true;
      params['hermesNextRun'] = job['next_run_at']?.toString();
      params['hermesEnabled'] = enabled;
      if (engine == 'hermes') params['paused'] = !enabled;
      params['hermesLastStatus'] = job['last_status']?.toString();
      if (job['last_run_at'] != null) params['hermesLastRunAt'] = job['last_run_at'].toString();
      if (job['last_error'] != null) params['hermesLastError'] = job['last_error'].toString();
      if (jsonEncode(params) != before) {
        await graph.setCanvasProps(m.entity.id, m.props.copyWith(params: params));
        changed++;
      }
    }
    return changed;
  }

  /// 啟動漂移自癒定時器（5min，跟 ScheduleRegistry cache TTL 對齊）。
  /// 鏡像卡少時成本≈零（一次 jobs.json 讀＋一次畫布掃描）。
  void startPeriodicSync({Duration interval = const Duration(minutes: 5)}) {
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(interval, (_) async {
      try {
        final n = await syncMirrors();
        if (n > 0) {
          debugPrint('[TaskMigration] 鏡像漂移自癒：刷新 $n 張鏡像卡');
          BridgeDesktopRefresh.scheduleQueue();
        }
      } catch (e) {
        debugPrint('[TaskMigration] 鏡像同步失敗（下輪重試）: $e');
      }
    });
  }

  void stopPeriodicSync() {
    _syncTimer?.cancel();
    _syncTimer = null;
  }

  /// 一鍵回準（真下架的逆運算）：原 Hermes job enabled=true。
  /// 鏡像卡 paused 由下輪 syncMirrors 跟齊。
  Future<void> unmirrorJob(String jobId) async {
    await ScheduleRegistry.instance.setJobEnabled(jobId, true);
  }

  // ═══════════════════════════════════════════════════════════
  //  內部
  // ═══════════════════════════════════════════════════════════

  /// 專屬鏡像畫布（冪等：按標題找，無則建）
  Future<String> _ensureMirrorCanvas() async {
    final all = await CanvasStore.getAll();
    final existing = all.where((c) => c.title == kTaskMirrorCanvasTitle).firstOrNull;
    if (existing != null) return existing.id;
    final canvas = await CanvasStore.create(title: kTaskMirrorCanvasTitle);
    return canvas.id;
  }

  /// 鏡像畫布上的落點：一個 hermesJobId＝一條橫列（三節點同 y），
  /// 新列排在所有既有鏡像列下方，永不同列疊節點。
  Future<(double, double)> _nextMirrorRow(EntityGraphService graph, String canvasId) async {
    final entries = await graph.getCanvasNodes(canvasId: canvasId);
    final jobIds = <String>{};
    for (final e in entries) {
      if (e.props.nodeType == WorkflowNodeType.schedule &&
          e.props.params['mirrored'] == true &&
          e.props.params['hermesJobId'] != null) {
        jobIds.add(e.props.params['hermesJobId'].toString());
      }
    }
    return (80.0, 40.0 + jobIds.length * 200.0);
  }

  /// 更新下游 llm 節點的 prompt（冪等重跑 prompt 更新用）
  Future<void> _updateDownstreamLlm(EntityGraphService graph, String schedId, TaskMigrationItem item) async {
    final rels = await graph.getRelations(schedId);
    for (final r in rels) {
      if (r.type != RelationType.depends) continue;
      final props = await graph.getCanvasNode(r.targetId);
      if (props?.nodeType == WorkflowNodeType.llm) {
        await _writeLlmPrompt(graph, r.targetId, await _promptOfJob(item.jobId));
      }
    }
  }

  Future<void> _writeLlmPrompt(EntityGraphService graph, String llmId, String prompt) async {
    final props = await graph.getCanvasNode(llmId);
    if (props == null) return;
    final params = Map<String, dynamic>.from(props.params);
    if (prompt.isNotEmpty) params['prompt'] = prompt;
    await graph.setCanvasProps(llmId, props.copyWith(params: params));
  }

  Future<String> _promptOfJob(String jobId) async {
    try {
      final file = File(ScheduleRegistry.jobsPath);
      if (!file.existsSync()) return '';
      final decoded = jsonDecode(file.readAsStringSync());
      final jobs = decoded is Map
          ? (decoded['jobs'] as List? ?? [])
          : (decoded as List? ?? []);
      for (final j in jobs.whereType<Map>()) {
        if (j['id']?.toString() == jobId) {
          return (j['prompt'] as String? ?? '').trim();
        }
      }
    } catch (_) {}
    return '';
  }

  /// 鏡像狀態戳記：套用完立刻帶一次 nextRun/lastRun（不等 5min tick）
  Future<void> _stampMirrorStatus(EntityGraphService graph, String jobId) async {
    try {
      final mirrors = await findMirrorNodes(graph);
      for (final m in mirrors) {
        if (m.props.params['hermesJobId'] != jobId) continue;
        final file = File(ScheduleRegistry.jobsPath);
        if (!file.existsSync()) return;
        final decoded = jsonDecode(file.readAsStringSync());
        final jobs = decoded is Map
            ? (decoded['jobs'] as List? ?? [])
            : (decoded as List? ?? []);
        for (final j in jobs.whereType<Map>()) {
          if (j['id']?.toString() != jobId) continue;
          final params = Map<String, dynamic>.from(m.props.params);
          if (j['next_run_at'] != null) params['hermesNextRun'] = j['next_run_at'].toString();
          if (j['last_run_at'] != null) params['hermesLastRunAt'] = j['last_run_at'].toString();
          params['hermesLastStatus'] = j['last_status']?.toString();
          params['hermesEnabled'] = j['enabled'] as bool? ?? true;
          await graph.setCanvasProps(m.entity.id, m.props.copyWith(params: params));
          return;
        }
        return;
      }
    } catch (_) {/* 戳記失敗不阻擋鏡像本體 */}
  }

  static String _slug(String name) {
    final cleaned = name.replaceAll(RegExp(r'[^A-Za-z0-9\u4e00-\u9fff_-]+'), '_');
    return cleaned.length > 24 ? cleaned.substring(0, 24) : cleaned;
  }
}

/// 刷新訊號橋（不 import bridge_desktop_screen，避免環狀依賴）：
/// 鏡像同步改到畫布節點時 bump，任務面板立即重載（不用等 60s tick）。
class BridgeDesktopRefresh {
  BridgeDesktopRefresh._();
  static final List<void Function()> scheduleQueueListeners = [];
  static void scheduleQueue() {
    for (final l in List.of(scheduleQueueListeners)) {
      try {
        l();
      } catch (_) {}
    }
  }
}
