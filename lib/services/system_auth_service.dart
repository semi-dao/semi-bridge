// system_auth_service.dart
// [A6 2026-12-10 Blue 拍板] 系統層認證綁定——敏感操作二次認證委託 OS。
// 案卷：/Volumes/DATA/農場資料庫/Blue資料區/作戰室/BRIDGE/系統層認證綁定-案卷-v1.md
//
// 核心原則（Blue 原話）：不自建密碼體系。macOS＝LAContext（Touch ID
// 或登入密碼），家庭成員各自登陸自己的系統帳號 → 權限隔離由 OS 保證，
// App 不發明第二層身分。local_auth 包自手機版時代就在依賴樹（pubspec
// local_auth ^2.3.0），本案點睛。
//
// validDuration 短＝每次敏感操作都要現證（不搞「驗過 5 分鐘免問」的
// 記憶閘——案卷 §3：系統框只證「是不是帳號主人」，不證「他現在願不願意」，
// 確認內容層必須保留）。無生物辨識機器 → local_auth 內建降級密碼輸入。
//
// 測試接縫：authenticateOverride（比照 DataPathGate.keyProbeOverride 慣例）
// ——測試注入假結果，不碰真 LAContext。

import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:local_auth_darwin/local_auth_darwin.dart';

/// 系統認證結果（誠實三態——失敗與取消不分混淆）
enum SystemAuthResult {
  authenticated, // 系統框驗過（Touch ID / 密碼）
  failed, // 使用者按錯/系統拒絕
  cancelled, // 使用者主動取消
  error, // 平台錯誤（local_auth 拋例外——寧誠實不猜）
}

/// 系統層認證服務——單例，包 local_auth。
///
/// 設計對齊案卷 §三：高風險拍板「確認內容」之後疊加系統認證框
/// （系統進程畫的框，防釣魚性真；先看懂內容→再按 Touch ID 蓋章，
/// 確認內容層保留不替換）。
class SystemAuthService {
  SystemAuthService._();
  static final SystemAuthService instance = SystemAuthService._();

  static final LocalAuthentication _localAuth = LocalAuthentication();

  /// [測試用] 認證接縫——覆寫後不碰真 LAContext（比照
  /// DataPathGate.keyProbeOverride 慣例）。null = 走預設真認證。
  @visibleForTesting
  Future<SystemAuthResult> Function()? authenticateOverride;

  /// 認證結果有效期（短＝每次敏感操作都現證）。
  /// 不做記憶閘：上一動驗過不代表這一動願意（案卷 §五-2 負面照報）。
  static const Duration validDuration = Duration.zero;

  /// 上次成功認證時間（供 UI 顯示「上次蓋章」用；不參與放行判斷）
  DateTime? lastAuthenticatedAt;

  /// 是否有生物辨識可用（供 UI 決定提示文案——沒有 Touch ID 走密碼）
  Future<bool> canCheckBiometrics() async {
    try {
      return await _localAuth.canCheckBiometrics;
    } catch (_) {
      return false; // 平台不支援＝誠實回 false，不假裝有
    }
  }

  /// 觸發系統認證框（Touch ID → 降級密碼，local_auth 內建行為）。
  ///
  /// [reason] 是給使用者看的人話（出現在系統框）。
  /// 回傳三態誠實分流：authenticated / failed / cancelled / error。
  Future<SystemAuthResult> authenticate({String reason = '確認這項敏感操作'}) async {
    // 測試接縫優先
    final override = authenticateOverride;
    if (override != null) {
      final r = await override();
      if (r == SystemAuthResult.authenticated) {
        lastAuthenticatedAt = DateTime.now();
      }
      return r;
    }

    try {
      final ok = await _localAuth.authenticate(
        localizedReason: reason,
        authMessages: const [
          AndroidAuthMessages(
            signInTitle: '橋樑系統認證',
            cancelButton: '取消',
            biometricHint: '使用生物識別驗證',
            biometricNotRecognized: '無法辨識，請再試一次',
            biometricSuccess: '驗證成功',
            deviceCredentialsRequiredTitle: '請設定裝置解鎖方式',
            deviceCredentialsSetupDescription: '需要裝置 PIN/密碼/圖案',
            goToSettingsButton: '前往設定',
            goToSettingsDescription: '請在系統設定中啟用生物識別',
          ),
          IOSAuthMessages(
            cancelButton: '取消',
            goToSettingsButton: '前往設定',
            goToSettingsDescription: '請在系統設定中啟用 Touch ID',
            lockOut: '生物識別已鎖定，請使用密碼',
          ),
        ],
        options: const AuthenticationOptions(
          useErrorDialogs: true,
          stickyAuth: true,
          biometricOnly: false, // 無生物辨識 → 降級系統密碼（案卷 §二）
        ),
      );
      if (ok) {
        lastAuthenticatedAt = DateTime.now();
        return SystemAuthResult.authenticated;
      }
      // local_auth 沒分流「失敗 vs 取消」——統一報 failed，
      // 呼叫端 UI 兩種都走「不執行＋紅字」一條路（誠實：使用者沒蓋章）
      return SystemAuthResult.failed;
    } catch (e) {
      debugPrint('[SystemAuth] authenticate 平台錯誤: $e');
      return SystemAuthResult.error;
    }
  }

  /// [測試用] 重置（同 DataPathGate.resetForTest 慣例）
  @visibleForTesting
  void resetForTest() {
    authenticateOverride = null;
    lastAuthenticatedAt = null;
  }

  /// 便利判斷：上次認證是否仍在有效期內。
  /// validDuration=zero → 永遠 false（每次都要現證）。
  bool isStillValid() {
    final last = lastAuthenticatedAt;
    if (last == null) return false;
    return DateTime.now().difference(last) < validDuration;
  }
}
