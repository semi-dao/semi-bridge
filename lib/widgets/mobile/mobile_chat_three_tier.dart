// 🗨 對話頁三層——[2026-11-21 Blue B案拍板] 工作區制（取代 SPEC §8.2 三類型桶）
//
// 結構（Discord 三層混合制，11-13 拍板版 → 11-21 B案重組）：
//   L1 左欄＝工作區列：「大廳」（projectDoorId=null，收未歸屬，固定第一）
//        ＋各 ProjectDoor（從 conversations 的 projectDoorId 去重 derives，
//        零新協定——gateway conversationList payload 已帶 projectDoorId，
//        desktop_bridge_local_gateway.dart L769）
//   L2 中欄＝選中工作區下的對話清單（「頻道」）：依 companionId 夥伴分組頭
//        ＋type 標記（general/projectCanvas/proactive）＋taskBinding 任務頻道標記
//   L3＝對話視圖（_buildThread 不動）
//
// [2026-11-21 Blue B案拍板] 取代 §8.2 三類型桶（💬⏰📁）——原 _bucket 分桶
//   邏輯退役，改工作區過濾＋companionId 分組。任務卡/回收桶/⋯選單全保留。
// Tier/BridgeDSColors 鐵則適用（禁寫死顏色、禁 Material 預設字級）。

import 'dart:async';
import 'package:flutter/material.dart';

import '../../services/chat_modes.dart';
import '../../services/companion_store.dart';
import '../../services/desktop_bridge_gateway_protocol.dart';
import '../../services/mobile/mobile_conversation_group_store.dart';
import '../../services/mobile_bridge_client.dart';
import '../../services/provider_registry.dart';
import '../../services/storage_service.dart';
import '../../theme/bridge_design_system.dart';
import '../../theme/bridge_motion.dart';
import '../../theme/tier.dart';
import '../../theme/tier_style.dart';
import '../../utils/conversation_tree_map.dart';
import '../trust/agent_glyph.dart';
import '../../services/agent_loop/system_speaker.dart'; // [刀S 2026-12-26] 署名查名（永不「AI」）

/// [2026-11-21 Blue B案拍板] 取代 §8.2 三類型桶枚舉——原 ChatRailTab
/// （general/scheduled/project）退役，L1 改工作區（大廳＋各 ProjectDoor）。
///
/// [SPEC §9.5 2026-11-24 L1 正式版] L1 由「門圓標 rail」重構為分區欄：
/// ＋新增按鈕 → 大廳（全部+樹狀）→ 一般對話 → 專案對話 → 群組（標題，
///   新增走頂部＋——11-24 令刪「＋新增群組」按鈕）
/// → 自訂群組區（可折疊 section，標題+計數）。群組/縮圖=本地 store
/// （mobile_conversation_group_store.dart，零新 gateway 協定）。

class MobileChatThreeTierPage extends StatefulWidget {
  const MobileChatThreeTierPage({super.key});

  @override
  State<MobileChatThreeTierPage> createState() =>
      _MobileChatThreeTierPageState();
}

class _MobileChatThreeTierPageState extends State<MobileChatThreeTierPage> {
  // [SPEC §9.5 2026-11-24 L1 正式版] 選中分區（取代 _selectedDoorId 門制）：
  // 'hall'＝大廳（全部對話+樹狀）／'general'＝一般對話／'project'＝專案對話／
  // 'group:<id>'＝自訂群組（store memberIds 過濾）。
  String _sectionKey = 'hall';
  final Set<String> _collapsedSections = {}; // 可折疊 section（群組區）
  // [Blue 11-24 令·項4] 左欄平時收合＝icon-only 窄欄；點按一次展開顯示文字。
  bool _railExpanded = false;
  // [Blue 11-24 令·項6] L3 輸入列唯讀佔位：模型（StorageService+ProviderRegistry
  // 讀桌面當前設定）＋夥伴名（gateway companionList 已上線＋本地 CompanionStore fallback）。
  String _modelLabel = '模型';
  final Map<String, String> _companionNames = {};
  List<MobileConversationGroup> _groups = [];
  List<Map<String, dynamic>> _conversations = [];
  bool _loading = true;
  Map<String, dynamic>? _openConv; // 第 3 層：選中的對話（null=中欄模式）
  List<Map<String, dynamic>> _trash = [];
  bool _showTrash = false;
  List<Map<String, dynamic>> _messages = [];
  final TextEditingController _input = TextEditingController();
  bool _sending = false;
  Timer? _loadDebounce; // [11-15] 連線補抓防抖
  bool _loadingHistory = false;
  // [小隊動態 2026-11-17] squadChanged push 接線——桌面小隊增刪改→push→重抓清單
  StreamSubscription<BridgePushEvent>? _pushSub;
  Timer? _squadRefreshDebounce; // 小隊連環事件（開隊多隻工蜂）防風暴
  // [手機發送喚醒agent 刀B 2026-11-22] conversationChanged push 接線——
  // 正看對話有新訊息（agent 回應落盤）→ debounce 重抓 history
  Timer? _historyRefreshDebounce;
  // [總體檢甲1 2026-11-25] 拍板閉環——taskAwaitingConfirmation push 消費：
  // 收到 → 頂部拍板卡（任務摘要＋允許/拒絕）→ sendConfirmationRespond。
  Map<String, dynamic>? _pendingConfirmation;
  // [總體檢甲2 2026-11-25] taskProgress 即時進度（taskId→訊息）＋
  // taskComplete → 重抓清單（taskBinding 狀態燈即時刷新）。
  final Map<String, String> _taskLive = {};
  Timer? _taskRefreshDebounce;

  @override
  void initState() {
    super.initState();
    // [SPEC §9.5] 本地 store（群組/縮圖/本地新建對話）載入後刷新一輪
    MobileConversationGroupStore.load().then((_) {
      if (mounted) setState(() => _groups = MobileConversationGroupStore.groups);
    });
    // [Blue 11-24 令·項6] 輸入列唯讀佔位的兩條糧道（皆 async，失敗靜默
    // ——chip 維持佔位 label，誠實不假資料）
    _loadModelChip();
    _loadCompanionNames();
    _load();
    // client 是 ChangeNotifier——連上且清單仍空 → 重抓（離線期 attempt 由 client 管）
    MobileBridgeClient.instance.addListener(_onClientChanged);
    // [小隊動態 2026-11-17] listen pushStream：收到 squadChanged → debounce 後
    // 重抓對話清單（小隊子對話出現在/消失於清單即時反映，不用手動下拉）。
    _pushSub = MobileBridgeClient.instance.pushStream.listen((event) {
      // [手機發送喚醒agent 刀B 2026-11-22] conversationChanged：若正看
      // 該對話→debounce 重抓 history（agent 回應即時上屏，不用手动下拉）。
      // 順手也刷新清單（updatedAt 排序/未命名變更有新訊息會變）。
      if (event.type == DesktopBridgeGatewayMessageType.conversationChanged) {
        _historyRefreshDebounce?.cancel();
        _historyRefreshDebounce =
            Timer(const Duration(milliseconds: 500), () {
          if (!mounted) return;
          final openId = _openConv?['id'] as String?;
          if (openId != null &&
              event.payload['conversationId'] == openId) {
            _refreshHistory(openId);
          }
          _load();
        });
        return;
      }
      if (event.type != DesktopBridgeGatewayMessageType.squadChanged) {
        // [總體檢甲1/甲2 2026-11-25] 拍板卡＋任務進度收聽——
        // taskAwaitingConfirmation：掛起拍板卡等允許/拒絕（不再靜默
        // 5 分鐘超時自動否決）。taskProgress：記即時進度並刷新綁定卡。
        // taskComplete：清進度＋debounce 重抓清單（成功/失敗燈更新）。
        if (event.type ==
            DesktopBridgeGatewayMessageType.taskAwaitingConfirmation) {
          if (mounted) {
            setState(() => _pendingConfirmation = {
                  ...event.payload,
                  'taskId': event.taskId,
                  'reason': event.reason,
                });
          }
          return;
        }
        if (event.type == DesktopBridgeGatewayMessageType.taskProgress) {
          final tid = event.taskId;
          if (tid != null && mounted) {
            setState(() => _taskLive[tid] = event.message ?? '執行中');
          }
          return;
        }
        if (event.type == DesktopBridgeGatewayMessageType.taskComplete) {
          final tid = event.taskId;
          if (mounted) {
            setState(() => _taskLive.remove(tid));
            _taskRefreshDebounce?.cancel();
            _taskRefreshDebounce = Timer(const Duration(milliseconds: 500),
                () {
              if (mounted) _load(); // 照 vaultChanged/squadChanged 重抓模式
            });
          }
          if (_pendingConfirmation?['taskId'] == tid && mounted) {
            setState(() => _pendingConfirmation = null);
          }
          return;
        }
        return;
      }
      _squadRefreshDebounce?.cancel();
      _squadRefreshDebounce = Timer(const Duration(milliseconds: 500), () {
        if (mounted) _load();
      });
    });
  }

  /// [刀B 2026-11-22] 靜默重抓當前對話歷史（不清畫面、不轉圈）——
  /// conversationChanged push 專用；失敗靜默（下次 push/手動重試自然恢復）。
  Future<void> _refreshHistory(String convId) async {
    final res = await MobileBridgeClient.instance
        .sendConversationHistory(convId);
    if (!mounted) return;
    if (res != null &&
        res['ok'] == true &&
        (_openConv?['id'] as String?) == convId) {
      final payload = res['payload'] as Map<String, dynamic>;
      final fresh = (payload['messages'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      // 保留本地未確認的樂觀訊息（_pending），其餘整批換新
      final pending = _messages.where((m) => m['_pending'] == true).toList();
      setState(() => _messages = [...fresh, ...pending]);
    }
  }

  /// [Blue 11-24 令·項6] 模型 chip 糧道：桌面當前 provider＋model（StorageService
  /// 與桌面共用的 SharedPreferences 層——手機同機模擬／真機走桌面同源值）。
  /// ProviderRegistry.metaOf 換顯示名；查不到 fallback 原 id 字面。誠實佔位：
  /// 本階段唯讀（P2 等 gateway conversationAppend 擴參才能手機切換）。
  Future<void> _loadModelChip() async {
    try {
      final provider = await StorageService.getProvider();
      final model = await StorageService.getApiModel(provider: provider);
      if (!mounted) return;
      final meta = provider == null ? null : ProviderRegistry.metaOf(provider);
      final name = model?.isNotEmpty == true
          ? model!
          : (meta?.displayName ?? provider);
      if (name != null && name.isNotEmpty) {
        setState(() => _modelLabel = name);
      }
    } catch (_) {
      // 讀不到維持佔位 label（不假資料）
    }
  }

  /// [Blue 11-24 令·項6] 夥伴名糧道：gateway companionList（11-24 已上線，
  /// payload.companions=[{id,name,avatar?}]）→ _companionNames 表；本地
  /// CompanionStore 作為離線 fallback（同名規則見 _companionDisplayName）。
  Future<void> _loadCompanionNames() async {
    final res = await MobileBridgeClient.instance.sendCompanionList();
    if (!mounted) return;
    if (res != null && res['ok'] == true) {
      final list =
          (res['payload']?['companions'] as List? ?? const []);
      for (final c in list) {
        if (c is Map && c['id'] is String) {
          _companionNames[c['id'] as String] =
              (c['name'] as String?)?.trim().isNotEmpty == true
                  ? c['name'] as String
                  : (c['id'] as String);
        }
      }
      setState(() {}); // 分組頭/L3 夥伴名即時刷新
    }
  }

  /// [SPEC §9.5 移植事實·name 三規則] native-agent→原生 Agent、
  /// companionList（或本地 CompanionStore）查名、null→系統（不冒名）。
  /// [刀S 2026-12-26] 查名走 system_speaker.resolveSpeakerName（與桌面
  /// 面板同一真相源）——無身分的「AI」退役；未知來源顯示「系統」。
  String _companionDisplayName(String? companionId) {
    return resolveSpeakerName(
      companionId,
      companionNameOf: (id) =>
          _companionNames[id] ?? CompanionStore().getById(id)?.name ?? id,
    );
  }

  void _onClientChanged() {
    // [11-15 Blue 報案] 舊邏輯「清單空才重抓」——之後連線恢復不會自動刷新。
    // 改：連線恢復一律補抓（debounce 防抖）。
    if (MobileBridgeClient.instance.isConnected) {
      _loadDebounce?.cancel();
      _loadDebounce = Timer(const Duration(milliseconds: 800), _load);
    }
  }

  @override
  void dispose() {
    _loadDebounce?.cancel();
    _squadRefreshDebounce?.cancel();
    _historyRefreshDebounce?.cancel();
    _taskRefreshDebounce?.cancel(); // [總體檢甲2 2026-11-25]
    _pushSub?.cancel();
    _input.dispose();
    MobileBridgeClient.instance.removeListener(_onClientChanged);
    super.dispose();
  }

  /// [總體檢甲1 2026-11-25] 拍板回應——允許/拒絕 → client.sendConfirmationRespond
  /// （喚醒桌面 ConfirmationRegistry，不再等 5 分鐘超時自動否決）。
  /// 送出即收卡（誠實：回應已送；任務續跑狀態由 taskProgress/taskComplete
  /// push 繼續跟）。
  Future<void> _respondConfirmation(bool approve) async {
    final taskId = _pendingConfirmation?['taskId'] as String?;
    if (!mounted) return;
    setState(() => _pendingConfirmation = null);
    if (taskId == null || taskId.isEmpty) return;
    final sent = await MobileBridgeClient.instance
        .sendConfirmationRespond(taskId: taskId, approve: approve);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          sent
              ? (approve ? '已允許任務繼續（桌面已喚醒）' : '已拒絕任務（桌面已終止）')
              : '回應送出失敗——請確認桌面連線',
          style: TierStyle.of(context, Tier.cardBody)
              .toTextStyle()
              .copyWith(color: BridgeDSColors.of(context).textPrimary),
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// [總體檢甲1 2026-11-25] 拍板卡——taskAwaitingConfirmation push 的 UI 終點。
  /// 樣式照專案既有 decision card 模式（surface 底＋borderSubtle 邊＋Tier 字級、
  /// 顏色全 BridgeDSColors；彈窗字級走 Tier 禁 Material 預設）。
  Widget _buildConfirmationCard(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    final c = _pendingConfirmation ?? const <String, dynamic>{};
    // 任務摘要：context 可能帶 taskType/name/reason——有什麼顯示什麼，不編造。
    final ctxMap = c['context'] is Map
        ? Map<String, dynamic>.from(c['context'] as Map)
        : const <String, dynamic>{};
    final summary = (ctxMap['taskName'] ??
            ctxMap['taskType'] ??
            ctxMap['url'] ??
            c['reason'] ??
            '一個桌面任務')
        .toString();
    final reason = (c['reason'] ?? '').toString();
    return Positioned(
      top: 8,
      left: 12,
      right: 12,
      child: Material(
        // 測試 find.text 需要 DefaultTextStyle 途徑；Material 提供 hit-test
        color: Colors.transparent,
        child: Container(
          key: const Key('confirmation-card'),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colors.surfaceElevated,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.accentYellow.withValues(alpha: 0.6)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.highlight_off_rounded,
                      size: 16, color: colors.accentYellow),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '任務等待拍板',
                      style: TierStyle.of(context, Tier.cardTitle)
                          .toTextStyle()
                          .copyWith(color: colors.textPrimary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                summary,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TierStyle.of(context, Tier.cardBody)
                    .toTextStyle()
                    .copyWith(color: colors.textPrimary),
              ),
              if (reason.isNotEmpty && reason != summary) ...[
                const SizedBox(height: 4),
                Text(
                  reason,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TierStyle.of(context, Tier.cardCaption)
                      .toTextStyle()
                      .copyWith(color: colors.textSecondary),
                ),
              ],
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('confirmation-reject'),
                    onPressed: () => _respondConfirmation(false),
                    style: TextButton.styleFrom(
                        foregroundColor: colors.accentRed),
                    child: Text('拒絕',
                        style: TierStyle.of(context, Tier.cardBody)
                            .toTextStyle()),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    key: const Key('confirmation-approve'),
                    onPressed: () => _respondConfirmation(true),
                    style: TextButton.styleFrom(
                        foregroundColor: colors.accentGreen),
                    child: Text('允許',
                        style: TierStyle.of(context, Tier.cardBody)
                            .toTextStyle()),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openConversation(Map<String, dynamic> conv) async {
    setState(() {
      _openConv = conv;
      _loadingHistory = true;
      _messages = [];
    });
    final res = await MobileBridgeClient.instance
        .sendConversationHistory(conv['id'] as String? ?? '');
    if (!mounted) return;
    if (res != null && res['ok'] == true) {
      final payload = res['payload'] as Map<String, dynamic>;
      setState(() {
        _messages = (payload['messages'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _loadingHistory = false;
      });
    } else {
      setState(() => _loadingHistory = false);
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final res = await MobileBridgeClient.instance.sendConversationList();
    if (!mounted) return;
    if (res != null && res['ok'] == true) {
      final payload = res['payload'] as Map<String, dynamic>;
      final list = (payload['conversations'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      // [SPEC §9.5] 併入手機本地新建對話（gateway 無 conversationCreate，
      // 本地起——同 id 以 gateway 版為準，本地版只在桌面看不到時補位）
      final ids = list.map((c) => c['id']).toSet();
      list.addAll(MobileConversationGroupStore.localConversations
          .where((c) => !ids.contains(c['id'])));
      // [2026-11-25 規則對齊] gateway 版直接過濾 project_canvas——
      // 資料層先丟，下游 _sectionConversations/_sectionCount 冪等
      list.removeWhere((c) => c['type'] == 'project_canvas');
      setState(() {
        _conversations = list;
        _trash = (payload['trash'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _groups = MobileConversationGroupStore.groups;
        _loading = false;
      });
    } else {
      setState(() {
        _conversations = List.of(
            MobileConversationGroupStore.localConversations);
        _loading = false;
      });
    }
  }

  // ── [SPEC §9.5 2026-11-24] 分區過濾（全部在既有 conversationList
  //    payload 欄位上做——kind/projectDoorId/parentThreadId/taskBinding
  //    已帶，零新 gateway 協定）＋群組過濾（本地 store memberIds）
  //
  // [2026-11-21 章魚光呼吸樹] 樹排序契約不變（DFS 前序母子相隨、孤兒
  // 頂層、循環防護——ConversationTreeMap）。
  //
  // ⚠️ 殘項（升級點，非阻斷）：⏰排程頻道歸「專案對話」分區（SPEC §9.5-4
  //    taskBinding 頻道明列於專案區）；「大廳」=全部對話含跨門（SPEC §9.5-2
  //    「全部對話」字面照做，取代 B 案的門過濾）。
  bool _isProjectish(Map<String, dynamic> c) {
    final doorId = c['projectDoorId'] as String?;
    return (doorId != null && doorId.isNotEmpty) ||
        c['taskBinding'] is Map;
  }

  /// [2026-11-25 Blue 報案「手機桌面對話列表不同步」] 對齊桌面規則
  /// （bridge_desktop_screen L5060：2026-08-16 決策「專案畫布對話的家在
  /// 畫布頁，對話頁只留一般對話」）——手機大廳/分區同樣排除
  /// project_canvas 型對話，兩端同一套規則，不再各說各話。
  bool _isProjectCanvas(Map<String, dynamic> c) =>
      c['type'] == 'project_canvas';

  List<Map<String, dynamic>> get _sectionConversations {
    List<Map<String, dynamic>> filtered;
    if (_sectionKey == 'hall') {
      // 大廳＝全部對話＋樹狀（SPEC §9.5-2）
      // [2026-11-25 規則對齊] 排除 project_canvas——同桌面對話頁規則
      filtered = _conversations.where((c) => !_isProjectCanvas(c)).toList();
    } else if (_sectionKey == 'general') {
      filtered = _conversations
          .where((c) => !_isProjectish(c) && !_isProjectCanvas(c))
          .toList();
    } else if (_sectionKey == 'project') {
      filtered = _conversations.where(_isProjectish).toList();
    } else if (_sectionKey.startsWith('group:')) {
      final gid = _sectionKey.substring(6);
      final group =
          _groups.where((g) => g.id == gid).firstOrNull;
      final members = group?.memberIds.toSet() ?? const <String>{};
      // 群組內＝成員＋其子孫（樹不被群組切斷——母帶子一起走契約）
      final memberConvs =
          _conversations.where((c) => members.contains(c['id'])).toList();
      if (members.isEmpty) {
        filtered = const [];
      } else {
        final included = memberConvs.map((c) => c['id']).toSet();
        var grew = true;
        while (grew) {
          grew = false;
          for (final c in _conversations) {
            final pid = c['parentConversationId'];
            if (pid is String &&
                included.contains(pid) &&
                !included.contains(c['id'])) {
              included.add(c['id']);
              memberConvs.add(c);
              grew = true;
            }
          }
        }
        filtered = memberConvs;
      }
    } else {
      filtered = const [];
    }
    return ConversationTreeMap.orderWithDepths(filtered).$1;
  }

  /// 分區計數（L1 section 標題行顯示）。
  int _sectionCount(String key) {
    if (key == 'hall') {
      // [2026-11-25 規則對齊] 同 _sectionConversations：排除 project_canvas
      return _conversations.where((c) => !_isProjectCanvas(c)).length;
    }
    if (key == 'general') {
      return _conversations
          .where((c) => !_isProjectish(c) && !_isProjectCanvas(c))
          .length;
    }
    if (key == 'project') {
      return _conversations.where(_isProjectish).length;
    }
    if (key.startsWith('group:')) {
      final gid = key.substring(6);
      return _groups
          .where((g) => g.id == gid)
          .firstOrNull
          ?.memberIds.length ?? 0;
    }
    return 0;
  }

  /// 門清單 derives（「＋→專案對話」挑門的糧道——從 conversations 的
  /// projectDoorId 去重，零新協定。名稱顯示現有 fallback=id 前 8 碼；
  /// projectDoorList 正式名稱是另一隊的事，禁區不碰）。
  List<String> get _doorIds {
    final ids = _conversations
        .map((c) => c['projectDoorId'] as String?)
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList()
      ..sort(); // 穩定排序（id 字典序），避免清單閃動
    return ids;
  }

  /// [SPEC §9.5] L2「頻道」清單＝選中分區對話（過濾見 _sectionConversations）。
  /// 樹排序優先於 companionId 分組（Blue 拍板殘項i：母帶子一起走，
  /// 子隊 companionId=null 不拆散）——先依全量推深度，分區內再 DFS。
  List<Map<String, dynamic>> get _workspaceConversations =>
      _sectionConversations;

  /// 對話深度（全量 parent 鏈推導，防環上限 8）。
  int _depthOf(Map<String, dynamic> conv) =>
      ConversationTreeMap.depthOf(conv, _conversations);

  /// 依 companionId 分組（清單已樹排序＝母在前、子緊跟）。
  /// [2026-11-21 章魚光呼吸樹] 殘項i：有母在列的子對話繼承母的組（母帶子
  /// 一起走，子隊 companionId=null 不拆散到「未指派」頭）。null 歸「未指派」。
  List<(String?, List<Map<String, dynamic>>)> get _companionGroups {
    final idToConv = <String, Map<String, dynamic>>{
      for (final c in _conversations)
        if (c['id'] is String) c['id'] as String: c,
    };
    String? effectiveCid(Map<String, dynamic> c) {
      // 防環：parent 鏈上限 8（同 depthOf 契約），循環即停回 null
      var cur = c;
      for (var i = 0; i < 8; i++) {
        final own = cur['companionId'] as String?;
        if (own != null && own.isNotEmpty) return own;
        final pid = cur['parentConversationId'];
        final parent = (pid is String) ? idToConv[pid] : null;
        if (parent == null || identical(parent, cur)) return null;
        cur = parent;
      }
      return null;
    }

    final groups = <String?, List<Map<String, dynamic>>>{};
    for (final c in _workspaceConversations) {
      groups.putIfAbsent(effectiveCid(c), () => []).add(c);
    }
    return groups.entries.map((e) => (e.key, e.value)).toList();
  }

  /// [SPEC §9.5] 分區顯示名（中欄標題）。
  String _workspaceLabel(BuildContext context) {
    if (_sectionKey == 'hall') return '大廳';
    if (_sectionKey == 'general') return '一般對話';
    if (_sectionKey == 'project') return '專案對話';
    if (_sectionKey.startsWith('group:')) {
      final g = _groups.where((g) => g.id == _sectionKey.substring(6));
      return g.isEmpty ? '群組' : g.first.name;
    }
    return '對話';
  }

  static String _shortDoorId(String id) =>
      id.length <= 8 ? id : id.substring(0, 8);

  /// L2 夥伴分組頭 label。[Blue 11-24 令·項6 接線] gateway companionList
  /// 已上線→_companionNames 表查名＋本地 CompanionStore fallback；
  /// name 三規則見 _companionDisplayName（null 歸「未指派」）。
  String _companionGroupLabel(String? companionId) {
    if (companionId == null || companionId.isEmpty) return '未指派';
    return _companionDisplayName(companionId);
  }

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            Row(
          children: [
            // [Blue 11-24 令·項6] 進到對話（L3）不顯示左欄——對話全寬，
            // 返回鈕回列表（_buildThread 返回列既有）。
            if (_openConv == null)
              _SectionRail(
                sectionKey: _sectionKey,
                groups: _groups,
                collapsed: _collapsedSections,
                expanded: _railExpanded,
                countOf: _sectionCount,
                thumbOf: (key) => _thumbOf(context, {'id': key}),
                onSelect: (key) {
                  setState(() {
                    _sectionKey = key;
                    _openConv = null; // 換分區＝回中欄
                  });
                },
                onToggleCollapse: (key) {
                  setState(() {
                    if (!_collapsedSections.remove(key)) _collapsedSections.add(key);
                  });
                },
                onToggleRail: () =>
                    setState(() => _railExpanded = !_railExpanded),
                onAddConversation: _showAddConversationSheet,
                onEditThumb: (key) => _showThumbEditor({'id': key}),
              ),
            // ── 第 2/3 層：中欄列表 ↔ 對話視圖
            Expanded(
                child: _openConv != null ? _buildThread(context) : _buildList(context)),
          ],
            ),
            // [總體檢甲1 2026-11-25] 拍板卡浮層——taskAwaitingConfirmation
            // push 到達時頂部掛卡（不擋全域操作，回應後自動收）。
            if (_pendingConfirmation != null) _buildConfirmationCard(context),
          ],
        ),
      ),
    );
  }

  // ── [SPEC §9.5] ＋新增對話／群組 動線 ─────────────────────────

  /// 「＋」→ 兩選項：新增對話 / 新增群組（SPEC §9.5-1）。Tier 字級鐵則。
  void _showAddConversationSheet() {
    final colors = BridgeDSColors.of(context);
    showModalBottomSheet(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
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
            ListTile(
              leading: Icon(Icons.chat_bubble_outline,
                  color: colors.textSecondary),
              title: Text('新增對話',
                  style: TierStyle.of(context, Tier.listItemTitle)
                      .toTextStyle()),
              subtitle: Text('一般對話 / 專案對話',
                  style: TierStyle.of(context, Tier.listItemSubtitle)
                      .toTextStyle()),
              onTap: () {
                Navigator.pop(context);
                _chooseConversationKind();
              },
            ),
            ListTile(
              leading: Icon(Icons.folder_shared_outlined,
                  color: colors.textSecondary),
              title: Text('新增群組',
                  style: TierStyle.of(context, Tier.listItemTitle)
                      .toTextStyle()),
              subtitle: Text('自訂群組，可移入多個對話',
                  style: TierStyle.of(context, Tier.listItemSubtitle)
                      .toTextStyle()),
              onTap: () {
                Navigator.pop(context);
                _createGroup();
              },
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  /// 新增對話＝再選「一般對話 / 專案對話」（SPEC §9.5-1）。
  /// 專案對話=挑 ProjectDoor 綁 projectDoorId（門清單從 conversations
  /// .projectDoorId 去重 derives，名稱顯示現有 fallback=id 前 8 碼）。
  void _chooseConversationKind() {
    final colors = BridgeDSColors.of(context);
    showModalBottomSheet(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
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
            Text('新增對話',
                style: TierStyle.of(context, Tier.cardTitle).toTextStyle()),
            const SizedBox(height: 8),
            ListTile(
              leading: Icon(Icons.chat_bubble_outline,
                  color: colors.textSecondary),
              title: Text('一般對話',
                  style: TierStyle.of(context, Tier.listItemTitle)
                      .toTextStyle()),
              onTap: () {
                Navigator.pop(context);
                _createConversation();
              },
            ),
            ListTile(
              leading: Icon(Icons.folder_outlined,
                  color: colors.textSecondary),
              title: Text('專案對話',
                  style: TierStyle.of(context, Tier.listItemTitle)
                      .toTextStyle()),
              subtitle: Text('綁定一個專案門',
                  style: TierStyle.of(context, Tier.listItemSubtitle)
                      .toTextStyle()),
              onTap: () {
                Navigator.pop(context);
                _chooseDoorForNewConversation();
              },
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  /// 專案對話挑門（清單 derives 自既有 payload，零新協定）。
  Future<void> _chooseDoorForNewConversation() async {
    final colors = BridgeDSColors.of(context);
    final doors = _doorIds;
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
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
            Text('選擇專案門',
                style: TierStyle.of(context, Tier.cardTitle).toTextStyle()),
            const SizedBox(height: 4),
            if (doors.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  '目前沒有可綁定的門（桌面端建立後出現在這裡）',
                  style: TierStyle.of(context, Tier.cardBody).toTextStyle(),
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final id in doors)
                      ListTile(
                        leading: Icon(Icons.folder_outlined,
                            color: colors.textSecondary),
                        title: Text('工作區 ${_shortDoorId(id)}',
                            style: TierStyle.of(context, Tier.listItemTitle)
                                .toTextStyle()),
                        onTap: () => Navigator.pop(context, id),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (picked != null && mounted) {
      _createConversation(projectDoorId: picked);
    }
  }

  /// 建立對話：本地先上牆（樂觀，即时感）＋[手機寫入端① 2026-11-26]
  /// 經 gateway conversationCreate 請桌面（真相源）落盤回流。
  /// 桌面成功 → 拿桌面欄位格式刷新本地佔位（id 用冪等鍵 mob-* 原樣保留，
  /// 之後 conversationList 回來同 id 自動以桌面版為準，佔位不留孤島）。
  /// 離線/失敗 → 保留本地佔位（舊行為回溯：發送路徑如實紅字，不假成功）。
  void _createConversation({String? projectDoorId, String? groupId}) {
    final now = DateTime.now();
    final conv = <String, dynamic>{
      'id': 'mob-${now.millisecondsSinceEpoch}',
      'title': '未命名對話',
      'type': 'general',
      'projectDoorId': projectDoorId,
      'groupId': ?groupId,
      'updatedAt': now.toIso8601String(),
      'messageCount': 0,
      'lastPreview': '',
      '_local': true, // 本地建標記（回流成功後清除）
    };
    MobileConversationGroupStore.addLocalConversation(conv);
    if (groupId != null) {
      MobileConversationGroupStore.moveConversationToGroup(
          conv['id'] as String, groupId);
    }
    setState(() {
      _conversations = [..._conversations, conv];
      _groups = MobileConversationGroupStore.groups;
      if (groupId != null) _sectionKey = 'group:$groupId';
      _openConv = conv;
      _messages = [];
      _loadingHistory = false; // 本地新建＝確定空，不打 history（必不存在於桌面）
    });
    // [手機寫入端① 2026-11-26] 回流桌面——失敗靜默（佔位保留，發送路徑
    // 自然如實紅字；下次重連 conversationList 併入邏輯照舊兜底）
    unawaited(_syncCreateToDesktop(conv));
  }

  /// 新建對話回流桌面（真相源）。成功：用桌面回傳欄位覆蓋本地佔位＋清
  /// _local 標記；conversationChanged push 觸發的 _load 自然對齊清單。
  Future<void> _syncCreateToDesktop(Map<String, dynamic> conv) async {
    final res = await MobileBridgeClient.instance.sendConversationCreate(
      title: conv['title'] as String? ?? '',
      projectDoorId: conv['projectDoorId'] as String?,
      groupId: conv['groupId'] as String?,
      clientConversationId: conv['id'] as String?, // 冪等鍵＝佔位 id
    );
    if (!mounted) return;
    if (res != null && res['ok'] == true) {
      final created = res['payload']?['conversation'];
      if (created is Map) {
        final merged = Map<String, dynamic>.from(created);
        // 本地 UI 附加欄以佔位為準（projectDoorId/groupId 桌面已帶，保險起見保底）
        merged['_local'] = false; // 回流成功＝已是桌面真對話
        final id = merged['id'] as String?;
        setState(() {
          _conversations = [
            for (final c in _conversations)
              if (c['id'] == id) merged else c,
          ];
          if (_openConv?['id'] == id) _openConv = merged;
        });
      }
    }
  }

  /// 新增群組（名稱輸入）。[Blue 11-24 令·項4] 唯一入口＝頂部「＋」選單
  /// （左欄「＋新增群組」按鈕已刪）；_moveToGroup 無群組時順路沿用。
  Future<void> _createGroup() async {
    final colors = BridgeDSColors.of(context);
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        title: Text('新增群組',
            style: TierStyle.of(context, Tier.cardTitle).toTextStyle()),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            hintText: '群組名稱（例：工作記錄群組）',
            filled: true,
            fillColor: colors.surfaceElevated,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: colors.borderSubtle),
            ),
          ),
          style: TierStyle.of(context, Tier.cardBody).toTextStyle(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('取消',
                style:
                    TierStyle.of(context, Tier.cardBody).toTextStyle()),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(context, controller.text.trim()),
            child: Text('建立',
                style:
                    TierStyle.of(context, Tier.cardBody).toTextStyle()),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    final g = await MobileConversationGroupStore.createGroup(name);
    if (!mounted) return;
    setState(() {
      _groups = MobileConversationGroupStore.groups;
      _sectionKey = 'group:${g.id}';
      _openConv = null;
    });
  }

  /// 對話移入群組（長按選單最小可用版）：挑一個群組＝移動。
  Future<void> _moveToGroup(Map<String, dynamic> conv) async {
    final colors = BridgeDSColors.of(context);
    if (_groups.isEmpty) {
      // 無群組→直接建一個再移入（最小可用版路徑）
      await _createGroup();
      if (_groups.isEmpty || !mounted) return;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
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
            Text('移入群組',
                style: TierStyle.of(context, Tier.cardTitle).toTextStyle()),
            const SizedBox(height: 4),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final g in _groups)
                    ListTile(
                      leading: Icon(Icons.folder_shared_outlined,
                          color: colors.textSecondary),
                      title: Text(g.name,
                          style: TierStyle.of(context, Tier.listItemTitle)
                              .toTextStyle()),
                      onTap: () => Navigator.pop(context, g.id),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    await MobileConversationGroupStore.moveConversationToGroup(
        conv['id'] as String, picked);
    if (!mounted) return;
    setState(() => _groups = MobileConversationGroupStore.groups);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('已移入「${_groups.where((g) => g.id == picked).firstOrNull?.name ?? ''}」'),
      backgroundColor: BridgeDSColors.of(context).accentGreen,
      behavior: SnackBarBehavior.floating,
    ));
  }

  /// [SPEC §9.5 互動] 長按圖示放開→「編輯縮圖」bottom sheet：
  /// 選內建 emoji×色版（image_picker 未列裝 pubspec——上傳留 TODO，
  /// 不新增依賴鐵則）。縮圖存本地 store overlay（payload 無 thumb 欄）。
  void _showThumbEditor(Map<String, dynamic> conv) async {
    final colors = BridgeDSColors.of(context);
    final id = conv['id'] as String;
    await showModalBottomSheet(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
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
            Text('編輯縮圖',
                style: TierStyle.of(context, Tier.cardTitle).toTextStyle()),
            const SizedBox(height: 8),
            // 色版列（BridgeDSColors accent token——禁寫死顏色）
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  for (final (token, swatch) in _kThumbColors(context))
                    GestureDetector(
                      onTap: () {
                        // 保留目前 emoji（若有），只換色
                        MobileConversationGroupStore.setDecoration(id,
                            colorToken: token);
                        Navigator.pop(context);
                      },
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: swatch,
                          border: Border.all(color: colors.borderSubtle),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            // emoji 列（內建選項，先給幾個）
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final e in _kThumbEmojis)
                    GestureDetector(
                      onTap: () {
                        MobileConversationGroupStore.setDecoration(id,
                            emoji: e);
                        Navigator.pop(context);
                      },
                      child: Container(
                        width: 38,
                        height: 38,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          color: colors.surfaceElevated,
                          border: Border.all(color: colors.borderSubtle),
                        ),
                        child: Text(e,
                            style: const TextStyle(fontSize: 18)),
                      ),
                    ),
                ],
              ),
            ),
            // TODO(SPEC §9.5)：上傳圖片縮圖——image_picker 未在 pubspec
            // （專案鐵則：不新增依賴），走既有 vault 圖片通道需桌面端
            // 協定配合＝另一條線，此處誠實留白。
            ListTile(
              enabled: false,
              leading: Icon(Icons.image_outlined,
                  color: colors.textTertiary),
              title: Text('上傳圖片',
                  style: TierStyle.of(context, Tier.listItemTitle)
                      .toTextStyle()),
              subtitle: Text('即將支援（上傳通道未接）',
                  style: TierStyle.of(context, Tier.listItemSubtitle)
                      .toTextStyle()),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    // 選完（sheet 關閉）刷新列表——縮圖即時上屏
    if (mounted) setState(() {});
  }

  /// 內建縮圖色版——全部取自 BridgeDSColors accent token（禁寫死顏色）。
  List<(String, Color)> _kThumbColors(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    return [
      ('accentBlue', colors.accentBlue),
      ('accentPurple', colors.accentPurple),
      ('accentGreen', colors.accentGreen),
      ('accentYellow', colors.accentYellow),
      ('accentRed', colors.accentRed),
      ('accentMagenta', colors.accentMagenta),
      ('accentNavy', colors.accentNavy),
    ];
  }

  static const List<String> _kThumbEmojis = [
    '💬', '🌱', '📷', '🌾', '🔧', '📚', '🐟', '✨', '🏠', '⛰️',
  ];

  /// token 名 → 色（渲染端解析，禁 hex 入檔）。
  Color? _thumbColorFromToken(BuildContext context, String? token) {
    final colors = BridgeDSColors.of(context);
    return switch (token) {
      'accentBlue' => colors.accentBlue,
      'accentPurple' => colors.accentPurple,
      'accentGreen' => colors.accentGreen,
      'accentYellow' => colors.accentYellow,
      'accentRed' => colors.accentRed,
      'accentMagenta' => colors.accentMagenta,
      'accentNavy' => colors.accentNavy,
      _ => null,
    };
  }

  /// 縮圖解析順序：payload 欄（gateway 後補即用）→ 本地 store overlay。
  (String?, Color?) _thumbOf(BuildContext context, Map<String, dynamic> item) {
    final id = item['id'] as String?;
    final dec = id == null
        ? null
        : MobileConversationGroupStore.decorationOf(id);
    final emoji = (item['thumbEmoji'] as String?) ?? dec?['emoji'] as String?;
    final token = (item['thumbColor'] as String?) ?? dec?['color'] as String?;
    return (emoji, _thumbColorFromToken(context, token));
  }

  Widget _buildList(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    // [SPEC §9.5] 中欄標題＝選中分區名，內容＝該分區對話（樹狀縮排照
    // depth）＋ companionId 分組頭（夥伴分組頭＝「頻道」分節，B 案保留）。
    final convs = _workspaceConversations;
    final groups = _companionGroups;
    final label = _workspaceLabel(context);
    final inGroupSection = _sectionKey.startsWith('group:');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(
            children: [
              Text(
                label,
                style: TierStyle.of(context, Tier.cardTitle)
                    .toTextStyle()
                    .copyWith(color: colors.textPrimary),
              ),
              const Spacer(),
              // [SPEC §9.5-1] 群組內直接「新增對話」（帶 groupId）
              if (inGroupSection)
                GestureDetector(
                  onTap: () => _createConversation(
                      groupId: _sectionKey.substring(6)),
                  child: Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Row(
                      children: [
                        Icon(Icons.add,
                            size: 14, color: colors.accentPurple),
                        const SizedBox(width: 3),
                        Text('新增對話',
                            style: TierStyle.of(context, Tier.cardCaption)
                                .toTextStyle()
                                .copyWith(color: colors.textSecondary)),
                      ],
                    ),
                  ),
                ),
              Text(
                _loading ? '載入中' : '${convs.length} 個',
                style: TierStyle.of(context, Tier.cardCaption)
                    .toTextStyle()
                    .copyWith(color: colors.textTertiary),
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: colors.textTertiary),
                  ),
                )
              : convs.isEmpty
                  ? RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(children: [
                        const SizedBox(height: 120),
                        Center(
                          child: Text(
                            // [SPEC §9.5] 初始無群組/空群組→空狀態提示
                            inGroupSection && !MobileBridgeClient.instance.isConnected
                                ? '離線中——連線後載入'
                                : inGroupSection
                                    ? '$label 還沒有對話——按上方「新增對話」開始'
                                    : MobileBridgeClient.instance.isConnected
                                        ? '$label尚無對話'
                                        : '離線中——連線後載入',
                            style: TierStyle.of(context, Tier.cardBody)
                                .toTextStyle()
                                .copyWith(color: colors.textSecondary),
                          ),
                        ),
                      ]),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.only(bottom: 16),
                        children: [
                          // [2026-11-21 B案] L2 頻道清單：companionId 分組頭＋卡片
                          for (final (cid, items) in groups) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                              child: Text(
                                _companionGroupLabel(cid),
                                style: TierStyle.of(context, Tier.cardCaptionBold)
                                    .toTextStyle()
                                    .copyWith(color: colors.textTertiary),
                              ),
                            ),
                            for (final item in items)
                              _ConversationCard(
                                item: item,
                                onTap: _openConversation,
                                // [2026-11-21 章魚光呼吸樹] 深度→縮排＋↳＋呼吸脊線
                                depth: _depthOf(item),
                                // [SPEC §9.5] 縮圖解析＋長按換縮圖＋移入群組
                                thumb: _thumbOf(context, item),
                                onEditThumb: () =>
                                    _showThumbEditor(item),
                                onMoveToGroup: () =>
                                    _moveToGroup(item),
                                // [總體檢甲2 2026-11-25] taskProgress push
                                // 即時進度上卡（綁定任務的對話卡顯示執行中訊息）
                                liveProgress: _taskLive[
                                    (item['taskBinding'] as Map?)?['id']
                                        ?.toString()],
                              ),
                          ],
                          // [Blue 11-14 報案] 回收桶入口（列表尾部）——保留不動
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 14, 12, 0),
                            child: GestureDetector(
                              onTap: () =>
                                  setState(() => _showTrash = !_showTrash),
                              child: Row(
                                children: [
                                  Icon(Icons.delete_outline,
                                      size: 16, color: colors.textTertiary),
                                  const SizedBox(width: 6),
                                  Text(
                                    '回收桶（${_trash.length}）',
                                    style: TierStyle.of(context, Tier.cardCaption)
                                        .toTextStyle()
                                        .copyWith(color: colors.textTertiary),
                                  ),
                                  const Spacer(),
                                  Icon(
                                      _showTrash
                                          ? Icons.expand_less
                                          : Icons.expand_more,
                                      size: 16,
                                      color: colors.textTertiary),
                                ],
                              ),
                            ),
                          ),
                          if (_showTrash)
                            for (final t in _trash)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                                child: Row(
                                  children: [
                                    Icon(Icons.history,
                                        size: 14, color: colors.textTertiary),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '${t['title'] ?? '未命名'}（${t['messageCount'] ?? 0} 則）',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TierStyle.of(context,
                                                Tier.cardCaption)
                                            .toTextStyle()
                                            .copyWith(
                                                color: colors.textSecondary),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                        ],
                      ),
                    ),
        ),
      ],
    );
  }


  // ── 第 3 層：對話視圖（氣泡流＋輸入框——復用舊 _ChatPage 氣泡樣式）
  Widget _buildThread(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    final conv = _openConv!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 返回列
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 16, 6),
          child: Row(
            children: [
              IconButton(
                icon: Icon(Icons.arrow_back_ios_new,
                    size: 18, color: colors.textSecondary),
                onPressed: () => setState(() => _openConv = null),
              ),
              Expanded(
                child: Text(
                  conv['title'] ?? '對話',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TierStyle.of(context, Tier.cardTitle)
                      .toTextStyle()
                      .copyWith(color: colors.textPrimary),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _loadingHistory
              ? Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: colors.textTertiary),
                  ),
                )
              : _messages.isEmpty
                  ? Center(
                      child: Text(
                        '尚無訊息',
                        style: TierStyle.of(context, Tier.cardBody)
                            .toTextStyle()
                            .copyWith(color: colors.textSecondary),
                      ),
                    )
                  : ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      itemCount: _messages.length,
                      itemBuilder: (context, i) {
                        final m = _messages[_messages.length - 1 - i];
                        final isAssistant = m['role'] == 'assistant';
                        return Align(
                          alignment: isAssistant
                              ? Alignment.centerLeft
                              : Alignment.centerRight,
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            constraints:
                                const BoxConstraints(maxWidth: 280),
                            decoration: BoxDecoration(
                              color: isAssistant
                                  ? colors.surface
                                  : colors.surfaceElevated,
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
                              m['content'] ?? '',
                              style: TierStyle.of(context, Tier.cardBody)
                                  .toTextStyle()
                                  .copyWith(color: colors.textPrimary),
                            ),
                          ),
                        );
                      },
                    ),
        ),
        // [Blue 11-24 令·項6·SPEC §9.5 移植事實] 完整輸入列：
        // 夥伴（companionId→AgentGlyph+名，name 三規則）／模型 chip／
        // 文字輸入／執行模式 chip／發送。桌面順序 [模型]→[輸入]→[模式]→[送出]
        // 保留，夥伴列在輸入列上方。模型/模式 chip＝唯讀顯示桌面當前設定，
        // 本階段不可切換（P2 等 gateway conversationAppend 擴參）——誠實 disable。
        _buildInputRow(context),
      ],
    );
  }

  /// [Blue 11-24 令·項6] L3 完整輸入列（夥伴/模型/輸入/模式/發送）。
  Widget _buildInputRow(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    final conv = _openConv!;
    final companionId = conv['companionId'] as String?;
    final companionName = _companionDisplayName(companionId);
    final mode = ChatModeService.instance.currentMode;

    Widget chip(String label, IconData icon) {
      // 唯讀佔位 chip（disable＝點了不會變，誠實：P2 才能手機切換）
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: colors.surfaceElevated,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: colors.borderSubtle),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: colors.textTertiary),
            const SizedBox(width: 4),
            Text(
              label,
              style: TierStyle.of(context, Tier.cardCaption)
                  .toTextStyle()
                  .copyWith(color: colors.textSecondary),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 夥伴列：該對話 companionId 的指紋章＋名（name 三規則）
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
          child: Row(
            children: [
              AgentGlyph(
                companionId: companionId ?? 'native-agent',
                name: companionName,
                size: 20,
                showInitial: false,
              ),
              const SizedBox(width: 6),
              Text(
                companionName,
                style: TierStyle.of(context, Tier.cardCaption)
                    .toTextStyle()
                    .copyWith(color: colors.textSecondary),
              ),
            ],
          ),
        ),
        // 輸入列：[模型 chip]→[TextField]→[模式 chip]→[送出]（桌面同款順序）
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
          child: Row(
            children: [
              IgnorePointer(
                // 唯讀 disable（UI 佔位完整、誠實不可切換）
                ignoring: true,
                child: Opacity(
                  opacity: 0.6,
                  child: chip(_modelLabel, Icons.memory),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _input,
                  enabled: !_sending,
                  onSubmitted: (_) => _sendMessage(),
                  decoration: InputDecoration(
                    hintText: _sending ? '送出中…' : '輸入訊息…',
                    filled: true,
                    fillColor: colors.surface,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(20),
                      borderSide: BorderSide(color: colors.borderSubtle),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IgnorePointer(
                ignoring: true,
                child: Opacity(
                  opacity: 0.6,
                  child: chip('${mode.icon}${mode.name}', Icons.tune),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: _sending ? null : _sendMessage,
                child: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: colors.accentPurple,
                    shape: BoxShape.circle,
                  ),
                  child: _sending
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: colors.canvas),
                        )
                      : Icon(Icons.arrow_upward,
                          size: 18, color: colors.canvas),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// [發送鏈] 送出：樂觀 append → gateway 確認；失敗紅字復原（寧紅字不假成功）
  Future<void> _sendMessage() async {
    final text = _input.text.trim();
    if (text.isEmpty || _openConv == null || _sending) return;
    final conv = _openConv!;
    final convId = conv['id'] as String? ?? '';
    // 樂觀更新：先上牆
    setState(() {
      _sending = true;
      _messages.add({'role': 'user', 'content': text, '_pending': true});
    });
    _input.clear();
    final res = await MobileBridgeClient.instance
        .sendConversationAppend(
          conversationId: convId, role: 'user', content: text);
    if (!mounted) return;
    if (res != null && res['ok'] == true) {
      setState(() {
        _sending = false;
        // 標記已確認
        if (_messages.isNotEmpty) _messages.last.remove('_pending');
      });
    } else {
      // 失敗：復原（紅字提示）
      setState(() {
        _sending = false;
        _messages.removeWhere((m) => m['_pending'] == true);
      });
      _input.text = text;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('送出失敗（桌面未回應）——訊息已復原')),
        );
      }
    }
  }
}

/// [SPEC §9.5 2026-11-24 L1 正式版] 分區欄（取代 B 案門圓標 _Rail）：
/// 由上至下——「＋」新增按鈕 → 大廳 → 一般對話 → 專案對話 →
/// 「群組」分區標題（Blue 11-24 令：無「＋新增群組」按鈕——新增一律走頂部＋）
/// → 自訂群組區。各分區=可折疊 section（標題行+計數）。
/// [Blue 11-24 令·項4] 平時收合=icon-only 窄欄（AnimatedContainer 寬度過渡）；
/// 點按欄頭展開顯示文字，再點收合。縮圖（大廳/門/群組圓標）長按放開＝
/// 編輯縮圖（與 L2 對話圖示同款 bottom sheet，共用 _showThumbEditor）。
/// Tier 字級／BridgeDSColors 鐵則（禁 Material 預設、禁寫死顏色）。
class _SectionRail extends StatelessWidget {
  final String sectionKey;
  final List<MobileConversationGroup> groups;
  final Set<String> collapsed;
  final bool expanded;
  final int Function(String key) countOf;
  /// 分區縮圖解析（key=sectionKey／『group:』+id，overlay 存本地 store）
  final (String?, Color?) Function(String key) thumbOf;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onToggleCollapse;
  final VoidCallback onToggleRail;
  final VoidCallback onAddConversation;
  final ValueChanged<String> onEditThumb;

  const _SectionRail({
    required this.sectionKey,
    required this.groups,
    required this.collapsed,
    required this.expanded,
    required this.countOf,
    required this.thumbOf,
    required this.onSelect,
    required this.onToggleCollapse,
    required this.onToggleRail,
    required this.onAddConversation,
    required this.onEditThumb,
  });

  static const double _kExpandedWidth = 168;
  static const double _kCollapsedWidth = 52;

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);

    /// 縮圖圓標——長按放開＝編輯縮圖（SPEC §9.5 互動，L2 卡片同款語彙）。
    Widget thumbBadge(String key, IconData fallbackIcon) {
      final thumb = thumbOf(key);
      return GestureDetector(
        onLongPress: () {}, // 偵測啟用需要（放開才跳→真正動作在 Up）
        onLongPressUp: () => onEditThumb(key),
        child: Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: thumb.$2 ?? colors.surfaceElevated,
            border: Border.all(color: colors.borderSubtle),
          ),
          child: thumb.$1 != null
              ? Text(thumb.$1!, style: const TextStyle(fontSize: 13))
              : Icon(fallbackIcon, size: 13, color: colors.textSecondary),
        ),
      );
    }

    // 單一 section 行：選中＝textPrimary 實心底反色；折疊箭頭僅群組區用。
    // expanded=false（收合）＝icon-only：只顯示縮圖圓標，無文字無計數。
    Widget sectionRow(String key, IconData icon, String label,
        {bool showChevron = false}) {
      final selected = sectionKey == key;
      final isCollapsed = collapsed.contains(key);
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onSelect(key),
        child: Container(
          padding: EdgeInsets.symmetric(
              horizontal: expanded ? 10 : 8, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? colors.textPrimary : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: expanded
              ? Row(
                  children: [
                    thumbBadge(key, icon),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TierStyle.of(context, Tier.listItemTitle)
                            .toTextStyle()
                            .copyWith(
                                color: selected
                                    ? colors.canvas
                                    : colors.textPrimary),
                      ),
                    ),
                    Text(
                      '${countOf(key)}',
                      style: TierStyle.of(context, Tier.listItemMeta)
                          .toTextStyle()
                          .copyWith(
                              color: selected
                                  ? colors.canvas
                                  : colors.textTertiary),
                    ),
                    if (showChevron) ...[
                      const SizedBox(width: 4),
                      Icon(
                          isCollapsed
                              ? Icons.expand_more
                              : Icons.expand_less,
                          size: 14,
                          color: selected
                              ? colors.canvas
                              : colors.textTertiary),
                    ],
                  ],
                )
              : Center(child: thumbBadge(key, icon)),
        ),
      );
    }

    // [Blue 11-24 令·項4] 收合/展開由欄頭點擊切換，AnimatedContainer 寬度過渡。
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onToggleRail,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        width: expanded ? _kExpandedWidth : _kCollapsedWidth,
        color: colors.surface,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            // ── 欄頭：收合＝☰（點一下展開）；展開＝「＋」新增按鈕＋收合提示
            Padding(
              padding: EdgeInsets.fromLTRB(expanded ? 10 : 8, 0, expanded ? 10 : 8, 8),
              child: expanded
                  ? Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            // 展開態點「＋」區＝新增選單（攔下，不外溢觸發收合）
                            onTap: onAddConversation,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 9),
                              decoration: BoxDecoration(
                                color: colors.surfaceElevated,
                                borderRadius: BorderRadius.circular(10),
                                border:
                                    Border.all(color: colors.borderSubtle),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.add,
                                      size: 16, color: colors.accentPurple),
                                  const SizedBox(width: 7),
                                  Text('新增',
                                      style: TierStyle.of(
                                              context, Tier.listItemTitle)
                                          .toTextStyle()
                                          .copyWith(
                                              color: colors.textPrimary)),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(Icons.arrow_back_ios_new,
                            size: 12, color: colors.textTertiary),
                      ],
                    )
                  : Center(
                      child: Icon(Icons.menu,
                          size: 18, color: colors.textSecondary),
                    ),
            ),
            Expanded(
              child: ListView(
                padding:
                    EdgeInsets.symmetric(horizontal: expanded ? 8 : 6),
                children: [
                  // ── 大廳（全部對話＋樹狀分類）
                  sectionRow('hall', Icons.home_outlined, '大廳'),
                  const SizedBox(height: 2),
                  // ── 一般對話（非專案非 taskBinding）
                  sectionRow('general', Icons.chat_bubble_outline, '一般對話'),
                  const SizedBox(height: 2),
                  // ── 專案對話（projectDoorId 非空＋taskBinding 頻道）
                  sectionRow('project', Icons.folder_outlined, '專案對話'),
                  const SizedBox(height: 10),
                  Container(
                      width: expanded ? 26 : 20,
                      height: 1,
                      color: colors.borderSubtle),
                  const SizedBox(height: 8),
                  // ── 群組分區標題行。[Blue 11-24 令·項4] 「＋新增群組」按鈕
                  //    刪除——頂部「＋」選單已有新增群組，新增一律走頂部＋。
                  if (expanded)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      child: Text('群組',
                          style: TierStyle.of(context, Tier.cardCaptionBold)
                              .toTextStyle()
                              .copyWith(color: colors.textTertiary)),
                    ),
                  // ── 自訂群組區（可折疊 section：標題行+計數；縮圖可長按編輯）
                  for (final g in groups)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (sectionKey == 'group:${g.id}') {
                          onToggleCollapse('group:${g.id}');
                        } else {
                          onSelect('group:${g.id}');
                        }
                      },
                      child: sectionRow('group:${g.id}',
                          Icons.folder_shared_outlined, g.name,
                          showChevron: true),
                    ),
                  if (groups.isEmpty && expanded)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                      child: Text(
                        '還沒有群組——按頂部「＋」新增群組，把對話分門別類',
                        style: TierStyle.of(context, Tier.cardCaption)
                            .toTextStyle()
                            .copyWith(color: colors.textTertiary),
                      ),
                    ),
                ],
              ),
            ),
            // [11-24 Blue 令] mockup 殘留裝飾人物圓標已刪——agent 選擇移至輸入欄（§9.5）
            const SizedBox(height: 14),
          ],
        ),
      ),
    );
  }
}

/// 中欄卡片（mockup：標題＋時間/狀態副標＋⋯選單）。
/// [2026-11-21 章魚光呼吸樹] depth>0：縮排（每層14px、上限3）＋標題 ↳ 前綴
/// ＋左緣呼吸脊線 BridgeBreathLine（2px、accentBlue、2800ms 章魚光呼吸）。
class _ConversationCard extends StatelessWidget {
  final Map<String, dynamic> item;
  final ValueChanged<Map<String, dynamic>>? onTap;
  final int depth;
  /// [SPEC §9.5] 縮圖 (emoji, 底色)——長按圖示放開→編輯縮圖
  final (String?, Color?) thumb;
  final VoidCallback? onEditThumb;
  final VoidCallback? onMoveToGroup;
  /// [總體檢甲2 2026-11-25] taskProgress push 即時進度訊息（null＝無進行中）。
  final String? liveProgress;

  const _ConversationCard(
      {required this.item,
      this.onTap,
      this.depth = 0,
      this.thumb = (null, null),
      this.onEditThumb,
      this.onMoveToGroup,
      this.liveProgress});

  bool get _isProactive => item['type'] == 'proactive';

  String get _subtitle {
    // [總體檢甲2 2026-11-25] 有即時進度 push → 優先顯示（執行中語意）
    if (liveProgress != null && liveProgress!.isNotEmpty) {
      return '⋯ $liveProgress';
    }
    if (_isProactive) return '主動回應';
    final task = item['taskBinding'] as Map<String, dynamic>?;
    if (task != null) {
      final next = task['nextRun'] ?? task['schedule'] ?? '';
      final last = task['lastRunOk'] == null ? '' : (task['lastRunOk'] == true ? '✓ 成功' : '✗ 失敗');
      return [if (next.toString().isNotEmpty) '下次 $next', if (last.isNotEmpty) '前次 $last']
          .join('・');
    }
    final count = item['messageCount'] ?? 0;
    final preview = item['lastPreview'] ?? '';
    return count > 0 ? '$count 則・$preview' : '空對話';
  }

  // [SPEC §8.6] 檢查是否有 schedule（可顯示暫停⇄啟動）
  bool get _hasSchedule =>
      (item['taskBinding'] as Map<String, dynamic>?)?.containsKey('schedule') == true;

  // [SPEC §8.6] 目前狀態：有 schedule 且最後成功＝已啟動；反之＝已暫停
  bool get _isPaused {
    final task = item['taskBinding'] as Map<String, dynamic>?;
    if (task == null) return false;
    final lastOk = task['lastRunOk'] as bool?;
    // 無記錄或失敗＝視為已暫停
    return lastOk != true;
  }

  // 顯示底部選單
  Future<void> _showMenu(BuildContext context) async {
    final colors = BridgeDSColors.of(context);

    showModalBottomSheet(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 刪除分隔線
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(top: 12, bottom: 8),
              decoration: BoxDecoration(
                color: colors.borderSubtle,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            // [SPEC §8.6] 三選項：暫停⇄啟動 / 複製成新任務 / 刪除
            // 1. 暫停⇄啟動（動態：有 schedule 才顯示）
            // [2026-11-21 對話tab速勝 刀2] 查證無手機鏈、誠實 disabled：
            // 桌面暫停/續跑走 _toggleSchedulePause（bridge_desktop_screen
            // .dart L2461，程序內 setCanvasProps 改節點 params.paused）——
            // gateway 協議列舉（desktop_bridge_gateway_protocol.dart L7-69）
            // 無 taskPause/taskResume；taskRun 白名單 defaultForMobile
            // （mobile_task_whitelist.dart L83-92）亦無對應 taskType。
            // 寧紅字不假成功→disabled＋桌面版限定（勿硬接不存在的鏈）。
            if (_hasSchedule)
              ListTile(
                enabled: false,
                leading: Icon(
                  _isPaused ? Icons.play_arrow : Icons.pause,
                  color: colors.textTertiary,
                ),
                title: Text(
                  _isPaused ? '啟動' : '暫停',
                  style: TierStyle.of(context, Tier.listItemTitle).toTextStyle(),
                ),
                subtitle: Text(
                  '桌面版限定',
                  style: TierStyle.of(context, Tier.listItemTitle).toTextStyle(),
                ),
              ),
            // 2. 複製成新任務
            // [2026-11-21 對話tab速勝 刀2] 同上查證無鏈：協議無
            // conversationCreate/Duplicate、ConversationStore 無 fork API
            // → disabled＋桌面版限定。
            ListTile(
              enabled: false,
              leading: Icon(Icons.copy, color: colors.textTertiary),
              title: Text(
                '複製成新任務',
                style: TierStyle.of(context, Tier.listItemTitle).toTextStyle(),
              ),
              subtitle: Text(
                '桌面版限定',
                style: TierStyle.of(context, Tier.listItemTitle).toTextStyle(),
              ),
            ),
            // [SPEC §9.5] 移入群組（最小可用版：挑一個群組＝移動）
            if (onMoveToGroup != null)
              ListTile(
                leading: Icon(Icons.folder_shared_outlined,
                    color: colors.textSecondary),
                title: Text(
                  '移入群組',
                  style: TierStyle.of(context, Tier.listItemTitle).toTextStyle(),
                ),
                onTap: () {
                  Navigator.pop(context);
                  onMoveToGroup?.call();
                },
              ),
            // 3. 刪除（軟刪除進回收桶）
            ListTile(
              leading: Icon(Icons.delete_outline, color: colors.accentRed),
              title: Text(
                '刪除',
                style: TierStyle.of(context, Tier.listItemTitle).toTextStyle(),
              ),
              onTap: () async {
                Navigator.pop(context);
                // 確認對話
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    backgroundColor: colors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    title: Text(
                      '刪除對話',
                      style: TierStyle.of(context, Tier.cardTitle).toTextStyle(),
                    ),
                    content: Text(
                      '對話將移至回收桶，可隨時還原。',
                      style: TierStyle.of(context, Tier.cardBody).toTextStyle(),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(
                          '取消',
                          style: TierStyle.of(context, Tier.cardBody).toTextStyle(),
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        style: TextButton.styleFrom(
                          foregroundColor: colors.accentRed,
                        ),
                        child: Text(
                          '刪除',
                          style: TierStyle.of(context, Tier.cardBody).toTextStyle(),
                        ),
                      ),
                    ],
                  ),
                );

                if (confirmed == true) {
                  final success = await MobileBridgeClient.instance
                      .sendConversationDelete(item['id'] as String);
                  if (success && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('已移至回收桶'),
                        backgroundColor: colors.accentGreen,
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                    // 刷新列表
                    if (context.mounted) {
                      final state = context.findAncestorStateOfType<_MobileChatThreeTierPageState>();
                      state?._load();
                    }
                  } else if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('刪除失敗，請重試'),
                        backgroundColor: colors.accentRed,
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                }
              },
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = BridgeDSColors.of(context);
    // [2026-11-21 章魚光呼吸樹] 縮排（每層14px、上限3）＋↳ 前綴＋呼吸脊線
    final indent = (depth.clamp(0, 3) * 14).toDouble();
    final rawTitle = item['title'] ?? '未命名';
    final title = depth > 0 ? '↳ $rawTitle' : '$rawTitle';
    Widget card = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Row(
        children: [
          // [SPEC §9.5 互動] 對話圖示（縮圖）：emoji×色版（未設定→type
          // 圖示 fallback）＋右下角狀態燈（綠=前次成功/紅=失敗/灰=無紀錄，
          // mockup 圖 B 語意保留）。長按放開＝跳出「編輯縮圖」選項。
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: GestureDetector(
              onLongPress: () {}, // 偵測啟用需要（SPEC：放開才跳→真正動作在 Up）
              onLongPressUp: onEditThumb, // 長按「放開」才跳（SPEC §9.5）
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: thumb.$2 ?? colors.surfaceElevated,
                      border: Border.all(color: colors.borderSubtle),
                    ),
                    child: thumb.$1 != null
                        ? Text(thumb.$1!,
                            style: const TextStyle(fontSize: 14))
                        : Icon(
                            item['taskBinding'] != null
                                ? Icons.schedule
                                : (_isProactive
                                    ? Icons.notifications_none
                                    : Icons.chat_bubble_outline),
                            size: 14,
                            color: colors.textTertiary,
                          ),
                  ),
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Builder(builder: (context) {
                      final colors = BridgeDSColors.of(context);
                      final task =
                          item['taskBinding'] as Map<String, dynamic>?;
                      final lastOk = task?['lastRunOk'];
                      final dotColor = lastOk == null
                          ? colors.textTertiary
                          : (lastOk == true
                              ? colors.accentGreen
                              : colors.accentRed);
                      return Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: dotColor,
                            border: Border.all(
                                color: colors.surface, width: 1.5)),
                      );
                    }),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TierStyle.of(context, Tier.listItemTitle)
                      .toTextStyle()
                      .copyWith(color: colors.textPrimary),
                ),
                const SizedBox(height: 3),
                Text(
                  _subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TierStyle.of(context, Tier.cardCaption)
                      .toTextStyle()
                      .copyWith(color: colors.textSecondary),
                ),
              ],
            ),
          ),
          // [SPEC §8.6] 三點下拉選單
          IconButton(
            icon: Icon(Icons.more_vert, size: 18, color: colors.textTertiary),
            onPressed: () => _showMenu(context),
          ),
        ],
      ),
    );
    if (depth > 0) {
      // 章魚光呼吸：子卡左緣脊線（2px accentBlue，元件內建 reduced-motion 常亮降級）
      card = IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const BridgeBreathLine(width: 2),
            const SizedBox(width: 6),
            Expanded(child: card),
          ],
        ),
      );
    }
    return GestureDetector(
      onTap: () => onTap?.call(item),
      child: Padding(
        padding: EdgeInsets.only(left: indent),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: card,
        ),
      ),
    );
  }
}
