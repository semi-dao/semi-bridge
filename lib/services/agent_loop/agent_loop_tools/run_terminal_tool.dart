// run_terminal_tool.dart
// [Phase 1 2026-07-17] 原生 Agent 自維修工具 #3：執行終端指令
//
// 讓 Agent 能在專案目錄下執行終端指令（dart analyze, flutter build, grep 等）。
// 安全限制：
// - 工作目錄固定為專案根目錄
// - 白名單指令：dart, flutter, grep, find, cat, ls, wc, git status, git diff
// - 超時 600 秒（v219 由 120 秒上調——flutter build 要 3-5 分鐘）
// - 回傳 stdout + stderr + exit code
//
// [TCC 兩刀 2026-12-27]（案卷：OPENCODE-UPGRADE/案卷-run_terminal-TCC隱私目錄卡死-v0.1）
// 病例：「用終端機列出 ~/Desktop 的檔案」→ loop_vitals stage=tool_start 後
// 靜默 3 分鐘 → 17:57:52 被 E6 看門狗中止輪 → 18:01:11 卻又落地「操作已取消」。
// 根因＝macOS TCC：~/Desktop、~/Documents、~/Downloads、~/Movies 是隱私保護
// 目錄，未簽名 debug build 透過 /bin/sh 子行程首次存取會被系統**扣住**等使用
// 者在彈窗點允許。兩刀：
// - 刀T1：執行前「隱私目錄探針＋白話提示」——探針 5 秒無回應／stderr 含
//   權限字樣 → 直接回 failure 教使用者去系統設定放行，不讓 600s/E6 兜底扛。
// - 刀T2：現役行程登記表＋killAllActiveProcesses()——abort 咽喉點
//   （ApiService.abortActiveTurn，E6 看門狗與停止鍵共用）連坐殺 shell 子行程，
//   迴圈被殺時 run_terminal 的 /bin/sh 不再吊著 3 分鐘後才落地。

import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:bridge_app/core/dev_paths.dart' show repoRoot;
import '../agent_tool.dart';

/// [公開版 2026-12-28] 工作目錄走 `resolveDevPath`（`<HOME>` 字面是脫敏佔位，
/// `Process.start(workingDirectory:)` 會丟 PathNotFoundException）。CI 用
/// `BRIDGE_APP_HOME` 覆寫；本機若不在預設路徑則退回 cwd。
String get _projectRoot =>
    Directory(repoRoot).existsSync() ? repoRoot : Directory.current.path;

/// 允許的指令前綴白名單
const _allowedCommands = [
  'dart',
  'flutter',
  'grep',
  'rg',
  'find',
  'cat',
  'ls',
  'wc',
  // [小葵 2026-11-03 待決策卡閉環] 補 timeout——病例：agent 查 DB 用
  // `timeout 10 sqlite3 …` 被開頭白名單連坐擋下 5 次（它其實只是想
  // 限時防呆）。timeout 本身無害，包的指令仍要過白名單的「下一關」。
  'timeout',
  'git status',
  'git diff',
  'git log',
  'git stash',
  // [小葵 2026-09-16 Blue 令] 自修審計發現：白名單沒有 commit——
  // agent 被要求「修完 git commit」但工具不允許，機制性不可能完成。
  // 補齊版本控制鏈（add/commit/show/branch）。不給 push——遠端發佈留給人類。
  'git add',
  'git commit',
  'git show',
  'git branch',
  'head',
  'tail',
];

// ═══════════════════════════════════════════════════════════════
// [刀T1 2026-12-27] TCC 隱私目錄探針——純判定層（可單元測試，不碰 shell）
// ═══════════════════════════════════════════════════════════════

/// macOS TCC 隱私保護目錄名（$HOME 下四個「檔案與資料夾」保護項）。
/// 順序＝系統設定彈窗的常見順序，無語意。
const kTccPrivacyDirs = <String>['Desktop', 'Documents', 'Downloads', 'Movies'];

/// [刀T1b 2026-12-27] 「可卸除式卷宗」類別——`/Volumes/<掛載名>` 一律視為 TCC
/// 保護（病例：bridge_app 取用 DATA 碟時彈「想要取用可卸除式卷宗上的檔案」，
/// T1 四目錄探針沒涵蓋→工具無聲卡 600 秒）。命中回傳 '/Volumes' 標籤。
const kTccRemovableVolumesPrefix = '/Volumes/';

/// 白話提示——教使用者去哪裡放行，而不是被無聲卡住。
/// （測試鎖住「系統設定」「隱私」兩個關鍵字，改文案要同步改測試。）
const kTccPrivacyHint =
    '這個資料夾 macOS 需要你先放行：系統設定 → 隱私與安全性 → 檔案與資料夾'
    '（或桌面與檔案夾）→ 允許 bridge_app，然後再叫我一次。';

/// 判斷 command 字串是否引用到 TCC 隱私目錄；命中回傳目錄名（Desktop/
/// Documents/Downloads/Movies），未命中回傳 null。
///
/// 純字串判定，不碰檔案系統（測試環境無 TCC 也能測）。涵蓋寫法變體：
/// - `~/Desktop`、`~/Documents/`
/// - `$HOME/Desktop`、`${HOME}/Downloads`
/// - 絕對路徑 `/Users/<任何使用者名>/Movies`
/// - 裸相對路徑 `ls Desktop`（工作目錄在 $HOME 下的情況；以路徑段邊界判斷）
///
/// 邊界規則：目錄名必須是路徑段（前後是路徑分隔或字串邊界），所以
/// `DesktopBridge` 或 `myDocuments.md` 不算——避免誤判讓無關指令白跑探針。
///
/// 實作：先把 command 以 shell 分隔字元切成 token，再逐 token 判斷路徑段。
/// 命中條件＝token 的**第一個路徑段**（去掉 `~/`、`$HOME/`、`${HOME}/`、
/// `/Users/<name>/` 前綴後）恰等於某個隱私目錄名——所以 `~/Desktop/x.txt` 命中、
/// `DesktopBridge/x`（名稱非精確）不命中、`myDocuments.md` 不命中。
String? detectPrivacyDirReference(String command) {
  if (command.isEmpty) return null;
  // [刀T1b 2026-12-27] 可卸除式卷宗：任何引用 /Volumes/ 的指令都先跑探針
  if (command.contains('/Volumes/')) return '/Volumes';
  final tokens = command.split(RegExp(r'[\s"\x27|;`()]+'));
  for (final raw in tokens) {
    var tok = raw.trim();
    if (tok.isEmpty) continue;
    // 剝前綴：~ 、$HOME、${HOME}、/Users/<name>
    tok = tok.replaceFirst(RegExp(r'^(?:~|\$HOME|\$\{HOME\}|/Users/[^/]+)(?:/|$)'), '');
    // 剝 ./ 前綴（相對路徑寫法）
    tok = tok.replaceFirst(RegExp(r'^\./'), '');
    if (tok.isEmpty) continue;
    final firstSeg = tok.split('/').first;
    if (kTccPrivacyDirs.contains(firstSeg)) return firstSeg;
  }
  return null;
}

/// 探針執行結果（ runner 回傳 (exitCode, stderr)）。
typedef PrivacyProbeRunner = Future<(int, String)> Function(String dir);

/// 預設探針 runner：`ls -d <目錄>` 以 /bin/sh 試跑，5 秒 timeout。
/// 回傳 (exitCode, stderr)；timeout 回 (-1, '')；行程層例外回 (-2, 訊息)。
Future<(int, String)> _defaultPrivacyProbeRunner(String dir) async {
  Process? p;
  try {
    // [刀T1b] 可卸除式卷宗類別探針：試列 /Volumes（掛載目錄本身）；
    // 被扣住＝任何 /Volumes/<卷> 存取都會卡，統一提示。
    final target = dir == '/Volumes' ? '/Volumes' : '~/$dir';
    p = await Process.start('/bin/sh', ['-c', 'ls -d $target']);
    final errBuf = StringBuffer();
    final outSub = p.stdout.listen((_) {}); // stdout 不重要，排空防阻塞
    final errSub = p.stderr.transform(const SystemEncoding().decoder).listen(errBuf.write);
    final code = await p.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        p?.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    await outSub.cancel();
    await errSub.cancel();
    return (code, errBuf.toString());
  } catch (e) {
    try {
      p?.kill(ProcessSignal.sigkill);
    } catch (_) {}
    return (-2, '$e');
  }
}

/// 探針判定：探針結果是否代表「TCC 正在扣住」。
///
/// 命中條件（任一）：
/// - exitCode == -1（5 秒無回應——TCC 彈窗扣住子行程的典型表現）
/// - exitCode == -2（行程層例外，保守當作需要放行）
/// - stderr 含 macOS 拒絕存取字樣（Operation not permitted / not authorized /
///   permission denied）——使用者曾按「不允許」時的表現
bool isPrivacyProbeBlocked((int, String) probe) {
  final (code, stderr) = probe;
  if (code == -1 || code == -2) return true;
  final s = stderr.toLowerCase();
  return s.contains('operation not permitted') ||
      s.contains('not authorized') ||
      s.contains('permission denied');
}

/// 探針本體：對指定隱私目錄跑 runner，回傳是否被 TCC 扣住。
/// [runner] 可注入（測試用假 runner，不依賴 TCC 環境）。
Future<bool> probePrivacyDir(String dir, {PrivacyProbeRunner? runner}) async {
  final r = runner ?? _defaultPrivacyProbeRunner;
  try {
    return isPrivacyProbeBlocked(await r(dir));
  } catch (_) {
    return true; // 探針自己爆了也當作需要放行——寧可多提示，不可無聲卡住
  }
}

class RunTerminalTool extends AgentTool {
  @override
  String get name => 'run_terminal';

  @override
  String get description =>
      '在專案目錄下執行終端指令。用於 dart analyze（語法檢查）、flutter build（編譯）、'
      'grep/find（搜尋程式碼）、git status/diff（版本控制）。'
      '安全限制：只允許白名單指令（dart, flutter, grep, find, git status/diff/log, cat, ls, wc）。'
      '超時 600 秒。回傳 stdout + stderr + exit code。';

  @override
  List<AgentToolParamSpec> get paramSpecs => const [
        AgentToolParamSpec(
          name: 'command',
          description: '要執行的完整指令，例如 "dart analyze lib/screens/desktop_welcome_screen.dart"',
          required: true,
        ),
      ];

  // ═══════════════════════════════════════════════════════════
  // [刀T2 2026-12-27] 現役行程登記表——abort 連坐殺
  // ═══════════════════════════════════════════════════════════
  //
  // 病例：E6 看門狗 17:57:52 殺了迴圈，但 run_terminal 起的 /bin/sh 子行程
  // 沒人殺——弔在 await exitCode 上，3 分鐘後才落地「操作已取消」。
  // agent_loop 的 abort 鏈只翻 isCancelled 旗標（輪邊界檢查），工具內部
  // 的 Process 不在任何人的視野裡。這裡登記，abort 咽喉點連坐殺。
  //
  // key＝Process.pid（int，同行程唯一）；static＝所有 RunTerminalTool 實例共用
  // （registry 可能多實例，登記表要跨實例）。
  static final Map<int, Process> _activeProcesses = <int, Process>{};

  /// 現役行程數（測試/診斷用）。
  static int get activeProcessCount => _activeProcesses.length;

  /// 測試用探針 runner 覆寫——非 null 時 execute 的 TCC 探針走這裡（不碰真
  /// shell、不依賴機器 TCC 授權狀態）。生產路徑恆為 null＝預設真探針。
  @visibleForTesting
  static PrivacyProbeRunner? probeRunnerOverride;

  /// 殺掉全部現役 run_terminal 子行程（sigkill），回傳殺了幾支。不拋錯。
  ///
  /// 呼叫點＝ApiService.abortActiveTurn()（E6 看門狗咬合與停止鍵的共用
  /// 咽喉）——迴圈被殺時 shell 子行程同殺，不再吊著。被殺的行程 exitCode
  /// 會以非 0 落地、execute 走既有的「exit code 非 0」路徑收尾，登記表
  /// 在 finally 自然除名。
  static int killAllActiveProcesses() {
    final victims = List<Process>.of(_activeProcesses.values);
    int killed = 0;
    for (final p in victims) {
      try {
        // sigkill：TCC 扣住的行程不吃 sigterm，直接斬。
        if (p.kill(ProcessSignal.sigkill)) killed++;
      } catch (_) {
        // 行程已死／權限不足——略過，不拋錯（abort 鏈不得因殺行程失敗而中斷）
      }
    }
    _activeProcesses.clear();
    if (killed > 0) {
      stderr.writeln('[run_terminal] [刀T2] abort 連坐殺 $killed 支 shell 子行程');
    }
    return killed;
  }

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    try {
      final command = args['command']?.toString() ?? '';
      if (command.isEmpty) {
        return AgentToolResult.failure('command 參數為空');
      }

      // 驗證指令在白名單內
      // [小葵 2026-11-03 晚場補洞] timeout 前綴剝殼檢查——病例：小橋現場
      // 發現 `timeout 10 sqlite3 …` 開頭是 timeout → 過白名單 → 任何指令
      // 包一層 timeout 就能繞。修法：timeout 只是計時器外殼，剝掉外殼
      // 與時長參數後，內層指令必須自己過白名單。
      var checkCmd = command.trim();
      final timeoutShell = RegExp(r'^timeout\s+([0-9]+(\.[0-9]+)?[smh]?)?\s+');
      while (timeoutShell.hasMatch(checkCmd)) {
        checkCmd = checkCmd.replaceFirst(timeoutShell, '');
      }
      final isAllowed = _allowedCommands.any((c) => checkCmd.startsWith(c));
      if (!isAllowed) {
        // [小葵 2026-11-03 待決策卡閉環] 教材式錯誤——工具報錯要當教材
        // 不只擋（compass_propose 案驗證有效）：告訴 agent 能用什麼代替。
        final first = command.trim().split(RegExp(r'\s+')).first;
        String hint = '';
        if (first == 'sqlite3') {
          hint = '\n提示：sqlite3 不開放（直開 DB 有寫入風險）。'
              '替代路線：grep -o 檔案抓欄位值、find 找檔案、head/tail 看內容'
              '（2026-11-03 病例實證這條路查得到資料）。';
        } else if (first == 'python3' || first == 'python') {
          hint = '\n提示：python 不在白名單。資料查證走 grep/find/head/tail，'
              '程式修改走 patch_source_file。';
        } else if (first == 'rm' || first == 'mv' || first == 'cp') {
          hint = '\n提示：檔案系統寫操作不開放。程式修改走 patch_source_file。';
        }
        return AgentToolResult.failure(
          '指令不在白名單內（$first）。允許的指令：'
          '${_allowedCommands.join(", ")}.$hint',
        );
      }

      // ═══════════════════════════════════════════════════════
      // [刀T1 2026-12-27] 隱私目錄探針——執行前先試，不讓 TCC 彈窗無聲卡住
      // ═══════════════════════════════════════════════════════
      // 只在 command 引用到 TCC 隱私目錄時才跑探針（一般指令零開銷）。
      // 探針 5 秒 timeout：正常放行時 ls -d 毫秒級回來；被扣住時 5 秒兜底。
      final privacyDir = detectPrivacyDirReference(command);
      if (privacyDir != null) {
        final blocked =
            await probePrivacyDir(privacyDir, runner: probeRunnerOverride);
        if (blocked) {
          return AgentToolResult.failure(
            privacyDir == '/Volumes'
                ? '指令要存取外接磁碟（可卸除式卷宗），但 macOS 目前不讓 bridge_app 讀取'
                      '（系統可能正跳出詢問視窗、或你之前按了不允許）。'
                      '這類視窗只能由你本人手動點「允許」（系統防護，自動點擊無效）。'
                : '指令要存取隱私資料夾「$privacyDir」，但 macOS 目前不讓 bridge_app 讀取'
                      '（系統可能正跳出詢問視窗、或你之前按了不允許）。'
            '我沒有執行這條指令，避免卡住。'
            '$kTccPrivacyHint'
            '（原始指令：$command）',
            toolName: name,
          );
        }
      }

      // 執行指令
      final result = await Process.start(
        '/bin/sh',
        ['-c', command],
        workingDirectory: _projectRoot,
      );
      // [刀T2] 登記現役行程——abort 咽喉點連坐殺用。
      _activeProcesses[result.pid] = result;

      try {
      final stdoutBuffer = StringBuffer();
      final stderrBuffer = StringBuffer();

      final stdoutSub = result.stdout.transform(const SystemEncoding().decoder).listen(stdoutBuffer.write);
      final stderrSub = result.stderr.transform(const SystemEncoding().decoder).listen(stderrBuffer.write);

      // [v219 Blue 抓包] 超時 120→600 秒——flutter build 要 3-5 分鐘，
      // 120 秒砍進程=Agent 跑長任務（build/測試）必被中斷，
      // 對外表現就是「跑到一半停了」。
      final exitCode = await result.exitCode.timeout(
        const Duration(seconds: 600),
        onTimeout: () {
          result.kill(ProcessSignal.sigkill);
          return -1;
        },
      );

      await stdoutSub.cancel();
      await stderrSub.cancel();

      final stdout = stdoutBuffer.toString();
      final stderr = stderrBuffer.toString();

      // 組裝結果
      final buffer = StringBuffer();
      buffer.writeln('指令：$command');
      buffer.writeln('工作目錄：$_projectRoot');
      buffer.writeln('Exit code: $exitCode');
      if (stdout.isNotEmpty) {
        buffer.writeln('--- stdout ---');
        // 截斷過長輸出（50KB 上限）
        if (stdout.length > 50000) {
          buffer.writeln(stdout.substring(0, 50000));
          buffer.writeln('...（輸出被截斷，共 ${stdout.length} 字元）');
        } else {
          buffer.writeln(stdout);
        }
      }
      if (stderr.isNotEmpty) {
        buffer.writeln('--- stderr ---');
        if (stderr.length > 20000) {
          buffer.writeln(stderr.substring(0, 20000));
          buffer.writeln('...（輸出被截斷）');
        } else {
          buffer.writeln(stderr);
        }
      }

      if (exitCode == 0) {
        return AgentToolResult.success(buffer.toString());
      } else if (exitCode == -1) {
        // [刀T1 2026-12-27] 舊字串寫「120 秒」是錯的（實際 600 秒）；改正
        // 並補 TCC 提示——600 秒到期多半不是指令慢，是 macOS 正在等人按允許。
        return AgentToolResult.failure(
          '指令超時（600 秒）。$buffer'
          '\n提示：若這條指令要存取隱私資料夾（桌面/文件/下載/影片），'
          '可能是 macOS 正在等你按允許——$kTccPrivacyHint',
        );
      } else {
        // [刀T1 2026-12-27] 非 0 exit 且 stderr 含 TCC 拒絕字樣——補白話提示
        // （使用者按了「不允許」時 ls 會以非 0 回、stderr 帶 Operation not permitted）。
        final tccDenied = stderr.toLowerCase().contains('operation not permitted') &&
            detectPrivacyDirReference(command) != null;
        return AgentToolResult.success(
          '$buffer\n注意：exit code 非 0，可能有錯誤。請檢查上方輸出。'
          '${tccDenied ? '\n$kTccPrivacyHint' : ''}',
        );
      }
      } finally {
        // [刀T2] 無論正常結束/超時/例外都除名——登記表不殘留死行程。
        _activeProcesses.remove(result.pid);
      }
    } catch (e) {
      return AgentToolResult.failure('執行指令失敗：$e');
    }
  }
}
