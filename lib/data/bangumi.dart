import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'bangumi_error.dart';
import 'content_cache.dart';

class BangumiSubject {
  const BangumiSubject({
    required this.id,
    required this.title,
    required this.originalTitle,
    required this.summary,
    required this.coverUrl,
    required this.type,
    required this.episodeCount,
    this.platform = '',
  });
  final int id, type, episodeCount;
  final String title, originalTitle, summary, coverUrl, platform;
  bool get isOva =>
      type == 2 && {'OVA', 'OAD'}.contains(platform.trim().toUpperCase());

  factory BangumiSubject.fromJson(Map<String, dynamic> json) {
    final images = json['images'] as Map? ?? const {};
    final name = json['name'] as String? ?? '';
    final cn = json['name_cn'] as String? ?? '';
    final platform = json['platform'] is String
        ? json['platform'] as String
        : '';
    final total = (json['total_episodes'] as num?)?.toInt() ?? 0;
    final aired = (json['eps'] as num?)?.toInt() ?? 0;
    return BangumiSubject(
      id: (json['id'] as num).toInt(),
      title: cn.isEmpty ? name : cn,
      originalTitle: name,
      summary: json['summary'] as String? ?? '',
      coverUrl: (images['large'] ?? images['common'] ?? images['medium'] ?? '')
          .toString()
          .replaceFirst('http://lain.bgm.tv/', 'https://lain.bgm.tv/'),
      type: (json['type'] as num?)?.toInt() ?? 2,
      platform: platform,
      episodeCount: platform == '剧场版' && aired > 0
          ? aired
          : total > 0
          ? total
          : aired,
    );
  }
}

class BangumiClient {
  BangumiClient({this.token = '', Uri? apiBase})
    : apiBase = apiBase ?? Uri.parse('https://api.bgm.tv');
  final String token;
  final Uri apiBase;
  String get _cacheScope => token.isEmpty
      ? 'public'
      : 'account:${sha256.convert(utf8.encode(token)).toString().substring(0, 16)}';

  Future<dynamic> _request(String method, String path, [String? body]) async {
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await http.openUrl(method, apiBase.resolve(path));
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'MRecorder/1.4.2 (https://github.com/M0ries/MRecorder)',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token.isNotEmpty && path.startsWith('/v0/')) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(body);
      }
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode != 200) {
        await response.drain<void>();
        throw BangumiRequestException(response.statusCode);
      }
      return jsonDecode(await utf8.decodeStream(response));
    } finally {
      http.close(force: true);
    }
  }

  Future<List<BangumiSubject>> search(String keyword) async {
    if (keyword.trim().isEmpty) return const [];
    final term = keyword.trim();
    final result = await ContentCache.instance.jsonResponse(
      'bangumi-search-v2:$_cacheScope:$term',
      () => searchFresh(term),
      lifetime: const Duration(minutes: 15),
    );
    final data = result as List;
    return data
        .map(
          (e) => BangumiSubject.fromJson(Map<String, dynamic>.from(e as Map)),
        )
        .toList();
  }

  Future<List<dynamic>> searchFresh(String term) async {
    try {
      final result = await _request(
        'POST',
        '/v0/search/subjects?limit=20',
        jsonEncode({
          'keyword': term,
          'sort': 'match',
          'filter': {
            'type': [2, 6],
          },
        }),
      );
      return (result['data'] as List? ?? const []);
    } on BangumiRequestException catch (error) {
      if (!error.isTemporary) rethrow;
      final results = <dynamic>[];
      for (final type in [2, 6]) {
        final path =
            '/search/subject/${Uri.encodeComponent(term)}?type=$type&responseGroup=large&max_results=20';
        final legacy = await _request('GET', path) as Map;
        results.addAll(legacy['list'] as List? ?? const []);
      }
      return results;
    }
  }

  Future<BangumiSubject> detail(int id, {bool refresh = false}) async {
    final result = await ContentCache.instance.jsonResponse(
      'bangumi-detail:$_cacheScope:$id',
      () => detailFresh(id),
      refresh: refresh,
    );
    return BangumiSubject.fromJson(Map<String, dynamic>.from(result as Map));
  }

  Future<dynamic> detailFresh(int id) async {
    try {
      return await _request('GET', '/v0/subjects/$id');
    } on BangumiRequestException catch (error) {
      if (!error.isTemporary) rethrow;
      return _request('GET', '/subject/$id?responseGroup=large');
    }
  }
}
