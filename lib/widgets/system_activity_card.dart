import 'dart:async';

import 'package:flutter/material.dart';

import '../services/activity/background_task_registry.dart';
import '../services/local_model_scheduler.dart'; // [小葵 2026-10-01] 離合器
import '../services/system/crash_guard.dart'; // [星系治理二期 刀二] 安全模式掛牌
import '../services/vector_db/incremental_ingest_service.dart'; // [星系治理二期 刀三] 熔斷重試真入口
import '../services/vector_db/ingest_circuit_breaker.dart'; // [星系治理二期 刀三] 熔斷重試按鈕
import 'bridge_desktop_widgets.dart';
import '../theme/bridge_design_system.dart';
import '../theme/tier.dart';
import '../theme/tier_style.dart';

/// 系統活動中心——背景任務可視化（金礦1，2026-09-30）。
///
/// 起源：身份重嵌入背景燒 200% CPU、使用者只覺得電腦遲鈍（2026-09-29 懸案）。
/// 本卡 = 背景任務的唯一顯示處：正在做什麼、進度、做完什麼。
/// 無任務時整卡隱藏（不佔位）——「安靜就是綠燈」。
class SystemActivityCard extends StatefulWidget {
  const SystemActivityCard({super.key});

  @override
  State<SystemActivityCard> createState() => _SystemActivityCardState();
}

class _SystemActivityCardState extends State<SystemActivityCard> {
  StreamSubscription<List<BackgroundTask>>? _sub;
  List<BackgroundTask> _tasks = [];

  @override
  void initState() {
    super.initState();
    _tasks = BackgroundTaskRegistry.instance.tasks;
    _sub = BackgroundTaskRegistry.instance.stream.listen((tasks) {
      if (mounted) setState(() => _tasks = tasks);
    });
    // [小葵 2026-10-01 離合器步驟3] 訂閱離合器狀態——照片辨識常駐區塊
    _clutchSub = LocalModelScheduler.instance.stream.listen((_) {
      if (mounted) setState(() {});
    });
    LocalModelScheduler.instance.loadRoles();
  }

  StreamSubscription<LocalClutchSnapshot>? _clutchSub;

  @override
  void dispose() {
    _sub?.cancel();
    _clutchSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // [小葵 2026-10-01 離合器步驟3] 有辨識角色 or 有待辨識 → 卡片常駐顯示
    // （Blue 拍板：「現在辨識」放系統活動中心，常駐不自動收起）
    // [星系治理二期 刀二/刀三 2026-12-10] SafeMode 或熔斷 → 卡片也常駐
    // （背景巡邏狀態可見——禁靜默瞎）。
    final clutch = LocalModelScheduler.instance.snapshot;
    final hasVisionWork = clutch.hasVisionRole && clutch.pendingVisionItems > 0;
    final hasSafeMode = CrashGuard.instance.safeMode;
    final hasCircuit = IngestCircuitBreaker.instance.hasOpenState;
    if (_tasks.isEmpty && !hasVisionWork && !hasSafeMode && !hasCircuit) {
      return const SizedBox.shrink();
    }
    final colors = BridgeDSColors.of(context);
    final running = _tasks.where((t) => t.status == BackgroundTaskStatus.running).length;

    return ListenableBuilder(
      // 刀二/刀三狀態即時反應（CrashGuard 是 ChangeNotifier；
      // 熔斷器狀態變化伴隨 BackgroundTaskRegistry 掛牌，走 _tasks 重建）
      listenable: CrashGuard.instance,
      builder: (context, _) => BridgeCard(
      child: Padding(
        padding: const EdgeInsets.all(BridgeDS.spaceLG),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(Icons.monitor_heart_outlined, size: 18, color: colors.accentBlue),
              const SizedBox(width: 8),
              Text('系統活動中心', style: TierStyle.of(context, Tier.cardTitle).toTextStyle()),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: colors.accentBlue.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text('$running 進行中',
                    style: TierStyle.of(context, Tier.cardBody).toTextStyle().copyWith(
                        color: colors.accentBlue, fontSize: 12)),
              ),
              const Spacer(),
              Text('背景工作會自動完成，不影響你使用',
                  style: TierStyle.of(context, Tier.cardBody)
                      .toTextStyle()
                      .copyWith(color: colors.textMuted, fontSize: 12)),
            ]),
            const SizedBox(height: BridgeDS.spaceMD),
            // [星系治理二期 刀二 2026-12-10] 安全模式掛牌——跳過的自啟服務
            // 可見（含「自 XX 起」時戳），附〔重試背景服務〕真入口。
            _buildSafeModeSection(colors),
            // [星系治理二期 刀三 2026-12-10] 熔斷掛牌——「自動檔案巡邏已
            // 暫停」可見（禁靜默瞎），附〔重試巡邏〕真入口（resetCircuits
            // ＋重掃，等效 MCP rescan?reset=true）。
            _buildCircuitSection(colors),
            // [小葵 2026-10-01 離合器步驟3] 照片辨識常駐區塊（Blue 拍板）
            _buildVisionSection(colors),
            ..._tasks.map((t) => _taskRow(t, colors)),
          ],
        ),
      ),
      ),
    );
  }

  /// [星系治理二期 刀二] 安全模式掛牌。
  Widget _buildSafeModeSection(BridgeDSColors colors) {
    final guard = CrashGuard.instance;
    if (!guard.safeMode) return const SizedBox.shrink();
    final since = guard.safeModeSince;
    final sinceText = since == null
        ? ''
        : '自 ${since.month.toString().padLeft(2, '0')}-${since.day.toString().padLeft(2, '0')} '
            '${since.hour.toString().padLeft(2, '0')}:${since.minute.toString().padLeft(2, '0')} 起，';
    return Padding(
      padding: const EdgeInsets.only(bottom: BridgeDS.spaceMD),
      child: Container(
        padding: const EdgeInsets.all(BridgeDS.spaceMD),
        decoration: BoxDecoration(
          color: colors.accentYellow.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: colors.accentYellow.withValues(alpha: 0.4)),
        ),
        child: Row(children: [
          Icon(Icons.health_and_safety_outlined, size: 16, color: colors.accentYellow),
          const SizedBox(width: 8),
          Text('安全模式',
              style: TierStyle.of(context, Tier.cardBody)
                  .toTextStyle()
                  .copyWith(fontWeight: FontWeight.w600, color: colors.accentYellow)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$sinceText背景索引與本地模型排程已暫停（App 短時間內異常重啟的自動保護）。你的資料完好無損。',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TierStyle.of(context, Tier.cardBody)
                  .toTextStyle()
                  .copyWith(color: colors.textMuted, fontSize: 12),
            ),
          ),
          const SizedBox(width: 8),
          _RetryChip(
            label: '重試背景服務',
            onTap: () async {
              try {
                await CrashGuard.instance.exitSafeMode();
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('背景服務重啟失敗：$e'), behavior: SnackBarBehavior.floating),
                  );
                }
              }
            },
            color: colors.accentYellow,
          ),
        ]),
      ),
    );
  }

  /// [星系治理二期 刀三] 熔斷掛牌＋重試真入口。
  Widget _buildCircuitSection(BridgeDSColors colors) {
    final cb = IngestCircuitBreaker.instance;
    if (!cb.hasOpenState) return const SizedBox.shrink();
    final roots = cb.openRoots;
    final degraded = cb.degradedRoots;
    final affected = {...roots, ...degraded};
    final rootLabel = affected.isEmpty
        ? ''
        : '（${affected.map((r) => r.split('/').last).take(2).join('、')}'
            '${affected.length > 2 ? ' 等 ${affected.length} 個' : ''}）';
    final isDegradedOnly = roots.isEmpty && degraded.isNotEmpty;
    final title = isDegradedOnly ? '資料夾掃描暫時降級' : '自動檔案巡邏已暫停';
    return Padding(
      padding: const EdgeInsets.only(bottom: BridgeDS.spaceMD),
      child: Container(
        padding: const EdgeInsets.all(BridgeDS.spaceMD),
        decoration: BoxDecoration(
          color: colors.accentRed.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: colors.accentRed.withValues(alpha: 0.35)),
        ),
        child: Row(children: [
          Icon(Icons.bolt, size: 16, color: colors.accentRed),
          const SizedBox(width: 8),
          Text(title,
              style: TierStyle.of(context, Tier.cardBody)
                  .toTextStyle()
                  .copyWith(fontWeight: FontWeight.w600, color: colors.accentRed)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              isDegradedOnly
                  ? '$rootLabel 掃描被系統訊號中斷，該資料夾暫停 30 分鐘後自動重試；其他資料夾照常巡邏。'
                  : '$rootLabel 偵測到單輪新增量異常，保護性暫停中；其他資料夾照常巡邏，30 分鐘後自動重試。',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TierStyle.of(context, Tier.cardBody)
                  .toTextStyle()
                  .copyWith(color: colors.textMuted, fontSize: 12),
            ),
          ),
          const SizedBox(width: 8),
          _RetryChip(
            label: '重試巡邏',
            color: colors.accentRed,
            onTap: () {
              // 刀三真入口：清熔斷＋全根重掃（與 MCP rescan?reset=true 同效）
              cb.resetCircuits();
              _restartIngest();
            },
          ),
        ]),
      ),
    );
  }

  /// [刀三] 重試後重拉巡邏——IncrementalIngestService 可能因 SafeMode 從未
  /// start（_started=false）或已 start 但 watcher 缺 root。冪等：start 過就
  /// 只標 dirty 觸發重掃（requestFullRescan）。
  void _restartIngest() {
    unawaited(() async {
      try {
        final ingest = IncrementalIngestService.instance;
        if (!ingest.isStarted) {
          await ingest.start(); // 從未啟動（SafeMode 擋過）→ 完整拉起
        } else {
          ingest.requestFullRescan(); // 已在跑 → 全根重掃
        }
      } catch (e) {
        debugPrint('[SystemActivity] 熔斷重試巡邏失敗（誠實不假成功）: $e');
      }
    }());
  }

  Widget _taskRow(BackgroundTask t, BridgeDSColors colors) {
    final done = t.status == BackgroundTaskStatus.done;
    final hasProgress = t.progress >= 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: BridgeDS.spaceSM),
      child: Row(children: [
        Icon(
          done ? Icons.check_circle : (t.status == BackgroundTaskStatus.error ? Icons.error : Icons.autorenew),
          size: 16,
          color: done ? colors.accentGreen : colors.accentBlue,
        ),
        const SizedBox(width: 8),
        Text(t.name, style: TierStyle.of(context, Tier.cardBody)
            .toTextStyle().copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            done
                ? (t.note ?? '完成')
                : (t.current != null ? '…… ${_base(t.current!)}' : t.detail),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TierStyle.of(context, Tier.cardBody)
                .toTextStyle().copyWith(color: colors.textMuted, fontSize: 12),
          ),
        ),
        if (!done && hasProgress)
          Text('${(t.progress * 100).round()}%',
              style: TierStyle.of(context, Tier.cardBody)
                  .toTextStyle().copyWith(color: colors.accentBlue, fontSize: 12)),
        if (!done) ...[
          const SizedBox(width: 6),
          // [U1] 溫和暫停——任務在批次邊界檢查，不打斷當前筆
          _PauseButton(taskId: t.id),
        ],
      ]),
    );
  }

  String _base(String p) => p.split('/').last;

  /// [小葵 2026-10-01 離合器步驟3] 照片辨識常駐區塊——「現在辨識」按鈕
  /// Blue 拍板：放系統活動中心、常駐不自動收起。
  Widget _buildVisionSection(BridgeDSColors colors) {
    final clutch = LocalModelScheduler.instance.snapshot;

    // 未設辨識角色 → 不顯示（零強迫，行為退回現狀）
    if (!clutch.hasVisionRole) return const SizedBox.shrink();

    final stateLabel = switch (clutch.state) {
      LocalClutchState.runChat => '夥伴模式中',
      LocalClutchState.switching => '切換模型中…',
      LocalClutchState.runVision => '辨識模式中（完成後自動接回聊天）',
      LocalClutchState.faulted => '自動切換失敗（已回手動）',
    };

    return Padding(
      padding: const EdgeInsets.only(bottom: BridgeDS.spaceMD),
      child: Container(
        padding: const EdgeInsets.all(BridgeDS.spaceMD),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: colors.borderDefault),
        ),
        child: Row(children: [
          Icon(Icons.image_search,
              size: 16,
              color: clutch.state == LocalClutchState.faulted
                  ? colors.accentRed
                  : colors.accentBlue),
          const SizedBox(width: 8),
          Text('照片辨識',
              style: TierStyle.of(context, Tier.cardBody)
                  .toTextStyle()
                  .copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              clutch.pendingVisionItems > 0
                  ? '待辨識 ${clutch.pendingVisionItems} 張 · $stateLabel'
                  : stateLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TierStyle.of(context, Tier.cardBody)
                  .toTextStyle()
                  .copyWith(color: colors.textMuted, fontSize: 12),
            ),
          ),
          const SizedBox(width: 8),
          // 〔現在辨識〕手動按鈕——不等閒置直接切
          if (clutch.state == LocalClutchState.faulted)
            GestureDetector(
              onTap: () => LocalModelScheduler.instance.clearFault(),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: colors.accentYellow.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text('重試自動切換',
                    style: TierStyle.of(context, Tier.cardBody).toTextStyle()
                        .copyWith(
                            color: colors.accentYellow,
                            fontSize: 12,
                            fontWeight: FontWeight.w600)),
              ),
            )
          else
            GestureDetector(
              onTap: (clutch.state == LocalClutchState.switching)
                  ? null
                  : () => LocalModelScheduler.instance.runVisionNow(),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: colors.accentBlue.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text('現在辨識',
                    style: TierStyle.of(context, Tier.cardBody).toTextStyle()
                        .copyWith(
                            color: colors.accentBlue,
                            fontSize: 12,
                            fontWeight: FontWeight.w600)),
              ),
            ),
        ]),
      ),
    );
  }
}


/// [U1 2026-09-30] 暫停/繼續鈕——訂閱 Registry 暫停狀態
class _PauseButton extends StatefulWidget {
  final String taskId;
  const _PauseButton({required this.taskId});
  @override
  State<_PauseButton> createState() => _PauseButtonState();
}

class _PauseButtonState extends State<_PauseButton> {
  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    return StreamBuilder<List<BackgroundTask>>(
      stream: BackgroundTaskRegistry.instance.stream,
      builder: (context, _) {
        final paused = BackgroundTaskRegistry.instance.isPauseRequested(widget.taskId);
        return GestureDetector(
          onTap: () => paused
              ? BackgroundTaskRegistry.instance.resumeTask(widget.taskId)
              : BackgroundTaskRegistry.instance.requestPause(widget.taskId),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: (paused ? colors.accentYellow : colors.textMuted).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(paused ? Icons.play_arrow : Icons.pause, size: 14,
                  color: paused ? colors.accentYellow : colors.textMuted),
              const SizedBox(width: 2),
              Text(paused ? '繼續' : '暫停',
                  style: TierStyle.of(context, Tier.cardBody).toTextStyle().copyWith(
                      color: paused ? colors.accentYellow : colors.textMuted, fontSize: 11)),
            ]),
          ),
        );
      },
    );
  }
}

/// [星系治理二期 刀二/刀三 2026-12-10] 重試小按鈕——安全模式/熔斷掛牌的
/// 真入口（與 _PauseButton 同視覺語言：chip 樣式、12px 點擊區）。
class _RetryChip extends StatelessWidget {
  const _RetryChip({required this.label, required this.onTap, this.color});

  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    final c = color ?? colors.accentBlue;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: c.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(label,
            style: TierStyle.of(context, Tier.cardBody).toTextStyle().copyWith(
                color: c, fontSize: 12, fontWeight: FontWeight.w600)),
      ),
    );
  }
}
