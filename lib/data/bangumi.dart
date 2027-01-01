import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'app_version.dart';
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
    this.tags = const [],
    this.studios = const [],
    this.airDate = '',
    this.score,
    this.rank,
  });
  final int id, type, episodeCount;
  final String title, originalTitle, summary, coverUrl, platform;
  final List<String> tags;
  final List<String> studios;
  final String airDate;
  final double? score;
  final int? rank;
  bool get isOva =>
      type == 2 && {'OVA', 'OAD'}.contains(platform.trim().toUpperCase());

  static const Set<String> _noiseWords = {
    'tv',
    'ova',
    'oad',
    'web',
    'ona',
    'movie',
    'sp',
    'tv动画',
    '剧场版',
    '动画',
    'anime',
    '番剧',
    '日漫',
    '日本动画',
    '新番',
    '连载',
    '完结',
    '日本',
    '中国',
    '国产',
    '美国',
    '欧美',
    '未确定',
    '待定',
    '未上映',
    'b站',
    'bilibili',
  };

  static final RegExp _temporalTagPattern = RegExp(
    r'^(\d{2,4}\s*年?(\s*\d{1,2}\s*月)?(\s*[春夏秋冬]|\s*新番|\s*番)?|\d{1,2}\s*月(\s*[春夏秋冬]|\s*新番|\s*番)?|\d{2,4}s|\d{2}年代)$',
    caseSensitive: false,
  );

  static final RegExp _numericOnlyPattern = RegExp(r'^[\d\s./-]+$');

  static bool isNoiseBangumiTag(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty || clean.length > 18) return true;
    if (clean.length == 1 && RegExp(r'^[0-9a-zA-Z]$').hasMatch(clean)) {
      return true;
    }
    final lower = clean.toLowerCase();
    if (_noiseWords.contains(lower)) return true;
    if (_temporalTagPattern.hasMatch(clean)) return true;
    if (_numericOnlyPattern.hasMatch(clean)) return true;
    return false;
  }

  static List<String> extractValidTags(dynamic rawTags, {int limit = 8}) {
    if (rawTags is! List || rawTags.isEmpty) return const [];
    final indexed = <({String name, int count, int index})>[];
    for (var i = 0; i < rawTags.length; i++) {
      final item = rawTags[i];
      String name = '';
      int count = 1;
      if (item is Map) {
        name = (item['name'] ?? '').toString().trim();
        final rawCount = (item['count'] as num?)?.toInt();
        if (rawCount != null) {
          if (rawCount <= 0) continue;
          count = rawCount;
        }
      } else if (item is String) {
        name = item.trim();
      }
      if (name.isEmpty || isNoiseBangumiTag(name)) continue;
      indexed.add((name: name, count: count, index: i));
    }
    indexed.sort((a, b) {
      final byCount = b.count.compareTo(a.count);
      return byCount != 0 ? byCount : a.index.compareTo(b.index);
    });
    final seen = <String>{};
    final result = <String>[];
    for (final entry in indexed) {
      if (seen.add(entry.name.toLowerCase())) {
        result.add(entry.name);
        if (result.length >= limit) break;
      }
    }
    return result;
  }

  static List<String> extractStudios(dynamic rawInfobox) {
    if (rawInfobox is! List || rawInfobox.isEmpty) return const [];
    const targetKeys = {'动画制作', '制作公司'};
    const placeholders = {'-', '—', '无', '不明', '未知', '待定'};
    final rawValues = <String>[];
    for (final item in rawInfobox) {
      if (item is! Map) continue;
      final key = (item['key'] ?? '').toString().trim();
      if (!targetKeys.contains(key)) continue;
      final value = item['value'];
      if (value is String) {
        rawValues.add(value);
      } else if (value is List) {
        for (final entry in value) {
          if (entry is Map) {
            rawValues.add((entry['v'] ?? '').toString());
          } else if (entry != null) {
            rawValues.add(entry.toString());
          }
        }
      }
    }
    final seen = <String>{};
    final studios = <String>[];
    for (final raw in rawValues) {
      final stripped = raw.replaceAll(RegExp(r'[（(][^）)]*[）)]'), ' ');
      for (final part in stripped.split(
        RegExp(r'[×✕/／、,&＆;；]|\s+[xX]\s+'),
      )) {
        final studio = part.trim();
        if (studio.isEmpty || placeholders.contains(studio)) continue;
        if (seen.add(studio.toLowerCase())) {
          studios.add(studio);
        }
      }
    }
    return studios;
  }

  factory BangumiSubject.fromJson(Map<String, dynamic> json) {
    final images = json['images'] as Map? ?? const {};
    final name = json['name'] as String? ?? '';
    final cn = json['name_cn'] as String? ?? '';
    final platform = json['platform'] is String
        ? json['platform'] as String
        : '';
    final total = (json['total_episodes'] as num?)?.toInt() ?? 0;
    final aired = (json['eps'] as num?)?.toInt() ?? 0;
    final rating = json['rating'] is Map ? json['rating'] as Map : const {};
    final rawScore =
        (rating['score'] as num?)?.toDouble() ??
        (json['score'] as num?)?.toDouble();
    final rawRank =
        (rating['rank'] as num?)?.toInt() ?? (json['rank'] as num?)?.toInt();
    final rawDate = (json['date'] ?? json['air_date']);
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
      tags: extractValidTags(json['tags']),
      studios: extractStudios(json['infobox']),
      airDate: rawDate is String ? rawDate.trim() : '',
      score: rawScore != null && rawScore > 0 ? rawScore : null,
      rank: rawRank != null && rawRank > 0 ? rawRank : null,
    );
  }
}

class BangumiRelatedSubject {
  const BangumiRelatedSubject({
    required this.id,
    required this.type,
    required this.relation,
    required this.title,
    required this.originalTitle,
    this.coverUrl = '',
  });

  final int id;
  final int type;
  final String relation;
  final String title;
  final String originalTitle;
  final String coverUrl;

  factory BangumiRelatedSubject.fromJson(Map<String, dynamic> json) {
    final images = json['images'] as Map? ?? const {};
    final name = (json['name'] ?? '').toString();
    final cn = (json['name_cn'] ?? '').toString();
    return BangumiRelatedSubject(
      id: (json['id'] as num).toInt(),
      type: (json['type'] as num?)?.toInt() ?? 2,
      relation: (json['relation'] ?? '').toString().trim(),
      title: cn.isEmpty ? name : cn,
      originalTitle: name,
      coverUrl: (images['large'] ?? images['common'] ?? images['medium'] ?? '')
          .toString()
          .replaceFirst('http://lain.bgm.tv/', 'https://lain.bgm.tv/'),
    );
  }
}

class BangumiClient {
  BangumiClient({this.token = '', Uri? apiBase})
    : apiBase = apiBase ?? Uri.parse('https://api.bgm.tv');
  final String token;
  final Uri apiBase;
  static final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12);

  String get _cacheScope => token.isEmpty
      ? 'public'
      : 'account:${sha256.convert(utf8.encode(token)).toString().substring(0, 16)}';

  Future<dynamic> _request(String method, String path, [String? body]) async {
    final request = await _http.openUrl(method, apiBase.resolve(path));
    request.headers.set(
      HttpHeaders.userAgentHeader,
      AppVersion.userAgent,
    );
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (token.isNotEmpty && path.startsWith('/v0/')) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    if (body != null) {
      final bytes = utf8.encode(body);
      request.headers.contentType = ContentType.json;
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    final response = await request.close().timeout(
      const Duration(seconds: 20),
    );
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw BangumiRequestException(response.statusCode);
    }
    return jsonDecode(await utf8.decodeStream(response));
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

  Future<List<BangumiRelatedSubject>> relations(
    int id, {
    bool refresh = false,
  }) async {
    final result = await ContentCache.instance.jsonResponse(
      'bangumi-relations:$_cacheScope:$id',
      () => relationsFresh(id),
      refresh: refresh,
    );
    final list = result is List ? result : const [];
    return list
        .whereType<Map>()
        .map(
          (item) =>
              BangumiRelatedSubject.fromJson(Map<String, dynamic>.from(item)),
        )
        .toList();
  }

  Future<List<dynamic>> relationsFresh(int id) async {
    final result = await _request('GET', '/v0/subjects/$id/subjects');
    return result is List ? result : const [];
  }
}
