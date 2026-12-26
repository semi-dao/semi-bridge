// hermes_migration_screen.dart
// [WS-3 2026-09-13 Blue 拍板] 大搬家——Blue 要從頭體驗完整流程
// 系統設定 → 大搬家 → 掃描 → 勾選行李 → 執行 → 報告
//
// 流程三階段：
// 1. scan：掃描 Hermes 目錄，產出可遷移清單（每項可勾選、標註處置）
// 2. execute：逐項搬遷（進度條＋每項結果）
// 3. report：報告（成功/跳過/失敗＋原因）——寧紅字不靜默丟包

import 'package:flutter/material.dart';

import '../../../services/hermes_incremental_update_service.dart'; // [R-1 補刀 2026-11-27] 第一環增量更新接上 UI
import '../../../widgets/file_export_panel.dart'; // [P0-3 2026-12-02] 匯出中心對稱債（一個搬進一個搬出）
import '../../../services/hermes_migration_service.dart';
import '../../../services/hermes_task_migration.dart'; // [第二環方案B 2026-11-24] 任務遷移向導
import '../../../theme/bridge_design_system.dart';
import '../../../theme/tier.dart';
import '../../../theme/tier_style.dart';

class HermesMigrationScreen extends StatefulWidget {
  const HermesMigrationScreen({
    super.key,
    // [R-1 補刀 2026-11-27] 注入位——測試用假服務（runAll 可攔截）
    this.incrementalUpdateService,
  });

  final HermesIncrementalUpdateService? incrementalUpdateService;

  @override
  State<HermesMigrationScreen> createState() => _HermesMigrationScreenState();
}

enum _MigrationPhase { idle, scanning, checklist, executing, report }
enum _TaskMigrationPhase { idle, scanning, checklist, executing, report }

class _HermesMigrationScreenState extends State<HermesMigrationScreen> {
  final _service = HermesMigrationService();
  // [第二環方案B 2026-11-24] 任務遷移向導（掃描→分組勾選→一鍵鏡像→報告）
  final _taskMigration = HermesTaskMigration();
  _MigrationPhase _phase = _MigrationPhase.idle;
  List<MigrationItem> _items = [];
  MigrationReport? _report;
  int _progressDone = 0;
  int _progressTotal = 0;
  String _progressTitle = '';
  // 任務遷移狀態
  _TaskMigrationPhase _tmPhase = _TaskMigrationPhase.idle;
  List<TaskMigrationItem> _tmItems = [];
  TaskMigrationReport? _tmReport;
  int _tmDone = 0;
  int _tmTotal = 0;
  String _tmTitle = '';
  // [R-1 補刀 2026-11-27] 第一環增量更新（runAll 孤兒碼接上 UI）
  late final HermesIncrementalUpdateService _incremental =
      widget.incrementalUpdateService ?? HermesIncrementalUpdateService();
  bool _iuRunning = false;
  IncrementalUpdateReport? _iuReport;

  /// 執行增量更新：runAll() 冪等，UI 端再加一層 loading 鎖防連點雙跑。
  Future<void> _runIncremental() async {
    if (_iuRunning) return; // 雙保險：按鈕已 disable，這裡再擋一道
    setState(() => _iuRunning = true);
    IncrementalUpdateReport? report;
    String? error;
    try {
      report = await _incremental.runAll();
    } catch (e) {
      error = '$e'; // 寧紅字不靜默
    }
    if (!mounted) return;
    setState(() {
      _iuRunning = false;
      if (report != null) {
        _iuReport = report;
      } else {
        _iuReport = IncrementalUpdateReport(failures: ['整體異常：$error']);
      }
    });
  }

  Future<void> _scan() async {
    setState(() => _phase = _MigrationPhase.scanning);
    await Future.delayed(const Duration(milliseconds: 400)); // 掃描動畫感
    final items = await _service.scan();
    if (!mounted) return;
    setState(() {
      _items = items;
      _phase = _MigrationPhase.checklist;
    });
  }

  Future<void> _execute() async {
    setState(() => _phase = _MigrationPhase.executing);
    final report = await _service.execute(
      _items,
      onProgress: (done, total, title) {
        if (!mounted) return;
        setState(() {
          _progressDone = done;
          _progressTotal = total;
          _progressTitle = title;
        });
      },
    );
    if (!mounted) return;
    setState(() {
      _report = report;
      _phase = _MigrationPhase.report;
    });
  }

  // ═══ [第二環方案B 2026-11-24] 任務遷移向導（鏡像套用器）═══════

  Future<void> _tmScan() async {
    setState(() => _tmPhase = _TaskMigrationPhase.scanning);
    final items = await _taskMigration.scan();
    if (!mounted) return;
    setState(() {
      _tmItems = items;
      _tmPhase = _TaskMigrationPhase.checklist;
    });
  }

  Future<void> _tmExecute({bool takeOffline = false}) async {
    setState(() => _tmPhase = _TaskMigrationPhase.executing);
    final report = await _taskMigration.apply(
      _tmItems,
      onProgress: (done, total, title) {
        if (!mounted) return;
        setState(() {
          _tmDone = done;
          _tmTotal = total;
          _tmTitle = title;
        });
      },
    );
    // 進階「真下架」：對鏡像成功的 prompt 型逐條經合法通道下架原 job（回得去）
    var offlineNote = '';
    if (takeOffline) {
      var ok = 0, fail = 0;
      for (final r in report.results.where((r) => r.status == 'done')) {
        try {
          await _taskMigration.applyMirror(
            _tmItems.firstWhere((i) => i.jobId == r.id),
            takeOffline: true,
          );
          ok++;
        } catch (_) {
          fail++;
        }
      }
      offlineNote = '原任務下架：$ok 成功、$fail 失敗（一鍵回準可恢復）';
    }
    if (!mounted) return;
    setState(() {
      _tmReport = report;
      _tmOfflineNote = offlineNote;
      _tmPhase = _TaskMigrationPhase.report;
    });
  }

  String _tmOfflineNote = '';

  @override
  Widget build(BuildContext context) {
    final ds = BridgeDSColors.of(context);
    return Container(
      color: ds.canvas,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(BridgeDS.spaceLG),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText('大搬家',
                style: TierStyle.of(context, Tier.appDisplayLarge).toTextStyle()),
            const SizedBox(height: 8),
            SelectableText(
              '把 Hermes 上的行李搬到橋樑 App——人格、記憶、排程、對話史。',
              style: ds.caption.copyWith(
                  fontSize: 14, color: ds.textMuted),
            ),
            const SizedBox(height: BridgeDS.spaceXL),
            switch (_phase) {
              _MigrationPhase.idle => _buildIdle(ds),
              _MigrationPhase.scanning => _buildScanning(ds),
              _MigrationPhase.checklist => _buildChecklist(ds),
              _MigrationPhase.executing => _buildExecuting(ds),
              _MigrationPhase.report => _buildReport(ds),
            },
            // [R-1 補刀 2026-11-27 Blue 實測卡點] 第一環增量更新——runAll()
            // 從孤兒碼接上 UI：一鍵覆寫 SOUL／記憶指紋去重入庫／排程重掃
            const SizedBox(height: BridgeDS.spaceXL),
            _buildIncrementalUpdate(ds),
            // [第二環方案B 2026-11-24 Blue 拍板] 任務遷移向導——
            // 鏡像遙控（Hermes 續跑，零雙跑），補第一環斷掉的最后一公里
            const SizedBox(height: BridgeDS.spaceXL),
            _buildTaskMigration(ds),
            // [P0-3 2026-12-02 還願 Blue 10-17 拍板] 「一個搬進、一個搬出」
            // ——大搬家頁尾掛匯出中心（搬入 Hermes→App 之後，App 資料也能
            // 搬出到檔案層）。面板自帶「資料匯出」標題，不外加標題（同頁
            // 訊息不重疊鐵則）。
            const SizedBox(height: BridgeDS.spaceXL),
            Card(
              color: ds.surfaceElevated,
              child: const Padding(
                padding: EdgeInsets.all(BridgeDS.spaceLG),
                child: FileExportPanel(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIdle(BridgeDSColors ds) => Card(
        color: ds.surfaceElevated,
        child: Padding(
          padding: const EdgeInsets.all(BridgeDS.spaceXL),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.home_work_outlined, color: ds.accentMiro, size: 32),
                const SizedBox(width: 12),
                Expanded(
                  child: SelectableText(
                    '搬進新家前，先看看要帶什麼行李',
                    style: ds.body.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              SelectableText(
                '大搬家會掃描 ~/.hermes 目錄（排程任務、對話史、分身記憶），'
                '列出可遷移清單讓你逐項勾選。搬的是副本——Hermes 原檔一律不動，'
                '隨時回得去。',
                style: ds.body.copyWith(color: ds.textSecondary, height: 1.5),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _scan,
                icon: const Icon(Icons.travel_explore_outlined),
                label: const Text('開始掃描行李'),
              ),
            ],
          ),
        ),
      );

  Widget _buildScanning(BridgeDSColors ds) => Card(
        color: ds.surfaceElevated,
        child: Padding(
          padding: const EdgeInsets.all(BridgeDS.spaceXL),
          child: Column(
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              SelectableText('正在掃描 ~/.hermes…',
                  style: ds.body.copyWith(color: ds.textSecondary)),
            ],
          ),
        ),
      );

  Widget _buildChecklist(BridgeDSColors ds) => Card(
        color: ds.surfaceElevated,
        child: Padding(
          padding: const EdgeInsets.all(BridgeDS.spaceLG),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(
                  child: SelectableText(
                    '行李清單（${_items.where((i) => i.selected).length}/${_items.length} 勾選）',
                    style: ds.body.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() =>
                      _phase = _MigrationPhase.idle),
                  child: const Text('重新掃描'),
                ),
              ]),
              const SizedBox(height: 8),
              for (final item in _items)
                CheckboxListTile(
                  value: item.selected,
                  onChanged: (v) => setState(() => item.selected = v ?? false),
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Row(children: [
                    _dispositionChip(ds, item.disposition),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(item.title,
                            maxLines: 1, overflow: TextOverflow.ellipsis)),
                  ]),
                  subtitle: Text(item.detail,
                      maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
              const SizedBox(height: 12),
              Row(children: [
                FilledButton.icon(
                  onPressed: _items.any((i) => i.selected) ? _execute : null,
                  icon: const Icon(Icons.local_shipping_outlined),
                  label: Text(
                      '開始搬家（${_items.where((i) => i.selected).length} 項）'),
                ),
              ]),
            ],
          ),
        ),
      );

  Widget _dispositionChip(BridgeDSColors ds, String d) {
    final (label, color) = switch (d) {
      'reincarnate' => ('轉世', Colors.purple),
      'skip' => ('不遷', Colors.grey),
      _ => ('直遷', Colors.teal),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Text(label,
          style: ds.small.copyWith(color: color, fontSize: 10)),
    );
  }

  Widget _buildExecuting(BridgeDSColors ds) => Card(
        color: ds.surfaceElevated,
        child: Padding(
          padding: const EdgeInsets.all(BridgeDS.spaceXL),
          child: Column(
            children: [
              CircularProgressIndicator(
                value: _progressTotal == 0
                    ? null
                    : _progressDone / _progressTotal,
              ),
              const SizedBox(height: 16),
              SelectableText(
                  '搬家中：$_progressTitle（$_progressDone/$_progressTotal）',
                  style: ds.body),
              const SizedBox(height: 8),
              SelectableText('Hermes 原檔保持不動——這是複製，不是剪貼',
                  style: ds.caption.copyWith(color: ds.textMuted)),
            ],
          ),
        ),
      );

  Widget _buildReport(BridgeDSColors ds) => Card(
        color: ds.surfaceElevated,
        child: Padding(
          padding: const EdgeInsets.all(BridgeDS.spaceLG),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(
                  _report!.skippedCount == 0
                      ? Icons.celebration_outlined
                      : Icons.info_outline,
                  color: _report!.skippedCount == 0
                      ? Colors.green
                      : Colors.orange,
                ),
                const SizedBox(width: 8),
                SelectableText(
                  '搬家完成：${_report!.successCount} 項成功、${_report!.skippedCount} 項未成',
                  style: ds.body.copyWith(fontWeight: FontWeight.w600),
                ),
              ]),
              const SizedBox(height: 12),
              for (final r in _report!.results)
                ListTile(
                  dense: true,
                  leading: Icon(
                    r.status == 'done' ? Icons.check_circle : Icons.error_outline,
                    color: r.status == 'done' ? Colors.green : Colors.red,
                    size: 18,
                  ),
                  title: Text(r.item.title),
                  subtitle: Text(r.note, maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
              const SizedBox(height: 12),
              SelectableText(
                '完整報告：~/Library/Application Support/<APP_SUPPORT_DIR>/migration_report.json',
                style: ds.caption.copyWith(color: ds.textMuted, fontSize: 11),
              ),
              const SizedBox(height: 12),
              Row(children: [
                OutlinedButton(
                  onPressed: () => setState(() {
                    _phase = _MigrationPhase.idle;
                    _report = null;
                  }),
                  child: const Text('完成'),
                ),
              ]),
            ],
          ),
        ),
      );

  // ═══ [R-1 補刀 2026-11-27] 第一環增量更新——一鍵 runAll＋頁內報告 ═══════

  Widget _buildIncrementalUpdate(BridgeDSColors ds) => Card(
        color: ds.surfaceElevated,
        child: Padding(
          padding: const EdgeInsets.all(BridgeDS.spaceLG),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.bolt_outlined, color: ds.accentBlue, size: 28),
                const SizedBox(width: 10),
                Expanded(
                  child: SelectableText('增量更新（第一環·重複跑不會重複入庫）',
                      style: TierStyle.of(context, Tier.listItemTitle)
                          .toTextStyle()),
                ),
              ]),
              const SizedBox(height: 6),
              SelectableText(
                '把 Hermes 上的 SOUL、記憶、profile、排程清單增量同步過來——'
                '指紋去重，重複攔截不是錯，是去重機制在正確工作。Hermes 原檔不動。',
                style: ds.body.copyWith(color: ds.textSecondary, height: 1.5),
              ),
              const SizedBox(height: 12),
              if (_iuRunning)
                Row(children: [
                  const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 12),
                  Text('執行中：SOUL→記憶→profile→排程重掃…',
                      style: ds.body.copyWith(color: ds.textSecondary)),
                ])
              else
                FilledButton.icon(
                  // 完成後仍可重跑（冪等）；執行中走 _iuRunning 分支＝天然禁連點
                  key: const Key('incrementalUpdateButton'),
                  onPressed: _runIncremental,
                  icon: const Icon(Icons.bolt_outlined),
                  label: Text(_iuReport == null ? '執行增量更新' : '再跑一次增量更新'),
                ),
              if (_iuReport != null && !_iuRunning) ...[
                const SizedBox(height: 12),
                _iuReportView(ds, _iuReport!),
              ],
            ],
          ),
        ),
      );

  Widget _iuReportView(BridgeDSColors ds, IncrementalUpdateReport r) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(
              r.isClean ? Icons.celebration_outlined : Icons.error_outline,
              color: r.isClean ? ds.accentGreen : ds.accentRed,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SelectableText('增量更新完成',
                  style: ds.body.copyWith(fontWeight: FontWeight.w600)),
            ),
          ]),
          const SizedBox(height: 8),
          for (final row in [
            (
              'SOUL 覆寫',
              r.soulUpdated
                  ? '已覆寫（${r.soulNote}）'
                  : (r.soulSkipped ? '跳過：${r.soulSkipReason}' : '未動'),
            ),
            (
              '記憶入庫',
              '${r.memoriesWritten} 條（重複攔截 ${r.memoriesSkippedDuplicate} 條）',
            ),
            ('profile 記憶入庫', '${r.profileMemoriesWritten} 條'),
            (
              '排程重掃',
              '${r.schedulesScanned} 條：直遷 ${r.schedulesMigrate}／轉世 ${r.schedulesReincarnate}／不遷 ${r.schedulesSkip}（相對 v1 新增 ${r.newIdsVsV1}）',
            ),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                  width: 110,
                  child: Text(row.$1,
                      style: ds.caption
                          .copyWith(color: ds.textMuted, fontWeight: FontWeight.w600)),
                ),
                Expanded(
                    child: SelectableText(row.$2,
                        style: ds.body.copyWith(fontSize: 13))),
              ]),
            ),
          if (r.failures.isNotEmpty) ...[
            const SizedBox(height: 8),
            // 寧紅字不靜默：逐條失敗如實列出
            for (final f in r.failures)
              SelectableText('❌ $f',
                  style: ds.body.copyWith(color: ds.accentRed, fontSize: 12)),
          ],
          const SizedBox(height: 6),
          SelectableText(
            '排程處置清單：~/Library/Application Support/<APP_SUPPORT_DIR>/migration_pending_schedules.json（v2，v1 自動備份）',
            style: ds.caption.copyWith(color: ds.textMuted, fontSize: 11),
          ),
        ],
      );

  // ═══ [第二環方案B] 任務遷移區——掃描→分組清單→一鍵鏡像→報告 ═══════

  Widget _buildTaskMigration(BridgeDSColors ds) => Card(
        color: ds.surfaceElevated,
        child: Padding(
          padding: const EdgeInsets.all(BridgeDS.spaceLG),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.sync_alt_outlined, color: ds.accentBlue, size: 28),
                const SizedBox(width: 10),
                Expanded(
                  child: SelectableText('任務遷移（第二環·鏡像遙控）',
                      style: TierStyle.of(context, Tier.listItemTitle)
                          .toTextStyle()),
                ),
              ]),
              const SizedBox(height: 6),
              SelectableText(
                '把 Hermes 排程任務鏡像進畫布「任務面板」——執行權留在 Hermes（不換引擎、'
                '零雙跑），橋樑 App 得到統一觀看面＋遙控面。鏡像卡一律暫停，原任務不動、隨時回得去。',
                style: ds.body.copyWith(color: ds.textSecondary, height: 1.5),
              ),
              const SizedBox(height: 12),
              switch (_tmPhase) {
                _TaskMigrationPhase.idle => FilledButton.icon(
                    onPressed: _tmScan,
                    icon: const Icon(Icons.radar_outlined),
                    label: const Text('掃描 Hermes 任務（jobs.json 唯讀）'),
                  ),
                _TaskMigrationPhase.scanning => Row(children: [
                    const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 12),
                    Text('正在讀 jobs.json＋逐條 preflight…',
                        style: ds.body.copyWith(color: ds.textSecondary)),
                  ]),
                _TaskMigrationPhase.checklist => _tmChecklist(ds),
                _TaskMigrationPhase.executing => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LinearProgressIndicator(
                        value: _tmTotal == 0 ? null : _tmDone / _tmTotal,
                        minHeight: 6,
                      ),
                      const SizedBox(height: 8),
                      Text('鏡像中：$_tmTitle（$_tmDone/$_tmTotal）',
                          style: ds.body),
                      Text('Hermes 原檔保持不動——鏡像是複製，不是搬家',
                          style: ds.caption.copyWith(color: ds.textMuted)),
                    ]),
                _TaskMigrationPhase.report => _tmReportView(ds),
              },
            ],
          ),
        ),
      );

  Widget _tmChecklist(BridgeDSColors ds) {
    if (_tmItems.isEmpty) {
      return SelectableText('掃描失敗或 jobs.json 讀不到——寧紅字不假成功，請重試。',
          style: ds.body.copyWith(color: ds.accentRed));
    }
    final groups = <String, List<TaskMigrationItem>>{
      '建議鏡像（生成型·排程可譯）': _tmItems
          .where((i) => i.disposition == 'mirror')
          .toList(),
      '僅顯示＋遙控開關（腳本／看門狗型）': _tmItems
          .where((i) => i.disposition == 'displayOnly' && i.enabled)
          .toList(),
      '已停用（預設不勾）':
          _tmItems.where((i) => i.disposition == 'deactivate').toList(),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Expanded(
            child: Text(
                '任務清單（${_tmItems.where((i) => i.selected).length}/${_tmItems.length} 勾選）',
                style: ds.body.copyWith(fontWeight: FontWeight.w600)),
          ),
          TextButton(onPressed: _tmScan, child: const Text('重新掃描')),
        ]),
        for (final g in groups.entries)
          if (g.value.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('${g.key}（${g.value.length}）',
                style: ds.caption
                    .copyWith(color: ds.textMuted, fontWeight: FontWeight.w600)),
            for (final item in g.value)
              CheckboxListTile(
                value: item.selected,
                onChanged: (v) => setState(() => item.selected = v ?? false),
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: Row(children: [
                  _mirrorChip(ds, item.disposition),
                  const SizedBox(width: 6),
                  if (!item.preflightOk && item.enabled) ...[
                    _miniTag(ds, 'preflight紅', ds.accentRed),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: Text(item.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ]),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${item.detail}｜${item.reason}',
                        maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: ds.small.copyWith(color: ds.textTertiary)),
                    if (item.warnings.isNotEmpty)
                      Text(item.warnings.join('　'),
                          maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: ds.small
                              .copyWith(color: ds.accentYellow, fontSize: 10)),
                  ],
                ),
              ),
          ],
        const SizedBox(height: 12),
        Wrap(spacing: 10, children: [
          FilledButton.icon(
            onPressed:
                _tmItems.any((i) => i.selected) ? () => _tmExecute() : null,
            icon: const Icon(Icons.dashboard_customize_outlined),
            label: Text('一鍵鏡像（${_tmItems.where((i) => i.selected).length} 項·零雙跑）'),
          ),
          OutlinedButton.icon(
            onPressed: _tmItems.any((i) => i.selected)
                ? () => _tmExecute(takeOffline: true)
                : null,
            icon: const Icon(Icons.power_settings_new),
            label: const Text('進階：鏡像＋真下架原任務（可回準）'),
          ),
        ]),
      ],
    );
  }

  Widget _tmReportView(BridgeDSColors ds) {
    final r = _tmReport!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Icon(
            r.failedCount == 0 ? Icons.celebration_outlined : Icons.error_outline,
            color: r.failedCount == 0 ? ds.accentGreen : ds.accentRed,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              '鏡像完成：${r.doneCount} 成功、${r.failedCount} 失敗、${r.skippedCount} 跳過'
              '${_tmOfflineNote.isEmpty ? '' : '\n$_tmOfflineNote'}',
              style: ds.body.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        for (final row in r.results)
          ListTile(
            dense: true,
            leading: Icon(
              switch (row.status) {
                'done' => Icons.check_circle,
                'failed' => Icons.error_outline,
                _ => Icons.remove_circle_outline,
              },
              color: switch (row.status) {
                'done' => ds.accentGreen,
                'failed' => ds.accentRed,
                _ => ds.textMuted,
              },
              size: 18,
            ),
            title: Text(row.title,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle:
                Text(row.note, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
        SelectableText(
          '完整報告：~/Library/Application Support/<APP_SUPPORT_DIR>/migration_report_v2.json'
          '\n鏡像畫布：$kTaskMirrorCanvasTitle（系統設定→大搬家→鏡像卡→畫布共視）',
          style: ds.caption.copyWith(color: ds.textMuted, fontSize: 11),
        ),
        const SizedBox(height: 10),
        OutlinedButton(
          onPressed: () => setState(() {
            _tmPhase = _TaskMigrationPhase.idle;
            _tmReport = null;
          }),
          child: const Text('完成'),
        ),
      ],
    );
  }

  Widget _mirrorChip(BridgeDSColors ds, String d) {
    final (label, color) = switch (d) {
      'mirror' => ('鏡像', ds.accentBlue),
      'displayOnly' => ('僅顯示', ds.accentYellow),
      _ => ('停用', ds.textMuted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Text(label, style: ds.small.copyWith(color: color, fontSize: 10)),
    );
  }

  Widget _miniTag(BridgeDSColors ds, String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(label, style: ds.small.copyWith(color: color, fontSize: 9)),
      );
}
