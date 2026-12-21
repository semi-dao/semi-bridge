// T-DGX 模型選項回歸鎖（Blue 令 2026-12-01：DGX-Q3.8n 進模型選項，
// 開光訓練品質考試——便宜本地模型能否達商品級水準）
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ProviderRegistry：dgx 本地家庭成員（baseUrl 18500 隧道）', () {
    final src = File('lib/services/provider_registry.dart').readAsStringSync();
    expect(src.contains("id: 'dgx'"), isTrue, reason: 'dgx 必須在 _localRuntimeMetas');
    expect(src.contains("baseUrl: 'http://127.0.0.1:18500'"), isTrue,
        reason: '走 SSH 隧道 18500 → DGX 18400 vLLM');
    expect(src.contains("displayName: 'DGX-Q3.8n'"), isTrue, reason: '顯示名稱');
  });

  test('allMetas：本地 runtime 家庭全員到場（否則 dgx 進不了選擇器）', () {
    final src = File('lib/services/provider_registry.dart').readAsStringSync();
    expect(src.contains('..._localRuntimeMetas'), isTrue,
        reason: 'allMetas 必須攤開整個家庭——只回 _localMeta 第一個會餓死 ollama/dgx');
  });

  test('直通道誤路由：延續語境行動詞（刷新/重抓/看最新）不走 chat 直通道', () {
    final loop = File('lib/services/agent_loop/agent_loop.dart').readAsStringSync();
    expect(loop.contains('刷新|重抓|再抓'), isTrue,
        reason: '病例 16:27：「刷新一下」被判 chat → 口頭答應永不執行');
  });

  test('A 級衝刺：dgx 強制輕裝 prompt（30K 全裝淹沒 q38n 指令遵循）', () {
    final loop = File('lib/services/agent_loop/agent_loop.dart').readAsStringSync();
    expect(loop.contains('dgxForceLite'), isTrue,
        reason: '鐵證 16:10：30K prompt 0/5 vs 精簡 prompt 5/5 工具呼叫');
  });

  test('A 級衝刺：dgx 格式崩潰重試 4 次＋temp 0.1＋few-shot 從第 1 次起', () {
    final loop = File('lib/services/agent_loop/agent_loop.dart').readAsStringSync();
    expect(loop.contains('isDgx'), isTrue, reason: 'dgx 格式重試上限比照雲端 4 次');
    final profile = File('lib/services/agent_loop/agent_profile_store.dart').readAsStringSync();
    expect(profile.contains("'temperature': 0.1"), isTrue, reason: 'q38n 取樣穩定化');
  });

  test('解析器：轉義救援——模型照抄範例連 \\" 一起抄也要能解', () {
    final src = File('lib/services/agent_loop/agent_tool_call_parser.dart').readAsStringSync();
    expect(src.contains('轉義救援'), isTrue,
        reason: 'q38n 病例 15:48：發出教科書 tool call 但引號被雙重轉義 → 誤判格式崩潰');
  });

  test('相容刀：連續同角色訊息合併＋輕裝 prompt 教工具格式（q38n 病理雙刀）', () {
    final client = File('lib/services/agent_loop/production_agent_loop_llm_client.dart').readAsStringSync();
    expect(client.contains('_mergeConsecutiveSameRole'), isTrue,
        reason: 'Qwen 家連續 user → 空輸出（15:20 病理採樣）');
    final loop = File('lib/services/agent_loop/agent_loop.dart').readAsStringSync();
    expect(loop.contains('工具呼叫格式（唯一正確方式）'), isTrue,
        reason: 'q38n 不認得文字工具協議——不教格式就只說不做');
  });

  test('api_service _getBaseUrl：明選 dgx 先於路由層直連（BrandLadder 覆寫疫苗）', () {
    final src = File('lib/services/api_service.dart').readAsStringSync();
    expect(src.contains("storedForDgx == 'dgx'"), isTrue,
        reason: 'BrandLadder 異步把 routedBaseUrl 覆寫成 glm URL——dgx 必須先於路由層');
  });

  test('路由器：使用者明選 dgx 直連 18500（否則繞去死鑰匙 glm 401）', () {
    final src = File('lib/services/provider_router.dart').readAsStringSync();
    expect(src.contains("storedProvider == 'dgx'"), isTrue,
        reason: 'route() 必須攔截明選 dgx——舊碼把它當自動模式路由去 glm');
    expect(src.contains('使用者明選 dgx'), isTrue);
  });

  test('hasToken：token-less 本地家庭免鑰匙（否則顧問劫持每則訊息）', () {
    final src = File('lib/services/storage_service.dart').readAsStringSync();
    expect(src.contains("provider == 'local' || provider == 'ollama' || provider == 'dgx'"), isTrue,
        reason: 'dgx 切換後 hasToken 必須 true——否則「還沒設定 AI 服務密碼」攔截');
  });

  test('資料路徑徽章：dgx 綠燈（自宅 DGX＝本地封閉迴路）', () {
    final src = File('lib/widgets/chat/data_path_badge.dart').readAsStringSync();
    expect(src.contains("providerId == 'dgx'"), isTrue,
        reason: 'dgx 不加綠燈會顯示紅燈「未知」（資料主權徽章誤判）');
  });

  test('模型選擇器：token-less 家庭跳過 token 檢查＋背景探測 dgx', () {
    final src =
        File('lib/widgets/chat/agent_model_selector.dart').readAsStringSync();
    expect(src.contains("tokenlessLocalFamily"), isTrue,
        reason: 'local/ollama/dgx 一律 token-less');
    expect(src.contains("baseUrlOf('dgx')"), isTrue,
        reason: '背景探測要走 registry 的 dgx URL');
  });

  test('api_service：dgx provider 無鑰匙 placeholder token', () {
    final src = File('lib/services/api_service.dart').readAsStringSync();
    expect(src.contains("provider == 'dgx'"), isTrue,
        reason: 'dgx 免鑰匙（vLLM 無 auth）');
    expect(src.contains('dgx-local'), isTrue, reason: 'placeholder token');
  });

  test('provider profile 種子：dgx_qwen3.8-flash-next（v7）', () {
    final src = File(
            'lib/services/agent_loop/agent_profile_store.dart')
        .readAsStringSync();
    expect(src.contains('_currentSeedVersion = 7'), isTrue,
        reason: '種子版本升級才會覆蓋既有存檔（v7：temp 0.1 穩定化）');
    expect(src.contains("'dgx_qwen3.8-flash-next': ProviderProfile("), isTrue,
        reason: 'q38n 精確 profile 種子');
  });

  test('能力中心：dgx_llm 服務定義', () {
    final src = File(
            'lib/services/capability/service_registry.dart')
        .readAsStringSync();
    expect(src.contains("id: 'dgx_llm'"), isTrue, reason: '能力中心服務定義');
    expect(src.contains("id: 'qwen3.8-flash-next'"), isTrue,
        reason: '模型 id 與 vLLM 實名一致');
  });
}
