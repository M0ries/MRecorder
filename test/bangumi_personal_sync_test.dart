import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:memory_taker/data/bangumi_personal_sync.dart';
import 'package:memory_taker/data/journal_store.dart';
import 'package:memory_taker/model/watch_entry.dart';

class FakeBangumi extends BangumiPersonalClient {
  FakeBangumi(this.items) : super('test-token');
  final List<Map<String, dynamic>> items;
  final List<Map<String, dynamic>> writes = [];

  @override
  Future<String> username() async => 'tester';

  @override
  Future<List<Map<String, dynamic>>> collections(String username) async =>
      items;

  @override
  Future<void> update(int id, Map<String, dynamic> changes) async {
    writes.add({'id': id, ...changes});
  }

  @override
  Future<bool> markWatchedThrough(int id, int from, int through) async => true;
}

Map<String, dynamic> collection({
  int type = 3,
  int rate = 8,
  String comment = '好看',
  int episode = 2,
}) => {
  'subject_id': 42,
  'subject_type': 2,
  'type': type,
  'rate': rate,
  'comment': comment,
  'ep_status': episode,
  'subject': {'name': 'Test anime', 'name_cn': '测试动漫'},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late JournalStore store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('mr_bangumi_test_');
    store = await JournalStore.open(directory: dir);
  });
  tearDown(() async => dir.delete(recursive: true));

  test('imports a Bangumi collection without inventing watch dates', () async {
    final fake = FakeBangumi([collection()]);
    final result = await const BangumiPersonalSync().sync(
      store,
      'token',
      api: fake,
    );
    final entry = store.byBangumiId(42)!;
    expect(result.imported, 1);
    expect(entry.status, WatchStatus.watching);
    expect(entry.rating, 8);
    expect(entry.bangumiComment, '好看');
    expect(entry.episode, 2);
    expect(entry.firstWatchDate, isNull);
    expect(fake.writes, isEmpty);
  });

  test('local change uploads only the changed field', () async {
    final fake = FakeBangumi([collection()]);
    await const BangumiPersonalSync().sync(store, 'token', api: fake);
    final original = store.byBangumiId(42)!;
    await store.put(original.copyWith(status: WatchStatus.completed));
    final result = await const BangumiPersonalSync().sync(
      store,
      'token',
      api: fake,
    );
    expect(result.uploaded, 1);
    expect(fake.writes.single, {'id': 42, 'type': 2});
  });

  test('a new Bangumi collection is private and keeps local dates', () async {
    final date = DateTime.utc(2025, 9, 2);
    await store.put(
      WatchEntry(
        id: 'local-42',
        bangumiId: 42,
        title: '测试动漫',
        kind: WatchKind.anime,
        status: WatchStatus.completed,
        firstWatchDate: date,
        notes: '私人内容',
        updatedAt: DateTime.now().toUtc(),
      ),
    );
    final fake = FakeBangumi([]);
    final result = await const BangumiPersonalSync().sync(
      store,
      'token',
      api: fake,
    );
    expect(result.uploaded, 1);
    expect(fake.writes.single, {'id': 42, 'type': 2, 'private': true});
    expect(store.byBangumiId(42)!.firstWatchDate, date);
    expect(store.byBangumiId(42)!.notes, '私人内容');
  });

  test(
    'simultaneous changes remain visible until conflict resolution',
    () async {
      final remote = collection();
      final fake = FakeBangumi([remote]);
      await const BangumiPersonalSync().sync(store, 'token', api: fake);
      final original = store.byBangumiId(42)!;
      await store.put(
        original.copyWith(status: WatchStatus.completed, notes: '私人记录'),
      );
      remote['type'] = 5;
      final unresolved = await const BangumiPersonalSync().sync(
        store,
        'token',
        api: fake,
      );
      expect(unresolved.conflicts, 1);
      expect(store.byBangumiId(42)!.status, WatchStatus.completed);
      expect(fake.writes, isEmpty);
      await const BangumiPersonalSync().sync(
        store,
        'token',
        api: fake,
        conflictResolution: BangumiConflictResolution.preferBangumi,
      );
      expect(store.byBangumiId(42)!.status, WatchStatus.dropped);
      expect(store.byBangumiId(42)!.notes, '私人记录');
    },
  );
}
