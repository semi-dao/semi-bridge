import 'dart:async' show unawaited;
import 'dart:io' show Platform, File, FileMode;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'services/mobile/auto_reconnect_bootstrap.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:window_manager/window_manager.dart';
import 'app.dart';
import 'quick_assistant_window.dart' as qa_window; // [無限插槽 C1 2026-10-06 移植]
import 'package:path_provider/path_provider.dart' show getApplicationSupportDirectory; // [小葵 2026-10-18] SlotRegistry 接線
import 'services/slots/slot_registry.dart' show SlotRegistry; // [小葵 2026-10-18] 根路徑注入
import 'services/slots/slot_ui_actions.dart' show SlotUiActions; // [小葵 2026-10-18] 展開熱鍵後門
import 'services/local_model_scheduler.dart'; // [小葵 2026-10-01] 離合器
import 'services/agent_loop/app_log_buffer.dart';
import 'services/sovereignty/trace_scrubber.dart';
import 'services/voice/voice_typing_hotkey.dart'; // [語音打字快捷鍵 2026-12-21] 冷啟動重掛
import 'services/computer_use/cu_e2e_test.dart';
import 'services/system/tray_service.dart';
import 'services/api_usage_tracker.dart'; // [小葵 2026-09-21 收尾驗收] token 歷史載入
import 'services/brain_revival_service.dart'; // [小葵 2026-10-05 自檢後門] 本地模型開關
import 'services/local_model_runtime_service.dart'; // [小葵 2026-10-05 自檢後門]
import 'services/storage_service.dart'; // [小葵 2026-10-05 自檢後門] 閒置卸載偏好持久化
import 'services/trust/trust_loop.dart'; // [刀 6 K6.4]
import 'services/quick_assistant/floating_window_service.dart'; // [無限插槽 C1]
import 'services/chat_modes.dart'; // [聊天模式 B 線 2026-10-20 Blue 拍板]
import 'services/system/crash_guard.dart'; // [小葵 2026-10-31 Safe Mode] 崩潰迴圈守門員
import 'services/system/diagnostic_box.dart'; // [小葵 2026-10-31 黑盒子合流] 啟動早期 init＋事件橋
import 'services/life_tree/global_notice_channel.dart'; // [語音打字快捷鍵] 互斥提示走全域通知
import 'services/life_tree/life_tree_store.dart'; // [12-30 刀2延伸] 舊裁定回填 L5
import 'services/vector_db/ingest_circuit_breaker.dart' show DiagnosticBoxHook; // [星系治理二期 刀三] 熔斷事件進黑盒子

/// [2026-11-13] 手機版 build 標記——配對頁 footer 顯示（辨識新舊 App）
const String kMobileBuildStamp = '1230.1530';

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  // [無限插槽 C1 2026-10-06 移植] 子視窗 engine 進入點——desktop_multi_window
  // 以 dartEntrypointArguments ["multi_window", windowId, arguments] 啟動子引擎，
  // args[2]=='quick_assistant' 時執行流轉交懸浮窗 UI（絕不初始化主 App）。
  if (qa_window.isQuickAssistantWindowLaunch(args)) {
    await qa_window.main(args);
    return;
  }

  // [小葵 2026-10-05 自檢後門] BRIDGE_SELFTEST=poweroff|poweron：
  // 整合測試本地模型開關鏈（UI 按鈕與此同一條鏈）。10 秒後自動執行，
  // 觀察 stdout log 與 llama-server 進程生死即可驗證。
  final selftest = Platform.environment['BRIDGE_SELFTEST'];
  if (selftest == 'idleoff' || selftest == 'idleon') {
    // [Blue 令 2026-10-05] 閒置卸載開關自檢：切換 → 驗證持久化（新 Service 實例讀回）
    debugPrint('[SelfTest] 🧪 BRIDGE_SELFTEST=$selftest 將於 8 秒後執行');
    Future.delayed(const Duration(seconds: 8), () async {
      final svc = BrainRevivalService.instance;
      await svc.setIdleUnloadEnabled(selftest == 'idleon');
      debugPrint('[SelfTest] 🧪 idleUnloadEnabled=${svc.idleUnloadEnabled}');
      // 用 StorageService 直接讀回驗證持久化
      final persisted = await StorageService.getLocalModelIdleUnloadEnabled();
      debugPrint('[SelfTest] 🧪 持久化讀回=$persisted（應=${selftest == 'idleon'}）');
      debugPrint('[SelfTest] 🧪 完成');
    });
  }
  if (selftest == 'poweroff' || selftest == 'poweron') {
    debugPrint('[SelfTest] 🧪 BRIDGE_SELFTEST=$selftest 將於 10 秒後執行');
    Future.delayed(const Duration(seconds: 10), () async {
      final svc = BrainRevivalService.instance;
      debugPrint('[SelfTest] 🧪 userEnabled=${svc.userEnabled} → 執行 $selftest');
      if (selftest == 'poweroff') {
        await svc.powerOff(LocalModelRuntimeService());
      } else {
        await svc.powerOn(LocalModelRuntimeService());
      }
      debugPrint('[SelfTest] 🧪 完成：userEnabled=${svc.userEnabled}');
    });
  }

  // [小葵 2026-09-06 Computer Use P1a] --cu-e2e：App 內真實環境 E2E 測試
  // （鐵則「終端測通≠App內通」——flutter test 是 fake channel 環境測不到）
  if (Platform.environment.containsKey('BRIDGE_CU_E2E') ||
      (Platform.environment['ARGS'] ?? '').contains('--cu-e2e')) {
    await runComputerUseE2E();
    return;
  }

  // [教練 Agent 2026-08-22] profile 模式灰屏驗屍器——build 例外在 profile 下
  // 不顯示紅屏（ErrorWidget 變灰），把完整堆疊寫 /tmp/bridge_ui_crash.log
  // 才能對症下藥（使用者 抓包：點農場日記IG合集節點→整頁灰）。
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    try {
            final f = File('/tmp/bridge_ui_crash.log');
            f.writeAsStringSync(
              '[${DateTime.now()}] ${details.exception}\n${details.stack}\n${'=' * 60}\n',
              mode: FileMode.append,
            );
    } catch (_) {}
  };

  // [Phase 1 2026-07-17] 安裝 App Log Ring Buffer
  appLogBuffer.install();

  // [小葵 2026-09-21 收尾驗收] API token 歷史載入（jsonl 持久化，
  // 7 天內）——儀表板重啟不洗牌
  try {
    await ApiUsageTracker.instance.loadPersisted();
  } catch (_) {}

  // [教練 Agent 2026-07-24] P4: 初始化視窗管理 + 系統列圖示
  // [教練 Agent 2026-07-30] iOS/Web 跳過 window_manager（無實作）
  if (!kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
    await windowManager.ensureInitialized();
    WindowOptions windowOptions = const WindowOptions(
      // [Blue 12-12 二十刷令] 預設視窗＝Blue 現行視窗（AX frame 1620×907）。
      // window_manager size 與 AX frame 差 32（實測校準：907 設定→875 實得），
      // 欲得 907 → 設 939。原 1612×916（12-09 令）退役。
      size: Size(1620, 939),
      // [Blue 12-13 解鎖令] 視窗可自由縮放——12-12 鎖死令退役。
      // 最小值護底（報紙牆排版別被拉到碎裂），最大值不限。
      minimumSize: Size(1200, 700),
      titleBarStyle: TitleBarStyle.normal,
      skipTaskbar: false,
    );
    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
      // [Blue 12-13 解鎖令] 視窗可自由縮放——setResizable(false) 退役，
      // 邊緣拖曳 resize 交還系統原生手勢（12-12 二十刷鎖死令同日作廢）。
      await windowManager.setResizable(true);
    });
    // 註：視窗外框全黑（Blue 12-12 令）由 Swift 端 MainFlutterWindow 套用——
    // window_manager 插件在 waitUntilReadyToShow 會把 titlebarAppearsTransparent
    // 打回 false，Swift 端已用 asyncAfter 在插件之後重申（見 MainFlutterWindow）。

    // 啟動系統列圖示（桌面限定）
    await TrayService().init();
    // [刀 6 K6.4] 信任 loop 引擎上線——做事→回報→檢討→升級（事件流供
    // 跑馬燈/TrustMeterCard/托盤摘要三個介面消費）
    TrustLoop.instance.wire();

    // [資料主權 P1 2026-09-14] 自動除痕上線——預設啟用（Blue 拍板）、
    // 每天一次、閒置時執行、2hr 年齡門檻；只清外傳暫存不碰任何資產。
    unawaited(TraceScrubber.instance.start());

    // [無限插槽 C1 2026-10-06 移植] 系統級懸浮窗服務 + 全域熱鍵 Cmd+Shift+K。
    // 失敗（無輔助功能權限等）只記 log——App 內 Cmd+K 與 overlay fallback 不受影響。
    try {
      await FloatingWindowService.instance.init();
      // HotKey 建構子非 const（identifier 預設取 uuid），故用 final。
      final hotKey = HotKey(
        identifier: 'bridge_quick_assistant_toggle',
        key: LogicalKeyboardKey.keyK,
        modifiers: [HotKeyModifier.meta, HotKeyModifier.shift],
        scope: HotKeyScope.system,
      );
      await HotKeyManager.instance.register(
        hotKey,
        keyDownHandler: (_) => unawaited(FloatingWindowService.instance.toggle()),
      );
      // App 結束時解除全域熱鍵——掛在 WidgetsBinding 的 lifecycle 觀察
      WidgetsBinding.instance.addObserver(_HotKeyCleanupObserver(hotKey));
    } catch (e) {
      debugPrint('[QuickAssistant] 全域熱鍵/懸浮窗初始化失敗（fallback overlay）: $e');
    }

    // [語音打字快捷鍵 2026-12-21 Blue 改拍板] 冷啟動重掛使用者設定的聽寫快速鍵
    // （未設定＝no-op；設定入口在系統設定頁。失敗只記 log 不擋啟動）。
    try {
      VoiceTypingHotkey.notice = (message) => GlobalNoticeChannel.instance.push(
          title: '語音打字', body: message, kind: 'voice_typing');
      await VoiceTypingHotkey.instance.restore();
    } catch (e) {
      debugPrint('[VoiceTyping] 快速鍵重掛失敗（不影響長按聽寫）: $e');
    }

    // [小葵 2026-10-18 Blue 拍板除錯] 插槽頁展開熱鍵 Cmd+Shift+A——
    // 走 key event path 繞過 Hermes 終端進程的滑鼠 Input Monitoring 權限牆
    // （agent-channel-selector 09-28 紀錄）。按一次展開所有分類、再按一次收合；
    // 證明 setState 路徑活的＝InkWell 有問題／死路，看 build log。
    // 後續若 InkWell 修復，可移除此後門。
    try {
      final expandAllKey = HotKey(
        identifier: 'bridge_slot_toggle_expand_all',
        key: LogicalKeyboardKey.keyA,
        modifiers: [HotKeyModifier.meta, HotKeyModifier.shift],
        scope: HotKeyScope.system,
      );
      await HotKeyManager.instance.register(
        expandAllKey,
        keyDownHandler: (_) {
          // 簡化：toggle——未展開就展開、已展開就收合
          // (狀態查詢在 UI 端的 State，hotkey 只能觸發動作)
          // 用一個簡單的 static bool 切換（在 SlotUiActions 內部記上次狀態）
          SlotUiActions.instance.toggle();
        },
      );
      debugPrint('[SlotsMgmt] hotkey Cmd+Shift+A registered (toggle expand)');
    } catch (e) {
      debugPrint('[SlotsMgmt] 展開熱鍵註冊失敗（不擋啟動）: $e');
    }
  }

  // [T7④ 根修 2026-10-16] localOnly 預熱——冷啟動第一輪 race 窗口關閉。
  // 盲測實證：首輪 SharedPreferences 未載入完成 → getLocalOnly=false →
  // 打雲 401。runApp 前同步讀一次，static 快取從第一輪就正確。
  try {
    await StorageService.getLocalOnly();
  } catch (_) {}

  // [聊天模式 B 線 2026-10-20 Blue 拍板] 啟動載入上次選的模式（SharedPreferences），
  // 第一輪對話注入就正確。fail-open：讀失敗維持預設自由對話。
  try {
    await ChatModeService.instance.load();
  } catch (_) {}

  // [小葵 2026-10-18 Blue 拍板] SlotRegistry 根路徑接線——
  // 之前全 repo 無人呼叫 init()，slotsDir 落到相對路徑 `slots`（看啟動
  // cwd 臉色）：watchdog/launchd 拉（cwd=/）→ 讀 /slots 失敗空開機；
  // flutter run 拉（cwd=repo）→ 寫進 repo 污染工作區。歷史上已漂出
  // 三份 index.json。此處在 runApp 前注入 App Support 真實路徑，
  // 之後任何啟動方式都讀同一份正本。
  try {
    final dir = await getApplicationSupportDirectory();
    await SlotRegistry.init(dir);
    debugPrint('[SlotRegistry] 根路徑已接線: ${dir.path}/slots');

    // [小葵 2026-10-31 Safe Mode 刀一 + 黑盒子 刀二] CrashGuard 接線＋啟動判定——
    // 用同一個 App Support 目錄放 crash_guard.json。markLaunched() 會
    // 讀 heartbeat、記本次啟動、判定是否進 Safe Mode（3 次/10 分鐘）。
    // 必須在 runApp 之前完成：main() 尾端與 brain_container_service
    // 都要靠 CrashGuard.instance.safeMode 決定要不要跳過背景服務。
    // [小葵 2026-10-31 黑盒子合流] DiagnosticBox 先 init（黑盒子就緒），
    // 再接事件橋、最後才 markLaunched——Safe Mode 判定事件才來得及進黑盒子。
    try {
      CrashGuard.instance.init(dir);
      await DiagnosticBox.instance.init();
      DiagnosticBoxBridge.onCrashGuardEvent = (kind, detail) =>
          DiagnosticBox.instance.log('safe_mode', '[$kind] $detail');
      // [星系治理二期 刀三 2026-12-10] 熔斷事件也進黑盒子（毒根降級/
      // 半開復原/熔斷重置全留痕）。
      DiagnosticBoxHook.onCircuitEvent = (msg) =>
          DiagnosticBox.instance.log('circuit', msg);
      await CrashGuard.instance.markLaunched();
    } catch (e) {
      // fail-open：守門員掛了不能反過來擋 App 啟動
      debugPrint('[SafeMode] CrashGuard 初始化失敗（照常啟動）: $e');
    }
  } catch (e) {
    debugPrint('[SlotRegistry] init 接線失敗（registry 將退相對路徑）: $e');
  }

  runApp(const BridgeApp());

  // [Blue 12-30 刀2 延伸] 舊裁定一次性回填進 L5 永久記憶（冪等）。
  // 12-30 前在生命樹/對話裁的案只入帳沒入記憶——補齊後 agent 每輆
  // 注入的「主人已裁定」清單與 L5 記憶層一致。fail-open 不擋啟動。
  unawaited(() async {
    try {
      final n = await LifeTreeStore.instance.backfillVerdictMemory();
      if (n > 0) debugPrint('[LifeTree] 舊裁定回填 L5：$n 筆');
    } catch (e) {
      debugPrint('[LifeTree] 舊裁定回填失敗（不擋啟動）: $e');
    }
  }());

  // [SPEC §6.3 2026-11-13] 手機版：啟動即憑 token 自動回家——
  // 提早在 main() 跑（不等畫面 initState），殺掉重開 100% 會執行。
  if (Platform.isIOS || Platform.isAndroid) {
    bootstrapAutoReconnect();
  }

  // [小葵 2026-10-31 Safe Mode 刀一] 崩潰迴圈守門員——在啟動序列早期記錄
  // heartbeat＋判定崩潰迴圈（10 分鐘內第 3 次啟動 → Safe Mode）。
  // init 併入上方 SlotRegistry 目錄接線塊（同一個 App Support 目錄）。
  // 觀察器：正常關閉（detached）清 heartbeat，被 jetsam 殺掉則留下證據。
  WidgetsBinding.instance.addObserver(const CrashGuardLifecycleObserver());

  // [小葵 2026-10-01 離合器] App 啟動掛 Scheduler——
  // 載入角色設定＋定時評估（閒置+有待辨識 → 自動切辨識模式）
  // [小葵 2026-10-31 Safe Mode 刀一] Safe Mode 下不自動掛——本地模型
  // 自動排程降為手動（使用者可從系統頁手動開），先活著再談修。
  // [小葵 2026-12-10 星系治理二期刀二] 跳過自啟必留痕（三路：
  // 黑盒子事件＋brain_meta safe_mode_skip＋做夢議程可查）。
  if (!CrashGuard.instance.safeMode) {
    LocalModelScheduler.instance.start();
  } else {
    debugPrint('[SafeMode] 🟡 跳過 LocalModelScheduler.start()——本地模型自動排程已暫停（手動模式）');
    unawaited(CrashGuard.instance.noteSafeModeSkip(
      service: '本地模型自動排程（LocalModelScheduler）',
      reason: '安全模式下不自動掛載，可從系統頁手動開啟',
    ));
  }
}

/// [無限插槽 C1 2026-10-06 移植] App 退出時解除全域熱鍵。
///
/// lifecycle == detached 在 macOS 視窗關閉／Cmd+Q 前不一定每次都觸發，
/// 但這是純 Flutter 層能做到的最後時機；hotkey 系統攔截在進程死亡時
/// 也會被 OS 回收，此處是「優雅解除」的保險。
class _HotKeyCleanupObserver extends WidgetsBindingObserver {
  _HotKeyCleanupObserver(this._hotKey);
  final HotKey _hotKey;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      HotKeyManager.instance.unregister(_hotKey);
    }
  }
}
