// gateway_contract_guard_test.dart
// [契約守衛哨兵 2026-12-24] Gateway 協議五處同步契約鎖——借鑑 OpenCode 2.0
// 的 CI diff 哨精神：每個 message type 的「五處同步」全部用 regex 直讀原始碼
// 交叉斷言，漏一處必紅並白話指出該去補哪個檔。
//
// 病例史（本測試存在的理由）：
// - 11-15 conversationList/History/Delete 分派漏 `return` → 掉進
//   protocol.handleRequest fallback 被退件（Blue 報案「Gateway 錯誤」）。
// - 11-21 conversationDelete 漏掛手機 _onMessage 同步回應白名單 →
//   completer 永不完成 → 10s timeout → UI 誤報「刪除失敗」（實際已刪）。
// 純 source 一致性測試（比照 bridge_mcp_server_test.dart 風格）：
// 不起 server、不動活體 App、零 plugin、零網路。
//
// ⚠️ 本檔只做斷言，不改任何 lib/ 生產程式碼。紅燈＝協議缺口＝未來工單。

@TestOn('mac-os')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 協定檔清單（相對 repo root，File 讀檔走 CWD=repo root）。
const protocolPath =
    'lib/services/desktop_bridge_gateway_protocol.dart';
const gatewayPath = 'lib/services/desktop_bridge_local_gateway.dart';
const clientPath = 'lib/services/mobile_bridge_client.dart';
/// push 型可能改由周邊檔案直接 `DesktopBridgeGatewayPush(type: ...)` 廣播
/// （非 gateway pushXxx 方法），掃描面必須含這些直發點：
/// - bridge_desktop_screen.dart：vaultChanged 廣播（AssetIndexService 訂閱）
/// - bridge_mcp_server.dart：retinaRequest 下單（app_look 手機拍視網膜）
const directPushEmitterPaths = [
  'lib/screens/bridge_desktop_screen.dart',
  'lib/services/bridge_mcp_server.dart',
];

/// 非協議請求型別（豁免 B1 gateway-if 鏈斷言，改走 meta 豁免清單）：
/// - error：協定內部錯誤訊息載體，不是手機發起的 request
/// - runtimeSnapshot / capabilityList：Sprint 14 基礎同步請求，由 protocol
///   switch 直接應答（見 protocol handleRequest 前三个 arm：hello 之外的
///   runtimeSnapshot/capabilityList 沒有 gateway if-分支，屬設計常態非缺口）。
///   hello 雖同族但另有 _handleHelloToken if-分支（token 擴充），不須豁免。
const metaTypes = {'error', 'runtimeSnapshot', 'capabilityList'};

/// 手機「發送管道」的三種合法形態（regex 面）：
/// ① `send<Type>(` 方法；② `_requestVaultResponse(DesktopBridgeGatewayMessageType.<type>`
/// 或直接 `DesktopBridgeGatewayRequest(type: ...<type>)` 內聯發送；
/// ③ 經私有 helper 以位置參數傳型別（如 `sendVaultTags() => _sendX(`
///    DesktopBridgeGatewayMessageType.vaultTags) 同行帶逗點）。
String sendPipePattern(String t) =>
    '\\bsend${RegExp.escape(t)}\\b|'
    r'DesktopBridgeGatewayMessageType\.' '${RegExp.escape(t)}\\b\\s*[,)]';

/// 特殊通道 request 型別白名單（走非 _pendingVault 機制，豁免「同步回應
/// 必掛 _onMessage 白名單」斷言；判定依據：各檔註解＋11-15/11-21 案卷）：
/// - hello：握手專用，走 _helloCompleter 分支（_onMessage 有独立處理）
/// - runtimeSnapshot：快照落地分支（非 completer 機制）
/// - capabilityList：由 protocol 直接應答，手機無 send 方法（無發送管道
///   ＝不會 timeout，但列觀察：若未來加發送方法必掛白名單，見 C3）
/// - taskRun/taskCancel：fire-and-forget，結果經 taskProgress/taskComplete
///   push 回報，_onMessage 有 debugPrint 分支，不等同步 completer
/// - confirmationRespond：喚醒暫停任務（completer 在桌面端），手機不等回應
/// - retinaResponse：手機應答桌面的 retinaRequest（上行回應本身，桌面收後
///   存檔，無同步回應期待）
final sessionChannelTypes = {
  'hello',
  'runtimeSnapshot',
  'capabilityList',
  'taskRun',
  'taskCancel',
  'confirmationRespond',
  'retinaResponse',
};

/// 分類規則（寫死成註解，這是判定依據）：
/// - pushOnly：enum 成員在 protocol handleRequest 的
///   「Push-only message type cannot be sent from mobile.」拒絕分支中被列舉。
///   ＝確定性推導，精確無猜測。
/// - request：其餘（扣除 nonRequestTypes）＝手機→桌面同步 request。
///   現行枚舉驗證結果：push-only = taskProgress / taskComplete /
///   taskAwaitingConfirmation / vaultChanged / squadChanged /
///   conversationChanged / retinaRequest，與各檔註解宣稱完全一致。
void main() {
  String read(String p) {
    final f = File(p);
    if (!f.existsSync()) {
      fail('協定檔缺失：$p（路徑漂移？本測試需從 repo root 執行）');
    }
    return f.readAsStringSync();
  }

  final protocolSrc = read(protocolPath);
  final gatewaySrc = read(gatewayPath);
  final clientSrc = read(clientPath);
  final directPushSrc =
      directPushEmitterPaths.map(read).join('\n// ── next direct push emitter ──\n');

  // ── A. 枚舉全列舉 ─────────────────────────────────────────
  // 只抓 enum 宣告區（enum 開頭到第一個 `}`），避免抓到檔案其他部分的
  // `xxx,` 行。抓到後剔除註解行残留。
  final enumBlock = RegExp(
    r'enum DesktopBridgeGatewayMessageType\s*\{([\s\S]*?)\n\}',
  ).firstMatch(protocolSrc);
  if (enumBlock == null) {
    fail('枚舉解析失敗：$protocolPath 找不到 DesktopBridgeGatewayMessageType（原始碼漂移）');
  }
  final allTypes = enumBlock
      .group(1)!
      .split('\n')
      .map((line) => line.trim())
      .where((line) => !line.startsWith('///') && !line.startsWith('//'))
      .map((line) => RegExp(r'^(\w+)\s*,').firstMatch(line)?.group(1))
      .whereType<String>()
      .toSet();

  // protocol handleRequest 的 switch body（兜底分派面）。
  final swMatch = RegExp(
    r'return switch \(request\.type\) \{([\s\S]*?)\n    \};',
  ).firstMatch(protocolSrc);
  if (swMatch == null) {
    fail('protocol handleRequest 的 switch body 解析失敗（原始碼漂移：'
        '找不到 `return switch (request.type) {` 區塊）');
  }
  final switchBody = swMatch.group(1)!;

  // push-only 集合：含「Push-only message type cannot be sent from mobile.」
  // 的那一個 arm 所列舉的 type。
  // 判定依據（寫死成程式，不靠人工歸納）：protocol switch 每個 arm 的 pattern
  // 列舉以逗點 `,` 收束（下一個 `Type.` 引用必是新 arm 開頭）；arm 內的
  // `||` 續行不帶逗點。故：以「逗點」為 arm 邊界切段，找含 push-only 拒收
  // 字串的段，段內全部枚舉引用＝push-only 集合。
  final pushArmFaces = <String>[]; // 每個 push-only 段的列舉面（供 B3 比對）
  final pushOnly = <String>{};
  {
    final segments = switchBody
        .split(RegExp(r",(?=\s*(?://[^\n]*\n[ \t]*)?DesktopBridgeGatewayMessageType\.)"))
        .where((s) => s.trim().isNotEmpty)
        .toList();
    for (final seg in segments) {
      if (!seg.contains('Push-only message type cannot be sent')) continue;
      pushArmFaces.add(seg);
      for (final t in RegExp(r'DesktopBridgeGatewayMessageType\.(\w+)'
              r'|\|\|\s*DesktopBridgeGatewayMessageType\.(\w+)')
          .allMatches(seg)) {
        pushOnly.add((t.group(1) ?? t.group(2))!);
      }
    }
  }
  if (pushOnly.isEmpty) {
    fail('protocol push-only 拒絕分支缺失或解析為空（原始碼漂移：switch body '
        "找不到含 'Push-only message type cannot be sent from mobile.' 的 arm）");
  }

  // request 集合＝全部 − push-only − meta（error）。
  // retinaRequest 屬 push-only（protocol 拒絕分支有列舉），自動歸 push。
  final requestTypes = allTypes.difference(pushOnly).difference(metaTypes);

  // gateway 分派段：_responseFor 內、`return protocol.handleRequest(` 兜底
  // 之前的區塊（if 鏈全部住在這裡；兜底之後的 code 是其他 handler，不屬分派面）。
  final dispatchEnd = gatewaySrc.indexOf('return protocol.handleRequest(');
  if (dispatchEnd < 0) {
    fail('gateway 兜底委派缺失（$gatewayPath 找不到 '
        '`return protocol.handleRequest(`——兜底語義已改？本守衛需同步升級）。');
  }
  final dispatchSrc = gatewaySrc.substring(0, dispatchEnd);

  // 分段：手機 _onMessage（同步白名單＋push 分發都住在這裡）。
  final onMessageMatch =
      RegExp(r'Future<void> _onMessage\([\s\S]*').firstMatch(clientSrc);
  if (onMessageMatch == null) {
    fail('手機端 _onMessage 缺失（$clientPath 找不到 `Future<void> _onMessage`）');
  }
  final onMessageSrc = onMessageMatch.group(0)!;


  group('gateway 契約守衛（A 枚舉面）', () {
    test('A1 枚舉非空且可解析', () {
      expect(allTypes.length, greaterThan(10),
          reason: '枚舉成員數異常（解析可能跑偏），實際抓到 $allTypes');
      expect(pushOnly, isNotEmpty, reason: 'push-only 分支解析為空＝協定檔漂移');
      expect(requestTypes, isNotEmpty, reason: 'request 型別解析為空＝協定檔漂移');
      // 雙向守門：push-only 必須是枚舉子集（防註解區誤抓）。
      expect(pushOnly.difference(allTypes), isEmpty,
          reason: 'push-only 分支列舉了不在枚舉裡的 type：'
              '${pushOnly.difference(allTypes)}（協定檔内部矛盾）');
    });
  });

  group('gateway 契約守衛（B1 request 型：桌面端）', () {
    for (final t in requestTypes) {
      test('B1[$t] gateway 分派分支存在且帶 return', () {
        final branch = RegExp(
          r'if\s*\(\s*request\.type\s*==\s*DesktopBridgeGatewayMessageType\.'
          '${RegExp.escape(t)}\\s*\\)\\s*\\{',
        ).firstMatch(dispatchSrc);
        expect(branch, isNotNull,
            reason: '$t 是 request 型，但 $gatewayPath 的 _responseFor 分派段'
                '（protocol.handleRequest 兜底之前）沒有 '
                '「if (request.type == DesktopBridgeGatewayMessageType.$t)」分支。'
                '→ 去 $gatewayPath 補 branch ＋ return _handle$t(...)（handler 命名慣例）。');
        // 分支 body 內必須有 return（11-15 教訓：漏 return 掉進 protocol
        // fallback 退件——對話列表现場事故）。回呼型 handler 可先呼叫後
        // return，故只要求 body 內含 return 關鍵字，不限行首。
        final body = _extractBracedBlock(dispatchSrc, branch!.end - 1);
        expect(RegExp(r'\breturn\b').hasMatch(body), isTrue,
            reason: '$t 的分派分支存在但 body 內沒有 return——11-15 同款指紋：'
                '呼叫 handler 後掉進 protocol.handleRequest fallback 被退件。'
                '→ 去 $gatewayPath 該分支補 `return`。');
      });
    }
  });

  group('gateway 契約守衛（B2 request 型：手機發送面＋同步回應白名單）', () {
    for (final t in requestTypes) {
      test('B2[$t] 手機有發送管道', () {
        final hasPipe = RegExp(sendPipePattern(t)).hasMatch(clientSrc);
        expect(hasPipe, isTrue,
            reason: '$t 是 request 型，但 $clientPath 找不到發送管道'
                '（無 send$t 方法、無 type: DesktopBridgeGatewayMessageType.$t '
                '內聯發送）。若此型別規劃中尚未接線，請明列豁免清單並註明理由。'
                '→ 去 $clientPath 加 send$t(...)（慣例經 '
                '_requestVaultResponse(DesktopBridgeGatewayMessageType.$t, payload)）。');
      });
      test('B2[$t] 同步回應處理面已掛', () {
        // 合法路徑：① _pendingVault 同步回應白名單（type == '$t'）
        // ② 特殊通道 sessionChannelTypes（hello/taskRun/confirmationRespond…，
        //    走非 completer 機制，白名單註解有案可查）。
        final whitelisted = RegExp("type\\s*==\\s*'$t'").hasMatch(onMessageSrc);
        final exempt = sessionChannelTypes.contains(t);
        expect(whitelisted || exempt, isTrue,
            reason: '$t 的同步回應沒掛進 $clientPath 的 _onMessage 同步回應白名單'
                '（`else if (type == \'$t\' || ...)` 那串）→ completer 永不完成 '
                '= 10s timeout = 假失敗（11-21 conversationDelete 案同款指紋）。'
                '→ 去 $clientPath _onMessage 白名單補 type == \'$t\'；'
                '若走特殊通道（非 completer），請列進 sessionChannelTypes 並寫明理由。');
      });
    }
  });

  group('gateway 契約守衛（B3 push 型）', () {
    for (final t in pushOnly) {
      test('B3[$t] protocol push-only 拒絕分支有列舉', () {
        // 分類即來源於此分支（見檔頭判定依據註解）；此斷言防未來把該 arm
        // 的 case 行拆走造成分類靜默漂移。
        final listed = RegExp(
                r'DesktopBridgeGatewayMessageType\.' '${RegExp.escape(t)}\\b')
            .hasMatch(pushArmFaces.join('\n'));
        expect(listed, isTrue,
            reason: '$t 被歸為 push-only，但 protocol switch 的 push-only '
                'arm 沒列舉它（分類來源失效）。→ 對照 $protocolPath handleRequest。');
      });
      test('B3[$t] 手機誤發時有安全网（protocol push-only 拒收）', () {
        // push 型若被手機誤發：桌面端 protocol 必回 error（拒收分支）。
        final refusedByProtocol = RegExp(
                r'DesktopBridgeGatewayMessageType\.' '${RegExp.escape(t)}\\b')
            .hasMatch(pushArmFaces.join('\n'));
        expect(refusedByProtocol, isTrue,
            reason: '$t 是 push-only，但手機誤發時 $protocolPath 不會拒收'
                '（會誤進 request 處理路徑）。→ 去 protocol 補 push-only 列舉。');
      });
      test('B3[$t] 桌面有 push 發射點', () {
        // 桌面發射 = gateway 檔或業務檔（bridge_desktop_screen /
        // bridge_mcp_server）直接 DesktopBridgeGatewayPush(type: ...$t)。
        final hasEmitter = RegExp(
                'DesktopBridgeGatewayPush\\(\\s*type:\\s*'
                r'DesktopBridgeGatewayMessageType\.' '${RegExp.escape(t)}\\b')
            .hasMatch('$gatewaySrc\n$directPushSrc');
        expect(hasEmitter, isTrue,
            reason: '$t 宣告為 push-only，但桌面端找不到 '
                'DesktopBridgeGatewayPush(type: DesktopBridgeGatewayMessageType.$t) '
                '發射點。→ 去 $gatewayPath 加 push$t(...)，或在業務檔直發。');
      });
      test('B3[$t] 手機 push 分發段已分派', () {
        // 兩條合法路：① _onMessage 型別 == '$t'（push 分發段或特例分支，
        // 如 vaultChanged bump version／retinaRequest 拍視網膜）
        // ② 經 pushStream 廣播段（taskProgress/squadChanged/conversationChanged 走法）。
        final literal = RegExp("type\\s*==\\s*'$t'").hasMatch(onMessageSrc);
        final pushDispatchStart =
            onMessageSrc.indexOf('push 訊息'); // push 分發段標題註解
        final viaPushStream =
            pushDispatchStart >= 0 &&
            RegExp(
                    r'DesktopBridgeGatewayMessageType\.values\.firstWhere|_pushController\.add')
                .hasMatch(onMessageSrc.substring(pushDispatchStart)) &&
            RegExp("type\\s*==\\s*'$t'")
                .hasMatch(onMessageSrc.substring(pushDispatchStart));
        expect(literal || viaPushStream, isTrue,
            reason: '$t 是 push 型，但手機 _onMessage 沒有分派它（字面與 '
                'push 分發段兩條路都找不到）→ 桌面推了手機裝沒看到。'
                '→ 去 $clientPath _onMessage push 分發段補 type == \'$t\'。');
      });
      test('B3[$t] 手機不會誤發 push 型（方向指紋）', () {
        // 手機不該有 send$t 方法（push 是桌面→手機單向）。
        expect(RegExp('\\bsend${RegExp.escape(t)}\\b').hasMatch(clientSrc), isFalse,
            reason: '$t 是 push-only（桌面→手機），手機端卻出現 send$t ——'
                '方向寫反，且極可能同步回應白名單也沒有＝11-21 假失敗風險。');
      });
    }
  });

  group('gateway 契約守衛（C 殭屍偵測：11-21 同款指紋）', () {
    test('C1 白名單 type 字面全部是合法枚舉成員', () {
      final literals = RegExp(r"type\s*==\s*'(\w+)'")
          .allMatches(onMessageSrc)
          .map((m) => m.group(1)!)
          .toSet();
      final ghosts = literals.difference(allTypes);
      expect(ghosts, isEmpty,
          reason: '_onMessage 裡比對了不在枚舉裡的 type 字面：$ghosts ——'
              'typo 或已刪型別殘留（永假分支）。→ 對照 $protocolPath 枚舉修正。');
    });

    test('C2 request 型殭屍總帳（發送有、白名單無＝必紅）', () {
      // 總帳式掃描（與 B2 逐型別互為紅隊）：凡 _requestVaultResponse( 呼叫點
      // 傳入的型別（completer 機制發送面），都必掛同步回應白名單。
      final rvCallTypes = RegExp(
        r'_requestVaultResponse\(\s*\n?\s*DesktopBridgeGatewayMessageType\.(\w+)',
      ).allMatches(clientSrc).map((m) => m.group(1)!).toSet();
      final whitelisted = RegExp(r"type\s*==\s*'(\w+)'")
          .allMatches(onMessageSrc)
          .map((m) => m.group(1)!)
          .toSet();
      final zombies = rvCallTypes.difference(whitelisted);
      expect(zombies, isEmpty,
          reason: '⚠️ 假失敗風險（11-21 conversationDelete 同款指紋）：'
              '$zombies 經 _requestVaultResponse 發送（completer 已掛帳）但 '
              '_onMessage 同步回應白名單沒掛 → completer 永不完成 = 10s '
              'timeout = UI 假失敗。→ 去 $clientPath _onMessage 白名單補掛。');
    });

    test('C3 特殊通道型別若新增發送管道，必同步入白名單或留在豁免清單', () {
      // sessionChannelTypes 中的型別若出現 send<T> 方法（代表改走 completer
      // 語意的同步請求），白名單斷言必須生效——防「豁免清單變永久免死金牌」。
      final offenders = <String>[];
      for (final t in sessionChannelTypes) {
        final hasSendMethod = RegExp('\\bsend$t\\b').hasMatch(clientSrc);
        final whitelisted = RegExp("type\\s*==\\s*'$t'").hasMatch(onMessageSrc);
        if (hasSendMethod && !whitelisted) offenders.add(t);
      }
      expect(offenders, isEmpty,
          reason: '豁免清單型別出現了 send<T> 發送方法但白名單沒掛：$offenders '
              '——特殊通道已升級為同步請求，豁免失效。'
              '→ 去 $clientPath _onMessage 白名單補掛，或從 sessionChannelTypes 移除並如實報缺口。');
    });
  });

  group('gateway 契約守衛（E 覆蓋率總表）', () {
    test('E1 各 type × 五處 覆蓋矩陣輸出至 stdout', () {
      // 五處：1=enum(protocol) 2=gateway分派+return 3=protocol兜底分支
      // 4=手機發送面(request)/桌面push發射面(push) 5=手機同步白名單/push分發
      final rows = <String>[];
      rows.add('type | class | 1enum | 2gw-branch+return | 3protocol-arm | '
          '4send/push-emit | 5mobile-handled');
      final whitelisted = RegExp(r"type\s*==\s*'(\w+)'")
          .allMatches(onMessageSrc)
          .map((m) => m.group(1)!)
          .toSet();
      for (final t in allTypes.toList()..sort()) {
        final isPush = pushOnly.contains(t);
        final isReq = requestTypes.contains(t);
        final cls = isPush ? 'push' : (isReq ? 'request' : 'meta');
        final gw = RegExp(r'request\.type\s*==\s*'
                r'DesktopBridgeGatewayMessageType\.' '${RegExp.escape(t)}\\b')
            .hasMatch(dispatchSrc);
        final arm = RegExp('DesktopBridgeGatewayMessageType\\.'
                '${RegExp.escape(t)}\\b')
            .hasMatch(switchBody);
        final send = isPush
            ? RegExp('DesktopBridgeGatewayPush\\(\\s*type:\\s*'
                    r'DesktopBridgeGatewayMessageType\.' '${RegExp.escape(t)}\\b')
                .hasMatch('$gatewaySrc\n$directPushSrc')
            : RegExp(sendPipePattern(t)).hasMatch(clientSrc);
        final handled = whitelisted.contains(t) ||
            (isPush && RegExp("type\\s*==\\s*'$t'").hasMatch(onMessageSrc));
        rows.add('$t | $cls | ✓ | ${gw ? '✓' : '—'} | ${arm ? '✓' : '✗'} | '
            '${send ? '✓' : '—'} | ${handled ? '✓' : (sessionChannelTypes.contains(t) ? '△特例通道' : '✗')}');
      }
      // ignore: avoid_print
      print('═══ gateway 契約覆蓋矩陣（${allTypes.length} types）═══\n${rows.join('\n')}');
      expect(allTypes.length, greaterThan(10));
    });
  });
}

/// 從 `openIdx`（指向 `{`）抽出平衡括號的完整 block。
String _extractBracedBlock(String src, int openIdx) {
  var depth = 0;
  for (var i = openIdx; i < src.length; i++) {
    final c = src[i];
    if (c == '{') {
      depth++;
    } else if (c == '}') {
      depth--;
      if (depth == 0) return src.substring(openIdx, i + 1);
    }
  }
  return src.substring(openIdx);
}
