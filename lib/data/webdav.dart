import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:xml/xml.dart';

import 'app_version.dart';

class DavCredentials {
  const DavCredentials(this.url, this.username, this.password);
  final String url;
  final String username;
  final String password;
}

class DavResource {
  const DavResource(this.name, this.version);
  final String name;
  final String? version;
}

class DavReadResult {
  const DavReadResult(this.content, this.version);
  final String content;
  final String? version;
}

class DavPreconditionFailedException extends HttpException {
  const DavPreconditionFailedException(super.message, {super.uri});
}

class WebDavClient {
  WebDavClient(DavCredentials credentials)
    : _credentials = credentials,
      _base = _validateBase(credentials.url);

  final DavCredentials _credentials;
  final Uri _base;
  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..idleTimeout = const Duration(seconds: 15)
    ..maxConnectionsPerHost = 6;

  static Uri _validateBase(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        !uri.hasAuthority ||
        (uri.scheme != 'https' && uri.scheme != 'http')) {
      throw const FormatException('请输入完整的 WebDAV http(s) 地址');
    }
    return uri.replace(
      path: uri.path.endsWith('/') ? uri.path : '${uri.path}/',
    );
  }

  Uri url(String path) {
    final safe = path
        .split('/')
        .where((s) => s.isNotEmpty)
        .map(Uri.encodeComponent)
        .join('/');
    return _base.resolve(path.endsWith('/') ? '$safe/' : safe);
  }

  Future<HttpClientResponse> _request(
    String method,
    String path, {
    String? body,
    Map<String, String> headers = const {},
  }) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final response = await _requestOnce(
          method,
          path,
          body: body,
          headers: headers,
        );
        if (attempt == 2 ||
            !{429, 500, 502, 503, 504}.contains(response.statusCode)) {
          return response;
        }
        await response.drain<void>().timeout(const Duration(seconds: 30));
      } on SocketException {
        if (attempt == 2) rethrow;
      } on HttpException {
        if (attempt == 2) rethrow;
      } on TimeoutException {
        if (attempt == 2) rethrow;
      }
      await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
    }
    throw StateError('WebDAV 重试次数已用尽');
  }

  Future<HttpClientResponse> _requestOnce(
    String method,
    String path, {
    String? body,
    Map<String, String> headers = const {},
  }) async {
    final request = await _http
        .openUrl(method, url(path))
        .timeout(const Duration(seconds: 20));
    request.headers.set(
      HttpHeaders.authorizationHeader,
      'Basic ${base64Encode(utf8.encode('${_credentials.username}:${_credentials.password}'))}',
    );
    request.headers.set(
      HttpHeaders.userAgentHeader,
      AppVersion.webDavUserAgent,
    );
    for (final entry in headers.entries) {
      request.headers.set(entry.key, entry.value);
    }
    if (body != null) {
      final bytes = utf8.encode(body);
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    final response = await request.close().timeout(const Duration(seconds: 30));
    return response;
  }

  Future<String?> read(String path) async =>
      (await readWithVersion(path))?.content;

  Future<DavReadResult?> readWithVersion(String path) =>
      _readText('GET', path, action: '读取 $path', missingIsNull: true);

  Future<DavReadResult?> _readText(
    String method,
    String path, {
    required String action,
    String? body,
    Map<String, String> headers = const {},
    bool missingIsNull = false,
  }) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final response = await _request(
        method,
        path,
        body: body,
        headers: headers,
      );
      if (response.statusCode == 404 && missingIsNull) {
        await response.drain<void>();
        return null;
      }
      _check(response, action);
      final etag = response.headers.value(HttpHeaders.etagHeader);
      try {
        final content = await utf8.decodeStream(
          response.timeout(const Duration(seconds: 30)),
        );
        return DavReadResult(
          content,
          etag != null && etag.isNotEmpty ? etag : null,
        );
      } on HttpException {
        if (attempt == 2) rethrow;
      } on SocketException {
        if (attempt == 2) rethrow;
      } on TimeoutException {
        if (attempt == 2) rethrow;
      }
      await Future<void>.delayed(Duration(milliseconds: 400 * (attempt + 1)));
    }
    throw StateError('WebDAV 读取重试次数已用尽');
  }

  static bool isStrongEtag(String? etag) {
    if (etag == null) return false;
    final trimmed = etag.trim();
    if (trimmed.isEmpty) return false;
    return !trimmed.startsWith('W/') && !trimmed.startsWith('w/');
  }

  Future<String?> write(
    String path,
    String body, {
    String? ifMatch,
    bool ifNoneMatch = false,
  }) async {
    final strongIfMatch = isStrongEtag(ifMatch) ? ifMatch!.trim() : null;
    final headers = <String, String>{
      HttpHeaders.contentTypeHeader: 'application/json; charset=utf-8',
      if (strongIfMatch != null)
        HttpHeaders.ifMatchHeader: strongIfMatch
      else if (ifNoneMatch)
        HttpHeaders.ifNoneMatchHeader: '*',
    };
    final response = await _request(
      'PUT',
      path,
      body: body,
      headers: headers,
    );
    final hasConditionalHeader = strongIfMatch != null || ifNoneMatch;
    if (hasConditionalHeader &&
        (response.statusCode == HttpStatus.badRequest ||
            response.statusCode == HttpStatus.notImplemented)) {
      await response.drain<void>();
      return write(path, body);
    }
    if (response.statusCode == HttpStatus.preconditionFailed) {
      await response.drain<void>();
      throw DavPreconditionFailedException(
        '写入 $path 冲突：远端已被其他设备更新（HTTP 412）',
        uri: response.redirects.isEmpty
            ? null
            : response.redirects.last.location,
      );
    }
    _check(response, '写入 $path');
    final etag = response.headers.value(HttpHeaders.etagHeader);
    await response.timeout(const Duration(seconds: 30)).drain<void>();
    return etag != null && etag.isNotEmpty ? etag : null;
  }

  Future<void> ensureDirectory(String path) async {
    var current = '';
    for (final segment in path.split('/').where((s) => s.isNotEmpty)) {
      current = '$current$segment/';
      final response = await _request('MKCOL', current);
      if (![200, 201, 204, 301, 405].contains(response.statusCode)) {
        _check(response, '创建 $current');
      }
      await response.timeout(const Duration(seconds: 30)).drain<void>();
    }
  }

  Future<List<String>> listFiles(String path) async =>
      (await listResources(path)).map((item) => item.name).toList();

  Future<List<DavResource>> listResources(String path) async {
    final xml = (await _readText(
      'PROPFIND',
      path,
      action: '列出 $path',
      body:
          '<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getetag/></d:prop></d:propfind>',
      headers: {
        'Depth': '1',
        HttpHeaders.contentTypeHeader: 'application/xml; charset=utf-8',
      },
    ))!.content;
    final basePath = Uri.decodeComponent(url(path).path)
        .replaceAll(RegExp(r'/$'), '');
    return _parsePropfindXml(xml, basePath);
  }

  static List<DavResource> _parsePropfindXml(String xml, String basePath) {
    final resources = <DavResource>[];
    try {
      final document = XmlDocument.parse(xml);
      final responseElements = document.descendants
          .whereType<XmlElement>()
          .where((e) => e.name.local.toLowerCase() == 'response');
      for (final response in responseElements) {
        String? firstText(String localName) {
          for (final element in response.descendants.whereType<XmlElement>()) {
            if (element.name.local.toLowerCase() == localName) {
              return element.innerText.trim();
            }
          }
          return null;
        }

        final isCollection = response.descendants
            .whereType<XmlElement>()
            .any((e) => e.name.local.toLowerCase() == 'collection');
        if (isCollection) continue;

        final href = firstText('href');
        if (href == null || href.isEmpty) continue;
        final uri = Uri.tryParse(href);
        if (uri == null) continue;
        final resourcePath = Uri.decodeComponent(uri.path);
        if (!resourcePath.startsWith('$basePath/') ||
            resourcePath.endsWith('/')) {
          continue;
        }
        final name = resourcePath.substring(basePath.length + 1);
        if (name.isEmpty || name.contains('/')) continue;
        final etag = firstText('getetag');
        resources.add(
          DavResource(name, etag != null && etag.isNotEmpty ? etag : null),
        );
      }
      return resources;
    } on XmlException {
      return _parsePropfindFallback(xml, basePath);
    }
  }

  static List<DavResource> _parsePropfindFallback(String xml, String basePath) {
    final resources = <DavResource>[];
    final responses = RegExp(
      r'<(?:[\w.-]+:)?response(?:\s[^>]*)?>[\s\S]*?</(?:[\w.-]+:)?response>',
      caseSensitive: false,
    ).allMatches(xml);
    String? property(String block, String name) => RegExp(
      '<(?:[\\w.-]+:)?$name(?:\\s[^>]*)?>([^<]*)</(?:[\\w.-]+:)?$name>',
      caseSensitive: false,
    )
        .firstMatch(block)
        ?.group(1)
        ?.replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&');
    for (final response in responses) {
      final block = response.group(0)!;
      final href = property(block, 'href');
      if (href == null) continue;
      final uri = Uri.tryParse(href);
      if (uri == null) continue;
      final resourcePath = Uri.decodeComponent(uri.path);
      if (!resourcePath.startsWith('$basePath/') ||
          resourcePath.endsWith('/')) {
        continue;
      }
      final name = resourcePath.substring(basePath.length + 1);
      if (name.contains('/')) continue;
      final etag = property(block, 'getetag');
      resources.add(DavResource(name, etag?.isNotEmpty == true ? etag : null));
    }
    return resources;
  }

  void close() => _http.close(force: true);

  static void _check(HttpClientResponse response, String action) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException(
        '$action 失败：HTTP ${response.statusCode}',
        uri: response.redirects.isEmpty
            ? null
            : response.redirects.last.location,
      );
    }
  }
}
