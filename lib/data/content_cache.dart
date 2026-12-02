import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

class ContentCache {
  ContentCache._() : _baseDirectory = null;
  ContentCache.inDirectory(Directory directory) : _baseDirectory = directory;
  static final instance = ContentCache._();
  final Directory? _baseDirectory;
  final Map<String, Future<File?>> _covers = {};
  Future<void> _historyPending = Future<void>.value();

  Future<T> _changeHistory<T>(Future<T> Function() change) {
    final result = _historyPending.then((_) => change());
    _historyPending = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );
    return result;
  }

  Future<Directory> _directory() async {
    final base = _baseDirectory ?? await getApplicationCacheDirectory();
    final directory = Directory(
      '${base.path}${Platform.pathSeparator}mt-content',
    );
    await directory.create(recursive: true);
    return directory;
  }

  String _key(String value) => sha256.convert(utf8.encode(value)).toString();

  Future<File> _searchHistoryFile(String scope) async {
    if (!{'library', 'bangumi'}.contains(scope)) {
      throw ArgumentError.value(scope, 'scope');
    }
    final directory = await _directory();
    return File('${directory.path}${Platform.pathSeparator}search-$scope.json');
  }

  Future<List<String>> searchHistory(String scope) async {
    final file = await _searchHistoryFile(scope);
    if (!await file.exists()) return [];
    try {
      final values = jsonDecode(await file.readAsString());
      if (values is! List) return [];
      return values
          .whereType<String>()
          .where((v) => v.trim().isNotEmpty)
          .take(10)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<String>> addSearchHistory(String scope, String query) async {
    final term = query.trim();
    if (term.isEmpty) return searchHistory(scope);
    return _changeHistory(() async {
      final previous = await searchHistory(scope);
      final next = [
        term,
        ...previous.where((value) => value.toLowerCase() != term.toLowerCase()),
      ].take(10).toList();
      await _writeSearchHistory(scope, next);
      return next;
    });
  }

  Future<List<String>> removeSearchHistory(String scope, String query) async {
    return _changeHistory(() async {
      final next = (await searchHistory(scope))
          .where((value) => value != query)
          .toList();
      await _writeSearchHistory(scope, next);
      return next;
    });
  }

  Future<void> clearSearchHistory(String scope) async {
    return _changeHistory(() async {
      final file = await _searchHistoryFile(scope);
      if (await file.exists()) await file.delete();
    });
  }

  Future<void> _writeSearchHistory(String scope, List<String> values) async {
    final file = await _searchHistoryFile(scope);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(values), flush: true);
    if (Platform.isWindows && await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }

  Future<dynamic> jsonResponse(
    String key,
    Future<dynamic> Function() fetch, {
    Duration lifetime = const Duration(days: 3),
    bool refresh = false,
  }) async {
    final directory = await _directory();
    final file = File(
      '${directory.path}${Platform.pathSeparator}${_key(key)}.json',
    );
    dynamic cached;
    if (await file.exists()) {
      try {
        cached = jsonDecode(await file.readAsString());
        if (!refresh &&
            DateTime.now().difference(await file.lastModified()) < lifetime) {
          return cached;
        }
      } catch (_) {}
    }
    try {
      final value = await fetch();
      await file.writeAsString(jsonEncode(value));
      return value;
    } catch (_) {
      if (cached != null && !refresh) return cached;
      rethrow;
    }
  }

  Future<File?> cover(String url) =>
      _covers.putIfAbsent(url, () => _downloadCover(url));

  Future<File?> _downloadCover(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !{'http', 'https'}.contains(uri.scheme)) return null;
    final directory = await _directory();
    final file = File(
      '${directory.path}${Platform.pathSeparator}${_key(url)}.image',
    );
    if (await file.exists() && await file.length() > 0) return file;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 12));
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      if (response.statusCode != 200 || response.contentLength > 10000000) {
        return null;
      }
      final bytes = await response
          .fold<List<int>>(<int>[], (all, chunk) {
            all.addAll(chunk);
            if (all.length > 10000000) throw const FormatException('封面文件过大');
            return all;
          })
          .timeout(const Duration(seconds: 20));
      if (bytes.isEmpty) return null;
      await file.writeAsBytes(bytes, flush: true);
      return file;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> clear() async {
    await _historyPending;
    _covers.clear();
    final directory = await _directory();
    if (await directory.exists()) await directory.delete(recursive: true);
  }
}
