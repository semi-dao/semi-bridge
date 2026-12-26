// 探活前置（Probe-before-abort）——純函數抽屜
// [2026-12-26 斷線刀①] 借鑑 OpenCode 2.0 machine.rs:229-239：
// 斷線徵兆（resume / 網路切換 / 候選輪替前）先發「低價 HTTP probe」探 gateway，
// 探得通＝連線健康不殺；探不通才准砍流重連。直擊「行動網路 NAT 抖動常常
// 誤殺一條其實活著的連線→手動重連體驗差」。
//
// 設計鐵則：
//   - 純函數：無網路、無 Timer、無 UI——探測動作由 client 注入，結果餵進來。
//   - gateway 實況（desktop_bridge_local_gateway.dart:419-427）：非 WS 打
//     /bridge 回 426、其他路徑回 404——兩者都是「gateway 活著」，probe 必認得。
//     （與 phone-direct-connect skill 診斷鐵則一致：426/404＝活著，不是故障）
//   - probe 只回答「網路層路通不通」，不判認證——401/403 也算 alive（路是通
//     的，認證交給 hello 分支＋錯誤分類處理，不可因此砍線盲重連）。
//   - 探不準（未知例外）保守當 dead，交給重連去驗證——寧可多連一次，不可
//     把死線當活的放著。

import 'dart:async';
import 'dart:io';

/// gateway 存活判定。
enum ProbeLiveness { alive, dead }

/// 探失敗的類型（對位 OpenCode Offline{Refused|Silent}）。
enum ProbeFailureKind {
  /// 連線被拒／位址不可達（errno 51/61 等）——明確「那台機器不在」。
  refused,

  /// 連上或連不上都不回（逾時）——半開／NAT 黑洞。
  silent,

  /// 其他未知例外。
  unknown,
}

/// probe 判定的濃縮結果。
class ProbeFailure {
  const ProbeFailure({required this.liveness, required this.kind});

  final ProbeLiveness liveness;
  final ProbeFailureKind kind;
}

/// 一次 probe 的結果——`alive(status)` 或 `dead(kind)`。
class ProbeResult {
  const ProbeResult.alive(this.status)
      : liveness = ProbeLiveness.alive,
        kind = null;

  const ProbeResult.dead(this.kind)
      : liveness = ProbeLiveness.dead,
        status = null;

  final ProbeLiveness liveness;
  final int? status;
  final ProbeFailureKind? kind;

  bool get isAlive => liveness == ProbeLiveness.alive;
}

/// probe 之後對連線的處置。
enum ProbeDecision {
  /// 探得通——連線健康，不殺。
  keepConnection,

  /// 探不通——砍流重連。
  reconnect,
}

/// 依 HTTP status 判活。
///
/// 2xx/3xx/401/403/404/426 ＝ alive（gateway 有回應＝路通；404/426 是本
/// gateway 對非 WS 請求的標準回應，見檔頭）。5xx ＝ dead（gateway 掛了或
/// 反代後方死了）。其他 4xx 保守算 alive——有 HTTP 回應即網路層通。
ProbeLiveness classifyProbeHttpStatus(int status) {
  if (status >= 500) return ProbeLiveness.dead;
  return ProbeLiveness.alive;
}

/// 依 probe 拋出的例外判死因類型。
ProbeFailure classifyProbeFailure(Object error, {bool timedOut = false}) {
  if (timedOut || error is TimeoutException) {
    return const ProbeFailure(
        liveness: ProbeLiveness.dead, kind: ProbeFailureKind.silent);
  }
  if (error is SocketException) {
    final code = error.osError?.errorCode;
    // errno 51 ENETUNREACH / 61 ECONNREFUSED / 111（Linux）/ 113（EHOSTUNREACH）
    // ——「明確被拒／不可達」家族。
    const refusedCodes = {51, 61, 111, 113};
    if (code != null && refusedCodes.contains(code)) {
      return const ProbeFailure(
          liveness: ProbeLiveness.dead, kind: ProbeFailureKind.refused);
    }
    // errno 60 ETIMEDOUT 等——連不到但不明確拒絕＝silent。
    return const ProbeFailure(
        liveness: ProbeLiveness.dead, kind: ProbeFailureKind.silent);
  }
  if (error is HttpException) {
    return const ProbeFailure(
        liveness: ProbeLiveness.dead, kind: ProbeFailureKind.silent);
  }
  return const ProbeFailure(
      liveness: ProbeLiveness.dead, kind: ProbeFailureKind.unknown);
}

/// probe 結果 → 處置決策（純函數）。
ProbeDecision decideAfterProbe(ProbeResult result) {
  return result.isAlive ? ProbeDecision.keepConnection : ProbeDecision.reconnect;
}

/// 預設 probe 逾時（OpenCode 實測值 1.5s；行動網路留一點餘裕）。
const Duration kDefaultProbeTimeout = Duration(milliseconds: 1500);

/// 對 gateway 發一次低價 HTTP GET probe。
///
/// 打 `/bridge`（gateway 唯一路徑）——預期回 426；任何 HTTP 回應都算路通。
/// 不走 WS upgrade、不帶 token——probe 零認證零副作用，gateway 不會把它
/// 算進 clientCount（只有 upgrade 後才計）。
///
/// [timeout] 預設 [kDefaultProbeTimeout]。回傳 [ProbeResult]——永不拋例外。
Future<ProbeResult> probeGateway(
  String host,
  int port, {
  Duration timeout = kDefaultProbeTimeout,
  HttpClient? client,
}) async {
  final hostInUrl = host.contains(':') ? '[$host]' : host;
  final uri = Uri.parse('http://$hostInUrl:$port/bridge');
  final http = client ?? HttpClient();
  final ownClient = client == null;
  try {
    final req = await http.getUrl(uri).timeout(timeout, onTimeout: () {
      throw TimeoutException('probe 逾時（${timeout.inMilliseconds}ms）：$uri');
    });
    // 不跟隨 redirect——任何回應都算 gateway 活著，無需追到下一跳。
    req.followRedirects = false;
    final res = await req.close().timeout(timeout, onTimeout: () {
      throw TimeoutException('probe 逾時（${timeout.inMilliseconds}ms）：$uri');
    });
    // 把 body（通常空）讀完再關——避免連線掛在串流未消費狀態。
    await res.drain<void>().timeout(timeout, onTimeout: () {}).catchError((_) {});
    final status = res.statusCode;
    final liveness = classifyProbeHttpStatus(status);
    if (liveness == ProbeLiveness.alive) return ProbeResult.alive(status);
    return const ProbeResult.dead(ProbeFailureKind.refused);
  } on TimeoutException catch (_) {
    return const ProbeResult.dead(ProbeFailureKind.silent);
  } catch (e) {
    final f = classifyProbeFailure(e);
    return ProbeResult.dead(f.kind);
  } finally {
    if (ownClient) http.close(force: true);
  }
}
