// github_lookup_tool.dart
// [2026-12-28 github-lookup] Blue 令：agent 要能查 repo 內部資源
//
// 讓 Agent 查 GitHub 公開 repo 資源——輸入 owner/repo 抓 README、目錄樹、
// 最新 release；或輸入關鍵字搜 repo。免 key，走 GitHub 公開 API
//（未認證額度 60 次/小時，用罄時誠實回報 reset 時間）。
//
// 設計決策：
// - 唯讀、冪等——列入 AgentSafety.interruptSafeTools
// - 回傳「人話＋結構文字」，不把 JSON dump 餵給 LLM
// - HTTP 走 dio（pubspec 既有），timeout 15s，User-Agent 'bridge-app'
//  （GitHub API 必帶 UA，否則 403）
// - 測試接縫：建構子可注入 Dio（測試掛 fake HttpClientAdapter）

import 'package:dio/dio.dart';

import '../agent_tool.dart';

/// 解析後的 repo 座標
class GithubRepoRef {
  final String owner;
  final String repo;
  const GithubRepoRef(this.owner, this.repo);
  String get slug => '$owner/$repo';
}

class GithubLookupTool extends AgentTool {
  /// 注入點：測試掛 fake adapter；生產用預設 dio
  final Dio _dio;

  GithubLookupTool({Dio? dio})
      : _dio = dio ??
            (Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 15),
              headers: {
                'User-Agent': 'bridge-app',
                'Accept': 'application/vnd.github+json',
              },
            )));

  static const String apiBase = 'https://api.github.com';

  /// 推定值（未經實測校準）：README 截斷長度
  static const int readmeMaxChars = 4000;

  /// 推定值：release body 截斷長度
  static const int releaseBodyMaxChars = 800;

  /// 推定值：search 每頁筆數
  static const int searchPerPage = 5;

  @override
  String get name => 'github_lookup';

  @override
  String get description =>
      '查 GitHub repo 資源：輸入 owner/repo 抓 README、目錄樹、最新 release；'
      '或輸入關鍵字搜 repo。免 key，走公開 API。';

  @override
  List<AgentToolParamSpec> get paramSpecs => const [
        AgentToolParamSpec(
          name: 'repo',
          description: 'owner/repo 或 GitHub URL（search 模式可省）',
          required: false,
        ),
        AgentToolParamSpec(
          name: 'mode',
          description: 'readme | tree | release | search',
          required: false,
          defaultValue: 'readme',
        ),
        AgentToolParamSpec(
          name: 'path',
          description: 'tree 模式的子目錄（預設根目錄）',
          required: false,
          defaultValue: '',
        ),
        AgentToolParamSpec(
          name: 'query',
          description: 'search 模式關鍵字',
          required: false,
        ),
      ];

  @override
  Future<AgentToolResult> execute(Map<String, dynamic> args) async {
    final mode = (args['mode']?.toString().trim().isNotEmpty == true)
        ? args['mode'].toString().trim()
        : 'readme';
    final repoRaw = args['repo']?.toString().trim() ?? '';
    final path = (args['path']?.toString() ?? '').trim();
    final query = (args['query']?.toString() ?? '').trim();

    try {
      switch (mode) {
        case 'search':
          return await _search(query);
        case 'readme':
        case 'tree':
        case 'release':
          final parsed = parseRepo(repoRaw);
          if (parsed == null) {
            return AgentToolResult.failure(
              '無法辨識 repo「$repoRaw」。請給 owner/repo（例 flutter/flutter）'
              '或 https://github.com/owner/repo 形式的網址。',
              toolName: name,
            );
          }
          switch (mode) {
            case 'readme':
              return await _readme(parsed);
            case 'tree':
              return await _tree(parsed, path);
            default:
              return await _release(parsed);
          }
        default:
          return AgentToolResult.failure(
            '未知 mode「$mode」，可用：readme | tree | release | search',
            toolName: name,
          );
      }
    } on DioException catch (e) {
      return _handleDioError(e);
    } catch (e) {
      return AgentToolResult.failure('查詢 GitHub 失敗：$e', toolName: name);
    }
  }

  // ─── 解析 ───────────────────────────────────────────────────────────────

  /// 接受 'owner/repo' 或 'https://github.com/owner/repo/...'（取前兩段）。
  /// 非 GitHub 網址（如 gitlab）→ null。
  ///
  /// 靜態方法：測試可直接呼叫，不必打網路。
  static GithubRepoRef? parseRepo(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return null;

    String? owner;
    String? repoName;

    if (s.startsWith('http://') || s.startsWith('https://')) {
      // 網址形式：只認 github.com
      final m = RegExp(
        r'^https?://(?:www\.)?github\.com/([^/\s?#]+)/([^/\s?#]+)',
        caseSensitive: false,
      ).firstMatch(s);
      if (m == null) return null;
      owner = m.group(1);
      repoName = m.group(2);
    } else {
      // 純 slug 形式：取前兩段（後面可能跟 '/tree/...' 等片段，忽略）
      final parts = s.split('/');
      if (parts.length < 2 || parts[0].isEmpty || parts[1].isEmpty) {
        return null;
      }
      owner = parts[0];
      repoName = parts[1];
    }

    var r = repoName!;
    if (r.endsWith('.git')) r = r.substring(0, r.length - 4);
    if (r.isEmpty) return null;
    return GithubRepoRef(owner!, r);
  }

  // ─── 四種 mode ──────────────────────────────────────────────────────────

  Future<AgentToolResult> _readme(GithubRepoRef r) async {
    final res = await _dio.get(
      '$apiBase/repos/${r.slug}/readme',
      // README 是 markdown 原文——強制 plain，避免 dio 預設 transformer
      // 看到 content-type 含 "json"（如 vnd.github.raw+json）就嘗試 JSON
      // 解碼而炸 FormatException。
      options: Options(
        headers: {'Accept': 'application/vnd.github.raw'},
        responseType: ResponseType.plain,
      ),
    );
    final raw = res.data?.toString() ?? '';
    final truncated = raw.length > readmeMaxChars;
    final text = truncated
        ? '${raw.substring(0, readmeMaxChars)}\n\n(已截斷)'
        : raw;
    return AgentToolResult.success(
      '# ${r.slug} README\n\n$text',
      metadata: {
        'mode': 'readme',
        'repo': r.slug,
        'truncated': truncated,
        'rateRemaining': _rateRemaining(res),
      },
    );
  }

  Future<AgentToolResult> _tree(GithubRepoRef r, String path) async {
    var cleanPath = path;
    while (cleanPath.startsWith('/')) {
      cleanPath = cleanPath.substring(1);
    }
    while (cleanPath.endsWith('/')) {
      cleanPath = cleanPath.substring(0, cleanPath.length - 1);
    }
    final encoded = cleanPath.isEmpty
        ? ''
        : '/${cleanPath.split('/').map(Uri.encodeComponent).join('/')}';
    final res = await _dio.get('$apiBase/repos/${r.slug}/contents$encoded');
    final data = res.data;
    if (data is! List) {
      return AgentToolResult.failure(
        '「${r.slug}」的 /$cleanPath 不是目錄（可能是檔案，請改查上一層）。',
        toolName: name,
      );
    }
    final lines = <String>[];
    for (final item in data) {
      if (item is! Map) continue;
      final type = item['type']?.toString() ?? '?';
      final name = item['name']?.toString() ?? '?';
      final size = item['size'];
      final sizeText = (type == 'file' && size is int) ? '  (${_humanSize(size)})' : '';
      final suffix = type == 'dir' ? '/' : '';
      lines.add('- [$type] $name$suffix$sizeText');
    }
    final shownPath = cleanPath.isEmpty ? '/' : '/$cleanPath';
    final header = '# ${r.slug} 目錄樹 $shownPath\n\n';
    final body = lines.isEmpty ? '（此目錄為空）' : lines.join('\n');
    return AgentToolResult.success(
      header + body,
      metadata: {
        'mode': 'tree',
        'repo': r.slug,
        'truncated': false,
        'rateRemaining': _rateRemaining(res),
      },
    );
  }

  String _humanSize(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '$bytes B';
  }

  Future<AgentToolResult> _release(GithubRepoRef r) async {
    final res = await _dio.get('$apiBase/repos/${r.slug}/releases/latest');
    final data = res.data;
    if (data is! Map) {
      return AgentToolResult.failure('回應格式非預期（release）', toolName: name);
    }
    final tag = data['tag_name']?.toString() ?? '?';
    final published = data['published_at']?.toString() ?? '?';
    final body = data['body']?.toString() ?? '';
    final truncated = body.length > releaseBodyMaxChars;
    final bodyText = truncated
        ? '${body.substring(0, releaseBodyMaxChars)}\n\n(已截斷)'
        : (body.isEmpty ? '（無 release note）' : body);
    final sb = StringBuffer()
      ..writeln('# ${r.slug} 最新 release')
      ..writeln()
      ..writeln('tag: $tag')
      ..writeln('published: $published')
      ..writeln()
      ..write(bodyText);
    return AgentToolResult.success(
      sb.toString(),
      metadata: {
        'mode': 'release',
        'repo': r.slug,
        'truncated': truncated,
        'rateRemaining': _rateRemaining(res),
      },
    );
  }

  // ─── search ─────────────────────────────────────────────────────────────

  Future<AgentToolResult> _search(String query) async {
    if (query.isEmpty) {
      return AgentToolResult.failure(
        'search 模式需要 query 參數（關鍵字）。',
        toolName: name,
      );
    }
    final res = await _dio.get(
      '$apiBase/search/repositories',
      queryParameters: {
        'q': query,
        'sort': 'stars',
        'per_page': searchPerPage,
      },
    );
    final data = res.data;
    final items = (data is Map ? data['items'] : null);
    final lines = <String>[];
    var i = 1;
    if (items is List) {
      for (final it in items) {
        if (it is! Map) continue;
        final fullName = it['full_name']?.toString() ?? '?';
        final stars = it['stargazers_count'] ?? 0;
        final desc = (it['description']?.toString() ?? '').trim();
        final url = it['html_url']?.toString() ?? '';
        final descText = desc.isEmpty ? '（無描述）' : desc;
        lines.add('$i. $fullName  ⭐$stars\n   $descText\n   $url');
        i++;
      }
    }
    final header = '# GitHub 搜尋「$query」（依星數排序，前 $searchPerPage 筆）\n\n';
    final body = lines.isEmpty ? '（沒有找到符合的 repo）' : lines.join('\n\n');
    return AgentToolResult.success(
      header + body,
      metadata: {
        'mode': 'search',
        'repo': null,
        'truncated': false,
        'rateRemaining': _rateRemaining(res),
      },
    );
  }

  // ─── 錯誤處理 ───────────────────────────────────────────────────────────

  int? _rateRemaining(Response<dynamic> res) {
    final v = res.headers.value('x-ratelimit-remaining');
    return v == null ? null : int.tryParse(v);
  }

  /// 403 且 x-ratelimit-remaining=0 → 額度用罄，換算 reset 時間
  /// 404 → repo 不存在或私有（search 模式則是 API 路徑問題，同樣誠實回報）
  AgentToolResult _handleDioError(DioException e) {
    final status = e.response?.statusCode ?? 0;
    final headers = e.response?.headers;

    if (status == 403) {
      final remaining = headers?.value('x-ratelimit-remaining');
      if (remaining == '0') {
        final resetEpoch =
            int.tryParse(headers?.value('x-ratelimit-reset') ?? '') ?? 0;
        final resetTime = resetEpoch > 0
            ? DateTime.fromMillisecondsSinceEpoch(resetEpoch * 1000)
            : null;
        var mins = resetTime == null
            ? 0
            : resetTime.difference(DateTime.now()).inSeconds / 60;
        if (mins < 1) mins = 1;
        if (mins > 60) mins = 60;
        final when = resetTime == null ? '稍後' : '約 ${mins.ceil()} 分鐘後';
        return AgentToolResult.failure(
          'GitHub API 額度用罄（未認證每小時 60 次），$when再試。',
          toolName: name,
        );
      }
    }

    if (status == 404) {
      return AgentToolResult.failure(
        'GitHub 回 404：repo 不存在或私有（或該資源不存在，例如無 release）。',
        toolName: name,
      );
    }

    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return AgentToolResult.failure(
        '連線 GitHub API 逾時（15 秒），請稍後再試。',
        toolName: name,
      );
    }

    return AgentToolResult.failure(
      'GitHub API 錯誤（HTTP $status）：${e.response?.statusMessage ?? e.message}',
      toolName: name,
    );
  }
}
