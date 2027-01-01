import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:memory_taker/data/bangumi_personal_sync.dart';
import 'package:memory_taker/data/content_cache.dart';
import 'package:memory_taker/data/journal_store.dart';
import 'package:memory_taker/data/mt_sync.dart';
import 'package:memory_taker/data/webdav.dart';
import 'package:memory_taker/model/watch_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'JournalStore recovers from .bak or .tmp when main file is missing',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('mr-missing-main-');
      addTearDown(() => dir.delete(recursive: true));

      final entry = WatchEntry(
        id: 'recovered1',
        title: '从备份恢复的作品',
        kind: WatchKind.anime,
        status: WatchStatus.completed,
        updatedAt: DateTime.utc(2026, 6, 1),
      );
      final payload = jsonEncode({
        'schemaVersion': 1,
        'entries': [entry.toJson()],
      });

      final mainFile = File('${dir.path}/mt_records_v1.json');
      final bakFile = File('${dir.path}/mt_records_v1.json.bak');
      await bakFile.writeAsString(payload);

      final store = await JournalStore.open(directory: dir);
      expect(store.byId('recovered1')?.title, '从备份恢复的作品');
      expect(await mainFile.exists(), isTrue);

      final dir2 = await Directory.systemTemp.createTemp('mr-missing-tmp-');
      addTearDown(() => dir2.delete(recursive: true));
      final tmpFile = File('${dir2.path}/mt_records_v1.json.tmp');
      await tmpFile.writeAsString(payload);

      final store2 = await JournalStore.open(directory: dir2);
      expect(store2.byId('recovered1')?.title, '从备份恢复的作品');
      expect(await File('${dir2.path}/mt_records_v1.json').exists(), isTrue);
    },
  );

  test(
    'JournalStore tries daily backups and preserves corrupt file when all fail',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('mr-corrupt-test-');
      addTearDown(() => dir.delete(recursive: true));

      final validEntry = WatchEntry(
        id: 'daily1',
        title: '每日备份作品',
        kind: WatchKind.anime,
        status: WatchStatus.watching,
        updatedAt: DateTime.utc(2026, 5, 1),
      );
      final mainFile = File('${dir.path}/mt_records_v1.json');
      final bakFile = File('${dir.path}/mt_records_v1.json.bak');
      final dailyFile = File(
        '${dir.path}/mt_records_v1.json.before-2026-05-01.bak',
      );

      await mainFile.writeAsString(
        jsonEncode({
          'schemaVersion': 1,
          'entries': [
            WatchEntry(
              id: 'polluted',
              title: '半截坏数据',
              kind: WatchKind.anime,
              status: WatchStatus.planned,
              updatedAt: DateTime.utc(2026, 5, 2),
            ).toJson(),
            {'schemaVersion': 999},
          ],
        }),
      );
      await bakFile.writeAsString('not-valid-json{{{');
      await dailyFile.writeAsString(
        jsonEncode({
          'schemaVersion': 1,
          'entries': [validEntry.toJson()],
        }),
      );

      final recoveredFromDaily = await JournalStore.open(directory: dir);
      expect(recoveredFromDaily.byId('daily1')?.title, '每日备份作品');
      expect(recoveredFromDaily.byId('polluted'), isNull);

      await mainFile.writeAsString('corrupt-main');
      await bakFile.writeAsString('corrupt-bak');
      await dailyFile.writeAsString('corrupt-daily');

      CorruptJournalException? caught;
      try {
        await JournalStore.open(directory: dir);
      } on CorruptJournalException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull);
      expect(await caught!.corruptedFile.exists(), isTrue);
      expect(await caught.corruptedFile.readAsString(), 'corrupt-main');
    },
  );

  test(
    'WebDAV conditional write retries on 412 and merges concurrent remote edits',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('mr-412-store-');
      final cache = await Directory.systemTemp.createTemp('mr-412-cache-');
      addTearDown(() async {
        await dir.delete(recursive: true);
        await cache.delete(recursive: true);
      });
      final store = await JournalStore.open(directory: dir);

      final initialRemote = WatchEntry(
        id: 'm100',
        bangumiId: 100,
        title: '并发作品',
        kind: WatchKind.anime,
        status: WatchStatus.watching,
        episode: 3,
        updatedAt: DateTime.utc(2026, 3, 1),
      );
      final localEdit = initialRemote.copyWith(
        episode: 4,
        notes: '本地笔记',
        updatedAt: DateTime.utc(2026, 3, 2),
      );
      final concurrentRemoteEdit = initialRemote.copyWith(
        episode: 6,
        seriesId: 's1',
        seriesName: '并发系列',
        updatedAt: DateTime.utc(2026, 3, 3),
      );
      await store.put(localEdit);

      var currentBody = jsonEncode(initialRemote.toJson());
      var currentEtag = '"v1"';
      var simulatedRaceTriggered = false;
      var putAttempts = 0;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        if (request.method == 'PROPFIND') {
          request.response.statusCode = 207;
          request.response.write(
            '<?xml version="1.0" encoding="utf-8"?>'
            '<D:multistatus xmlns:D="DAV:">'
            '<D:response>'
            '<D:href>/MT/records/m100.json</D:href>'
            '<D:propstat><D:prop>'
            '<D:getetag>&quot;v1&quot;</D:getetag>'
            '</D:prop></D:propstat>'
            '</D:response>'
            '</D:multistatus>',
          );
        } else if (request.method == 'GET') {
          if (request.uri.path.endsWith('manual-orders.json')) {
            request.response.statusCode = 404;
          } else {
            request.response.headers.set(HttpHeaders.etagHeader, currentEtag);
            request.response.write(currentBody);
          }
        } else if (request.method == 'PUT') {
          final body = await utf8.decodeStream(request);
          if (request.uri.path.endsWith('m100.json')) {
            putAttempts++;
            if (!simulatedRaceTriggered) {
              simulatedRaceTriggered = true;
              currentBody = jsonEncode(concurrentRemoteEdit.toJson());
              currentEtag = '"v2"';
            }
            final ifMatch = request.headers.value(HttpHeaders.ifMatchHeader);
            if (ifMatch != null && ifMatch != currentEtag) {
              request.response.statusCode = HttpStatus.preconditionFailed;
            } else {
              currentBody = body;
              currentEtag = '"v3"';
              request.response.headers.set(HttpHeaders.etagHeader, currentEtag);
              request.response.statusCode = 200;
            }
          } else {
            request.response.statusCode = 201;
          }
        }
        await request.response.close();
      });

      await const MtSyncService().sync(
        store,
        DavCredentials('http://127.0.0.1:${server.port}/', 'u', 'p'),
        cacheDirectory: cache,
      );

      expect(putAttempts, 2);
      expect(store.byId('m100')?.episode, 6);
      expect(store.byId('m100')?.notes, '本地笔记');
      expect(store.byId('m100')?.seriesName, '并发系列');
      final savedOnServer = WatchEntry.fromJson(
        Map<String, dynamic>.from(jsonDecode(currentBody) as Map),
      );
      expect(savedOnServer.episode, 6);
      expect(savedOnServer.notes, '本地笔记');
    },
  );

  test(
    'ContentCache retries failed cover downloads and prunes old files above maxBytes',
    () async {
      final dir = await Directory.systemTemp.createTemp('mr-cache-test-');
      addTearDown(() => dir.delete(recursive: true));

      var failNext = true;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        if (failNext) {
          request.response.statusCode = 500;
        } else {
          request.response.headers.contentType = ContentType('image', 'png');
          request.response.add(List<int>.filled(600, 1));
        }
        await request.response.close();
      });

      final cache = ContentCache.inDirectory(dir, maxDiskBytes: 1000);
      final coverUrl = 'http://127.0.0.1:${server.port}/cover1.png';

      expect(await cache.cover(coverUrl), isNull);

      failNext = false;
      final downloaded = await cache.cover(coverUrl);
      expect(downloaded, isNotNull);
      expect(await downloaded!.length(), 600);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      final secondUrl = 'http://127.0.0.1:${server.port}/cover2.png';
      final secondFile = await cache.cover(secondUrl);
      expect(secondFile, isNotNull);
      await cache.prune(maxBytes: 1000);

      expect(await secondFile!.exists(), isTrue);
      expect(await downloaded.exists(), isFalse);
    },
  );

  test(
    'Bangumi markWatchedThrough paginates beyond 200 episodes and supports season 2 sort offsets',
    () async {
      final patchedBatches = <List<int>>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((request) async {
        if (request.method == 'GET' && request.uri.path == '/v0/episodes') {
          final subjectId = request.uri.queryParameters['subject_id'];
          final offset =
              int.tryParse(request.uri.queryParameters['offset'] ?? '0') ?? 0;
          final limit =
              int.tryParse(request.uri.queryParameters['limit'] ?? '200') ??
              200;
          if (subjectId == '999') {
            const total = 250;
            final end = (offset + limit).clamp(0, total);
            request.response.write(
              jsonEncode({
                'total': total,
                'data': [
                  for (var i = offset; i < end; i++)
                    {'id': 1000 + i + 1, 'sort': i + 1},
                ],
              }),
            );
          } else if (subjectId == '202') {
            request.response.write(
              jsonEncode({
                'total': 12,
                'data': [
                  for (var i = 0; i < 12; i++)
                    {'id': 5000 + i + 1, 'sort': 13 + i},
                ],
              }),
            );
          }
        } else if (request.method == 'PATCH') {
          final body = jsonDecode(await utf8.decodeStream(request)) as Map;
          patchedBatches.add(
            (body['episode_id'] as List).map((e) => (e as num).toInt()).toList(),
          );
          request.response.statusCode = 204;
        }
        await request.response.close();
      });

      final client = BangumiPersonalClient(
        'test-token',
        apiBase: Uri.parse('http://127.0.0.1:${server.port}'),
      );

      expect(await client.markWatchedThrough(999, 0, 245), isTrue);
      expect(patchedBatches.length, 2);
      expect(patchedBatches[0].length, 200);
      expect(patchedBatches[1].length, 45);
      expect(patchedBatches[1].last, 1245);

      patchedBatches.clear();
      expect(await client.markWatchedThrough(202, 2, 5), isTrue);
      expect(patchedBatches.single, [5003, 5004, 5005]);
    },
  );
}
