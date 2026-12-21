import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'provider_registry.dart'; // [教練 Agent 2026-07-30] detectAvailableProvider 委派 ProviderRegistry

class StorageService {
  /// [2026-11-12 Blue 令：授權整合] 全 App 唯一 secure storage 實例——
  /// 兩把 Keychain 鑰匙＝兩次密碼彈窗；統一成一個 accountName 只問一次。
  /// （MemoryProvenance 等其他服務一律委派這裡，禁止自立鑰匙）
  static const FlutterSecureStorage secureStorage = _secure;

  static const _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    mOptions: MacOsOptions(
      accountName: 'Bridge Golden Keys',
      // [2026-11-13 Blue 報案「一直問密碼」] 改用 dataProtection keychain——
      // 以 app container 識別身分，**免 login-keychain 密碼授權**，debug
      // ad-hoc 簽名每次 rebuild 也不會再問（舊法=false 存 login keychain，
      // ad-hoc 簽名身分漂移 → 每次彈「輸入鑰匙圈密碼」）。舊 items 由
      // _migrateLegacyKeychain 遷移後清除。
      useDataProtectionKeyChain: true,
      accessibility: KeychainAccessibility.first_unlock,
    ),
  );

  static const String _keyGatewayUrl = 'gateway_url';
  static const String _keyProvider = 'provider';
  static const String _keyAuthEnabled = 'auth_enabled';
  static const String _keyAuthType = 'auth_type';
  static const String _keyToken = 'api_token_v2';
  static const String _keyPasscode = 'passcode_v2';
  static const String _keyContextCompressionEnabled =
      'context_compression_enabled';
  static const String _keyLocalModelEndpoint = 'local_model_endpoint';
  static const String _keyLocalModelName = 'local_model_name';
  // [教練 Agent 2026-06-28] 審查 API 獨立設定（預設 fallback 到主腦）
  static const String _keyReviewProvider = 'review_provider';
  static const String _keyReviewGatewayUrl = 'review_gateway_url';
  static const String _keyReviewModel = 'review_model';
  static const String _keyReviewUseMain = 'review_use_main'; // bool, 預設 true
  static final Map<String, String> _tokenMemoryCache = <String, String>{};

  // [教練 Agent 2026-08-11] macOS SharedPreferences 不保證 persist 到磁碟。
  // token 改用獨立 JSON 檔案持久化（dart:io 直寫 Application Support）。
  static File? _tokenStoreFile;
  static Map<String, dynamic>? _tokenStoreCache;

  static Future<File> _getTokenStoreFile() async {
    if (_tokenStoreFile != null) return _tokenStoreFile!;
    // [測試環境] flutter_test 的 FakeAsync 下 path_provider platform
    // message 永遠不回（曾讓 first_summon / golden_keys 測試 600s hang）。
    // 測試可先呼叫 useTestTokenDirectory() 注入臨時目錄，繞過 channel。
    final overrideDir = _testTokenDirOverride;
    if (overrideDir != null) {
      _tokenStoreFile = File('${overrideDir.path}/golden_keys.json');
      return _tokenStoreFile!;
    }
    final dir = await getApplicationSupportDirectory();
    _tokenStoreFile = File('${dir.path}/golden_keys.json');
    return _tokenStoreFile!;
  }

  /// 僅測試用：注入 token store 目錄，避免 path_provider platform channel。
  /// 傳 null 還原。
  static Directory? _testTokenDirOverride;

  @visibleForTesting
  static void useTestTokenDirectory(Directory? dir) {
    _testTokenDirOverride = dir;
    _tokenStoreFile = null;
    _tokenStoreCache = null;
    // [小葵 2026-10-22] 測試隔離：memory cache 一併清——static cache 跨測試
    // 殘留會讓「只有 1 把鑰匙」的測試看到上一測試的鑰匙（picker 條件誤判）。
    _tokenMemoryCache.clear();
  }

  static Future<Map<String, dynamic>> _loadTokenStore() async {
    if (_tokenStoreCache != null) return _tokenStoreCache!;
    try {
      final file = await _getTokenStoreFile();
      if (await file.exists()) {
        final content = await file.readAsString();
        _tokenStoreCache = jsonDecode(content) as Map<String, dynamic>;
      } else {
        _tokenStoreCache = {};
      }
    } catch (e) {
      debugPrint('[StorageService] 讀取 golden_keys.json 失敗: $e');
      _tokenStoreCache = {};
    }
    return _tokenStoreCache!;
  }

  static Future<void> _persistTokenStore() async {
    if (_tokenStoreCache == null) return;
    try {
      final file = await _getTokenStoreFile();
      final content = jsonEncode(_tokenStoreCache);
      await file.writeAsString(content, flush: true);
      debugPrint('[StorageService] golden_keys.json 已寫入 (${content.length} bytes)');
    } catch (e) {
      debugPrint('[StorageService] 寫入 golden_keys.json 失敗: $e');
    }
  }

  // ========== Token ==========
  //
  // [教練 Agent 2026-07-25] macOS 儲存策略：
  // flutter_secure_storage 在 macOS 有兩個問題：
  //   1. useDataProtectionKeyChain=true → -34018 (需要 team ID code signing)
  //   2. useDataProtectionKeyChain=false → 傳統 keychain 每次彈密碼提示
  // 解法：macOS 直接用 SharedPreferences 存 token（明文，但 app 有 sandbox 保護）
  // iOS/Android 仍用 secure storage
  // [教練 Agent 2026-08-11] macOS 改用 golden_keys.json（dart:io 直寫），
  // 因為 SharedPreferences 在 macOS sandbox 下不保證 persist。
  static bool get _useSecureStorage =>
      !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  static Future<void> saveToken(String token, {String? provider}) async {
    final tokenKey = await _tokenKey(provider);
    // [教練 Agent 2026-07-25] 空字串不覆蓋已存的 token（保護信任鏈）
    if (token.isEmpty) return;
    if (kIsWeb || !_useSecureStorage) {
      // [教練 Agent 2026-08-11] 雙寫：JSON 檔案（保證 persist）+ SharedPreferences（向後相容讀取）
      final store = await _loadTokenStore();
      store[tokenKey] = token;
      await _persistTokenStore();
      _tokenMemoryCache[tokenKey] = token;
      // 同時寫 SharedPreferences（in-memory cache，有些程式碼可能直接讀 prefs）
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(tokenKey, token);
      } catch (_) {}
      debugPrint('[StorageService] saveToken: key=$tokenKey, len=${token.length}, persisted=true');
      return;
    }
    _tokenMemoryCache[tokenKey] = token;
    try {
      await _secure.write(key: tokenKey, value: token);
    } catch (e) {
      // [Security 2026-10-31] 移除明文 fallback 雙寫（原「收斂任務 3」）：
      // fallback_ 前綴把 token 明文寫進 SharedPreferences，會隨 Google Drive 備份離開裝置。
      // UI 誠實鐵則：secure storage 失敗必須被看見，不再以明文靜默兜底。
      debugPrint('[StorageService] secure storage 寫入失敗（不降級明文）: $e');
    }
  }

  static Future<String?> getToken({String? provider}) async {
    final tokenKey = await _tokenKey(provider);
    // [教練 Agent 2026-08-11] macOS 讀取順序：memory cache → golden_keys.json → SharedPreferences
    if (kIsWeb || !_useSecureStorage) {
      // memory cache
      final cached = _tokenMemoryCache[tokenKey];
      if (cached != null && cached.isNotEmpty) return cached;
      // golden_keys.json
      final store = await _loadTokenStore();
      final jsonToken = store[tokenKey] as String?;
      if (jsonToken != null && jsonToken.isNotEmpty) {
        _tokenMemoryCache[tokenKey] = jsonToken;
        return jsonToken;
      }
      // fallback：舊版 SharedPreferences 資料（GLM/OpenAI/MiniMax 可能還在這裡）
      try {
        final prefs = await SharedPreferences.getInstance();
        final prefsToken = prefs.getString(tokenKey);
        if (prefsToken != null && prefsToken.isNotEmpty) {
          // 遷移到 JSON
          _tokenMemoryCache[tokenKey] = prefsToken;
          store[tokenKey] = prefsToken;
          await _persistTokenStore();
          return prefsToken;
        }
      } catch (_) {}
      return null;
    }
    final cached = _tokenMemoryCache[tokenKey];
    if (cached != null && cached.isNotEmpty) return cached;

    String? token;
    try {
      token = await _secure.read(key: tokenKey) ??
          await _secure.read(key: 'api_token');
    } catch (e) {
      debugPrint('[StorageService] secure storage 讀取失敗: $e');
    }
    if (token != null && token.isNotEmpty) {
      _tokenMemoryCache[tokenKey] = token;
      return token;
    }
    // [Security 2026-10-31] 舊明文 fallback 一次性遷移清洗：
    // 舊版（收斂任務 3）曾把 token 明文寫進 SharedPreferences（fallback_ 前綴）。
    // 讀到就遷移進 secure storage 並刪除明文——之後此路徑永遠空手而歸。
    try {
      final prefs = await SharedPreferences.getInstance();
      final fallback = prefs.getString('fallback_$tokenKey');
      if (fallback != null && fallback.isNotEmpty) {
        try {
          await _secure.write(key: tokenKey, value: fallback);
          await prefs.remove('fallback_$tokenKey');
          debugPrint('[StorageService] 舊明文 fallback 已遷移至 secure storage 並清除: $tokenKey');
        } catch (_) {
          // secure storage 不可用時暫不清除明文（避免 token 遺失），下次讀取再試
        }
        _tokenMemoryCache[tokenKey] = fallback;
        return fallback;
      }
    } catch (_) {}
    return null;
  }

  static Future<void> deleteToken({String? provider}) async {
    final tokenKey = await _tokenKey(provider);
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(tokenKey);
      return;
    }
    _tokenMemoryCache.remove(tokenKey);
    await _secure.delete(key: tokenKey);
  }

  /// [教練 Agent 2026-08-08] 金鑰清點——列出所有已存的 token provider 和狀態
  ///
  /// 回傳 `Map<providerId, hasToken>`——只有 hasToken=true 的 provider 有可用的金鑰。
  /// 用於 CapabilityHealthService 的 verifiedAlternatives 和 UI 金鑰管理頁面。
  static Future<Map<String, bool>> auditAllTokens() async {
    final knownProviders = [
      'glm', 'openai', 'kimi', 'claude', 'gemini',
      'minimax', 'replicate',
    ];
    final result = <String, bool>{};
    for (final provider in knownProviders) {
      final token = await getToken(provider: provider);
      result[provider] = token != null && token.trim().isNotEmpty;
    }
    return result;
  }

  static Future<String> _tokenKey(String? provider) async {
    final resolvedProvider = provider ?? await getProvider() ?? 'default';
    final normalizedProvider = resolvedProvider.trim().toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9_]+'),
      '_',
    );
    return '${_keyToken}_$normalizedProvider';
  }

  // ========== Passcode ==========
  static Future<void> savePasscode(String code) async {
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyPasscode, code);
      return;
    }
    await _secure.write(key: 'passcode', value: code);
  }

  static Future<String?> getPasscode() async {
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_keyPasscode);
    }
    return await _secure.read(key: 'passcode');
  }

  // ========== Gateway URL ==========
  static Future<void> saveGatewayUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyGatewayUrl, url);
  }

  static Future<String?> getGatewayUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyGatewayUrl);
  }

  /// [收斂任務 3] 便捷方法：同時更新 provider 和 gateway_url
  /// 切換 provider 時呼叫此方法，確保 gateway_url 自動同步
  static Future<void> saveProviderConfig(String provider, String? gatewayUrl) async {
    _tokenMemoryCache.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyProvider, provider);
    if (gatewayUrl != null && gatewayUrl.isNotEmpty) {
      await prefs.setString(_keyGatewayUrl, gatewayUrl);
    }
  }

  // ========== 主腦設定完成鎖（Blue 令 2026-11-29）==========
  // 「完成設定」按鈕把 provider 鎖定，狀態持久化——切頁不飄移。
  // 存 JSON map<provider, bool> 於 prefs（非記憶體）。
  static const String _keyConfigLocked = 'api_config_locked_v1';

  static Future<Map<String, bool>> getConfigLockedMap() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyConfigLocked);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v == true));
      }
    } catch (_) {}
    return {};
  }

  static Future<void> setConfigLocked(String provider, bool locked) async {
    final prefs = await SharedPreferences.getInstance();
    final map = await getConfigLockedMap();
    if (locked) {
      map[provider] = true;
    } else {
      map.remove(provider);
    }
    await prefs.setString(_keyConfigLocked, jsonEncode(map));
  }

  // ========== Provider ==========
  static Future<void> saveProvider(String provider) async {
    _tokenMemoryCache.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyProvider, provider);
  }

  static Future<String?> getProvider() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyProvider);
  }

  // ========== 用途角色映射（活預設）==========
  // [Blue 令 2026-10-20] 「預設」不是單一 provider——每個用途角色可指定
  // 不同鑰匙：chat=主要對話、coding=主要編程、reasoning=深度推理、
  // image_gen=圖片生成。沒設的角色走原本邏輯（本地優先/品牌階梯）。
  static const String _keyRoleMap = 'role_provider_map';

  static Future<void> saveRoleProvider(String role, String provider) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyRoleMap);
    final map = <String, String>{};
    if (raw != null) {
      try {
        (jsonDecode(raw) as Map).forEach((k, v) {
          if (v is String && v.isNotEmpty) map[k.toString()] = v;
        });
      } catch (_) {}
    }
    if (provider.isEmpty) {
      map.remove(role);
    } else {
      map[role] = provider;
    }
    await prefs.setString(_keyRoleMap, jsonEncode(map));
  }

  static Future<Map<String, String>> getRoleProviderMap() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyRoleMap);
    if (raw == null) return {};
    try {
      final map = <String, String>{};
      (jsonDecode(raw) as Map).forEach((k, v) {
        if (v is String && v.isNotEmpty) map[k.toString()] = v;
      });
      return map;
    } catch (_) {
      return {};
    }
  }

  static Future<String?> getRoleProvider(String role) async {
    return (await getRoleProviderMap())[role];
  }

  // ========== TTS Voice Preference ==========
  // [小葵 2026-09-24] MiniMax TTS 音色偏好（例：xiaokui_video_voice＝小葵 JK2 定案音色）
  static const String _keyTtsVoice = 'tts_voice_preference';

  static Future<void> saveTtsVoicePreference(String voiceId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyTtsVoice, voiceId);
  }

  static Future<String?> getTtsVoicePreference() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyTtsVoice);
  }

  // ========== API Model (per-provider) ==========
  static const String _keyApiModelPrefix = 'api_model_v2_';

  static Future<void> saveApiModel(String model, {String? provider}) async {
    final p = provider ?? await getProvider() ?? 'default';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$_keyApiModelPrefix$p', model);
  }

  static Future<String?> getApiModel({String? provider}) async {
    final p = provider ?? await getProvider() ?? 'default';
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('$_keyApiModelPrefix$p');
  }

  /// 掃描所有已設定 token 的 provider，回傳最強大腦
  /// [教練 Agent 2026-07-30] 重構——委派 ProviderRegistry，動態探測 + 能力排序
  /// 舊邏輯：按寫死順序 openai > glm > kimi > minimax > gemini > claude 檢查 token
  /// 新邏輯：ProviderRegistry.discoverAll() 拉取可用模型列表 + 按 Tier 排序
  static Future<String?> detectAvailableProvider() async {
    final best = await ProviderRegistry.instance.selectBestCloud();
    return best?.providerId;
  }

  // ========== Review API (Vision 審查專用) ==========
  // [教練 Agent 2026-06-28] 預設使用主腦設定，可獨立指定不同 provider
  // 設計：A 模型生成 → B 模型審查，支援 DAO 開放社群

  static Future<bool> isReviewUseMain() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyReviewUseMain) ?? true; // 預設 true
  }

  static Future<void> setReviewUseMain(bool useMain) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyReviewUseMain, useMain);
  }

  static Future<String?> getReviewProvider() async {
    if (await isReviewUseMain()) return getProvider();
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyReviewProvider);
  }

  static Future<void> saveReviewProvider(String provider) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyReviewProvider, provider);
  }

  static Future<String?> getReviewGatewayUrl() async {
    if (await isReviewUseMain()) return getGatewayUrl();
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyReviewGatewayUrl);
  }

  static Future<void> saveReviewGatewayUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyReviewGatewayUrl, url);
  }

  static Future<String?> getReviewToken() async {
    final provider = await getReviewProvider();
    return getToken(provider: provider);
  }

  static Future<void> saveReviewToken(String token) async {
    final provider = await getReviewProvider();
    if (provider != null) {
      await saveToken(token, provider: 'review_$provider');
    }
  }

  static Future<String?> getReviewModel() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyReviewModel);
  }

  static Future<void> saveReviewModel(String model) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyReviewModel, model);
  }

  // ========== Local Model ==========
  static Future<void> saveLocalModelEndpoint(String endpoint) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyLocalModelEndpoint, endpoint);
  }

  static Future<String?> getLocalModelEndpoint() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyLocalModelEndpoint);
  }

  // [T7④ 2026-10-16 編織線 D7] localOnly 一等設定（M6 斷網模式）——
  // true 時 resolveDefault 永不回雲端、MemoryGuard red 改拒答不上雲
  // [T7④ 根修 2026-10-16 深夜] 啟動快取——盲測實證：App 冷啟動第一輪
  // SharedPreferences 尚未載入完成，getLocalOnly 短暫回 false → 首輪打雲
  // 401（Q1 病例三連）。首次成功讀取後快取在 static，寫入同步更新，
  // 冷啟動窗口從此讀不到 false。
  static bool? _localOnlyCache;

  static Future<bool> getLocalOnly() async {
    if (_localOnlyCache != null) return _localOnlyCache!;
    final prefs = await SharedPreferences.getInstance();
    _localOnlyCache = prefs.getBool('local_only_mode') ?? false;
    return _localOnlyCache!;
  }

  static Future<void> saveLocalOnly(bool v) async {
    _localOnlyCache = v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('local_only_mode', v);
  }

  /// 測試用：清快取
  @visibleForTesting
  static void debugClearLocalOnlyCache() => _localOnlyCache = null;

  // [Blue 令 2026-10-05] 本地模型閒置自動卸載開關（預設開）
  static Future<bool> getLocalModelIdleUnloadEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('local_model_idle_unload_enabled') ?? true;
  }

  static Future<void> saveLocalModelIdleUnloadEnabled(bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('local_model_idle_unload_enabled', v);
  }

  static Future<void> saveLocalModelName(String model) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyLocalModelName, model);
  }

  static Future<String?> getLocalModelName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyLocalModelName);
  }

  // ========== 本地模型雙角色槽（自動離合器，小葵 2026-10-01） ==========
  static const _keyLocalCompanionModel = 'local_companion_model';
  static const _keyLocalVisionModel = 'local_vision_model';

  /// 夥伴模型槽（聊天＋簡單任務＋subagent）
  static Future<void> setLocalCompanionModel(String? modelId) async {
    final prefs = await SharedPreferences.getInstance();
    if (modelId == null || modelId.isEmpty) {
      await prefs.remove(_keyLocalCompanionModel);
    } else {
      await prefs.setString(_keyLocalCompanionModel, modelId);
    }
  }

  static Future<String?> getLocalCompanionModel() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyLocalCompanionModel);
  }

  /// 辨識模型槽（照片嵌入＋視覺分析）
  static Future<void> setLocalVisionModel(String? modelId) async {
    final prefs = await SharedPreferences.getInstance();
    if (modelId == null || modelId.isEmpty) {
      await prefs.remove(_keyLocalVisionModel);
    } else {
      await prefs.setString(_keyLocalVisionModel, modelId);
    }
  }

  static Future<String?> getLocalVisionModel() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyLocalVisionModel);
  }

  // ========== Auth Settings ==========
  static Future<void> setAuthEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyAuthEnabled, enabled);
  }

  static Future<bool> isAuthEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyAuthEnabled) ?? false;
  }

  static Future<void> setAuthType(String type) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyAuthType, type);
  }

  static Future<String?> getAuthType() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyAuthType);
  }

  // ========== Context Compression ==========
  static Future<void> setContextCompressionEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyContextCompressionEnabled, enabled);
  }

  static Future<bool> isContextCompressionEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyContextCompressionEnabled) ?? true;
  }

  // ========== Intent Ack Continuation（意圖句續跑閘門）==========
  // [intent-ack 2026-12-05 Blue 令] 規格 §三：config 三態字串（auto/true/false）
  // 走 AgentSettings，預設 true（Blue 已拍板全開）。App 端 AgentSettings 慣例
  // 落在 StorageService（同 semantic_intent_enabled 先例）。
  // - 'true'：閘門全開（預設）
  // - 'auto'：目前行為同 true；保留給未來掛更聰明判定（例：只對特定 provider 開）
  // - 'false'：關閉（偵測器直接跳過，零開銷）
  static const String _keyIntentAckContinuationMode =
      'intent_ack_continuation_mode';

  static Future<String> getIntentAckContinuationMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keyIntentAckContinuationMode) ?? 'true';
  }

  static Future<void> setIntentAckContinuationMode(String mode) async {
    assert(mode == 'auto' || mode == 'true' || mode == 'false',
        'intent_ack_continuation_mode 只接受 auto/true/false');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyIntentAckContinuationMode, mode);
  }

  /// 閘門是否啟用（'false' 以外全開——規格預設 true）。
  static Future<bool> isIntentAckContinuationEnabled() async {
    final mode = await getIntentAckContinuationMode();
    return mode != 'false';
  }

  // ========== Semantic Intent Feature Flag ==========
  static const String _keySemanticIntentEnabled = 'semantic_intent_enabled';

  static Future<bool> isSemanticIntentEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keySemanticIntentEnabled) ?? true; // [Sprint 12] 預設開啟
  }

  static Future<void> setSemanticIntentEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keySemanticIntentEnabled, enabled);
  }

  // ========== Logprob Shadow Feature Flag (2026-12-09 決策腦) ==========
  // [小葵 2026-12-09 任務卡] 比照 semantic_intent_enabled 先例，
  // 預設 ON——shadow 唯讀落帳無副作用。
  static const String _keyLogprobShadowEnabled = 'logprob_shadow_enabled';

  static Future<bool> isLogprobShadowEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyLogprobShadowEnabled) ?? true; // 預設開啟
  }

  static Future<void> setLogprobShadowEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyLogprobShadowEnabled, enabled);
  }

  // ========== Entity Graph Feature Flag (S24c) ==========
  static const String _keyEntityGraphEnabled = 'entity_graph_enabled';

  static Future<bool> isEntityGraphEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyEntityGraphEnabled) ?? false; // 預設 false——零回歸
  }

  static Future<void> setEntityGraphEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyEntityGraphEnabled, enabled);
  }

  // ========== Helpers ==========
  static Future<bool> hasToken() async {
    final provider = await getProvider();
    // [DGX 2026-12-01] token-less 本地家庭（local/ollama/dgx）無鑰匙——
    // 直接視為可用，否則切到 dgx 後每則訊息都被「還沒設定 AI 服務密碼」
    // 顧問攔截（14:19 病例：考題被 advisor 劫走還 RangeError 炸掉）。
    if (provider == 'local' || provider == 'ollama' || provider == 'dgx') {
      return true;
    }
    // [教練 Agent 2026-07-30] 'default' 預設選型——檢查有沒有任一雲端 provider 有 token
    if (provider == 'default') {
      return await hasAnyCloudToken();
    }
    final token = await getToken();
    return token != null && token.isNotEmpty;
  }

  /// [教練 Agent 2026-07-30] 檢查是否任一雲端 provider 有 token（用於預設選型模式）
  static Future<bool> hasAnyCloudToken() async {
    final cloudProviders = ProviderRegistry.cloudProviderIds;
    for (final p in cloudProviders) {
      final token = await getToken(provider: p);
      if (token != null && token.isNotEmpty) return true;
    }
    return false;
  }

  static Future<bool> hasConfig() async {
    final url = await getGatewayUrl();
    final token = await getToken();
    return url != null && url.isNotEmpty && token != null && token.isNotEmpty;
  }

  // ========== Capability Unlocked State ==========
  // [以利沙 P0 修復十一輪 2026-06-27] 持久化已開通能力，防止次輪再觸發 gap 卡
  static Future<void> setCapabilityUnlocked(String gapType) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('capability_unlocked_$gapType', true);
  }

  static Future<bool> isCapabilityUnlocked(String gapType) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('capability_unlocked_$gapType') ?? false;
  }

  // ========== HuggingFace Token (EmbeddingGemma) ==========
  static const String _keyHfToken = 'hf_token_v1';

  static Future<void> saveHuggingFaceToken(String token) async {
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyHfToken, token);
      return;
    }
    await _secure.write(key: _keyHfToken, value: token);
  }

  static Future<String?> getHuggingFaceToken() async {
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_keyHfToken);
    }
    return await _secure.read(key: _keyHfToken);
  }

  static Future<void> deleteHuggingFaceToken() async {
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_keyHfToken);
      return;
    }
    await _secure.delete(key: _keyHfToken);
  }
}
