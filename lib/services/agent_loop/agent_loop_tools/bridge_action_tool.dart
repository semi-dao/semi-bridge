/// BridgeAction 工具——把現有 BridgeActionExecutor 包成 AgentTool
///
/// 7 種 BridgeAction 各自封裝成一個 AgentTool：
/// browse, vision, generate_image, document, desktop_files
/// （generate_music/generate_video 目前 needsProvider，不註冊）

import 'package:dio/dio.dart';

import '../agent_tool.dart';
import '../../bridge_action_executor.dart';
import '../../bridge_adapters/tavily_browser_adapter.dart'
    show verifySearchResults;
import '../../../models/bridge_action.dart';

/// 共用基底：把 BridgeActionExecutor 包成 AgentTool
class _BridgeActionToolBase extends AgentTool {
  final BridgeActionExecutor _executor;
  final BridgeActionType _actionType;
  final String _toolName;
  final String _description;
  final List<AgentToolParamSpec> _paramSpecs;

  _BridgeActionToolBase({
    required BridgeActionExecutor executor,
    required BridgeActionType actionType,
    required String toolName,
    required String description,
    required List<AgentToolParamSpec> paramSpecs,
  })  : _executor = executor,
        _actionType = actionType,
        _toolName = toolName,
        _description = description,
        _paramSpecs = paramSpecs;

  @override
  String get name => _toolName;

  @override
  String get description => _description;

  @override
  List<AgentToolParamSpec> get paramSpecs => _paramSpecs;

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final prompt = args['prompt']?.toString() ?? '';
    if (prompt.isEmpty) {
      return AgentToolResult.failure('prompt 參數為空');
    }

    // [教練 Agent 2026-08-09] 不讓 LLM 指定 provider——LLM 會偏好自己的 provider
    // （例如 gemini 會指定 gemini），但該 provider 可能沒有圖片生成能力。
    // 讓 CapabilityRouter 自動選最佳 adapter。
    final action = BridgeAction(
      type: _actionType,
      prompt: prompt,
    );

    try {
      final result = await _executor.execute(action);
      if (result.status == BridgeActionStatus.completed) {
        return AgentToolResult.success(
          result.message,
          mediaUrl: result.mediaUrl,
          metadata: result.metadata,
        );
      } else if (result.status == BridgeActionStatus.needsProvider) {
        return AgentToolResult.failure(
          '服務未設定：${result.message}',
        );
      } else if (result.status == BridgeActionStatus.needsConfirmation) {
        return AgentToolResult.failure(
          '需要使用者確認：${result.message}',
        );
      } else {
        return AgentToolResult.failure(result.message);
      }
    } catch (e) {
      return AgentToolResult.failure(e.toString());
    }
  }
}

/// 網頁搜尋
///
/// [2026-12-28 web_search 證據鏈] 拿到搜尋結果後**回抓原頁驗證**——前 3 個 URL
/// 各 GET 一次（dio，10s timeout），去標籤取前 600 字。回抓結果寫進
/// metadata（`evidenceVerified`／`verifiedCount`／`verifiedSources`），並把
/// 成功的摘錄附進餵給 LLM 的 content——模型真的「看過原頁」而非只讀搜尋摘要。
/// 來源相容：Tavily `metadata['results']` ／ OpenAI `metadata['searchSources']`。
/// 回抓失敗不影響工具成功（搜尋本身成功）；只是 evidenceVerified=false。
class BrowseTool extends _BridgeActionToolBase {
  BrowseTool(
    BridgeActionExecutor executor, {
    Dio? dio,
    Duration fetchTimeout = const Duration(seconds: 10),
    int verifyLimit = 3,
    int excerptChars = 600,
  }) : _dio = dio ?? Dio(),
       _fetchTimeout = fetchTimeout,
       _verifyLimit = verifyLimit,
       _excerptChars = excerptChars,
       super(
         executor: executor,
         actionType: BridgeActionType.browse,
         toolName: 'web_search',
         description: '搜尋網路資訊。用於查詢最新消息、事實查證、尋找資料。',
         paramSpecs: [
           AgentToolParamSpec(
             name: 'query',
             description: '搜尋關鍵字',
             required: true,
           ),
         ],
       );

  final Dio _dio;
  final Duration _fetchTimeout;
  final int _verifyLimit;
  final int _excerptChars;

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final query = args['query']?.toString() ?? args['prompt']?.toString() ?? '';
    final result = await super.execute({
      'prompt': query,
      if (args['provider'] != null) 'provider': args['provider'],
    });
    if (!result.success) return result;

    // ── 證據鏈：回抓原頁 ──
    final meta = Map<String, dynamic>.from(result.metadata ?? const {});
    final sources = _collectSources(meta);
    if (sources.isEmpty) {
      meta['evidenceVerified'] = false;
      meta['verifiedCount'] = 0;
      return AgentToolResult.success(
        result.content,
        mediaUrl: result.mediaUrl,
        metadata: meta,
      );
    }
    List<Map<String, dynamic>> verified;
    try {
      verified = await verifySearchResults(
        _dio,
        sources,
        limit: _verifyLimit,
        timeout: _fetchTimeout,
        maxChars: _excerptChars,
      );
    } catch (_) {
      verified = [for (final s in sources) {...s, 'verified': false}];
    }
    final ok = verified.where((v) => v['verified'] == true).toList();
    meta['verifiedSources'] = verified;
    meta['verifiedCount'] = ok.length;
    meta['evidenceVerified'] = ok.isNotEmpty;

    final content = ok.isEmpty
        ? result.content
        : '${result.content}\n\n'
              '【已回抓原頁驗證（${ok.length} 筆）】\n'
              '${ok.map((v) => _formatVerifiedSource(v)).join('\n')}';

    return AgentToolResult.success(
      content,
      mediaUrl: result.mediaUrl,
      metadata: meta,
    );
  }

  /// [2026-12-28 page-freshness→模型可讀] 把每筆回抓結果組成模型看得懂的一行。
  /// 病例 E3 重考：stale/publishedAt 只放 metadata 模型看不到 → 它照抄「今天 7/1 高溫 35℃」。
  /// 這裡把日期與新舊寫進 content：有出版日就標「發布 YYYY-MM-DD（N 天前）」，
  /// stale 的加「⚠️ 舊聞」；沒日期的不標（即時頁無日期仍過關）。
  static String _formatVerifiedSource(Map<String, dynamic> v, {DateTime? now}) {
    final title = v['title']?.toString().trim() ?? '';
    final url = v['url']?.toString().trim() ?? '';
    final excerpt = (v['excerpt'] as String?)?.replaceAll('\n', ' ') ?? '';
    final headline = title.isEmpty ? url : title;
    final pubRaw = v['publishedAt']?.toString();
    if (pubRaw == null || pubRaw.isEmpty) return '· $headline\n  $excerpt';
    final pub = DateTime.tryParse(pubRaw);
    if (pub == null) return '· $headline\n  $excerpt';
    final today = now ?? DateTime.now();
    final days = today.difference(pub).inDays;
    final date = '${pub.year}-${pub.month.toString().padLeft(2, '0')}-${pub.day.toString().padLeft(2, '0')}';
    final stale = v['stale'] == true || days > 7;
    final tag = stale ? '⚠️ 舊聞（${days}天前）' : (days <= 0 ? '今天' : '${days}天前');
    return '· $headline [發布 $date $tag]\n  $excerpt';
  }

  /// 從 adapter metadata 萃取 `{title,url}` 清單（Tavily／OpenAI 兩形）。
  static List<Map<String, dynamic>> _collectSources(
    Map<String, dynamic> meta,
  ) {
    final out = <Map<String, dynamic>>[];
    void addFrom(List? raw) {
      if (raw is! List) return;
      for (final r in raw) {
        if (r is! Map) continue;
        final url = r['url']?.toString().trim() ?? '';
        if (url.isEmpty) continue;
        out.add({
          'title': r['title']?.toString().trim() ?? '',
          'url': url,
        });
      }
    }

    addFrom(meta['results']); // Tavily
    addFrom(meta['searchSources']); // OpenAI url_citation
    return out;
  }
}

/// 圖片辨識
class VisionTool extends _BridgeActionToolBase {
  VisionTool(BridgeActionExecutor executor)
      : super(
          executor: executor,
          actionType: BridgeActionType.vision,
          toolName: 'image_recognition',
          description: '辨識圖片內容。用於分析使用者上傳的圖片。',
          paramSpecs: [
            AgentToolParamSpec(
              name: 'prompt',
              description: '要對圖片提出的問題或描述需求',
              required: true,
            ),
          ],
        );
}

/// 圖片生成
class GenerateImageTool extends _BridgeActionToolBase {
  GenerateImageTool(BridgeActionExecutor executor)
      : super(
          executor: executor,
          actionType: BridgeActionType.generateImage,
          toolName: 'generate_image',
          description: '生成圖片。用於畫圖、設計、視覺創作。',
          paramSpecs: [
            AgentToolParamSpec(
              name: 'prompt',
              description: '圖片描述',
              required: true,
            ),
            AgentToolParamSpec(
              name: 'provider',
              description: '圖片生成服務商（如 openai, replicate）',
            ),
          ],
        );
}

/// 文件產出
class DocumentTool extends _BridgeActionToolBase {
  DocumentTool(BridgeActionExecutor executor)
      : super(
          executor: executor,
          actionType: BridgeActionType.document,
          toolName: 'create_document',
          description: '產出文件或報告。用於整理資訊成文件格式。',
          paramSpecs: [
            AgentToolParamSpec(
              name: 'prompt',
              description: '文件內容描述',
              required: true,
            ),
          ],
        );
}

/// 桌面檔案管理
class DesktopFilesTool extends _BridgeActionToolBase {
  DesktopFilesTool(BridgeActionExecutor executor)
      : super(
          executor: executor,
          actionType: BridgeActionType.desktopFiles,
          toolName: 'desktop_files',
          description: '掃描和管理桌面檔案。用於整理本地檔案、查看檔案分類。',
          paramSpecs: [
            AgentToolParamSpec(
              name: 'prompt',
              description: '檔案管理需求描述',
              required: true,
            ),
          ],
        );
}
