import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../model/watch_entry.dart';
import 'app_version.dart';
import 'bangumi.dart';
import 'bangumi_error.dart';
import 'journal_store.dart';

enum BangumiConflictResolution { keepUnresolved, preferLocal, preferBangumi }

class BangumiSyncResult {
  const BangumiSyncResult(
    this.imported,
    this.uploaded,
    this.conflicts,
    this.skipped,
  );
  final int imported, uploaded, conflicts, skipped;
}

class BangumiPersonalClient {
  BangumiPersonalClient(this.token, {Uri? apiBase})
    : apiBase = apiBase ?? Uri.parse('https://api.bgm.tv');
  final String token;
  final Uri apiBase;
  static final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12);

  Future<dynamic> request(
    String method,
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final readable = method == 'GET';
    for (var attempt = 0; ; attempt++) {
      try {
        return await _requestOnce(method, path, body);
      } on BangumiRequestException catch (error) {
        if (!readable || !error.isTemporary || attempt >= 2) rethrow;
      } on SocketException {
        if (!readable || attempt >= 2) rethrow;
      } on HttpException {
        if (!readable || attempt >= 2) rethrow;
      } on TimeoutException {
        if (!readable || attempt >= 2) rethrow;
      }
      await Future<void>.delayed(
        Duration(milliseconds: attempt == 0 ? 350 : 900),
      );
    }
  }

  Future<dynamic> _requestOnce(
    String method,
    String path,
    Map<String, dynamic>? body,
  ) async {
    final req = await _http.openUrl(method, apiBase.resolve(path));
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    req.headers.set(
      HttpHeaders.userAgentHeader,
      AppVersion.userAgent,
    );
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (body != null) {
      // Send a fixed-length JSON body. Some gateways reject Dart's default
      // chunked transfer framing for authenticated collection writes.
      final bytes = utf8.encode(jsonEncode(body));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.contentLength = bytes.length;
      req.add(bytes);
    }
    final response = await req.close().timeout(const Duration(seconds: 25));
    final content = await utf8
        .decodeStream(response)
        .timeout(const Duration(seconds: 25));
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw StateError('Bangumi 授权失败，请检查令牌和收藏权限');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw BangumiRequestException(
        response.statusCode,
        operation: '$method ${apiBase.resolve(path).path}',
      );
    }
    return content.isEmpty ? null : jsonDecode(content);
  }

  Future<String> username() async {
    final data = Map<String, dynamic>.from(
      await request('GET', '/v0/me') as Map,
    );
    final username = (data['username'] ?? '').toString();
    if (username.isEmpty) throw StateError('Bangumi 没有返回用户名');
    return username;
  }

  Future<List<Map<String, dynamic>>> collections(String username) async {
    final all = <Map<String, dynamic>>[];
    for (var offset = 0; ; offset += 100) {
      final data = Map<String, dynamic>.from(
        await request(
          'GET',
          '/v0/users/${Uri.encodeComponent(username)}/collections?limit=100&offset=$offset',
        ) as Map,
      );
      final page = (data['data'] as List? ?? const [])
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
      all.addAll(page);
      final total = (data['total'] as num?)?.toInt();
      if (page.length < 100 || (total != null && all.length >= total)) break;
    }
    return all;
  }

  Future<void> update(int id, Map<String, dynamic> changes) async {
    if (changes.isEmpty) return;
    await request('POST', '/v0/users/-/collections/$id', changes);
  }

  /// Bangumi does not allow writing anime ep_status directly. Mark only newly
  /// watched main episodes by sequential order, paginating beyond 200 episodes
  /// and supporting second-season sort numbers (e.g. 13..24).
  Future<bool> markWatchedThrough(int id, int from, int through) async {
    if (through <= from) return true;
    final all = <Map<String, dynamic>>[];
    const pageSize = 200;
    for (var offset = 0; ; offset += pageSize) {
      final response = Map<String, dynamic>.from(
        await request(
          'GET',
          '/v0/episodes?subject_id=$id&type=0&limit=$pageSize&offset=$offset',
        ) as Map,
      );
      final page = (response['data'] as List? ?? const [])
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
      all.addAll(page);
      final total = (response['total'] as num?)?.toInt();
      if (page.length < pageSize || (total != null && all.length >= total)) {
        break;
      }
    }
    final mainEpisodes =
        all
            .where((item) {
              final sort = (item['sort'] as num?)?.toDouble();
              final idVal = (item['id'] as num?)?.toInt();
              return idVal != null &&
                  sort != null &&
                  sort == sort.roundToDouble();
            })
            .toList()
          ..sort((a, b) {
            final order = (a['sort'] as num).compareTo(b['sort'] as num);
            return order != 0
                ? order
                : (a['id'] as num).compareTo(b['id'] as num);
          });
    if (from < 0 || through > mainEpisodes.length) return false;
    final ids = mainEpisodes
        .sublist(from, through)
        .map((item) => (item['id'] as num).toInt())
        .toList();
    for (var offset = 0; offset < ids.length; offset += 200) {
      final batch = ids.skip(offset).take(200).toList();
      await request('PATCH', '/v0/users/-/collections/$id/episodes', {
        'episode_id': batch,
        'type': 2,
      });
    }
    return true;
  }
}

class BangumiPersonalSync {
  const BangumiPersonalSync();

  static int _remoteType(WatchStatus status) => switch (status) {
    WatchStatus.planned => 1,
    WatchStatus.completed => 2,
    WatchStatus.watching => 3,
    WatchStatus.paused => 4,
    WatchStatus.dropped => 5,
  };

  static WatchStatus _localType(int type) => switch (type) {
    2 => WatchStatus.completed,
    3 => WatchStatus.watching,
    4 => WatchStatus.paused,
    5 => WatchStatus.dropped,
    _ => WatchStatus.planned,
  };

  static Map<String, dynamic> _remote(Map<String, dynamic> item) => {
    'type': (item['type'] as num?)?.toInt() ?? 1,
    'rate': (item['rate'] as num?)?.toInt() ?? 0,
    'comment': item['comment'] as String? ?? '',
    'episode': (item['ep_status'] as num?)?.toInt() ?? 0,
  };

  static Map<String, dynamic> _local(WatchEntry entry) => {
    'type': _remoteType(entry.status),
    'rate': entry.rating == null || entry.rating! <= 0
        ? 0
        : entry.rating == entry.rating!.roundToDouble()
        ? entry.rating!.toInt()
        : null,
    'comment': entry.bangumiComment,
    'episode': entry.episode ?? 0,
  };

  Future<BangumiSyncResult> sync(
    JournalStore store,
    String token, {
    bool localWinsFirst = false,
    bool allowAccountSwitch = false,
    BangumiConflictResolution conflictResolution =
        BangumiConflictResolution.keepUnresolved,
    BangumiPersonalClient? api,
    void Function(int done, int total)? onProgress,
  }) async {
    final client = api ?? BangumiPersonalClient(token);
    final username = await client.username();
    final previousUsername = store.getString('bangumi.personalUsername');
    if (previousUsername.isNotEmpty &&
        previousUsername != username &&
        !allowAccountSwitch) {
      throw StateError('Bangumi 账号已变化，请手动确认首次同步');
    }
    final key = 'bangumi.personalBaseline.$username';
    final raw = store.getString(key);
    final baseline = raw.isEmpty
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(raw) as Map);
    final remoteList = await client.collections(username);
    final remoteById = {
      for (final item in remoteList)
        if ((item['subject_id'] as num?) != null &&
            {2, 6}.contains((item['subject_type'] as num?)?.toInt()))
          (item['subject_id'] as num).toInt(): item,
    };
    final deletedIds = {
      for (final entry in store.allEntries)
        if (entry.deleted && entry.bangumiId != null) entry.bangumiId!,
    };
    final localById = {
      for (final entry in store.entries)
        if (entry.bangumiId != null) entry.bangumiId!: entry,
    };
    final ids = {...remoteById.keys, ...localById.keys}.toList()..sort();
    final updates = <WatchEntry>[];
    var imported = 0, uploaded = 0, conflicts = 0, skipped = 0;
    for (var index = 0; index < ids.length; index++) {
      final id = ids[index];
      final remote = remoteById[id];
      final local = localById[id];
      if (remote == null && local == null) continue;
      if (local == null && deletedIds.contains(id)) {
        skipped++;
        onProgress?.call(index + 1, ids.length);
        continue;
      }
      final before = baseline['$id'] is Map
          ? Map<String, dynamic>.from(baseline['$id'] as Map)
          : null;
      // A missing remote collection after a previous sync may be an intentional
      // deletion. Do not recreate it silently.
      if (remote == null && before != null) {
        conflicts++;
        onProgress?.call(index + 1, ids.length);
        continue;
      }
      final remoteState = remote == null ? null : _remote(remote);
      if (local == null && remote != null) {
        final subject = remote['subject'] is Map
            ? Map<String, dynamic>.from(remote['subject'] as Map)
            : <String, dynamic>{};
        final images = subject['images'] is Map
            ? subject['images'] as Map
            : const {};
        final name = (subject['name_cn'] as String? ?? '').trim();
        final rawScore = (subject['score'] as num?)?.toDouble();
        final rawRank = (subject['rank'] as num?)?.toInt();
        final rawDate = subject['date'];
        updates.add(
          WatchEntry(
            id: newEntryId(),
            bangumiId: id,
            title: name.isEmpty
                ? (subject['name'] as String? ?? 'Bangumi #$id')
                : name,
            originalTitle: subject['name'] as String? ?? '',
            coverUrl: (images['large'] ?? images['common'] ?? '')
                .toString()
                .replaceFirst('http://lain.bgm.tv/', 'https://lain.bgm.tv/'),
            kind: (remote['subject_type'] as num?)?.toInt() == 6
                ? WatchKind.series
                : WatchKind.anime,
            status: _localType(remoteState!['type'] as int),
            rating: (remoteState['rate'] as int) == 0
                ? null
                : (remoteState['rate'] as int).toDouble(),
            bangumiComment: remoteState['comment'] as String,
            episode: (remoteState['episode'] as int) == 0
                ? null
                : remoteState['episode'] as int,
            bangumiTags: BangumiSubject.extractValidTags(subject['tags']),
            airDate: rawDate is String ? rawDate.trim() : '',
            bangumiScore: rawScore != null && rawScore > 0 ? rawScore : null,
            bangumiRank: rawRank != null && rawRank > 0 ? rawRank : null,
            updatedAt: DateTime.now().toUtc(),
          ),
        );
        baseline['$id'] = remoteState;
        imported++;
        onProgress?.call(index + 1, ids.length);
        continue;
      }
      final current = _local(local!);
      final desired = Map<String, dynamic>.from(current);
      final nextBaseline = before == null
          ? Map<String, dynamic>.from(remoteState ?? current)
          : Map<String, dynamic>.from(before);
      final payload = <String, dynamic>{};
      if (remote == null) {
        payload.addAll({'type': current['type'], 'private': true});
        if (current['rate'] != null && current['rate'] != 0) {
          payload['rate'] = current['rate'];
        }
        if ((current['comment'] as String).isNotEmpty) {
          payload['comment'] = current['comment'];
        }
      } else {
        for (final field in ['type', 'rate', 'comment', 'episode']) {
          final lv = current[field],
              rv = remoteState![field],
              bv = before?[field];
          if (field == 'rate' && lv == null) {
            nextBaseline[field] = rv;
            skipped++;
            continue;
          }
          if (field == 'rate' && before == null) {
            if (lv == 0 && rv != 0) {
              desired[field] = rv;
              nextBaseline[field] = rv;
              continue;
            }
            if (lv != 0 && rv == 0) {
              payload[field] = lv;
              nextBaseline[field] = lv;
              continue;
            }
          }
          if (field == 'comment' && before == null && (lv as String).isEmpty) {
            desired[field] = rv;
            nextBaseline[field] = rv;
            continue;
          }
          if (field == 'episode' && before == null && lv == 0) {
            desired[field] = rv;
            nextBaseline[field] = rv;
            continue;
          }
          final localChanged = before == null ? localWinsFirst : lv != bv;
          final remoteChanged = before == null ? !localWinsFirst : rv != bv;
          if (lv == rv) {
            desired[field] = rv;
            nextBaseline[field] = rv;
            continue;
          }
          if (localChanged && remoteChanged) {
            if (conflictResolution == BangumiConflictResolution.preferBangumi) {
              desired[field] = rv;
              nextBaseline[field] = rv;
            } else if (conflictResolution ==
                    BangumiConflictResolution.preferLocal &&
                field != 'episode') {
              payload[field] = lv;
              nextBaseline[field] = lv;
            } else if (conflictResolution ==
                    BangumiConflictResolution.preferLocal &&
                (lv as int) >= (rv as int) &&
                await client.markWatchedThrough(id, rv, lv)) {
              nextBaseline[field] = lv;
            } else {
              nextBaseline[field] = bv;
              conflicts++;
            }
          } else if (localChanged) {
            if (field == 'episode') {
              if ((lv as int) < (rv as int) ||
                  !await client.markWatchedThrough(id, rv, lv)) {
                nextBaseline[field] = bv ?? rv;
                conflicts++;
              } else {
                nextBaseline[field] = lv;
              }
            } else {
              payload[field] = lv;
              nextBaseline[field] = lv;
            }
          } else {
            desired[field] = rv;
            nextBaseline[field] = rv;
          }
        }
      }
      if (payload.isNotEmpty) {
        await client.update(id, payload);
        uploaded++;
      }
      if (remote == null && (current['episode'] as int) > 0) {
        if (!await client.markWatchedThrough(
          id,
          0,
          current['episode'] as int,
        )) {
          desired['episode'] = 0;
          nextBaseline['episode'] = 0;
          conflicts++;
        }
      }
      // Only update fields that actually reconciled. Keep watch dates, local
      // notes, favorite flag, and playback time entirely under MR control.
      final changed =
          desired['type'] != current['type'] ||
          desired['rate'] != current['rate'] ||
          desired['comment'] != current['comment'] ||
          desired['episode'] != current['episode'];
      if (changed) {
        final data = local.toJson();
        data['status'] = _localType(desired['type'] as int).name;
        if (desired['rate'] != null) {
          data['rating'] = desired['rate'] == 0
              ? null
              : (desired['rate'] as int).toDouble();
        }
        data['bangumiComment'] = desired['comment'];
        data['episode'] = desired['episode'] == 0 ? null : desired['episode'];
        final now = DateTime.now().toUtc();
        data['updatedAt'] =
            (now.isAfter(local.updatedAt)
                    ? now
                    : local.updatedAt.add(const Duration(milliseconds: 1)))
                .toIso8601String();
        updates.add(WatchEntry.fromJson(data));
        imported++;
      }
      baseline['$id'] = nextBaseline;
      onProgress?.call(index + 1, ids.length);
    }
    if (updates.isNotEmpty) await store.putAll(updates);
    await store.setString(key, jsonEncode(baseline));
    await store.setString('bangumi.personalUsername', username);
    return BangumiSyncResult(imported, uploaded, conflicts, skipped);
  }
}
