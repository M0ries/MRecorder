import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memory_taker/controllers/sync_controller.dart';
import 'package:memory_taker/data/bangumi.dart';
import 'package:memory_taker/data/bangumi_metadata_sync.dart';
import 'package:memory_taker/data/bangumi_personal_sync.dart';
import 'package:memory_taker/data/content_cache.dart';
import 'package:memory_taker/data/dav_password_store.dart';
import 'package:memory_taker/data/journal_store.dart';
import 'package:memory_taker/data/mt_sync.dart';
import 'package:memory_taker/data/record_identity.dart';
import 'package:memory_taker/data/series_suggester.dart';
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

  test(
    'WebDAV omits If-Match for weak ETags and degrades gracefully when server rejects If-None-Match',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('mr-weak-etag-');
      final cache = await Directory.systemTemp.createTemp(
        'mr-weak-etag-cache-',
      );
      addTearDown(() async {
        await dir.delete(recursive: true);
        await cache.delete(recursive: true);
      });
      final store = await JournalStore.open(directory: dir);

      final existing = WatchEntry(
        id: 'm1',
        title: '旧版本',
        kind: WatchKind.anime,
        status: WatchStatus.watching,
        episode: 1,
        updatedAt: DateTime.utc(2026, 4, 1),
      );
      await store.putAll([
        existing.copyWith(episode: 2, updatedAt: DateTime.utc(2026, 4, 2)),
        WatchEntry(
          id: 'm2',
          title: '新作品',
          kind: WatchKind.anime,
          status: WatchStatus.planned,
          updatedAt: DateTime.utc(2026, 4, 2),
        ),
      ]);

      final files = <String, String>{
        'MT/records/m1.json': jsonEncode(existing.toJson()),
      };
      var sawWeakIfMatch = false;
      var rejectedIfNoneMatchCount = 0;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final path = request.uri.path.substring(1);
        if (request.method == 'PROPFIND') {
          request.response.statusCode = 207;
          request.response.write(
            '<?xml version="1.0" encoding="utf-8"?>'
            '<d:multistatus xmlns:d="DAV:">'
            '<d:response><d:href>/MT/records/m1.json</d:href>'
            '<d:propstat><d:prop><d:getetag>W/&quot;weak-1&quot;</d:getetag>'
            '</d:prop></d:propstat></d:response></d:multistatus>',
          );
        } else if (request.method == 'GET') {
          if (files.containsKey(path)) {
            request.response.headers.set(
              HttpHeaders.etagHeader,
              'W/"weak-1"',
            );
            request.response.write(files[path]);
          } else {
            request.response.statusCode = 404;
          }
        } else if (request.method == 'PUT') {
          final body = await utf8.decodeStream(request);
          final ifMatch = request.headers.value(HttpHeaders.ifMatchHeader);
          final ifNoneMatch = request.headers.value(
            HttpHeaders.ifNoneMatchHeader,
          );
          if (ifMatch != null && ifMatch.startsWith('W/')) {
            sawWeakIfMatch = true;
            request.response.statusCode = HttpStatus.preconditionFailed;
          } else if (ifNoneMatch != null) {
            // Simulate a strict/quirky WebDAV server rejecting If-None-Match:* with 412
            rejectedIfNoneMatchCount++;
            request.response.statusCode = HttpStatus.preconditionFailed;
          } else {
            files[path] = body;
            request.response.statusCode = 201;
          }
        }
        await request.response.close();
      });

      final result = await const MtSyncService().sync(
        store,
        DavCredentials('http://127.0.0.1:${server.port}/', 'u', 'p'),
        cacheDirectory: cache,
      );
      expect(sawWeakIfMatch, isFalse);
      expect(rejectedIfNoneMatchCount, greaterThan(0));
      expect(result.uploaded, 2);
      expect(files.containsKey('MT/records/m2.json'), isTrue);
      expect(jsonDecode(files['MT/records/m1.json']!)['episode'], 2);
    },
  );

  test(
    'SyncController tracks lastSyncedAt on success and hasUnreadSyncError on failure',
    () async {
      SharedPreferences.setMockInitialValues({'mt.url': 'http://127.0.0.1:1/'});
      FlutterSecureStorage.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('mr-sync-ctrl-');
      addTearDown(() => dir.delete(recursive: true));
      final store = await JournalStore.open(directory: dir);
      final controller = SyncController(
        store: store,
        passwords: DavPasswordStore(),
        initialMtPassword: 'p',
        enablePeriodicTimer: false,
      );
      addTearDown(controller.dispose);

      // Failure marks unread sync error
      await controller.runTask<MtSyncResult>(
        () async => throw const HttpException('connect error'),
        quiet: true,
        syncKey: 'mt',
      );
      expect(controller.hasUnreadSyncError, isTrue);
      expect(controller.syncStatusFor('mt'), startsWith('失败：'));

      controller.clearUnreadSyncError();
      expect(controller.hasUnreadSyncError, isFalse);

      // Success records lastSyncedAt and persists it
      await controller.runTask<MtSyncResult>(
        () async => const MtSyncResult(1, 2),
        quiet: true,
        syncKey: 'mt',
      );
      expect(controller.lastSyncedAt, isNotNull);
      expect(controller.hasUnreadSyncError, isFalse);
      expect(store.getString('mt.lastSyncedAt'), isNotEmpty);
    },
  );

  test(
    'BangumiSubject filters noise tags, extracts studios from string/list infobox, and parses date/rating',
    () {
      final fromString = BangumiSubject.fromJson({
        'id': 400602,
        'type': 2,
        'name': '葬送のフリーレン',
        'name_cn': '葬送的芙莉莲',
        'summary': '勇者一行之后的故事',
        'date': '2023-09-29',
        'total_episodes': 28,
        'rating': {'score': 8.5, 'rank': 42},
        'tags': [
          {'name': '2023年10月', 'count': 999},
          {'name': '2023', 'count': 800},
          {'name': 'TV', 'count': 750},
          {'name': 'OVA', 'count': 500},
          {'name': '剧场版', 'count': 450},
          {'name': '日本', 'count': 400},
          {'name': '奇幻', 'count': 600},
          {'name': '治愈', 'count': 720},
          {'name': '冒险', 'count': 680},
        ],
        'infobox': [
          {'key': '动画制作', 'value': 'CloverWorks×WIT STUDIO（第1-6话）'},
        ],
      });
      expect(fromString.tags, ['治愈', '冒险', '奇幻']);
      expect(fromString.studios, ['CloverWorks', 'WIT STUDIO']);
      expect(fromString.airDate, '2023-09-29');
      expect(fromString.score, 8.5);
      expect(fromString.rank, 42);

      final fromList = BangumiSubject.fromJson({
        'id': 1,
        'type': 2,
        'name': 'Collab',
        'infobox': [
          {
            'key': '动画制作',
            'value': [
              {'v': 'MADHOUSE'},
              {'v': 'A-1 Pictures / P.A.WORKS'},
            ],
          },
        ],
      });
      expect(fromList.studios, ['MADHOUSE', 'A-1 Pictures', 'P.A.WORKS']);
    },
  );

  test(
    'BangumiMetadataSync onlyMissingMetadata fetches missing entries, persists JSON, and mergeRecordVersions preserves metadata',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('mr-meta-sync-');
      addTearDown(() => dir.delete(recursive: true));
      final store = await JournalStore.open(directory: dir);
      await store.putAll([
        WatchEntry(
          id: 'b1',
          bangumiId: 101,
          title: '已有元数据',
          kind: WatchKind.anime,
          status: WatchStatus.completed,
          bangumiTags: const ['科幻'],
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        WatchEntry(
          id: 'b2',
          bangumiId: 102,
          title: '缺失元数据',
          kind: WatchKind.anime,
          status: WatchStatus.completed,
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
      ]);

      final requestedPaths = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        requestedPaths.add(request.uri.path);
        if (request.uri.path == '/v0/subjects/102') {
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'id': 102,
              'type': 2,
              'name': 'Original 102',
              'name_cn': '缺失元数据',
              'date': '2022-04-01',
              'rating': {'score': 7.9, 'rank': 310},
              'tags': [
                {'name': '2022年4月', 'count': 999},
                {'name': '恋爱', 'count': 300},
                {'name': '校园', 'count': 250},
              ],
              'infobox': [
                {'key': '动画制作', 'value': '京阿尼'},
              ],
            }),
          );
        } else {
          request.response.statusCode = 404;
        }
        await request.response.close();
      });

      final client = _UncachedBangumiClient(
        apiBase: Uri.parse('http://127.0.0.1:${server.port}'),
      );
      final result = await BangumiMetadataSync(client: client).sync(
        store,
        force: true,
        onlyMissingMetadata: true,
      );
      expect(requestedPaths, ['/v0/subjects/102']);
      expect(result.checked, 1);
      expect(result.updated, 1);

      final updated = store.byId('b2')!;
      final roundTrip = WatchEntry.fromJson(updated.toJson());
      expect(roundTrip.bangumiTags, ['恋爱', '校园']);
      expect(roundTrip.bangumiStudios, ['京阿尼']);
      expect(roundTrip.airDate, '2022-04-01');
      expect(roundTrip.bangumiScore, 7.9);
      expect(roundTrip.bangumiRank, 310);

      final newerEmpty = roundTrip.copyWith(
        bangumiTags: const [],
        bangumiStudios: const [],
        airDate: '',
        updatedAt: roundTrip.updatedAt.add(const Duration(minutes: 5)),
      );
      final merged = mergeRecordVersions(roundTrip, newerEmpty);
      expect(merged.bangumiTags, ['恋爱', '校园']);
      expect(merged.bangumiStudios, ['京阿尼']);
      expect(merged.airDate, '2022-04-01');
      expect(merged.bangumiScore, 7.9);
      expect(merged.bangumiRank, 310);
    },
  );

  test(
    'SeriesSuggester groups direct relations, ignores loose ones, skips grouped series, and merges into existing seriesId',
    () async {
      final entries = [
        WatchEntry(
          id: 'e1',
          bangumiId: 1,
          title: '第一季',
          kind: WatchKind.anime,
          status: WatchStatus.completed,
          airDate: '2021-01-10',
          seriesId: 'existing-s',
          seriesName: '我的系列',
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        WatchEntry(
          id: 'e2',
          bangumiId: 2,
          title: '第二季',
          kind: WatchKind.anime,
          status: WatchStatus.completed,
          airDate: '2022-01-10',
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        WatchEntry(
          id: 'e3',
          bangumiId: 3,
          title: '外传 OVA',
          kind: WatchKind.ova,
          status: WatchStatus.completed,
          airDate: '2022-06-01',
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        WatchEntry(
          id: 'e4',
          bangumiId: 4,
          title: '联动客串作',
          kind: WatchKind.anime,
          status: WatchStatus.planned,
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        // Already completely grouped pair should be skipped
        WatchEntry(
          id: 'e5',
          bangumiId: 5,
          title: '已归组 A',
          kind: WatchKind.anime,
          status: WatchStatus.completed,
          seriesId: 'done-s',
          seriesName: '完成系列',
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        WatchEntry(
          id: 'e6',
          bangumiId: 6,
          title: '已归组 B',
          kind: WatchKind.anime,
          status: WatchStatus.completed,
          seriesId: 'done-s',
          seriesName: '完成系列',
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
      ];

      final relations = <int, List<BangumiRelatedSubject>>{
        1: const [
          BangumiRelatedSubject(
            id: 2,
            type: 2,
            relation: '续集',
            title: '第二季',
            originalTitle: 'S2',
          ),
          BangumiRelatedSubject(
            id: 4,
            type: 2,
            relation: '相同世界观',
            title: '联动客串作',
            originalTitle: 'Crossover',
          ),
        ],
        2: const [
          BangumiRelatedSubject(
            id: 3,
            type: 2,
            relation: '番外篇',
            title: '外传 OVA',
            originalTitle: 'OVA',
          ),
        ],
        3: const [
          BangumiRelatedSubject(
            id: 4,
            type: 2,
            relation: '角色出演',
            title: '联动客串作',
            originalTitle: 'Crossover',
          ),
        ],
        5: const [
          BangumiRelatedSubject(
            id: 6,
            type: 2,
            relation: '续集',
            title: '已归组 B',
            originalTitle: 'Done B',
          ),
        ],
      };

      final groups = await SeriesSuggester(
        fetchRelations: (id) async => relations[id] ?? const [],
      ).analyze(entries);

      expect(groups.length, 1);
      final group = groups.single;
      expect(group.existingSeriesId, 'existing-s');
      expect(group.suggestedName, '我的系列');
      expect(group.members.map((e) => e.id).toList(), ['e1', 'e2', 'e3']);
    },
  );
}

class _UncachedBangumiClient extends BangumiClient {
  _UncachedBangumiClient({super.apiBase});

  @override
  Future<BangumiSubject> detail(int id, {bool refresh = false}) async {
    final raw = await detailFresh(id);
    return BangumiSubject.fromJson(Map<String, dynamic>.from(raw as Map));
  }
}
