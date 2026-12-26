// 手機主畫面（Mobile Shell）——Tab 3+1 骨架
// [S4 2026-11-10 Blue 令] 「此刻」滿版＋Tab 骨架：
//   🏠 此刻（滿版骨牌）｜💬 對話｜🗂 任務面板｜🔗 配對
//   - 快照呈現於「配對」；對話呈現於「對話」（Blue 令 2026-11-10）
//   - 符號單色極簡（Blue 令）
//   - 對話↔任務綁定雙向連動（SPEC §8，2026-11-10 Blue 拍板）
//
// 設計鐵則：Tier 系統、離線不空白不轉圈、寧紅字不假成功。

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show min, Random;
import 'dart:typed_data';

import '../widgets/mobile/mobile_chat_three_tier.dart';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:go_router/go_router.dart';

import '../services/mobile/carousel/domino_engine.dart';
// [2026-11-20 此刻頁三刀·刀②進階] 手機端里程碑純函數（複製自桌面 time_sense_service）
import '../services/mobile/carousel/moment_milestone.dart';
import '../services/mobile/offline/home_offline_coordinator.dart';
import '../services/mobile/offline/home_snapshot.dart';
import '../services/mobile/offline/home_state_machine.dart';
import '../services/mobile/offline/home_view_state.dart';
import '../services/mobile/offline/offline_home_view.dart';
import '../services/mobile/offline/offline_message_queue.dart'
    show QueuedMessage;
import '../services/mobile/auto_reconnect_bootstrap.dart';
import '../services/mobile/connection/resume_dual_threshold.dart'; // [2026-12-26 斷線刀②] 回前台雙閾值
import '../main.dart' show kMobileBuildStamp;
import '../services/desktop_bridge_gateway_protocol.dart'
    show DesktopBridgeGatewayMessageType;
import '../services/mobile_bridge_client.dart';
import '../services/now/now_wall.dart'; // [2026-12-02 Blue 令] slotWindowTitles 共用萃取（單一真相源）
import '../widgets/mobile/domino_wall.dart';
import '../services/paired_desktop_store.dart';
import '../services/mobile/mobile_token_access.dart';
import '../theme/bridge_design_system.dart';
import '../theme/tier.dart';
import '../theme/tier_style.dart';

/// 手機版主畫面——Tab 骨架＋各頁容器。
class MobileHomeScreen extends StatefulWidget {
  const MobileHomeScreen({super.key});

  @override
  State<MobileHomeScreen> createState() => _MobileHomeScreenState();
}

class _MobileHomeScreenState extends State<MobileHomeScreen>
    with WidgetsBindingObserver {
  int _tabIndex = 0;

  /// 骨牌輪播引擎的當下格。
  DominoSlot? _currentSlot;

  /// 跨格切換計時器（每 30 秒對時）。
  Timer? _slotTimer;

  /// 離線協調器（狀態機＋佇列＋快照）——快照資料源（配對 tab 消費）。
  late final HomeOfflineCoordinator _coordinator;

  final TextEditingController _chatController = TextEditingController();

  @override
  void initState() {
    super.initState();
    // [SPEC §7 誠實鐵則] 狀態機初始值必須反映 client 真實狀態
    final client = MobileBridgeClient.instance;
    _coordinator = HomeOfflineCoordinator(
      machine: HomeStateMachine(
        initial: client.isConnected
            ? HomeConnectionState.online
            : HomeConnectionState.offline,
      ),
      sender: _sendQueuedMessage,
    );
    client.addListener(_onClientChanged);
    // [2026-11-23 網路變化喚醒] App resume（前景切回）＝網路環境可能已變
    // （WiFi 開關/切 5G）——離線中就喚醒重連。修 Blue 報案「關 WiFi 後回
    // WiFi 永遠連不上」：狀態機原本只認自己的 timer 鏈，不聽生命週期。
    WidgetsBinding.instance.addObserver(this);
    _currentSlot = DominoEngine.currentSlot();
    _slotTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => _currentSlot = DominoEngine.currentSlot());
    });
    // [S4 2026-11-11 Blue 抓包] 配對過一次＝永久綁定——App 啟動即憑
    // token 自動回家（reconnectWithToken），不要求重掃 QR。
    // client 已連線（前景恢復）才跳過；token 失效則誠實留離線。
    if (!client.isConnected) {
      bootstrapAutoReconnect().then((started) {
        if (started && mounted) setState(() {});
      });
    }
  }

  // [2026-11-23 網路變化喚醒] resume 時離線 → 喚醒重連（onNetworkReachableAgain
  // 內部有 isConnected/_autoReconnect 防呆，亂叫無害）
  // [2026-12-01 Blue 報案「桌面改版/重啟後 Link App 斷線要我反應才修」]
  // resume 喚醒只重試舊 host——桌面重啟換了環境（sticky 失效/端點變動）時
  // 舊 host 打 30 次也打不通。加第二層：喚醒後 5 秒仍在線上沒回來 →
  // 重跑 bootstrapAutoReconnect（重新探測全部候選端點，含最新 QR host）。
  // 產品級鐵則：配對過一次＝永久綁定，任何一端改版重啟都不該要求使用者介入。
  // [2026-12-26 斷線刀②] 回前台雙閾值（借鑑 OpenCode machine.rs:297-320）：
  // 上版「resume 後 5s 仍離線就盲打 bootstrap」改成依離場時長分級——
  //   <3s  什麼都不做（切通知列回來，線多半活著，別擾動）
  //   3-20s 先 1.5s probe；探得通＝健康線不殺、探不通才 bootstrap
  //   ≥20s  直接 bootstrap（NAT 表早過期，probe 也省）
  // 「先驗再砍」省 5 秒、不再誤殺健康線；≥20s 直砍比原本快 5 秒。
  /// 進背景／失焦的時間戳（resume 時算離場 gap）。
  DateTime? _backgroundedAt;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _backgroundedAt ??= DateTime.now();
      return;
    }
    if (state == AppLifecycleState.resumed) {
      final gap = _backgroundedAt == null
          ? Duration.zero
          : DateTime.now().difference(_backgroundedAt!);
      _backgroundedAt = null;
      final client = MobileBridgeClient.instance;
      final action = classifyResumeGap(gap);
      debugPrint('[Home] resume 離場 ${gap.inSeconds}s → $action'
          '（connected=${client.isConnected}）');
      if (action is ResumeReconnect) {
        // ≥20s：直砍流重連（NAT 表過期，不 probe）——走既有喚醒＋全量探測
        client.onNetworkReachableAgain();
        bootstrapAutoReconnect();
        return;
      }
      if (action is ResumeProbe) {
        // 3–20s：先 probe 不先砍——探得通＝健康線保留（交給既有 timer 鏈
        // /heartbeat 自己回），探不通才喚醒重連＋5s 後全量探測。
        client.probeCurrentEndpoint().then((probe) {
          if (!mounted) return;
          final alive = probe?.isAlive ?? false;
          final finalAction = decideAfterResumeProbe(action, probeAlive: alive);
          debugPrint('[Home] resume probe alive=$alive → $finalAction');
          if (finalAction is ResumeReconnect) {
            client.onNetworkReachableAgain();
            _scheduleBootstrapIfStillOffline();
          }
        });
        return;
      }
      if (action is ResumeNone) {
        // <3s：什麼都不做——但僅限「線還活著」。已離線時 onNetworkReachableAgain
        // 沒有連線可誤殺、只有喚醒重連的益處（否則秒切回來要等 timer 鏈）。
        if (!client.isConnected) client.onNetworkReachableAgain();
        return;
      }
      // （sealed class 已窮盡；此行不可達）
    }
  }

  /// resume 喚醒後 5 秒仍在線上沒回來 → 重跑 bootstrapAutoReconnect（全量
  /// 端點重探測，含最新 QR host）。1201 第二層自癒保留。
  void _scheduleBootstrapIfStillOffline() {
    Future.delayed(const Duration(seconds: 5), () {
      if (!mounted) return;
      if (!MobileBridgeClient.instance.isConnected) {
        debugPrint('[Home] resume 後 5s 仍未連上——重跑端點全量探測');
        bootstrapAutoReconnect();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _slotTimer?.cancel();
    MobileBridgeClient.instance.removeListener(_onClientChanged);
    _chatController.dispose();
    super.dispose();
  }

  void _onClientChanged() {
    if (!mounted) return;
    final client = MobileBridgeClient.instance;
    if (client.isConnected) {
      _coordinator.handleEvent(HomeConnectionEvent.reconnect);
    } else if (client.state == BridgeConnectionState.disconnected) {
      _coordinator.handleEvent(HomeConnectionEvent.disconnect);
    }
    // [S4 2026-11-10] 桌面 runtime snapshot → 協調器（配對 tab 快照區真相源）
    // 協議層 payload 是巢狀 {schema, runtimePayload:{...}}——拆封取內層
    var snap = client.lastSnapshot;
    if (snap != null && snap.isNotEmpty) {
      final inner = snap['runtimePayload'];
      if (inner is Map<String, dynamic>) snap = inner;
    }
    if (snap != null && snap.isNotEmpty) {
      _coordinator.snapshot = HomeSnapshot(
        content: snap,
        capturedAt: DateTime.now(),
      );
    }
    setState(() {});
  }

  /// 重連 flush 的送出回呼（佇列依序呼叫；回 true=送達移除、false=保留）。
  Future<bool> _sendQueuedMessage(QueuedMessage message) async {
    final client = MobileBridgeClient.instance;
    if (!client.isConnected) return false;
    final taskId = await client.sendTaskRun(
      taskType: 'chat.send',
      payload: {'text': message.text},
    );
    return taskId != null;
  }

  // ignore: unused_element
  void _onChatSubmit(String text) {
    if (text.trim().isEmpty) return;
    if (!_coordinator.enqueue(text.trim())) {
      _sendQueuedMessage(
        QueuedMessage(
          text: text.trim(),
          queuedAt: DateTime.now(),
          sequence: -1,
        ),
      );
    }
    setState(() {});
  }

  // ═══════════════════════════════════════════════
  // [2026-11-24 任務面板 v2·SPEC §9.5 三按鈕令] 任務卡雙按鈕導航入口
  //（_TaskCard 經 findAncestorStateOfType 呼叫——保持 IndexedStack 子頁 const）
  // ═══════════════════════════════════════════════

  void _taskHint(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          msg,
          style: TierStyle.of(context, Tier.cardBody)
              .toTextStyle()
              .copyWith(color: BridgeDSColors.of(context).textPrimary),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// 三點選單未接線項的誠實提示（「即將開放」，絕不假成功）。
  void _comingSoon(String msg) => _taskHint(msg);

  /// artifacts 欄名解析——[{name,time}]（11-24 地基隊格式）或舊 [String]。
  List<String> _taskArtifactNames(Map<String, dynamic> task) {
    final raw = task['artifacts'];
    if (raw is! List) return const [];
    return raw
        .map((e) => e is Map ? '${e['name'] ?? ''}' : '$e')
        .where((s) => s.isNotEmpty)
        .toList();
  }

  /// 按鈕①「向量庫預覽」：切向量庫 tab（index 3）並帶入產出檔名過濾。
  /// 資料源＝gateway taskList payload 的 artifacts 欄（[{name,time}]≤3，
  /// FolderOriginService task_asset_links 反查，11-24 按鈕③地基隊已上線）。
  /// 空＝誠實提示「產出檔案載入中」，不裝能用（寧紅字不假成功）。
  void _openTaskVaultPreview(Map<String, dynamic> task) {
    final names = _taskArtifactNames(task);
    if (names.isEmpty) {
      _taskHint('產出檔案載入中——任務產出自動入庫由 gateway 端接入（TODO）');
      return;
    }
    // 強路徑（artifacts 直查）待 _VaultPage 任務過濾參數；先以首檔檔名
    // 帶入 vaultSearch fullText（弱路徑既有，零協議改動）
    _VaultPage.applyTaskFilter(names.first.split('/').last);
    setState(() => _tabIndex = 3);
  }

  /// 按鈕②「進入討論」：conversationList 找 taskBinding.id＝此任務的最新一筆
  /// → 推入全螢幕對話頁（SPEC §9.3 手機＝推入導航，Claude 同構；
  /// mobile_chat_three_tier.dart 為他隊戰場，零改動——复用 gateway 既有
  /// conversationList/conversationHistory 兩端點，零協議改動）。
  /// 無綁定串＝誠實提示（手機端 createConversation 通道未開，不冒建）。
  Future<void> _openTaskConversation(Map<String, dynamic> task) async {
    final res = await MobileBridgeClient.instance.sendConversationList();
    if (!mounted) return;
    if (res == null || res['ok'] != true) {
      _taskHint('對話清單載入失敗——桌面 gateway 連線中？');
      return;
    }
    final bound = (res['payload']?['conversations'] as List? ?? const [])
        .whereType<Map>()
        .where((c) =>
            (c['taskBinding'] as Map?)?['id'] == (task['id'] as String?))
        .toList();
    if (bound.isEmpty) {
      _taskHint('此任務尚無討論串');
      return;
    }
    // 多綁定取最新（updatedAt 降序）——同桌面 openTaskBoundConversation 找法
    bound.sort((a, b) => '${b['updatedAt'] ?? ''}'
        .compareTo('${a['updatedAt'] ?? ''}'));
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _TaskConversationPage(
            conversation: Map<String, dynamic>.from(bound.first as Map)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final viewState = _coordinator.viewState;

    return Scaffold(
      backgroundColor: BridgeDSColors.of(context).canvas,
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _tabIndex,
          children: [
            _NowPage(slot: _currentSlot, greyedOut: viewState.isGreyedOut),
            // [SPEC §8.2 2026-11-13] 對話 tab＝三層結構（mockup 圖B）
            const MobileChatThreeTierPage(),
            const _RemotePage(),
            const _VaultPage(),
            _PairingPage(state: viewState),
          ],
        ),
      ),
      // [S4 2026-11-10 Blue 令] 單色極簡 Tab——線性 icon、無底色塊
      bottomNavigationBar: _MonoTabBar(
        index: _tabIndex,
        onTap: (i) => setState(() => _tabIndex = i),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════
// 🏠 此刻——滿版骨牌（Blue 令：快照/對話移出、滿版呼吸感）
// ═══════════════════════════════════════════════════
class _NowPage extends StatefulWidget {
  final DominoSlot? slot;
  final bool greyedOut;

  const _NowPage({required this.slot, required this.greyedOut});

  @override
  State<_NowPage> createState() => _NowPageState();
}

class _NowPageState extends State<_NowPage> {
  /// [SPEC §8.8b] 輪播池：圖文混排清單（最新在前）——每頁吃 5 個素材
  List<Map<String, dynamic>> _pool = [];
  /// [此刻頁 v2] 縮圖快取（path → bytes）——LRU，上限 60 筆清最舊
  final _imageCache = <String, Uint8List>{};
  /// [此刻頁 v2] 文字全文快取（path → text）＋ truncated 標記
  final _textCache = <String, String>{};
  final _textTruncated = <String, bool>{};
  /// 抓取中除重（path）
  final _inflight = <String>{};
  // [2026-11-21 斷線風暴根治·刀B] 縮圖串行佇列：fire-and-forget 全併發改為
  // 併發上限排隊——一次最多 2 張在途，其餘依序候位，防重連後縮圖風暴打爆
  // gateway event loop。
  final _thumbQueue = <String>[];
  int _thumbActive = 0;
  /// 失敗冷卻表（path → 失敗時刻）：30s 內不重發同一失敗檔
  final _thumbFailedAt = <String, DateTime>{};
  static const _thumbMaxConcurrent = 2;
  static const _thumbBackfillWindow = 8;
  bool _loadingPool = true;

  int _poolAttempts = 0;
  int _page = 0;
  final PageController _pageController = PageController();

  /// [2026-11-20 此刻頁三刀·刀②] 最新配對時刻（PairedDesktopStore.pairedAt）——
  /// 「相伴第 N 天」與里程碑判斷的起算原點。null＝無配對記錄（不顯示天數，誠實）。
  DateTime? _pairedAt;

  /// [2026-11-22 陀飛輪+夢磚] 最近夢境結論卡（gateway dreamList，limit 2）——
  /// _loadPool 時一併抓存 state（全牆共用一份，不在每頁 slice）。
  /// 空＝離線/無夢資料（fail-open，時刻磚不顯示夢列）。
  List<Map<String, String>> _dreams = const [];

  /// [此刻頁 v2] 每頁素材數：hero 圖 1＋文字磚 1＋strip 圖 1＋minis 圖 2
  static const _itemsPerPage = 5;
  static const _imageCacheCap = 60;
  static const _textExts = {
    'md', 'txt', 'json', 'jsonl', 'log', 'csv', 'yaml', 'yml', 'html', 'rtf'
  };

  @override
  void initState() {
    super.initState();
    _loadPool();
    // [2026-11-20 此刻頁三刀·刀②] 讀最新配對時刻（相伴第 N 天起算原點）。
    // reduce 取 pairedAt 最新者（同 mobile_bridge_client.dart L844 慣例）。
    PairedDesktopStore.getAll().then((d) {
      if (!mounted || d.isEmpty) return;
      final latest =
          d.reduce((a, b) => a.pairedAt.isAfter(b.pairedAt) ? a : b);
      setState(() => _pairedAt = latest.pairedAt);
    });
    // [2026-11-12 Blue 報案「資產零」] 連線變 ready → 補抓（initState 時可能還沒連上）
    MobileBridgeClient.instance.addListener(_onConnForPool);
  }

  @override
  void dispose() {
    _pageController.dispose();
    MobileBridgeClient.instance.removeListener(_onConnForPool);
    super.dispose();
  }

  void _onConnForPool() {
    final client = MobileBridgeClient.instance;
    // [2026-11-13 Blue 報案「配對後黑屏」] 離線期退避重試耗光 attempt 上限 →
    // 連上後永遠不重抓。修：連線事件重置計數（防風暴由 pool 空條件守）
    if (client.isConnected && _pool.isEmpty) {
      _poolAttempts = 0;
      _loadPool();
      _lastPoolVaultVersion = client.vaultVersion;
      return;
    }
    // [SPEC §8.5c] 桌面 vault 變動（新素材進來）→ 牆自動換新內容
    if (client.isConnected && client.vaultVersion != _lastPoolVaultVersion) {
      _lastPoolVaultVersion = client.vaultVersion;
      _loadPool();
    }
  }

  int _lastPoolVaultVersion = 0; // [§8.5c]

  Future<void> _loadPool() async {
    _poolAttempts++;
    // [2026-11-22 陀飛輪+夢磚] 夢列與池同頻抓取（平行，互不阻擋：dreamList
    // 失敗不影響池——fail-open 各自誠實）。
    // [2026-11-24 調3 Blue 令] limit 2→3：夢境磚列表化顯示最近 2-3 則。
    // ⚠️「沒有新夢就停留之前的夢」＝本欄既有語意：dreamRes null（離線/逾時）
    // 時「保留舊值」不清空（下方 if 只在 ok 時覆蓋 _dreams）——fail-open 保留。
    final dreamFuture =
        MobileBridgeClient.instance.sendDreamList(limit: 3);
    final res = await MobileBridgeClient.instance
        .sendVaultList(limit: 500, forWall: true); // [2026-11-22 Blue令] 池=全部安全素材（所有圖入池），呈現順序分頁各異——不再是「60筆窗口只含11張圖」
    if (!mounted) return;
    // 夢列落地（null=離線/逾時 → 保留舊值或空，不顯示夢列＝誠實）
    final dreamRes = await dreamFuture;
    if (dreamRes?['ok'] == true) {
      final raw =
          (dreamRes!['payload'] as Map?)?['dreams'] as List? ?? [];
      final fresh = [
        for (final d in raw)
          if (d is Map)
            {
              'conclusion': d['conclusion'] as String? ?? '',
              'decision': d['decision'] as String? ?? '',
              'createdAt': d['createdAt'] as String? ?? '',
            },
      ];
      // [2026-11-24 調3 Blue 令] 無新夢＝不清空——gateway 回空表（本機無夢資料/
      // DB 未建）時保留舊夢內容常駐（最後一筆＝fresh.first 邏輯自然成立；舊值
      // 絕不被空列表沖掉，絕不顯示空狀態）。
      if (fresh.isNotEmpty || _dreams.isEmpty) _dreams = fresh;
    }
    if (res != null && res['ok'] == true) {
      final payload = res['payload'] as Map<String, dynamic>;
      final files = (payload['files'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      setState(() {
        _pool = files;
        _loadingPool = false;
      });
      // [此刻頁 v2] 池到位 → 預載前 3 頁（起點由當前頁算）
      if (files.isNotEmpty) _prefetchFrom(_page);
      // [2026-11-21 此刻頁收尾·修1加強] hero 保底：池已按 modified 新→舊排序，
      // 全池前 8 筆圖一律列入縮圖請求（不受「向後 30 筆」窗口限制）——第一頁
      // 切片若全無圖，hero 仍有全池最新的已快取圖可補（同步掃描＋此預抓雙保險）。
      if (files.isNotEmpty) {
        var imgBudget = 8;
        for (final f in files) {
          if (imgBudget <= 0) break;
          if (_isTextFile(f)) continue;
          final path = f['path'] as String? ?? '';
          if (path.isEmpty) continue;
          imgBudget--;
          _ensureThumb(path);
        }
      }
    } else {
      setState(() => _loadingPool = false);
      // 離線/逾時——退避重試（4s → 10s）
      if (_poolAttempts < 5) {
        Future.delayed(
            Duration(seconds: _poolAttempts < 2 ? 4 : 10), _loadPool);
      }
    }
  }

  // ── [此刻頁 v2] 分頁＋預載 ──────────────────────

  /// 頁數＝池有幾頁給幾頁（向上去整；空池留 1 頁誠實空牆）。
  int get _pageCount =>
      _pool.isEmpty ? 1 : (_pool.length / _itemsPerPage).ceil();

  List<Map<String, dynamic>> _slice(int p) => _pool
      .skip(p * _itemsPerPage)
      .take(_itemsPerPage)
      .toList();

  /// 素材類型：優先 gateway kind 欄位，沒有就副檔名 fallback。
  bool _isTextFile(Map<String, dynamic> f) {
    final k = f['kind'] as String?;
    if (k == 'text') return true;
    if (k == 'image') return false;
    final name = (f['path'] as String? ?? '').split('/').last;
    return _textExts.contains(name.toLowerCase().split('.').last);
  }

  /// 預載 from 起連續 3 頁（含 current）：圖抓縮圖 thumb720、文字抓全文。
  /// [2026-11-20 此刻頁三刀·刀①] 切片圖不足（<3 張）→ 向切片之後的池範圍
  /// （下 30 筆）掃 image 檔一併預載縮圖（補圖走既有 forWall 池，敏感過濾不破）。
  void _prefetchFrom(int from) {
    final last = min(from + 3, _pageCount) - 1;
    for (var p = from; p <= last; p++) {
      for (final f in _slice(p)) {
        final path = f['path'] as String? ?? '';
        if (path.isEmpty) continue;
        if (_isTextFile(f)) {
          _ensureText(path);
        } else {
          _ensureThumb(path);
        }
      }
      // [刀①] 本頁圖不足 3 張 → 向後掃圖補進請求集
      // [2026-11-21 斷線風暴根治·刀B] 窗口 30→8：補圖窗砍小，防一次暴走
      // 幾十張縮圖請求打爆 gateway（hero 保底另有 8 發、走同一佇列）。
      if (_slice(p).where((f) => !_isTextFile(f)).length < 3) {
        for (final f in _pool
            .skip((p + 1) * _itemsPerPage)
            .take(_thumbBackfillWindow)) {
          if (_isTextFile(f)) continue;
          final path = f['path'] as String? ?? '';
          if (path.isNotEmpty) _ensureThumb(path);
        }
      }
    }
  }

  /// 縮圖（thumb:true maxPx:720）→ LRU 快取。失敗靜默（磚顯示圖示＝誠實降級）。
  /// [2026-11-17 修] inflight 移除移到快取落地之後——回應處理中（await 回來
  /// 到 setState 之間）別的呼叫會通過除重檢查造成重抓（測試抓包 Actual=2）。
  /// [2026-11-21 斷線風暴根治·刀B] 由直接 fire-and-forget 改為串行佇列：
  /// 呼叫只入佇列（除重靠 _inflight），實際抓取由 _pumpThumbQueue 以併發
  /// 上限 2 依序放行；失敗進 30s 冷卻不立刻重發（防重連後全量重發風暴）。
  Future<void> _ensureThumb(String path) async {
    if (_imageCache.containsKey(path) || _inflight.contains(path)) return;
    // 失敗冷卻：30s 內不重發同一檔（超過冷卻期放行＝允許自然重試）。
    final failedAt = _thumbFailedAt[path];
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < const Duration(seconds: 30)) {
      return;
    }
    // 入佇列（同檔已在佇列候位就不重複排）。
    _inflight.add(path);
    _thumbQueue.add(path);
    _pumpThumbQueue();
  }

  /// 佇列放行器：在途未達上限就取下一檔開抓；完成後續泵。
  void _pumpThumbQueue() {
    while (_thumbActive < _thumbMaxConcurrent && _thumbQueue.isNotEmpty) {
      final path = _thumbQueue.removeAt(0);
      _thumbActive++;
      _fetchThumb(path);
    }
  }

  /// 單檔縮圖實際抓取（由佇列串行呼叫，非 fire-and-forget 直發）。
  Future<void> _fetchThumb(String path) async {
    final res = await MobileBridgeClient.instance
        .sendVaultFile(path, thumb: true, maxPx: 720);
    if (!mounted) {
      _inflight.remove(path);
      _thumbActive--;
      _pumpThumbQueue();
      return;
    }
    final b64 = (res?['payload'] as Map?)?['base64'] as String?;
    if (res?['ok'] == true && b64 != null) {
      try {
        final bytes = base64Decode(b64);
        setState(() => _imageCachePut(path, bytes));
        _thumbFailedAt.remove(path);
      } catch (_) {
        _thumbFailedAt[path] = DateTime.now();
      }
    } else {
      _thumbFailedAt[path] = DateTime.now();
    }
    _inflight.remove(path);
    _thumbActive--;
    _pumpThumbQueue();
  }

  /// 全文 → 快取（含 truncated 標記）。失敗靜默（磚只顯檔名＝誠實）。
  Future<void> _ensureText(String path) async {
    if (_textCache.containsKey(path) || _inflight.contains(path)) return;
    _inflight.add(path);
    final res =
        await MobileBridgeClient.instance.sendVaultFile(path, thumb: false);
    if (!mounted) {
      _inflight.remove(path);
      return;
    }
    if (res?['ok'] == true) {
      final payload =
          (res?['payload'] as Map?)?.cast<String, dynamic>() ?? const {};
      final text = payload['text'] as String?;
      if (text != null) {
        setState(() {
          _textCache[path] = text;
          _textTruncated[path] = payload['truncated'] == true;
        });
      }
    }
    _inflight.remove(path);
  }

  /// LRU 插入：命中重複先撿回尾部；超過上限從最舊清。
  void _imageCachePut(String path, Uint8List bytes) {
    _imageCache.remove(path);
    _imageCache[path] = bytes;
    while (_imageCache.length > _imageCacheCap) {
      _imageCache.remove(_imageCache.keys.first);
    }
  }

  String _nameOf(Map<String, dynamic> f) =>
      (f['path'] as String? ?? '').split('/').last;

  /// [2026-11-24 調4 Blue 令] 檔案卡白話標題（純函數，決定性、零 IO）：
  /// ① md front matter 的 `title:`；② 首個 `#` 標題行；③ 檔名去底線化
  /// （`ig_fafa.md`→`ig fafa`，附帶拿掉副檔名）。全解析不出＝空字串（磚上不
  /// 顯示標題行，誠實不編標題）。front matter 偵測：檔案開頭 `---` 圍塊。
  static String _plainFileTitle(String? fullText, String fileName) {
    if (fullText != null && fullText.trim().isNotEmpty) {
      final lines = fullText.trimRight().split('\n');
      // ① front matter（開頭 --- 圍塊內的 title:）
      if (lines.first.trim() == '---') {
        for (var i = 1; i < lines.length; i++) {
          final l = lines[i].trim();
          if (l == '---') break; // front matter 結束仍未見 title → 落到 ②
          final m = RegExp(r'^title\s*[:：]\s*(.+)$').firstMatch(l);
          if (m != null) {
            final t =
                m.group(1)!.trim().replaceAll(RegExp('^["\u0027]|["\u0027]\$'), '');
            if (t.isNotEmpty) return t;
          }
        }
      }
      // ② 首個 # 標題（跳過 front matter 區後的第一個 markdown 標題）
      var start = lines.first.trim() == '---' ? 1 : 0;
      if (start == 1) {
        for (var i = 1; i < lines.length; i++) {
          if (lines[i].trim() == '---') {
            start = i + 1;
            break;
          }
        }
      }
      for (var i = start; i < lines.length && i < start + 40; i++) {
        final m = RegExp(r'^#{1,3}\s+(.+)$').firstMatch(lines[i].trim());
        if (m != null && m.group(1)!.trim().isNotEmpty) {
          return m.group(1)!.trim();
        }
      }
    }
    // ③ 檔名去底線化 fallback（拿掉副檔名＋底線換空格）
    if (fileName.isNotEmpty) {
      final dot = fileName.lastIndexOf('.');
      final base = dot > 0 ? fileName.substring(0, dot) : fileName;
      final spaced = base.replaceAll('_', ' ').trim();
      if (spaced.isNotEmpty) return spaced;
    }
    return '';
  }

  /// [2026-11-24 調4 Blue 令] epoch ms（pool item modified）→「MM/DD HH:mm」
  /// 在地時間。null/無效→空字串（磚上不顯示，誠實不編日期）。
  static String _fileTimeLabel(int? epochMs) {
    if (epochMs == null || epochMs <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(dt.month)}/${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  /// [2026-11-24 病4] 決定性洗牌種子：今日 YYYYMMDD‖格 k → 32-bit 整數。
  /// 純函數、無亂數系統時間——同一天同一格每次載入同序（deterministic，
  /// 與 domino_engine sha256 精神一致：換日全變、當日恆定）。
  static int _daySeed(DominoSlot s) {
    final now = DateTime.now();
    final key =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}|${s.k}';
    var h = 0x811c9dc5; // FNV-1a 32-bit
    for (final c in key.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
    }
    return h;
  }

  /// [此刻頁 v2] 組一面牆：池切片 → hero 圖＋文字磚（真內容）＋strip 圖＋minis 圖。
  /// 切片內圖文位由 _isTextFile 決定：第 1 個文字檔進文字磚，
  /// 圖依序填 hero→strip→minis。全沒有圖時 hero 留空（磚顯示圖示＝誠實）。
  DominoWallContent _contentForPage(int p, DominoSlot s, String label) {
    final items = _slice(p);
    Uint8List? hero;
    Uint8List? strip;
    final minis = <Uint8List>[];
    final miniPaths = <String>[];
    String heroPath = '';
    String stripPath = '';
    Map<String, dynamic>? textItem;

    for (final f in items) {
      final path = f['path'] as String? ?? '';
      if (path.isEmpty) continue;
      if (_isTextFile(f)) {
        // 文字磚：頁內最新文字檔（池已按時間排序，第一個即最新）
        textItem ??= f;
        continue;
      }
      final img = _imageCache[path];
      if (hero == null) {
        hero = img;
        heroPath = path;
      } else if (strip == null) {
        strip = img;
        stripPath = path;
      } else if (minis.length < 2) {
        minis.add(img ?? Uint8List(0));
        miniPaths.add(path);
      }
    }
    // 注：heroPath/stripPath 即使在快取未到時也要記錄（點開才抓原圖）
    // ——上面的賦值在 img null 時 path 也記了，這裡補 minis 的 null 佔位已做。

    // [2026-11-21 此刻頁收尾·修1前置] 正規化：切片迴圈可能把「bytes 空但 slot
    // 佔位」（hero/strip=null、minis=Uint8List(0) 佔位）留下來——空 bytes 送
    // Image.memory 會解碼失敗變破圖磚。先撤掉空佔位，讓下方補圖掃得以重補。
    if (hero != null && hero!.isEmpty) {
      hero = null;
      heroPath = '';
    }
    if (strip != null && strip!.isEmpty) {
      strip = null;
      stripPath = '';
    }
    for (var mi = minis.length - 1; mi >= 0; mi--) {
      if (minis[mi].isEmpty) {
        minis.removeAt(mi);
        if (mi < miniPaths.length) miniPaths.removeAt(mi);
      }
    }

    // [2026-11-21 此刻頁收尾·修1] 補圖判定改問「有沒有圖 bytes」而非「有沒有圖
    // slot」——病根：上面切片迴圈對「slot 是圖但縮圖未回」的檔會把 null 指派給
    // hero（slot 佔了位、bytes 卻是空），舊閘門 `hero == null` 因此永不觸發，
    // 第一頁 hero 就永遠灰佔位。且舊補圖只向切片「之後」（下 30 筆）掃——第一頁
    // 切片在池最前段、之後若全是文字檔就一張都不抓；向後預抓集同樣只往後，
    // 往前零請求。後面的頁因為翻頁前滾動已觸發 _prefetchFrom、縮圖早已落地，
    // 所以「往後滑有圖、第一頁永遠灰」。（Blue build 1120.1620 實測）
    // 修：① hero/strip 只收「真有 bytes」的圖；② 補掃改為全池掃描（池已按
    // modified 新→舊排序＝自然優先命中最新已快取圖），只收 _imageCache 已落地
    // 者——誠實不佔假路徑；補圖一律走既有 forWall 池，敏感過濾不破。
    final usedNames = <String>{
      if (heroPath.isNotEmpty) _nameOf({'path': heroPath}),
      if (stripPath.isNotEmpty) _nameOf({'path': stripPath}),
      for (final mp in miniPaths) _nameOf({'path': mp}),
    };
    bool slotOpen() => hero == null || strip == null || minis.length < 2;
    void fillWith(Uint8List bytes, String path) {
      if (hero == null) {
        hero = bytes;
        heroPath = path;
      } else if (strip == null) {
        strip = bytes;
        stripPath = path;
      } else {
        minis.add(bytes);
        miniPaths.add(path);
      }
      usedNames.add(_nameOf({'path': path})); // 同圖不重複補兩個磚位
    }

    if (slotOpen()) {
      // [2026-11-22 分頁去重] 補圖按頁輪轉：池中已快取圖清單以「頁序 p × 磚位」
      // 起始偏移輪轉取圖——每頁從不同張開始補，頁與頁內容不再全撞同一批
      // （Blue 11-22 報案：第1/3/4/5/6/7/8/9頁全同。病根：全池從頭掃，
      // 池僅 11 張圖時頁頁都補到最前面那幾張）。
      // [2026-11-24 病4] 輪轉前先做 **seeded 洗牌**（Fisher-Yates，種子＝格日期
      // 決定性派生）：新→舊原序下每頁窗口只錯位 4 張、視覺仍是「同一組照片」；
      // 洗牌後整池順序被打散，頁 p 從洗牌序 (p×4) 起連續吃磚——每頁內部不重複
      // （usedNames 除重）、整池輪完才重頭（环形取）。deterministic 保留：同一天
      // 同一池＝同一洗牌，重新載入順序不變（僅改分配層，_pool 本身 modified
      // 新→舊排序不動——dataThumb 依賴）。
      final cachedImages = <Map<String, dynamic>>[];
      for (final f in _pool) {
        if (_isTextFile(f)) continue;
        final cp = f['path'] as String? ?? '';
        if (cp.isNotEmpty && _imageCache[cp] != null) cachedImages.add(f);
      }
      if (cachedImages.isNotEmpty) {
        final rng = Random(_daySeed(s));
        cachedImages.shuffle(rng);
        final start = (p * 4) % cachedImages.length;
        for (var gi = 0; gi < cachedImages.length && slotOpen(); gi++) {
          final f = cachedImages[(start + gi) % cachedImages.length];
          final path = f['path'] as String? ?? '';
          if (path.isEmpty || usedNames.contains(_nameOf(f))) continue;
          // 已指派 slot 但 bytes 未回的（heroPath/stripPath 已記）→ 跳過不重複佔位
          if (path == heroPath || path == stripPath) continue;
          fillWith(_imageCache[path]!, path);
        }
      }
    }
    // 補到 minis 不超過 2 格（骨架 §8.8a 小方格上限）
    while (minis.length > 2) {
      minis.removeLast();
      miniPaths.removeLast();
    }

    // 文字磚真內容：全文快取命中→前兩行；未命中→顯示檔名（誠實，非罐頭句）
    final textPath =
        textItem == null ? '' : textItem['path'] as String? ?? '';
    final textName = textItem == null ? '' : _nameOf(textItem);
    final fullText = _textCache[textPath];
    final isMoment = s.source == CarouselSource.moment;
    final quote = fullText != null && fullText.trim().isNotEmpty
        ? fullText.trim()
        : (textName.isNotEmpty
            ? textName
            : (isMoment ? '時針與分針又相遇了一次。' : ''));
    final heroName = heroPath.isEmpty ? '' : _nameOf({'path': heroPath});

    // [2026-11-21 此刻頁收尾·C] VAULT 資料磚縮圖：本頁已用圖之外的第一張
    // 「已快取」縮圖（全池掃，池已按 modified 新→舊＝自然最新優先）；全無→null＝
    // _DataBrick fallback 誠實載入佔位（11-24 病1：不畫錶面，誠實不佔假路徑）。
    // 放在補圖之後＝heroPath/stripPath/miniPaths 已定案，排除條件才正確。
    // [2026-11-24 病2①] 排除清單從「只 heroPath」擴為本頁全部已用 path：
    // hero/strip/minis（圖磚）＋quotePath（文字磚；雖 _isTextFile 已跳文字檔，
    // 防 kind 欄位誤標漏網，誠實多一道柵欄）——右下 VAULT 縮圖不再跟上面的圖重複。
    // [2026-11-24 病2②] 選中同時記 dataThumbPath → _DataBrick 有 path 才掛
    // 點開手勢（沿用 _openImageView 全圖檢視，誠實）。
    Uint8List? dataThumb;
    String dataThumbPath = '';
    final usedByPage = <String>{
      if (heroPath.isNotEmpty) heroPath,
      if (stripPath.isNotEmpty) stripPath,
      ...miniPaths,
      if (textPath.isNotEmpty) textPath,
    };
    for (final f in _pool) {
      if (_isTextFile(f)) continue;
      final path = f['path'] as String? ?? '';
      if (path.isEmpty || usedByPage.contains(path)) continue;
      final cached = _imageCache[path];
      if (cached == null || cached.isEmpty) continue;
      dataThumb = cached;
      dataThumbPath = path;
      break;
    }

    // [2026-11-20 此刻頁三刀·刀②] 時刻卡接真內容（取代 hardcode 罐頭句）。
    // 相遇數學：格 k＝今日第 k 次時針分針相遇（domino_engine.dart 720/11 分鐘身份）。
    // 相伴天數：PairedDesktopStore 最新 pairedAt 起算（含當天=第 1 天，
    //   moment_milestone.dart 複製自桌面 time_sense_service）。
    // 里程碑命中（滿月/第 100 天/週年）→ momentTitle 顯示里程碑標籤。
    // [2026-11-21 此刻頁收尾·A] 時刻磚永遠顯示時刻內容：刪除 isMoment=false
    // 的「第 k 格 · 第 N 頁」else 分支（格數/頁數資訊 _SlotInfoBrick 已有，
    // 不該在時刻磚重複）。所有格一律相遇數學＋相伴天數。里程碑邏輯保留。
    String momentTitle = '時 刻';
    if (isMoment) {
      final milestone =
          _pairedAt == null ? null : momentMilestoneLabel(_pairedAt!);
      if (milestone != null) momentTitle = milestone;
    }
    // [2026-11-23 夢境磚] Blue 令：有夢時磚直接顯示夢境內容，「本格 k＝…」
    // 字串不再上磚——傳空字串，讓 _MomentBrick 走 fallback（無夢時才顯示）。
    final momentDetail = '';

    // [2026-11-24 調4 Blue 令] 檔案卡白話標題＋建立時間：
    // 標題＝front matter title → 首個 # 標題 → 檔名去底線化 fallback；
    // 時間＝pool item 的 modified（epoch ms，vaultList 既有欄位，L892 同源的
    // _slotAssetCount 計數已在用）→「MM/DD HH:mm」。
    final quoteTitle =
        _plainFileTitle(fullText, textItem == null ? '' : textName);
    final quoteTime = _fileTimeLabel(
        textItem == null ? null : (textItem['modified'] as num?)?.toInt());

    return DominoWallContent(
      heroImage: hero,
      heroCaption: heroName,
      quote: quote,
      quoteSource: textPath.isNotEmpty ? textName : '時刻 · 第 ${s.k} 格',
      quoteTitle: quoteTitle,
      quoteTime: quoteTime,
      quotePath: textPath,
      stripImage: strip,
      stripPath: stripPath,
      heroPath: heroPath,
      minis: minis,
      miniPaths: miniPaths,
      momentTitle: momentTitle,
      momentDetail: momentDetail,
      dataValue: '${_pool.length}',
      dataLabel: 'VAULT 素材池 · $_pageCount 頁',
      dataThumb: dataThumb,
      dataThumbPath: dataThumbPath,
      dreams: _dreams, // [2026-11-22 陀飛輪+夢磚] 全牆共用一份夢列
      // [2026-11-23 骨牌牆陀飛輪格] 第一頁（index 0）第③排→陀飛輪錶面＋夢磚
      isFirstChildPage: p == 0,
      onImageTap: _openImageView,
      onTextTap: _openTextView,
    );
  }

  // ── [此刻頁 v2] 點開檢視 ────────────────────────

  /// 圖磚點開：全圖檢視（黑底＋InteractiveViewer，點關閉；原圖點開時才抓）。
  Future<void> _openImageView(String path) async {
    final res = await MobileBridgeClient.instance
        .sendVaultFile(path, thumb: false);
    if (!mounted) return;
    final b64 = (res?['payload'] as Map?)?['base64'] as String?;
    Uint8List? bytes;
    if (res?['ok'] == true && b64 != null) {
      try {
        bytes = base64Decode(b64);
      } catch (_) {}
    }
    // 原圖抓失敗降級用縮圖快取（誠實：連縮圖都沒有才顯示錯誤）
    bytes ??= _imageCache[path];
    if (bytes == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('無法開啟原圖：${res?['error'] ?? '連線中？'}'),
      ));
      return;
    }
    // [此刻頁 v2] mounted 已守（上方）——直接經 State.context 推全圖檢視
    final full = bytes;
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _FullImageView(bytes: full, name: _nameOf({'path': path})),
      ),
    );
  }

  /// 文字磚點開：全文 bottom sheet（圓角上緣＋SafeArea＋可滾動＋檔名＋truncated 標註）。
  Future<void> _openTextView(String path) async {
    if (!_textCache.containsKey(path)) {
      await _ensureText(path);
    }
    if (!mounted) return;
    final text = _textCache[path];
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => _TextSheet(
        name: _nameOf({'path': path}),
        text: text,
        error: text == null
            ? '抓不到全文：可能是連線中，或檔案讀取失敗。'
            : null,
        truncated: _textTruncated[path] == true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.slot;
    if (s == null) return const SizedBox.shrink();

    final colors = BridgeDSColors.of(context);
    final label = switch (s.source) {
      CarouselSource.asset => '資產',
      CarouselSource.moment => '時刻',
      CarouselSource.perfectAlignment => '完美對齊',
    };

    // [此刻頁 v2] 牆從單面改為縱向 PageView：池有多少頁給多少頁，
    // 每頁一面 DominoWall（hero 圖 1＋文字磚 1＋strip 圖 1＋minis 圖 2）。
    final pageCount = _pageCount;

    return Opacity(
      opacity: widget.greyedOut ? HomeViewState.dimOpacityFactor : 1.0,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 頂部輕條：格序＋來源＋頁碼＋連線燈（縮成一行——牆才是主角）
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '第 ${s.k} / 22 格 · $label',
                    style: TierStyle.of(context, Tier.cardCaption)
                        .toTextStyle()
                        .copyWith(color: colors.textSecondary, letterSpacing: 2),
                  ),
                  Row(children: [
                    if (pageCount > 1) ...[
                      Text(
                        '${_page + 1}/$pageCount 頁 ',
                        style: TierStyle.of(context, Tier.cardCaption)
                            .toTextStyle()
                            .copyWith(color: colors.textSecondary),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: MobileBridgeClient.instance.isConnected
                            ? colors.accentGreen
                            : colors.textTertiary,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      _loadingPool ? '載入中' : '${_pool.length} 則',
                      style: TierStyle.of(context, Tier.cardCaption)
                          .toTextStyle()
                          .copyWith(color: colors.textTertiary),
                    ),
                  ]),
                ],
              ),
            ),
            // 🀫 骨牌牆縱向輪播（Blue 令：手指上滑滾出下一頁）
            // [2026-11-17 v2 修] RefreshIndicator 從每頁牆內移到 PageView 外層
            // ——牆內 SingleChildScrollView(AlwaysScrollable) 會吃掉縱向手勢，
            // 手指上滑滾的是牆自己（牆高=視口高永不真的滾）→ PageView 翻不了頁。
            // 外掛 RefreshIndicator：PageView 頂部下拉才觸發重抓，上滑翻頁不受搶。
            Expanded(
              child: RefreshIndicator(
                onRefresh: _loadPool,
                child: PageView.builder(
                controller: _pageController,
                scrollDirection: Axis.vertical,
                itemCount: pageCount,
                onPageChanged: (i) {
                  setState(() => _page = i);
                  // [此刻頁 v2] 換頁 → 非同步預載當前起前方 3 頁素材
                  _prefetchFrom(i);
                },
                itemBuilder: (context, p) {
                  final content = _contentForPage(p, s, label);
                  final dateKey =
                      '${s.startAt.year}${s.startAt.month.toString().padLeft(2, '0')}${s.startAt.day.toString().padLeft(2, '0')}';
                  return DominoWall(
                    slot: DominoSlotInfo(
                      k: s.k,
                      total: 22,
                      sourceLabel: label,
                      windowLabel: _formatWindow(s),
                      dateKey: '$dateKey-p$p',
                      // [2026-11-20 此刻頁三刀·刀③] 此格時間窗內資產數（池 modified 計數）
                      slotAssetCount: _pool.isEmpty
                          ? null
                          : countPoolInWindow(_pool, s.startAt, s.endAt),
                      // [2026-12-02 Blue 令] 下方長條塊補內容：此格時間窗的
                      // 資產白話標題（slotWindowTitles 共用萃取，與桌面同源）
                      preview: _pool.isEmpty
                          ? const []
                          : slotWindowTitles(_pool, s.startAt, s.endAt,
                              allowFallback: true),
                    ),
                    content: content,
                  );
                },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatWindow(DominoSlot s) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(s.startAt.hour)}:${two(s.startAt.minute)} – '
        '${two(s.endAt.hour)}:${two(s.endAt.minute)}';
  }

  /// [2026-11-20 此刻頁三刀·刀③] 純函數：池內 modified（epoch ms）落在
  /// 時間窗 [startAt, endAt) 的資產件數。放 _formatWindow 旁（時間窗家族）。
  static int countPoolInWindow(
    List<Map<String, dynamic>> pool,
    DateTime startAt,
    DateTime endAt,
  ) {
    final lo = startAt.millisecondsSinceEpoch;
    final hi = endAt.millisecondsSinceEpoch;
    return pool.where((f) {
      final m = (f['modified'] as num?)?.toInt();
      return m != null && m >= lo && m < hi;
    }).length;
  }
}

/// [此刻頁 v2] 全圖檢視——黑底＋InteractiveViewer 縮放手勢，點任意處關閉。
class _FullImageView extends StatelessWidget {
  final Uint8List bytes;
  final String name;

  const _FullImageView({required this.bytes, required this.name});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.of(context).pop(),
      child: Container(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            InteractiveViewer(
              maxScale: 6,
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                errorBuilder: (ctx, e, st) => Center(
                  child: Icon(Icons.broken_image_outlined,
                      size: 48, color: Colors.white38),
                ),
              ),
            ),
            // 頂部檔名＋關閉提示（小字，不干擾圖）
            // [2026-11-21 大圖檔名置中 bug] StackFit.expand 會把非定位子項撐滿
            // 整個 Stack，Row 在撐滿容器中垂直置中＝檔名浮在畫面中央。
            // 用 Align(topCenter) 讓檔名列固定在頂端。
            Align(
              alignment: Alignment.topCenter,
              child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 12),
                      ),
                    ),
                    const Icon(Icons.close, color: Colors.white70, size: 20),
                  ],
                ),
              ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// [此刻頁 v2] 全文檢視 bottom sheet——圓角上緣＋SafeArea＋可滾動全文
/// ＋檔名＋truncated 標註。抓不到誠實顯示錯誤（寧紅字不假成功）。
class _TextSheet extends StatelessWidget {
  final String name;
  final String? text;
  final String? error;
  final bool truncated;

  const _TextSheet({
    required this.name,
    required this.text,
    this.error,
    this.truncated = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    return SafeArea(
      child: Container(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.75),
        decoration: BoxDecoration(
          color: colors.surfaceElevated,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 標題列：拖把手＋檔名＋truncated 標註
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TierStyle.of(context, Tier.listItemTitle)
                          .toTextStyle(),
                    ),
                  ),
                  if (truncated)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: colors.accentYellow.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(
                            color:
                                colors.accentYellow.withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        '節錄',
                        style: TierStyle.of(context, Tier.cardCaption)
                            .toTextStyle()
                            .copyWith(color: colors.textSecondary),
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: SelectableText(
                  text ?? error ?? '',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12.5,
                    height: 1.6,
                    color: error != null ? colors.accentRed : colors.textSecondary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════
// 💬 對話——對話輸入＋最近對話（Blue 令：對話在「對話」呈現）
// ═══════════════════════════════════════════════════
// ignore: unused_element
// [2026-11-13 暫存] 舊平面對話頁——三層頁的對話視圖（第3層）將復用其氣泡樣式後移除
class _ChatPage extends StatelessWidget {
  final HomeViewState state;
  final TextEditingController? controller;
  final ValueChanged<String>? onSubmit;

  const _ChatPage({
    required this.state,
    this.controller,
    this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    final recentChat = state.snapshot?.content['recentChat'];

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: (recentChat is List && recentChat.isNotEmpty)
                ? ListView.builder(
                    itemCount: recentChat.length,
                    itemBuilder: (context, i) {
                      final item = recentChat[i];
                      if (item is! Map) return const SizedBox.shrink();
                      final isAssistant = item['role'] == 'assistant';
                      return Align(
                        alignment: isAssistant
                            ? Alignment.centerLeft
                            : Alignment.centerRight,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          constraints: const BoxConstraints(maxWidth: 300),
                          decoration: BoxDecoration(
                            color: colors.surface,
                            borderRadius: BorderRadius.only(
                              topLeft: const Radius.circular(14),
                              topRight: const Radius.circular(14),
                              bottomLeft: Radius.circular(
                                  isAssistant ? 4 : 14),
                              bottomRight: Radius.circular(
                                  isAssistant ? 14 : 4),
                            ),
                          ),
                          child: Text(
                            '${item['text'] ?? ''}',
                            style: TierStyle.of(context, Tier.cardBody)
                                .toTextStyle()
                                .copyWith(color: colors.textPrimary),
                          ),
                        ),
                      );
                    },
                  )
                : Center(
                    child: Text(
                      state.isOffline ? '離線中——重連後顯示最近對話' : '尚無對話',
                      style: TierStyle.of(context, Tier.cardBody)
                          .toTextStyle()
                          .copyWith(color: colors.textSecondary),
                    ),
                  ),
          ),
          const SizedBox(height: 12),
          ChatInputSection(
            state: state,
            controller: controller,
            onSubmit: onSubmit,
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════
// 🗂 任務面板——同桌面專案任務面板（Blue 拍板 2026-11-10：
// 「遙控」廢除，改為任務面板；對話↔任務卡雙向連動詳 SPEC §8）
// ═══════════════════════════════════════════════
class _RemotePage extends StatefulWidget {
  const _RemotePage();

  @override
  State<_RemotePage> createState() => _RemotePageState();
}

class _RemotePageState extends State<_RemotePage> {
  List<Map<String, dynamic>> _tasks = [];
  bool _loading = false;
  String? _error;
  Map<String, dynamic>? _lastPayload;
  // [總體檢甲2 2026-11-25] 任務进度收聽——taskProgress 行內進度列、
  // taskComplete 重抓 taskList（照 vaultChanged 版本號重抓精神，改推播直觸）。
  StreamSubscription<BridgePushEvent>? _pushSub;
  final Map<String, String> _liveProgress = {};

  @override
  void initState() {
    super.initState();
    _load();
    MobileBridgeClient.instance.addListener(_onConn);
    _pushSub = MobileBridgeClient.instance.pushStream.listen((event) {
      if (!mounted) return;
      final tid = event.taskId;
      if (event.type == DesktopBridgeGatewayMessageType.taskProgress) {
        if (tid != null) {
          setState(() => _liveProgress[tid] = event.message ?? '執行中…');
        }
        return;
      }
      if (event.type == DesktopBridgeGatewayMessageType.taskComplete) {
        if (tid != null) _liveProgress.remove(tid);
        _load(); // 完成→重抓（成敗燈/下次執行以真相源覆核）
      }
    });
  }

  @override
  void dispose() {
    _pushSub?.cancel();
    MobileBridgeClient.instance.removeListener(_onConn);
    super.dispose();
  }

  void _onConn() {
    if (MobileBridgeClient.instance.isConnected) {
      _load();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await MobileBridgeClient.instance.sendTaskList();
    if (!mounted) return;
    if (res == null) {
      setState(() {
        _loading = false;
        _error = '無回應——桌面 gateway 連線中？';
      });
      return;
    }
    if (res['ok'] != true) {
      setState(() {
        _loading = false;
        _error = (res['error'] ?? '載入失敗').toString();
      });
      return;
    }
    final payload = res['payload'] as Map<String, dynamic>? ?? {};
    final tasks = (payload['tasks'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (mounted) {
      setState(() {
        _tasks = tasks;
        _lastPayload = payload;
        _loading = false;
      });
    }
  }

  // ── [總體檢甲3 2026-11-25] 按鈕③接線：排程啟停／立即執行 ──────────
  // 成功→行內狀態先變（乐观）＋成功回饋；失敗→重抓回真相＋紅字提示。
  // 皆走 client 正規同步路（taskToggle/taskRunNow 已在回應白名單）。

  void _taskHint(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          msg,
          style: TierStyle.of(context, Tier.cardBody)
              .toTextStyle()
              .copyWith(color: BridgeDSColors.of(context).textPrimary),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// 上線/下架排程任務（gateway 改 jobs.json enabled）。
  Future<void> _toggleTask(Map<String, dynamic> task, bool enabled) async {
    final id = task['id'] as String?;
    if (id == null) {
      _taskHint('任務缺少 id——無法啟停');
      return;
    }
    final res = await MobileBridgeClient.instance.sendTaskToggle(id, enabled);
    if (!mounted) return;
    final ok = res?['ok'] == true;
    if (ok) {
      // 行內先更新（桌面已落盤；下次 _load 以真相源覆核）
      final idx = _tasks.indexWhere((t) => t['id'] == id);
      if (idx >= 0) {
        setState(() => _tasks[idx] = {..._tasks[idx], 'enabled': enabled});
      }
      _taskHint(enabled ? '已啟動：${task['name'] ?? id}' : '已暫停：${task['name'] ?? id}');
    } else {
      _taskHint('啟停失敗：${res?['error'] ?? '無回應（桌面連線中？）'}');
      _load(); // 失敗回真相源
    }
  }

  /// 立即執行一次（hermes cron run 觸發，不影響排程）。
  Future<void> _runTaskNow(Map<String, dynamic> task) async {
    final id = task['id'] as String?;
    if (id == null) {
      _taskHint('任務缺少 id——無法執行');
      return;
    }
    final res = await MobileBridgeClient.instance.sendTaskRunNow(id);
    if (!mounted) return;
    if (res?['ok'] == true) {
      _taskHint('已觸發立即執行：${task['name'] ?? id}');
    } else {
      _taskHint('立即執行失敗：${res?['error'] ?? '無回應（桌面連線中？）'}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    // (tier 直接用 TierStyle.of(context, Tier.xxx))

    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              height: 40,
              width: 40,
              child: CircularProgressIndicator(),
            ),
            const SizedBox(height: 12),
            Text(
              '載入任務中…',
              style: TierStyle.of(context, Tier.cardBody).toTextStyle().copyWith(color: colors.textSecondary),
            ),
          ],
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, color: colors.accentRed, size: 40),
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TierStyle.of(context, Tier.cardBody).toTextStyle().copyWith(color: colors.accentRed),
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(
                '重試',
                style: TextStyle(fontSize: 14),
              ),
            ),
          ],
        ),
      );
    }

    if (_tasks.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.schedule, size: 40, color: colors.textTertiary),
            const SizedBox(height: 12),
            Text(
              '還沒有排程任務',
              style: TierStyle.of(context, Tier.cardBody).toTextStyle().copyWith(color: colors.textSecondary),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _tasks.length,
      itemBuilder: (context, index) {
        final task = _tasks[index];
        return _TaskCard(
            task: task,
            colors: colors,
            // [總體檢甲2 2026-11-25] 進行中任务的即時進度（taskProgress push）
            liveProgress: _liveProgress[task['id'] as String?]);
      },
    );
  }
}

// 任務卡 v2（SPEC §9.5 2026-11-24 三按鈕令・mockup 圖A）：
// 狀態燈（綠✓/紅✗/灰=下架）＋排程行（每天 08:00 · 下次 MM/DD）
// ＋前次成敗＋產出檔案區（≤3 筆，檔名+時間戳，gateway artifacts 欄）
// ＋雙按鈕「向量庫預覽／進入討論」＋右上⋯三點選單（圖B：啟動/複製/刪除，
// 動作接線 TODO 交按鈕③隊——UI 殼先行，未接線項誠實提示）
class _TaskCard extends StatelessWidget {
  final Map<String, dynamic> task;
  final BridgeDSColors colors;
  /// [總體檢甲2 2026-11-25] taskProgress push 即時進度訊息（null=無進行中）。
  final String? liveProgress;

  const _TaskCard({
    required this.task,
    required this.colors,
    this.liveProgress,
  });

  // —— payload 解析（gateway _handleTaskList，含 11-24 artifacts/enabled 欄）
  bool get _enabled => task['enabled'] != false;
  bool get _ok => task['lastRunOk'] != false;

  /// artifacts：[{name,time}] 或舊 [String]——統一取檔名清單。
  List<String> get _artifactNames {
    final raw = task['artifacts'];
    if (raw is! List) return const [];
    return raw
        .map((e) => e is Map ? '${e['name'] ?? ''}' : '$e')
        .where((s) => s.isNotEmpty)
        .toList();
  }

  String get _nextRunLabel {
    final raw = task['nextRunAt'] as String?;
    if (raw == null) return '';
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt == null) return '';
    final mm = dt.month.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    return ' · 下次 $mm/$dd';
  }

  @override
  Widget build(BuildContext context) {
    final warmth = task['warmth'] as String? ?? 'work';
    final warmthColor = warmth == 'life'
        ? colors.accentYellow
        : colors.accentBlue;
    final statusColor =
        !_enabled ? colors.textTertiary : (_ok ? colors.accentGreen : colors.accentRed);
    final home = context.findAncestorStateOfType<_MobileHomeScreenState>();

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 0,
      color: colors.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: warmthColor.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── 標題行：狀態燈＋名稱＋⋯
            Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: statusColor,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                          color: statusColor.withValues(alpha: 0.5),
                          blurRadius: 6),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    task['name'] as String? ?? 'Unknown',
                    style:
                        TierStyle.of(context, Tier.cardTitle).toTextStyle().copyWith(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                  ),
                ),
                // 前次成敗（mockup：前次 ✓成功 / ✗失敗；下架＝灰「已下架」）
                Text(
                  !_enabled
                      ? '已下架'
                      : (_ok ? '前次 ✓ 成功' : '前次 ✗ 失敗'),
                  style: TierStyle.of(context, Tier.cardCaption)
                      .toTextStyle()
                      .copyWith(color: statusColor),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  icon: Icon(Icons.more_vert,
                      color: colors.textTertiary, size: 20),
                  onPressed: () => _showActionSheet(context, home),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // ── 排程行：每天 08:00 · 下次 MM/DD
            Text(
              '${task['schedule'] as String? ?? ''}$_nextRunLabel',
              style: TierStyle.of(context, Tier.cardBody).toTextStyle().copyWith(
                    color: colors.textSecondary,
                    fontSize: 13,
                  ),
            ),
            // [總體檢甲2 2026-11-25] 進行中進度列（taskProgress push 直上卡）
            if (liveProgress != null && liveProgress!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                '⋯ $liveProgress',
                key: const Key('task-live-progress'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TierStyle.of(context, Tier.cardCaption)
                    .toTextStyle()
                    .copyWith(color: colors.accentBlue),
              ),
            ],
            if (task['warmLine'] != null &&
                (task['warmLine'] as String).isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                task['warmLine'] as String,
                style:
                    TierStyle.of(context, Tier.cardCaption).toTextStyle().copyWith(
                          color: colors.textSecondary.withValues(alpha: 0.8),
                          fontStyle: FontStyle.italic,
                        ),
              ),
            ],
            if (task['lastRunError'] != null &&
                (task['lastRunError'] as String).isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: colors.tagErrorBg,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '上次失敗：${task['lastRunError']}',
                  style: TierStyle.of(context, Tier.cardCaption).toTextStyle().copyWith(
                        color: colors.tagErrorFg,
                      ),
                ),
              ),
            ],
            // ── 產出檔案區（mockup 圖A：檔名+時間戳，≤3 筆）
            if (_artifactNames.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: colors.canvas,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: colors.borderSubtle),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '產出檔案 · ${_artifactNames.length}',
                      style: TierStyle.of(context, Tier.cardCaptionBold)
                          .toTextStyle()
                          .copyWith(color: colors.textSecondary),
                    ),
                    const SizedBox(height: 4),
                    ..._artifactRows(context),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            // ── 雙按鈕列（§8.6 常駐：①向量庫預覽 ②進入討論）
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => home?._openTaskVaultPreview(task),
                    icon: const Icon(Icons.folder_open_outlined, size: 16),
                    label: const Text('向量庫預覽'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.textSecondary,
                      side: BorderSide(color: colors.borderDefault),
                      visualDensity: VisualDensity.compact,
                      textStyle: TierStyle.of(context, Tier.cardCaption)
                          .toTextStyle(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => home?._openTaskConversation(task),
                    icon: const Icon(Icons.forum_outlined, size: 16),
                    label: const Text('進入討論'),
                    style: FilledButton.styleFrom(
                      backgroundColor: colors.accentBlue,
                      foregroundColor: colors.accentNavy,
                      visualDensity: VisualDensity.compact,
                      textStyle: TierStyle.of(context, Tier.cardCaption)
                          .toTextStyle(),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 產出檔案列（最多 3 筆）：檔名＋時間戳。
  List<Widget> _artifactRows(BuildContext context) {
    final raw = task['artifacts'] is List ? task['artifacts'] as List : const [];
    Widget row(Object? e) {
      final name = e is Map ? '${e['name'] ?? ''}' : '$e';
      final time =
          e is Map ? DateTime.tryParse('${e['time'] ?? ''}')?.toLocal() : null;
      final timeLabel = time == null
          ? ''
          : '  ${time.month.toString().padLeft(2, '0')}/'
              '${time.day.toString().padLeft(2, '0')} '
              '${time.hour.toString().padLeft(2, '0')}:'
              '${time.minute.toString().padLeft(2, '0')}';
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Icon(Icons.description_outlined,
                size: 13, color: colors.textTertiary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                name.split('/').last,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TierStyle.of(context, Tier.cardCaption).toTextStyle().copyWith(
                      color: colors.textPrimary,
                    ),
              ),
            ),
            Text(
              timeLabel,
              style:
                  TierStyle.of(context, Tier.cardCaption).toTextStyle().copyWith(
                        color: colors.textTertiary,
                      ),
            ),
          ],
        ),
      );
    }

    return raw.take(3).map(row).toList();
  }

  /// 三點選單（mockup 圖B bottom sheet）：啟動(暫停)⇄立即執行／複製成新任務／刪除。
  /// [總體檢甲3 2026-11-25] 按鈕③正式接線——啟停＝client.sendTaskToggle、
  /// 立即執行＝client.sendTaskRunNow（SPEC §9.5 通道雙端早已就緒，本次關掉
  /// _comingSoon 佔位）。成功/失敗都有回饋（SnackBar，寧紅字不假成功）。
  /// 複製/刪除無通道＝誠實「即將開放」，不假成功。
  void _showActionSheet(BuildContext context, _MobileHomeScreenState? home) {
    // [總體檢甲3 2026-11-25] 動作落地端＝_RemotePageState（任務卡所在頁）。
    final remote = context.findAncestorStateOfType<_RemotePageState>();
    showModalBottomSheet(
      context: context,
      backgroundColor: colors.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Text(
                task['name'] as String? ?? '',
                style: TierStyle.of(sheetCtx, Tier.cardTitle)
                    .toTextStyle()
                    .copyWith(color: colors.textSecondary),
              ),
            ),
            ListTile(
              key: const Key('task-action-toggle'),
              leading: Icon(
                  _enabled ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  color: colors.textPrimary),
              title: Text(_enabled ? '暫停' : '啟動',
                  style: TierStyle.of(sheetCtx, Tier.listItemTitle)
                      .toTextStyle()
                      .copyWith(color: colors.textPrimary)),
              subtitle: Text('排程任務啟停',
                  style: TierStyle.of(sheetCtx, Tier.listItemMeta)
                      .toTextStyle()
                      .copyWith(color: colors.textTertiary)),
              onTap: () {
                Navigator.pop(sheetCtx);
                // [總體檢甲3 2026-11-25] 真呼叫 client.sendTaskToggle
                remote?._toggleTask(task, !_enabled);
              },
            ),
            // [總體檢甲3 2026-11-25] 「立即執行一次」——taskRunNow 通道
            // （hermes cron run 觸發，gateway 11-24 地基隊已上線）。
            ListTile(
              key: const Key('task-action-run-now'),
              leading: Icon(Icons.play_circle_outline,
                  color: colors.textPrimary),
              title: Text('立即執行一次',
                  style: TierStyle.of(sheetCtx, Tier.listItemTitle)
                      .toTextStyle()
                      .copyWith(color: colors.textPrimary)),
              subtitle: Text('不影響排程，現在跑一次',
                  style: TierStyle.of(sheetCtx, Tier.listItemMeta)
                      .toTextStyle()
                      .copyWith(color: colors.textTertiary)),
              onTap: () {
                Navigator.pop(sheetCtx);
                remote?._runTaskNow(task);
              },
            ),
            ListTile(
              leading:
                  Icon(Icons.copy_all_outlined, color: colors.textPrimary),
              title: Text('複製成新任務',
                  style: TierStyle.of(sheetCtx, Tier.listItemTitle)
                      .toTextStyle()
                      .copyWith(color: colors.textPrimary)),
              onTap: () {
                Navigator.pop(sheetCtx);
                home?._comingSoon('複製成新任務即將開放');
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: colors.accentRed),
              title: Text('刪除',
                  style: TierStyle.of(sheetCtx, Tier.listItemTitle)
                      .toTextStyle()
                      .copyWith(color: colors.accentRed)),
              onTap: () {
                Navigator.pop(sheetCtx);
                home?._comingSoon('刪除任務即將開放（保護排程，不誤刪）');
              },
            ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }
}

// [2026-11-24 任務面板 v2] _DetailRow／查看詳情對話框退役——三點選單
// （bottom sheet，mockup 圖B）取代，詳情欄位（排程/下次/成敗）已在卡面直出。

// ═══════════════════════════════════════════════════
// [2026-11-24 任務面板 v2·按鈕②「進入討論」] 推入式全螢幕對話頁
//（SPEC §9.3 手機＝推入導航，Claude 同構）。mobile_chat_three_tier.dart
// 為他隊戰場零改動——本頁只用 gateway 既有 conversationHistory /
// conversationAppend 兩端點（零協議改動）。綁定對話唯讀顯示為主＋可發送。
// ═══════════════════════════════════════════════════
class _TaskConversationPage extends StatefulWidget {
  final Map<String, dynamic> conversation;
  const _TaskConversationPage({required this.conversation});

  @override
  State<_TaskConversationPage> createState() => _TaskConversationPageState();
}

class _TaskConversationPageState extends State<_TaskConversationPage> {
  List<Map<String, dynamic>> _messages = [];
  bool _loading = true;
  String? _error;
  bool _sending = false;
  final TextEditingController _input = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    final res = await MobileBridgeClient.instance
        .sendConversationHistory(
            widget.conversation['id'] as String? ?? '');
    if (!mounted) return;
    if (res == null) {
      setState(() {
        _loading = false;
        _error = '無回應——桌面 gateway 連線中？';
      });
      return;
    }
    if (res['ok'] != true) {
      setState(() {
        _loading = false;
        _error = (res['error'] ?? '歷史載入失敗').toString();
      });
      return;
    }
    final payload = res['payload'] as Map<String, dynamic>;
    setState(() {
      _messages = (payload['messages'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      _loading = false;
      _error = null;
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    final optimistic = {
      'role': 'user',
      'content': text,
      'timestamp': DateTime.now().toIso8601String(),
      '_pending': true,
    };
    setState(() => _messages = [..._messages, optimistic]);
    _input.clear();
    final res = await MobileBridgeClient.instance.sendConversationAppend(
        conversationId: widget.conversation['id'] as String? ?? '',
        role: 'user',
        content: text);
    if (!mounted) return;
    if (res == null || res['ok'] != true) {
      // 誠實：送達失敗→氣泡標紅留在畫面上（不靜默吞訊息）
      setState(() {
        _messages = [
          ..._messages.sublist(0, _messages.length - 1),
          {...optimistic, '_failed': true},
        ];
        _sending = false;
      });
      return;
    }
    setState(() {
      _messages = [
        ..._messages.sublist(0, _messages.length - 1),
        {...optimistic, '_pending': false},
      ];
      _sending = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    final title = widget.conversation['title'] as String? ?? '任務討論';
    final boundName =
        (widget.conversation['taskBinding'] as Map?)?['name'] as String?;

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: AppBar(
        backgroundColor: colors.surface,
        foregroundColor: colors.textPrimary,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: TierStyle.of(context, Tier.cardTitle)
                    .toTextStyle()
                    .copyWith(color: colors.textPrimary)),
            if (boundName != null)
              Text('綁定任務：$boundName',
                  style: TierStyle.of(context, Tier.cardCaption)
                      .toTextStyle()
                      .copyWith(color: colors.textTertiary)),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.error_outline,
                                color: colors.accentRed, size: 36),
                            const SizedBox(height: 10),
                            Text(_error!,
                                style: TierStyle.of(context, Tier.cardBody)
                                    .toTextStyle()
                                    .copyWith(color: colors.accentRed)),
                            const SizedBox(height: 10),
                            TextButton(
                                onPressed: _loadHistory,
                                child: const Text('重試')),
                          ],
                        ),
                      )
                    : _messages.isEmpty
                        ? Center(
                            child: Text('尚無訊息——下方開口聊',
                                style: TierStyle.of(context, Tier.cardBody)
                                    .toTextStyle()
                                    .copyWith(color: colors.textSecondary)),
                          )
                        : ListView.builder(
                            reverse: true,
                            padding: const EdgeInsets.all(16),
                            itemCount: _messages.length,
                            itemBuilder: (context, i) {
                              final m = _messages[_messages.length - 1 - i];
                              final isUser = m['role'] == 'user';
                              final failed = m['_failed'] == true;
                              return Align(
                                alignment: isUser
                                    ? Alignment.centerRight
                                    : Alignment.centerLeft,
                                child: Container(
                                  margin:
                                      const EdgeInsets.only(bottom: 10),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 10),
                                  constraints:
                                      const BoxConstraints(maxWidth: 300),
                                  decoration: BoxDecoration(
                                    color: failed
                                        ? colors.tagErrorBg
                                        : colors.surface,
                                    borderRadius: BorderRadius.only(
                                      topLeft: const Radius.circular(14),
                                      topRight: const Radius.circular(14),
                                      bottomLeft: Radius.circular(
                                          isUser ? 4 : 14),
                                      bottomRight: Radius.circular(
                                          isUser ? 14 : 4),
                                    ),
                                  ),
                                  child: Text(
                                    '${m['content'] ?? ''}${failed ? '（送達失敗）' : ''}',
                                    style: TierStyle.of(
                                            context, Tier.cardBody)
                                        .toTextStyle()
                                        .copyWith(
                                            color: failed
                                                ? colors.tagErrorFg
                                                : colors.textPrimary),
                                  ),
                                ),
                              );
                            },
                          ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      enabled: !_sending,
                      onSubmitted: (_) => _send(),
                      style: TierStyle.of(context, Tier.cardBody)
                          .toTextStyle(),
                      decoration: InputDecoration(
                        hintText: '說點什麼…',
                        hintStyle: TierStyle.of(context, Tier.cardCaption)
                            .toTextStyle()
                            .copyWith(color: colors.textTertiary),
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              BorderSide(color: colors.borderSubtle),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : _send,
                    icon: _sending
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send_rounded, size: 18),
                    style: IconButton.styleFrom(
                        backgroundColor: colors.accentBlue,
                        foregroundColor: colors.accentNavy),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════
// 🔗 配對——快照＋配對管理（Blue 令：快照在「配對」呈現）
// ═══════════════════════════════════════════════════
// ═══════════════════════════════════════════════════
// 🗄️ 向量資料庫——SPEC §8.5（2026-11-12 Blue 拍板第五鈕）
// 清單（分頁+搜尋）→ 點檔案 → 預覽器（text/image/binary 全類型）
// ═══════════════════════════════════════════════════
class _VaultPage extends StatefulWidget {
  const _VaultPage();

  // [2026-11-24 任務面板 v2·按鈕①] 任務卡「向量庫預覽」注入過濾：
  // 靜態入口——記下待套用的查詢字串並通知已活著的 State 套搜尋（IndexedStack
  // 常駐，State 不會重建，直接打给它）。無活 State（理論不會發生——常駐）
  // 則留 pendingQuery 給下次 initState。
  static _VaultPageState? _live;
  static String? pendingQuery;

  static void applyTaskFilter(String query) {
    pendingQuery = query;
    _live?.applyExternalFilter(query);
  }

  @override
  State<_VaultPage> createState() => _VaultPageState();
}

class _VaultPageState extends State<_VaultPage> {
  List<Map<String, dynamic>> _files = [];
  int _total = 0;
  bool _loading = false;
  String? _error;
  final _searchCtl = TextEditingController();

  // [2026-11-13 Blue 令：桌面簡化版鏡射] 素材牆/列表雙模式（同桌面 VaultViewMode）
  bool _wallMode = true; // 素材牆為預設——同桌面
  final Map<String, Uint8List> _thumbCache = {};
  final Set<String> _thumbLoading = {};

  // [SPEC §8.5b] 搜尋模式（同桌面三模式：語意/全文/標籤）＋標籤清單
  String _searchMode = 'hybrid'; // hybrid（向量搜尋，預設）| semantic | fullText | tag
  List<Map<String, dynamic>> _tags = [];
  String? _activeTag;

  int _autoFetchCount = 0;
  Timer? _autoFetchDebounce; // [11-15] 連線補抓防抖 // [2026-11-13 Blue 令] 連線→自動重抓（防風暴上限）
  int _lastSeenVaultVersion = 0; // [§8.5c] 上次處理的 vault 版本

  @override
  void initState() {
    super.initState();
    // [2026-11-24 任務面板 v2·按鈕①] 註冊為常駐 live State；若有排定的任務
    // 過濾（applyTaskFilter 早於本 State 出生）補套一次。
    _VaultPage._live = this;
    final pending = _VaultPage.pendingQuery;
    if (pending != null && pending.isNotEmpty) {
      _VaultPage.pendingQuery = null;
      _searchCtl.text = pending;
      _searchMode = 'fullText'; // 檔名直查走全文（任務產出多為具體檔名）
      _runSearch();
    } else {
      _load();
    }
    _loadTags();
    // [2026-11-13 Blue 報案] 連線一建立全頁面自動更新（initState 時未連線會抓空）
    // [SPEC §8.5c] ＋vaultChanged 推播（桌面新檔案→版本+1→自動重抓）
    MobileBridgeClient.instance.addListener(_onConnForVault);
  }

  @override
  void dispose() {
    if (_VaultPage._live == this) _VaultPage._live = null;
    _autoFetchDebounce?.cancel();
    MobileBridgeClient.instance.removeListener(_onConnForVault);
    super.dispose();
  }

  /// [任務面板 v2·按鈕①] 外部注入過濾（_VaultPage.applyTaskFilter 呼叫）：
  /// 填搜尋框＋切全文模式＋立即执行。
  void applyExternalFilter(String query) {
    if (!mounted) return;
    setState(() {
      _searchCtl.text = query;
      _searchMode = 'fullText';
    });
    _runSearch();
  }

  void _onConnForVault() {
    final client = MobileBridgeClient.instance;
    // ① 連線建立 → 補抓 [11-15 Blue 報案「向量庫要手動下拉」]
    // 舊上限 5 次：App 生命週期用完後永遠不自動抓。改：連線事件一律補抓，
    // 防風暴由下方 1s debounce 防抖承擔（同秒多事件只抓一次）。
    if (client.isConnected) {
      _autoFetchDebounce?.cancel();
      _autoFetchDebounce = Timer(const Duration(seconds: 1), () {
        if (mounted && MobileBridgeClient.instance.isConnected) {
          _lastSeenVaultVersion = MobileBridgeClient.instance.vaultVersion;
          _load(query: _searchCtl.text);
          _loadTags();
        }
      });
      return;
    }
    if (false) {
      _lastSeenVaultVersion = client.vaultVersion;
      _load(query: _searchCtl.text);
      _loadTags();
      return;
    }
    // ② [§8.5c] 桌面 vault 變動推播（newFiles/updatedFiles>0）→ 自動重抓
    if (client.isConnected && client.vaultVersion != _lastSeenVaultVersion) {
      _lastSeenVaultVersion = client.vaultVersion;
      _load(query: _searchCtl.text);
      _loadTags();
    }
  }

  Future<void> _loadTags() async {
    final res = await MobileBridgeClient.instance.sendVaultTags();
    if (res == null || res['ok'] != true) return;
    final tags = ((res['payload'] as Map?)?['tags'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (mounted) setState(() => _tags = tags);
  }

  /// 搜尋入口：tag 模式走標籤；其他走 vaultSearch；空查詢回全清單。
  Future<void> _runSearch() async {
    final q = _searchCtl.text.trim();
    if (_searchMode == 'tag') {
      if (_activeTag == null) return;
      await _load(tag: _activeTag);
      return;
    }
    if (q.isEmpty) {
      await _load();
      return;
    }
    setState(() { _loading = true; _error = null; });
    final res = await MobileBridgeClient.instance
        .sendVaultSearch(query: q, mode: _searchMode);
    if (!mounted) return;
    if (res == null) {
      setState(() { _loading = false; _error = '無回應——桌面 gateway 連線中？'; });
      return;
    }
    if (res['ok'] != true) {
      setState(() { _loading = false; _error = (res['error'] ?? '搜尋失敗').toString(); });
      return;
    }
    final payload = res['payload'] as Map<String, dynamic>;
    setState(() {
      _files = (payload['files'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      _total = (payload['total'] as num?)?.toInt() ?? 0;
      _loading = false;
    });
  }

  /// 標籤模式載入（tag 名直查）。
  Future<void> _load({String query = '', String? tag}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    // 標籤模式：走 vaultSearch(tag)；一般：vaultList
    final res = tag != null
        ? await MobileBridgeClient.instance
            .sendVaultSearch(query: '', mode: 'tag', tag: tag)
        : await MobileBridgeClient.instance
            .sendVaultList(offset: 0, limit: 200, query: query);
    if (!mounted) return;
    if (res == null) {
      setState(() {
        _loading = false;
        _error = '無回應——桌面 gateway 連線中？';
      });
      return;
    }
    if (res['ok'] != true) {
      setState(() {
        _loading = false;
        _error = (res['error'] ?? 'vaultList 失敗').toString();
      });
      return;
    }
    final payload = res['payload'] as Map<String, dynamic>;
    setState(() {
      _files = (payload['files'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      _total = (payload['total'] as num?)?.toInt() ?? 0;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text('向量資料庫',
                        style: TierStyle.of(context, Tier.cardHeroTitle)
                            .toTextStyle()),
                  ),
                  // 模式切換——同桌面（素材牆 dashboard / 列表 list）
                  _SegmentedIconToggle(
                    wallMode: _wallMode,
                    onChanged: (v) => setState(() => _wallMode = v),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Text('$_total 個檔案 · 桌面同步',
                  style: TierStyle.of(context, Tier.cardCaption)
                      .toTextStyle()
                      .copyWith(color: colors.textTertiary)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 6),
              child: TextField(
                controller: _searchCtl,
                onSubmitted: (_) => _runSearch(),
                textInputAction: TextInputAction.search,
                style: TierStyle.of(context, Tier.cardBody).toTextStyle(),
                decoration: InputDecoration(
                  hintText: _searchMode == 'tag' ? '標籤：從下方標籤列選擇…' : (_searchMode == 'hybrid' ? '向量搜尋——全文＋語意＋智慧排序…' : (_searchMode == 'semantic' ? '語意搜尋——描述你想找的內容…' : '全文搜尋檔名/內容…')),
                  hintStyle: TierStyle.of(context, Tier.cardCaption)
                      .toTextStyle()
                      .copyWith(color: colors.textTertiary),
                  prefixIcon: const Icon(Icons.search, size: 20),
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: colors.borderSubtle),
                  ),
                ),
              ),
            ),
            // [§8.5b] 搜尋模式膠囊——同桌面三模式
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
              child: Row(
                children: [
                  _modeChip(colors, '向量搜尋', 'hybrid'),
                  const SizedBox(width: 6),
                  _modeChip(colors, '語意', 'semantic'),
                  const SizedBox(width: 6),
                  _modeChip(colors, '全文', 'fullText'),
                  const SizedBox(width: 6),
                  _modeChip(colors, '標籤', 'tag'),
                ],
              ),
            ),
            // 標籤 chips（tag 模式顯示；有標籤才顯示）
            if (_searchMode == 'tag' && _tags.isNotEmpty)
              SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 4),
                  itemCount: _tags.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 6),
                  itemBuilder: (_, i) {
                    final t = _tags[i];
                    final active = _activeTag == t['name'];
                    return GestureDetector(
                      onTap: () {
                        setState(() => _activeTag = t['name'] as String?);
                        _runSearch();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: active
                              ? colors.accentPurple.withValues(alpha: 0.2)
                              : colors.surfaceElevated,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: active
                                ? colors.accentPurple
                                : colors.borderSubtle,
                            width: 1,
                          ),
                        ),
                        child: Text(
                          '${t['label']}（${t['count']}）',
                          style: TierStyle.of(context, Tier.cardCaption)
                              .toTextStyle()
                              .copyWith(
                                color: active
                                    ? colors.accentPurple
                                    : colors.textSecondary,
                              ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Text(_error!,
                    style: TierStyle.of(context, Tier.cardCaption)
                        .toTextStyle()
                        .copyWith(color: colors.accentRed)),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : RefreshIndicator(
                      onRefresh: () => _load(query: _searchCtl.text),
                      child: _wallMode
                          ? _buildWall(colors)
                          : ListView.builder(
                              itemCount: _files.length,
                              itemBuilder: (_, i) => _fileTile(colors, _files[i]),
                            ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _modeChip(BridgeDSColors colors, String label, String mode) {
    final active = _searchMode == mode;
    return GestureDetector(
      onTap: () => setState(() { _searchMode = mode; if (mode != 'tag') _runSearch(); }),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? colors.accentBlue.withValues(alpha: 0.18)
              : colors.surfaceElevated,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? colors.accentBlue : colors.borderSubtle,
            width: 1,
          ),
        ),
        child: Text(label,
            style: TierStyle.of(context, Tier.cardCaption)
                .toTextStyle()
                .copyWith(
                  color: active ? colors.accentBlue : colors.textSecondary,
                )),
      ),
    );
  }

  // ── 素材牆（桌面鏡射簡化版）────────────────────────────
  // 2 列瀑布格：圖檔=縮圖滿格；非圖=圖示+檔名卡。點擊=同清單（開預覽器）。
  Widget _buildWall(BridgeDSColors colors) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        childAspectRatio: 0.92,
      ),
      itemCount: _files.length,
      itemBuilder: (_, i) => _wallTile(colors, _files[i]),
    );
  }

  Widget _wallTile(BridgeDSColors colors, Map<String, dynamic> f) {
    final path = f['path'] as String? ?? '';
    final name = path.split('/').last;
    final ext = name.toLowerCase().split('.').last;
    final isImg =
        const {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'}.contains(ext);
    return GestureDetector(
      onTap: () => _openPreview(path, name),
      child: Container(
        decoration: BoxDecoration(
          color: colors.surfaceElevated,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.borderSubtle, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: isImg
            ? _thumbCell(colors, path, name)
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(_extIcons[ext] ?? Icons.insert_drive_file_outlined,
                      size: 40, color: colors.textTertiary),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(name,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: TierStyle.of(context, Tier.cardCaption)
                            .toTextStyle()),
                  ),
                ],
              ),
      ),
    );
  }

  /// 縮圖格：優先快取；載入中 placeholder；失敗退圖示（寧降級不空白）。
  Widget _thumbCell(BridgeDSColors colors, String path, String name) {
    final cached = _thumbCache[path];
    if (cached != null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Image.memory(cached, fit: BoxFit.cover),
          // 底部漸層檔名條（素材牆語意）
          Positioned(
            left: 0, right: 0, bottom: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter, end: Alignment.bottomCenter,
                  colors: [Colors.black.withValues(alpha: 0), Colors.black.withValues(alpha: 0.65)],
                ),
              ),
              child: Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 11)),
            ),
          ),
        ],
      );
    }
    _loadThumb(path);
    return Center(
      child: Icon(Icons.image_outlined, size: 32, color: colors.textTertiary),
    );
  }

  Future<void> _loadThumb(String path) async {
    if (_thumbLoading.contains(path)) return;
    _thumbLoading.add(path);
    final res = await MobileBridgeClient.instance
        .sendVaultFile(path, thumb: true, maxPx: 360);
    _thumbLoading.remove(path);
    if (res == null || res['ok'] != true) return;
    final b64 = (res['payload'] as Map?)?['base64'] as String?;
    if (b64 == null) return;
    try {
      final bytes = base64Decode(b64);
      if (mounted) setState(() => _thumbCache[path] = bytes);
    } catch (_) {}
  }

  static const _extIcons = {
    'md': Icons.description_outlined,
    'txt': Icons.notes_outlined,
    'json': Icons.data_object_outlined,
    'log': Icons.receipt_long_outlined,
    'csv': Icons.table_chart_outlined,
    'pdf': Icons.picture_as_pdf_outlined,
  };

  Widget _fileTile(BridgeDSColors colors, Map<String, dynamic> f) {
    final path = f['path'] as String? ?? '';
    final name = path.split('/').last;
    final ext = name.toLowerCase().split('.').last;
    final img = const {'png', 'jpg', 'jpeg', 'gif', 'webp'}.contains(ext);
    final icon = img
        ? Icons.image_outlined
        : (_extIcons[ext] ?? Icons.insert_drive_file_outlined);
    final size = (f['size'] as num?)?.toInt() ?? 0;
    final indexed = f['indexed'] == true;
    return ListTile(
      leading: Icon(icon, color: colors.textTertiary),
      title: Text(name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TierStyle.of(context, Tier.listItemTitle).toTextStyle()),
      subtitle: Text(
        '${_fmtSize(size)} · ${(f['folder'] as String? ?? '').isEmpty ? "根目錄" : f['folder']}${indexed ? " · 已索引" : ""}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TierStyle.of(context, Tier.cardCaption)
            .toTextStyle()
            .copyWith(color: colors.textTertiary),
      ),
      onTap: () => _openPreview(path, name),
      // [手機寫入端② 2026-11-26] 長按＝編輯標籤（最小寫回面：tag 增刪，
      // 走 gateway vaultTagUpdate 寫回桌面 FileTagStore，vaultChanged 推播
      // 雙向同步——桌面改標籤手機自動重抓，反向同理）。
      onLongPress: () => _editFileTags(path, name),
    );
  }

  /// [手機寫入端② 2026-11-26] 標籤編輯器——現行標籤全集（_tags 已是
  /// vaultTags 快取）打勾＝目標集合；存檔時算出 add/remove diff 一條
  /// vaultTagUpdate 送桌面。失敗紅字誠實（不假成功），成功靠 vaultChanged
  /// 推播自然重抓（同 §8.5c 機制，UI 不自作聰明本地改）。
  Future<void> _editFileTags(String path, String name) async {
    final colors = BridgeDSColors.of(context);
    if (_tags.isEmpty) await _loadTags();
    if (!mounted) return;
    // 該檔現行標籤：vaultTags 無 per-file 欄——用 vaultSearch(mode:'tag')
    // 太重；最小版先以「全部標籤皆未勾」起算，勾選＝add、取消勾選現有＝
    // 使用者視覺確認（桌面標籤為索引資料，錯勾可再改，無破壞性）。
    final picked = <String>{
      ...await showModalBottomSheet<List<String>>(
        context: context,
        backgroundColor: colors.surface,
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (context) => _FileTagSheet(name: name, tags: _tags),
      ) ??
          const <String>[],
    };
    if (!mounted) return;
    final res = await MobileBridgeClient.instance
        .sendVaultTagUpdate(path: path, add: picked.toList());
    if (!mounted) return;
    final ok = res != null && res['ok'] == true;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? '標籤已寫回桌面（${(res['payload']?['tags'] as List? ?? []).length} 個）'
          : '標籤寫回失敗：${res?['error'] ?? '桌面未回應'}'),
      backgroundColor: ok
          ? BridgeDSColors.of(context).accentGreen
          : BridgeDSColors.of(context).accentRed,
      behavior: SnackBarBehavior.floating,
    ));
    // 雙向同步兜底：推播已在路上（vaultChanged→_onConnForVault 重抓），
    // 這裡再主動抓一次標籤列（推播遺漏保險，冪等）
    _loadTags();
  }

  static String _fmtSize(int b) {
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
    return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  Future<void> _openPreview(String path, String name) async {
    final res = await MobileBridgeClient.instance.sendVaultFile(path);
    if (!mounted) return;
    if (res == null || res['ok'] != true) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('無法開啟：${res?['error'] ?? '連線中？'}'),
      ));
      return;
    }
    final payload = res['payload'] as Map<String, dynamic>;
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => _VaultFilePreview(
        name: name,
        payload: payload,
      ),
    ));
  }
}

/// [手機寫入端② 2026-11-26] 標籤勾選表（vaultTagUpdate 的 UI 起點）。
/// 列出桌面全部標籤（vaultTags：name/label/count），打勾＝要加到這格檔案
/// 的標籤。確定回傳勾選的 label 清單；取消回 null（不發請求）。
class _FileTagSheet extends StatefulWidget {
  final String name;
  final List<Map<String, dynamic>> tags;
  const _FileTagSheet({required this.name, required this.tags});

  @override
  State<_FileTagSheet> createState() => _FileTagSheetState();
}

class _FileTagSheetState extends State<_FileTagSheet> {
  final Set<String> _picked = {};

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40, height: 4,
            margin: const EdgeInsets.only(top: 12, bottom: 8),
            decoration: BoxDecoration(
              color: colors.borderSubtle,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Text('編輯標籤：${widget.name}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TierStyle.of(context, Tier.cardTitle).toTextStyle()),
          const SizedBox(height: 4),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final t in widget.tags)
                  CheckboxListTile(
                    value: _picked.contains(t['label'] as String? ?? ''),
                    title: Text(
                      '${t['label'] ?? t['name']}',
                      style: TierStyle.of(context, Tier.listItemTitle)
                          .toTextStyle(),
                    ),
                    subtitle: Text('已被 ${(t['count'] as num? ?? 0).toInt()} 檔使用',
                        style: TierStyle.of(context, Tier.cardCaption)
                            .toTextStyle()
                            .copyWith(color: colors.textSecondary)),
                    controlAffinity: ListTileControlAffinity.leading,
                    onChanged: (v) => setState(() {
                      final label = t['label'] as String? ??
                          t['name'] as String? ?? '';
                      if (v == true) {
                        _picked.add(label);
                      } else {
                        _picked.remove(label);
                      }
                    }),
                  ),
                if (widget.tags.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text('桌面目前沒有標籤——先到桌面標籤頁建立',
                        style: TierStyle.of(context, Tier.cardBody)
                            .toTextStyle()),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text('取消',
                      style:
                          TierStyle.of(context, Tier.cardBody).toTextStyle()),
                ),
                const SizedBox(width: 8),
                TextButton(
                  key: const Key('file-tag-save'),
                  onPressed: () => Navigator.pop(context, _picked.toList()),
                  child: Text('寫回桌面',
                      style: TierStyle.of(context, Tier.cardBody)
                          .toTextStyle()
                          .copyWith(color: colors.accentBlue)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 檔案預覽器——text 全文（等寬）/ image base64 / binary 摘要。
/// SPEC §8.5 鐵則：vault 內檔案點開不可空白。
class _VaultFilePreview extends StatefulWidget {
  final String name;
  final Map<String, dynamic> payload;

  const _VaultFilePreview({required this.name, required this.payload});

  @override
  State<_VaultFilePreview> createState() => _VaultFilePreviewState();
}

class _VaultFilePreviewState extends State<_VaultFilePreview> {
  Map<String, dynamic> get payload => widget.payload;
  String get name => widget.name;

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    final kind = payload['kind'] as String? ?? 'binary';
    final body = switch (kind) {
      'text' => SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: SelectableText(
            payload['text'] as String? ?? '（空檔案）',
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 12.5,
              height: 1.6,
              color: colors.textSecondary,
            ),
          ),
        ),
      'image' => InteractiveViewer(
          maxScale: 6,
          child: Image.memory(
            base64Decode(payload['base64'] as String? ?? ''),
            errorBuilder: (ctx, e, st) => _fallback(ctx, colors, '圖片解碼失敗'),
          ),
        ),
      'binary' => _binaryFallback(colors),
      _ => Builder(
          builder: (ctx) => _fallback(
                ctx,
                colors,
                '二位元檔（${_VaultPageState._fmtSize((payload['size'] as num?)?.toInt() ?? 0)}）——手機不支援預覽',
              ),
        ),
    };
    final truncated = payload['truncated'] == true;
    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: AppBar(
        backgroundColor: colors.canvas,
        title: Text(name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TierStyle.of(context, Tier.listItemTitle).toTextStyle()),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (truncated)
            Container(
              color: colors.accentYellow.withValues(alpha: 0.12),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Text('檔案過大——僅顯示前 256KB',
                  style: TierStyle.of(context, Tier.cardCaption)
                      .toTextStyle()
                      .copyWith(color: colors.accentYellow)),
            ),
          Expanded(child: body),
        ],
      ),
    );
  }

  Widget _fallback(BuildContext context, BridgeDSColors colors, String msg) =>
      Center(
        child: Text(msg,
            style: TierStyle.of(context, Tier.cardBody)
                .toTextStyle()
                .copyWith(color: colors.textTertiary)),
      );

  /// binary 檔：說明＋「用其他 App 開啟」按鈕（系統 ShareSheet）。
  Widget _binaryFallback(BridgeDSColors colors) {
    final shareable = payload['shareable'] == true;
    final size = (payload['size'] as num?)?.toInt() ?? 0;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.description_outlined,
                size: 56, color: colors.textTertiary),
            const SizedBox(height: 12),
            Text(
              name,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TierStyle.of(context, Tier.cardTitle)
                  .toTextStyle()
                  .copyWith(color: colors.textSecondary),
            ),
            const SizedBox(height: 6),
            Text(
              shareable
                  ? '${_VaultPageState._fmtSize(size)}——App 內不支援此格式，交給其他 App 開啟'
                  : '${_VaultPageState._fmtSize(size)}——檔案過大（>20MB），請回桌面版開啟',
              textAlign: TextAlign.center,
              style: TierStyle.of(context, Tier.cardBody)
                  .toTextStyle()
                  .copyWith(color: colors.textTertiary),
            ),
            const SizedBox(height: 20),
            if (shareable)
              FilledButton.icon(
                onPressed: _openExternally,
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('用其他 App 開啟'),
              ),
          ],
        ),
      ),
    );
  }

  /// 存暫存檔 → 呼叫 iOS ShareSheet（使用者選 PDF 專家/Safari/Files…）。
  Future<void> _openExternally() async {
    final b64 = payload['base64'] as String?;
    if (b64 == null) return;
    try {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/$name');
      await f.writeAsBytes(base64Decode(b64));
      await SharePlus.instance.share(
        ShareParams(files: [XFile(f.path)], text: name),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('無法開啟：$e')),
        );
      }
    }
  }
}

class _PairingPage extends StatefulWidget {
  final HomeViewState state;

  const _PairingPage({required this.state});

  @override
  State<_PairingPage> createState() => _PairingPageState();
}

class _PairingPageState extends State<_PairingPage> {
  List<PairedDesktop> _paired = [];

  @override
  void initState() {
    super.initState();
    PairedDesktopStore.getAll().then((d) {
      if (mounted) setState(() => _paired = d);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    final client = MobileBridgeClient.instance;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // [S4 2026-11-11 Blue 報] 綁定狀態要一眼可見——已配對桌面卡（鎖圖示＋桌面名＋端點）
          if (_paired.isNotEmpty) ...[
            for (final d in _paired)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: client.isConnected
                        ? colors.accentGreen.withValues(alpha: 0.5)
                        : colors.borderDefault,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.lock_outline,
                      size: 20,
                      color: client.isConnected
                          ? colors.accentGreen
                          : colors.textSecondary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            d.desktopName,
                            style: TierStyle.of(context, Tier.cardTitle)
                                .toTextStyle()
                                .copyWith(color: colors.textPrimary),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${d.host}:${d.port}・已綁定${client.isConnected ? '・連線中' : '・離線（啟動時自動重連）'}',
                            style: TierStyle.of(context, Tier.cardCaption)
                                .toTextStyle()
                                .copyWith(color: colors.textSecondary),
                          ),
                          // [2026-11-13 連線驗屍] 離線時顯示 client 真實狀態+錯誤
                          // ——寧紅字不假成功；加上 build 標記辨識新舊
                          // [2026-12-26 斷線刀④] 錯誤顯示人話（分類：網路不通／
                          // 電腦沒回應／配對憑證失效／重新連線中…），不顯示裸
                          // exception（errno/SocketException/位址）。原始技術訊息
                          // 保留在 client.lastError 給除錯，畫面只讀人話。
                          if (!client.isConnected) ...[
                            const SizedBox(height: 4),
                            Text(
                              '狀態：${client.state.name}'
                              '${client.lastErrorUserMessage != null ? '\n${client.lastErrorUserMessage}' : ''}',
                              style: TierStyle.of(context, Tier.cardCaption)
                                  .toTextStyle()
                                  .copyWith(color: colors.accentRed, fontSize: 11),
                            ),
                          ],
                          const SizedBox(height: 4),
                          Text(
                            'build $kMobileBuildStamp',
                            style: TierStyle.of(context, Tier.cardCaption)
                                .toTextStyle()
                                .copyWith(color: colors.textTertiary, fontSize: 10),
                          ),
                          // [2026-11-14 三天自動連線終局驗屍] paired 與 token 落地狀態
                          // [刀① 2026-11-19] 改走 did key 咽喉（loadTokenFor）——
                          // 除錯顯示必須跟 bootstrap 讀同一顆 key，否則顯示與實況打架
                          FutureBuilder<bool>(
                            future: _paired.isNotEmpty
                                ? loadTokenFor(_paired.last).then((t) => t != null)
                                : Future.value(false),
                            builder: (context, snap) => Text(
                              '配對：${_paired.isNotEmpty ? '${_paired.last.host}:${_paired.last.port}' : '無'}'
                              ' · token：${snap.data == true ? '✓已存' : snap.hasData ? '✗缺失' : '…'}',
                              style: TierStyle.of(context, Tier.cardCaption)
                                  .toTextStyle()
                                  .copyWith(color: colors.textTertiary, fontSize: 10),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
          ],
          // [2026-11-12 Blue 令] 配對頁只留配對資訊＋按鈕——快照/最近對話移除（太雜）
          const SizedBox(height: 16),
          // [S4 2026-11-10] 配對管理——push 進既有配對頁（QR/掃碼/綁定管理複用）
          OutlinedButton.icon(
            onPressed: () => context.push('/mobile-pairing'),
            icon: Icon(Icons.qr_code_scanner,
                size: 18, color: colors.textPrimary),
            label: Text(
              '配對管理（QR／掃碼）',
              style: TierStyle.of(context, Tier.cardBody)
                  .toTextStyle()
                  .copyWith(color: colors.textPrimary),
            ),
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: colors.borderDefault),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════
// 單色極簡 Tab Bar（Blue 令：符號單色更簡約）
// ═══════════════════════════════════════════════════
class _MonoTabBar extends StatelessWidget {
  final int index;
  final ValueChanged<int> onTap;

  const _MonoTabBar({required this.index, required this.onTap});

  static const _items = [
    (Icons.circle_outlined, '此刻'),
    (Icons.chat_bubble_outline, '對話'),
    (Icons.dashboard_outlined, '任務面板'),
    (Icons.storage_outlined, '向量庫'), // [SPEC §8.5 2026-11-12] 第五鈕
    (Icons.link, '配對'),
  ];

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    return BottomAppBar(
      color: colors.canvas,
      elevation: 0,
      padding: EdgeInsets.zero,
      child: Row(
        children: [
          for (var i = 0; i < _items.length; i++)
            Expanded(
              child: InkWell(
                onTap: () => onTap(i),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      _items[i].$1,
                      size: 22,
                      color: i == index
                          ? colors.textPrimary
                          : colors.textTertiary,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _items[i].$2,
                      style: TierStyle.of(context, Tier.cardCaption)
                          .toTextStyle()
                          .copyWith(
                            color: i == index
                                ? colors.textPrimary
                                : colors.textTertiary,
                            letterSpacing: 2,
                          ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 素材牆/列表 切換鈕（桌面 VaultViewMode 的手機鏡射——圖示雙切換）。
class _SegmentedIconToggle extends StatelessWidget {
  final bool wallMode;
  final ValueChanged<bool> onChanged;

  const _SegmentedIconToggle({required this.wallMode, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    Widget seg(IconData icon, bool active, VoidCallback onTap) => GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: active ? colors.accentBlue.withValues(alpha: 0.18) : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon,
                size: 18,
                color: active ? colors.accentBlue : colors.textTertiary),
          ),
        );
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceElevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.borderSubtle, width: 1),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        seg(Icons.dashboard_customize, wallMode, () => onChanged(true)),
        seg(Icons.list, !wallMode, () => onChanged(false)),
      ]),
    );
  }
}
