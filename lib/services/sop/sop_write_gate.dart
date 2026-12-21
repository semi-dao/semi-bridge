// sop_write_gate.dart
// [SOP.md 刀② 60分檔 2026-12-10] 針孔寫入通道——SopWriteGate
//
// 案卷：作戰室/BRIDGE/SOPmd刀②執行層-開工令-v1.md §二＋§五-3
// 刀⓪紅線「渲染器唯讀」在 60 分檔開的針孔，紀律（物理白名單硬鎖在碼，
// 非設定——比照 DataPathGate 咽喉點慣例）：
//   ① 只准 <root>/trails.log 尾行 append（一行一足跡，格式與人類手寫
//      同格式同池：`<timestamp> <unitId> <symbol>`，五符號 + - x ~ !）
//   ② 只准 <root>/run.yaml 狀態欄更新（key: value 極簡行，其他鍵不動）
//   ③ 其他任何路徑一律拒寫＋拋 SopWriteViolationException（紅字）——
//      含 .. 逃逸、大小寫變體（大小寫敏感的精確比對）、絕對路徑偽裝、
//      symlink 指向根外
//
// 「資料夾=真相源」不破：App 寫的足跡即成為真相源一部分，來源可溯。
//
// Field Notes 誠實邊界（12-10 實查）：codebase 無任何 Field Notes /
// field_notes / 筆記既有鏈（grep 全空）——本刀不 invent 平行筆記庫。
// 留 [fieldNotesHook] 注入點供未來真鏈接上；未接＝寫入僅 trail/run.yaml。

import 'dart:io';

/// 白名單外寫入——紅字（寧失敗不污染真相源）。
class SopWriteViolationException implements Exception {
  final String message;
  SopWriteViolationException(this.message);
  @override
  String toString() => 'SopWriteViolationException: $message';
}

/// 針孔寫入守門——SOP 執行層唯一合法的對使用者資料夾寫入通道。
class SopWriteGate {
  /// 物理白名單（寫死在碼，非設定——開工令§二鐵則）。
  /// 只認這兩個檔名（精確比對，大小寫敏感）。
  static const String kTrailFileName = 'trails.log';
  static const String kRunStateFileName = 'run.yaml';

  /// run.yaml 只准更新的欄位（狀態欄）。
  static const Set<String> kRunStateKeys = {'status', 'current_unit', 'run_id'};

  /// trail 合法符號（解析器語意：+ - x ~ !）。
  static const Set<String> kTrailSymbols = {'+', '-', 'x', '~', '!'};

  /// Field Notes 接縫（未來真鏈接上用；null＝無鏈，寫入僅 trail）。
  final Future<void> Function(String sopRootPath, String note)?
      fieldNotesHook;

  SopWriteGate({this.fieldNotesHook});

  // ═══════════════ ① trails.log 尾行 append ═══════════════

  /// 追加一筆足跡（`<timestamp> <unitId> <symbol>`——與人類手寫同格式）。
  ///
  /// 符號不合法 → 拒寫。寫入＝FileMode.append 尾行（絕不覆寫既有足跡）。
  /// 成功後 fieldNotesHook 有接才記一筆（無鏈＝靜默，不 invent）。
  Future<void> appendTrail(String sopRootPath, String unitId, String symbol) async {
    if (!kTrailSymbols.contains(symbol)) {
      throw SopWriteViolationException(
          'trail 符號不合法「$symbol」——只認 + - x ~ !（解析器五符號語意）');
    }
    if (unitId.trim().isEmpty || unitId.contains(RegExp(r'[\s]'))) {
      throw SopWriteViolationException(
          'unitId 不合法「$unitId」——不得空白（trails.log 行格式剛性）');
    }
    final root = _normalizeRoot(sopRootPath);
    _assertWritableRoot(root);
    final file = File('$root/$kTrailFileName');

    final line = '${DateTime.now().toIso8601String()} $unitId $symbol';
    await file.writeAsString('$line\n', mode: FileMode.append);

    final hook = fieldNotesHook;
    if (hook != null) {
      await hook(root, 'trails.log append: $line');
    }
  }

  // ═══════════════ ② run.yaml 狀態欄更新 ═══════════════

  /// 更新 run.yaml 的狀態欄（只動白名單鍵；其他鍵原樣保留）。
  ///
  /// [status] 合法值：running / paused_at_gate / done / failed。
  /// [currentUnit] 可空＝不更新該鍵。
  Future<void> updateRunState(
    String sopRootPath, {
    String? status,
    String? currentUnit,
  }) async {
    const legalStatus = {'running', 'paused_at_gate', 'done', 'failed'};
    if (status != null && !legalStatus.contains(status)) {
      throw SopWriteViolationException(
          'run.yaml status 不合法「$status」——只認 running/paused_at_gate/done/failed');
    }
    final root = _normalizeRoot(sopRootPath);
    _assertWritableRoot(root);
    final file = File('$root/$kRunStateFileName');

    // 逐行重寫：白名單鍵替換、其他鍵原樣（絕不刪使用者手寫鍵）
    final lines = <String>[];
    if (await file.exists()) {
      lines.addAll(await file.readAsLines());
    }
    final updated = <String>{};
    if (status != null) {
      _upsertLine(lines, 'status', status);
      updated.add('status');
    }
    if (currentUnit != null) {
      _upsertLine(lines, 'current_unit', currentUnit);
      updated.add('current_unit');
    }
    // 尾行若是空行（readAsLines 已剝）→ 寫回補一個換行
    final content = lines.where((l) => l.trim().isNotEmpty).join('\n');
    await file.writeAsString('$content\n');

    final hook = fieldNotesHook;
    if (hook != null) {
      await hook(root, 'run.yaml 更新: ${updated.join(',')}');
    }
  }

  static void _upsertLine(List<String> lines, String key, String value) {
    for (var i = 0; i < lines.length; i++) {
      final t = lines[i].trim();
      if (t.startsWith('$key:') || t == key) {
        lines[i] = '$key: $value';
        return;
      }
    }
    lines.add('$key: $value');
  }

  // ═══════════════ ③ 白名單硬鎖 ═══════════════

  /// 拒絕一切白名單外路徑（紅隊鎖的判定核心——公開供測試直攻）。
  ///
  /// 合法＝`<root>/trails.log` 或 `<root>/run.yaml`（root 的直接子檔）。
  /// 攻擊面全拒：.. 逃逸、大小寫變體、絕對路徑偽裝、多層目錄、
  /// symlink（檔案實體解析後必須仍在 root 下）。
  void assertPathAllowed(String sopRootPath, String requestedPath) {
    final root = _normalizeRoot(sopRootPath);
    final norm = _normalizePath(requestedPath);
    final rootNorm = _normalizePath(root);

    // 1. 路徑本體必須是 root 的直接子檔（剝 .. 與多層）
    final underRoot = norm.startsWith('$rootNorm/') && !norm.contains('..');
    if (!underRoot) {
      throw SopWriteViolationException(
          '白名單外路徑拒寫：$requestedPath（只准 $kTrailFileName 尾行 append '
          '與 $kRunStateFileName 狀態欄——開工令§二針孔鐵則）');
    }
    // 2. 檔名精確比對（大小寫敏感：TRAILS.LOG ≠ trails.log）
    final fileName = norm.substring(rootNorm.length + 1);
    if (fileName != kTrailFileName && fileName != kRunStateFileName) {
      throw SopWriteViolationException(
          '白名單外檔名拒寫：$fileName（只認 trails.log / run.yaml，'
          '大小寫敏感精確比對）');
    }
    // 3. symlink 檢查：請求路徑解析實體後必須仍指向 root 下白名單檔
    final real = File(norm);
    if (real.existsSync()) {
      final resolved = real.resolveSymbolicLinksSync();
      final resolvedNorm = _normalizePath(resolved);
      final stillRoot = resolvedNorm.startsWith('$rootNorm/');
      final resolvedName =
          resolvedNorm.length > rootNorm.length + 1
              ? resolvedNorm.substring(rootNorm.length + 1)
              : '';
      final stillWhitelisted =
          resolvedName == kTrailFileName || resolvedName == kRunStateFileName;
      if (!stillRoot || !stillWhitelisted) {
        throw SopWriteViolationException(
            'symlink 逃逸拒寫：$requestedPath → $resolved（實體必須仍在 '
            'root 下且是白名單檔）');
      }
    }
  }

  void _assertWritableRoot(String root) {
    // root 本體必須存在（寫不存在的資料夾＝對真相源結構的無中生有）
    if (!Directory(root).existsSync()) {
      throw SopWriteViolationException('SOP root 不存在：$root（不無中生有）');
    }
  }

  static String _normalizeRoot(String p) {
    var r = p;
    if (r.endsWith('/')) r = r.substring(0, r.length - 1);
    return r;
  }

  static String _normalizePath(String p) {
    // 統一斜線＋剝尾部斜線；不做 case-fold（大小寫敏感是鎖的一部分）
    var n = p.replaceAll('\\', '/');
    if (n.length > 1 && n.endsWith('/')) {
      n = n.substring(0, n.length - 1);
    }
    return n;
  }
}
