import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:memory_taker/data/journal_store.dart';
import 'package:memory_taker/data/external_import.dart';
import 'package:memory_taker/data/mt_sync.dart';
import 'package:memory_taker/data/webdav.dart';
import 'package:memory_taker/model/manual_order.dart';
import 'package:memory_taker/model/watch_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

SortPlacement place(String key, DateTime? date, DatePrecision precision) =>
    SortPlacement(key: key, date: date, precision: precision);

void main() {
  test('exact dates stay locked while partial dates can move globally', () {
    final items = [
      place('early', DateTime.utc(2025, 6, 24), DatePrecision.day),
      place('month', DateTime.utc(2025, 8), DatePrecision.month),
      place('late', DateTime.utc(2025, 8, 17), DatePrecision.day),
      place('next', DateTime.utc(2026, 1, 1), DatePrecision.day),
    ];
    expect(
      movedOrder(items, 'early', 'late', after: true, pinWatching: false),
      isNull,
    );
    expect(
      movedOrder(items, 'month', 'late', after: true, pinWatching: false),
      ['early', 'late', 'month', 'next'],
    );
    expect(
      movedOrder(items, 'month', 'next', after: true, pinWatching: false),
      ['early', 'late', 'next', 'month'],
    );
  });

  test('year-only and undated works can move without changing dated order', () {
    final items = [
      place('first', DateTime.utc(2025, 6, 24), DatePrecision.day),
      place('year', DateTime.utc(2025), DatePrecision.year),
      place('second', DateTime.utc(2025, 8, 17), DatePrecision.day),
      place('unknown', null, DatePrecision.day),
      place('next', DateTime.utc(2026, 1), DatePrecision.day),
    ];
    expect(
      movedOrder(items, 'year', 'second', after: true, pinWatching: false),
      ['first', 'second', 'year', 'unknown', 'next'],
    );
    expect(movedOrder(items, 'year', 'next', after: true, pinWatching: false), [
      'first',
      'second',
      'unknown',
      'next',
      'year',
    ]);
    expect(
      movedOrder(items, 'unknown', 'first', after: false, pinWatching: false),
      ['unknown', 'first', 'year', 'second', 'next'],
    );
  });

  test('recent viewing keeps watching entries ahead of other statuses', () {
    final items = [
      const SortPlacement(
        key: 'watching',
        date: null,
        precision: DatePrecision.day,
        watching: true,
      ),
      place('done', DateTime.utc(2026, 11), DatePrecision.month),
      place('unknown', null, DatePrecision.day),
    ];
    expect(
      movedOrder(items, 'unknown', 'watching', after: false, pinWatching: true),
      isNull,
    );
    expect(
      movedOrder(items, 'unknown', 'done', after: false, pinWatching: true),
      ['watching', 'unknown', 'done'],
    );
  });

  test('saved order applies to filtered results and includes new records', () {
    expect(applyManualOrder(['A', 'C'], ['C', 'B', 'A'], (value) => value), [
      'C',
      'A',
    ]);
    expect(applyManualOrder(['A', 'B', 'C'], ['C', 'A'], (value) => value), [
      'C',
      'A',
      'B',
    ]);
    expect(applyManualOrder(['A', 'B'], ['A', 'A', 'B'], (value) => value), [
      'A',
      'B',
    ]);
  });

  test('imported order follows a record ID merged by Bangumi identity', () {
    final result = remapManualOrderIds(
      {
        'firstWatch:asc': ManualOrder(
          itemKeys: const ['e:old', 's:series'],
          entryIds: const ['old', 'other'],
          updatedAt: DateTime.utc(2026),
        ),
      },
      const {'old': 'survivor'},
    );
    expect(result['firstWatch:asc']?.itemKeys, ['e:survivor', 's:series']);
    expect(result['firstWatch:asc']?.entryIds, ['survivor', 'other']);
  });

  test(
    'manual order survives restart and reset produces a sync tombstone',
    () async {
      SharedPreferences.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp('mr-order-test-');
      addTearDown(() => directory.delete(recursive: true));
      final store = await JournalStore.open(directory: directory);
      await store.putManualOrder(
        'firstWatch:asc',
        itemKeys: ['e:a', 's:one'],
        entryIds: ['a', 'b'],
      );
      await store.putManualOrder(
        'finish:desc',
        itemKeys: ['s:one', 'e:a'],
        entryIds: ['b', 'a'],
      );
      final loaded = await JournalStore.open(directory: directory);
      expect(loaded.manualOrder('firstWatch:asc')?.itemKeys, ['e:a', 's:one']);
      expect(loaded.manualOrder('finish:desc')?.entryIds, ['b', 'a']);
      final old = loaded.manualOrder('firstWatch:asc')!.updatedAt;
      await loaded.clearManualOrders();
      expect(loaded.manualOrder('firstWatch:asc')?.itemKeys, isEmpty);
      expect(loaded.manualOrder('finish:desc')?.entryIds, isEmpty);
      expect(
        loaded.manualOrder('firstWatch:asc')!.updatedAt.isAfter(old),
        isTrue,
      );
    },
  );

  test('WebDAV transfers manual order and its reset between devices', () async {
    SharedPreferences.setMockInitialValues({});
    final firstDirectory = await Directory.systemTemp.createTemp('mr-order-a-');
    final secondDirectory = await Directory.systemTemp.createTemp(
      'mr-order-b-',
    );
    final firstCache = await Directory.systemTemp.createTemp(
      'mr-order-cache-a-',
    );
    final secondCache = await Directory.systemTemp.createTemp(
      'mr-order-cache-b-',
    );
    addTearDown(() async {
      await firstDirectory.delete(recursive: true);
      await secondDirectory.delete(recursive: true);
      await firstCache.delete(recursive: true);
      await secondCache.delete(recursive: true);
    });
    final first = await JournalStore.open(directory: firstDirectory);
    final second = await JournalStore.open(directory: secondDirectory);
    String? cloudOrder;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.method == 'PROPFIND') {
        request.response.statusCode = 207;
        request.response.write('<d:multistatus xmlns:d="DAV:"/>');
      } else if (request.uri.path == '/MT/manual-orders.json' &&
          request.method == 'GET') {
        if (cloudOrder == null) {
          request.response.statusCode = 404;
        } else {
          request.response.write(cloudOrder);
        }
      } else if (request.uri.path == '/MT/manual-orders.json' &&
          request.method == 'PUT') {
        cloudOrder = await utf8.decodeStream(request);
        request.response.statusCode = 201;
      } else {
        request.response.statusCode = 404;
      }
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
    final credentials = DavCredentials(
      'http://127.0.0.1:${server.port}/',
      'user',
      'password',
    );
    await first.putManualOrder(
      'firstWatch:asc',
      itemKeys: ['e:b', 'e:a'],
      entryIds: ['b', 'a'],
    );
    await const MtSyncService().sync(
      first,
      credentials,
      cacheDirectory: firstCache,
    );
    expect(jsonDecode(cloudOrder!)['firstWatch:asc']['itemKeys'], [
      'e:b',
      'e:a',
    ]);
    await const MtSyncService().sync(
      second,
      credentials,
      cacheDirectory: secondCache,
    );
    expect(second.manualOrder('firstWatch:asc')?.entryIds, ['b', 'a']);
    await second.clearManualOrders();
    await const MtSyncService().sync(
      second,
      credentials,
      cacheDirectory: secondCache,
    );
    await const MtSyncService().sync(
      first,
      credentials,
      cacheDirectory: firstCache,
    );
    expect(first.manualOrder('firstWatch:asc')?.entryIds, isEmpty);
  });

  test(
    'replacing records restores backup order and clears absent modes',
    () async {
      SharedPreferences.setMockInitialValues({});
      final directory = await Directory.systemTemp.createTemp(
        'mr-order-import-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final store = await JournalStore.open(directory: directory);
      final entry = WatchEntry(
        id: 'one',
        title: '作品',
        kind: WatchKind.anime,
        status: WatchStatus.completed,
        updatedAt: DateTime.utc(2026),
      );
      await store.put(entry);
      await store.putManualOrder(
        'firstWatch:asc',
        itemKeys: ['e:one'],
        entryIds: ['one'],
      );
      final backup = jsonEncode({
        'schemaVersion': 1,
        'entries': [entry.toJson()],
        'manualOrders': {
          'finish:asc': ManualOrder(
            itemKeys: const ['e:one'],
            entryIds: const ['one'],
            updatedAt: DateTime.utc(2025),
          ).toJson(),
        },
      });
      await const ExternalImportService().importMtJson(
        store,
        backup,
        replaceAll: true,
      );
      expect(store.manualOrder('finish:asc')?.entryIds, ['one']);
      expect(store.manualOrder('firstWatch:asc')?.entryIds, isEmpty);
    },
  );
}
