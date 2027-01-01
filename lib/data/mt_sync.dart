import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../model/manual_order.dart';
import '../model/watch_entry.dart';
import 'journal_store.dart';
import 'record_identity.dart';
import 'webdav.dart';

class MtSyncResult {
  const MtSyncResult(this.downloaded, this.uploaded);
  final int downloaded;
  final int uploaded;
}

typedef SyncProgress = void Function(String phase, int done, int total);

class MtSyncService {
  const MtSyncService();

  static WatchEntry _clampClockSkew(WatchEntry entry, DateTime now) {
    final maxAllowed = now.add(const Duration(minutes: 5));
    if (entry.updatedAt.isAfter(maxAllowed)) {
      return entry.copyWith(updatedAt: now);
    }
    return entry;
  }

  Future<MtSyncResult> sync(
    JournalStore store,
    DavCredentials credentials, {
    SyncProgress? onProgress,
    Directory? cacheDirectory,
  }) async {
    final client = WebDavClient(credentials);
    final directory = cacheDirectory ?? await getApplicationCacheDirectory();
    final key = sha256
        .convert(
          utf8.encode(
            '${credentials.url.trim()}\n${credentials.username.trim()}',
          ),
        )
        .toString();
    final cache = File(
      '${directory.path}${Platform.pathSeparator}mt-sync-$key.json',
    );
    final previous = <String, Map<String, dynamic>>{};
    if (await cache.exists()) {
      try {
        final data = jsonDecode(await cache.readAsString()) as Map;
        for (final item in (data['entries'] as Map).entries) {
          previous[item.key as String] = Map<String, dynamic>.from(
            item.value as Map,
          );
        }
      } catch (_) {
        // A damaged cache never replaces the cloud records.
      }
    }
    try {
      onProgress?.call('检查云端记录', 0, 0);
      List<DavResource> listed;
      try {
        listed = await client.listResources('MT/records/');
      } on HttpException catch (error) {
        if (!error.message.contains('HTTP 404')) rethrow;
        await client.ensureDirectory('MT/records/');
        listed = await client.listResources('MT/records/');
      }
      final resources = listed
          .where((item) => item.name.endsWith('.json'))
          .toList();
      final remote = <String, WatchEntry>{};
      final remoteExists = <String>{};
      final remoteEtags = <String, String?>{};
      final next = <String, Map<String, dynamic>>{};
      var scanned = 0;
      final now = DateTime.now().toUtc();
      for (var offset = 0; offset < resources.length; offset += 6) {
        final batch = resources.skip(offset).take(6).toList();
        final loaded = await Future.wait(
          batch.map((resource) async {
            final cached = previous[resource.name];
            if (resource.version != null &&
                cached?['version'] == resource.version) {
              try {
                return (
                  entry: WatchEntry.fromJson(
                    Map<String, dynamic>.from(cached!['record'] as Map),
                  ),
                  version: resource.version,
                );
              } catch (_) {
                // Fetch this record again if only its cached copy is damaged.
              }
            }
            final readResult = await client.readWithVersion(
              'MT/records/${resource.name}',
            );
            return readResult == null
                ? null
                : (
                    entry: WatchEntry.fromJson(
                      Map<String, dynamic>.from(
                        jsonDecode(readResult.content) as Map,
                      ),
                    ),
                    version: readResult.version ?? resource.version,
                  );
          }),
        );
        for (var i = 0; i < batch.length; i++) {
          final resource = batch[i];
          final result = loaded[i];
          if (result == null) continue;
          final item = _clampClockSkew(result.entry, now);
          if (resource.name != '${item.id}.json') {
            throw const FormatException('WebDAV 文件名与记录 ID 不一致');
          }
          remote[item.id] = item;
          remoteExists.add(item.id);
          remoteEtags[item.id] = result.version;
          next[resource.name] = {
            'version': result.version,
            'record': item.toJson(),
          };
        }
        scanned += batch.length;
        onProgress?.call('检查云端记录', scanned, resources.length);
      }
      final local = {
        for (final item in store.allEntries)
          item.id: _clampClockSkew(item, now),
      };
      final desired = reconcileRecordIdentities([
        ...local.values,
        ...remote.values,
      ]);
      final incoming = <WatchEntry>[];
      final outgoing = <WatchEntry>[];
      for (final id in desired.keys) {
        final mine = local[id];
        final theirs = remote[id];
        final record = desired[id]!;
        if (!sameRecord(mine, record)) incoming.add(record);
        if (!sameRecord(theirs, record)) outgoing.add(record);
      }
      // Finish every read before writing, so a failed read cannot overwrite cloud data.
      if (incoming.isNotEmpty) await store.putAll(incoming);
      final conflictIncoming = <WatchEntry>[];
      var uploaded = 0;
      for (var offset = 0; offset < outgoing.length; offset += 4) {
        final batch = outgoing.skip(offset).take(4).toList();
        await Future.wait(
          batch.map((initialItem) async {
            if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(initialItem.id)) {
              throw const FormatException('无效的记录 ID');
            }
            var candidate = initialItem;
            var exists = remoteExists.contains(candidate.id);
            var etag = remoteEtags[candidate.id];
            var forceUnconditional = false;
            for (var attempt = 0; attempt < 3; attempt++) {
              try {
                final useConditional = !forceUnconditional && attempt < 2;
                final newEtag = await client.write(
                  'MT/records/${candidate.id}.json',
                  jsonEncode(candidate.toJson()),
                  ifMatch: useConditional && exists ? etag : null,
                  ifNoneMatch: useConditional && !exists && etag == null,
                );
                if (newEtag != null) {
                  next['${candidate.id}.json'] = {
                    'version': newEtag,
                    'record': candidate.toJson(),
                  };
                } else {
                  next.remove('${candidate.id}.json');
                }
                return;
              } on DavPreconditionFailedException {
                if (attempt == 2) rethrow;
                final latestRaw = await client.readWithVersion(
                  'MT/records/${candidate.id}.json',
                );
                if (latestRaw == null) {
                  // Server rejected If-None-Match:* even though file is absent.
                  exists = false;
                  etag = null;
                  forceUnconditional = true;
                  continue;
                }
                final previousEtag = etag;
                exists = true;
                etag = latestRaw.version;
                if (previousEtag != null && previousEtag == etag) {
                  // Server returned 412 despite matching ETag (e.g. non-standard proxy).
                  forceUnconditional = true;
                }
                final latestEntry = _clampClockSkew(
                  WatchEntry.fromJson(
                    Map<String, dynamic>.from(
                      jsonDecode(latestRaw.content) as Map,
                    ),
                  ),
                  DateTime.now().toUtc(),
                );
                final reconciled = mergeRecordVersions(
                  candidate,
                  latestEntry,
                );
                if (!sameRecord(reconciled, candidate)) {
                  candidate = reconciled;
                  conflictIncoming.add(reconciled);
                }
                if (sameRecord(reconciled, latestEntry)) {
                  next['${candidate.id}.json'] = {
                    'version': etag,
                    'record': latestEntry.toJson(),
                  };
                  return;
                }
              }
            }
          }),
        );
        uploaded += batch.length;
        onProgress?.call('上传记录', uploaded, outgoing.length);
      }
      if (conflictIncoming.isNotEmpty) {
        await store.putAll(conflictIncoming);
      }
      await _syncManualOrders(store, client);
      await directory.create(recursive: true);
      final temporary = File('${cache.path}.tmp');
      await temporary.writeAsString(jsonEncode({'entries': next}), flush: true);
      await temporary.rename(cache.path);
      return MtSyncResult(
        incoming.length + conflictIncoming.length,
        outgoing.length,
      );
    } finally {
      client.close();
    }
  }

  Future<void> _syncManualOrders(
    JournalStore store,
    WebDavClient client,
  ) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final remoteRead = await client.readWithVersion('MT/manual-orders.json');
      final remoteOrders = remoteRead == null
          ? <String, ManualOrder>{}
          : decodeManualOrders(jsonDecode(remoteRead.content));
      final mergedOrders = <String, ManualOrder>{...remoteOrders};
      for (final item in store.manualOrders.entries) {
        final remoteValue = mergedOrders[item.key];
        if (remoteValue == null ||
            item.value.updatedAt.isAfter(remoteValue.updatedAt) ||
            (item.value.updatedAt.isAtSameMomentAs(remoteValue.updatedAt) &&
                jsonEncode(item.value.toJson())
                        .compareTo(jsonEncode(remoteValue.toJson())) >
                    0)) {
          mergedOrders[item.key] = item.value;
        }
      }
      await store.mergeManualOrders(mergedOrders);
      if (jsonEncode(encodeManualOrders(remoteOrders)) ==
          jsonEncode(encodeManualOrders(mergedOrders))) {
        return;
      }
      try {
        final useConditional = attempt < 2;
        await client.write(
          'MT/manual-orders.json',
          jsonEncode(encodeManualOrders(mergedOrders)),
          ifMatch: useConditional ? remoteRead?.version : null,
          ifNoneMatch: useConditional && remoteRead == null,
        );
        return;
      } on DavPreconditionFailedException {
        if (attempt == 2) rethrow;
      }
    }
  }
}
