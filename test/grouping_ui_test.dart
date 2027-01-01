import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memory_taker/data/bangumi.dart';
import 'package:memory_taker/data/dav_password_store.dart';
import 'package:memory_taker/data/journal_store.dart';
import 'package:memory_taker/main.dart';
import 'package:memory_taker/model/watch_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('viewing order keeps a dated work before year-only series', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(550, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'updates.autoCheck': 'false',
      'bangumi.autoRefresh': 'false',
      'library.defaultSort': 'history',
      'library.defaultDescending': 'false',
    });
    FlutterSecureStorage.setMockInitialValues({});
    final directory = await tester.runAsync(
      () => Directory.systemTemp.createTemp('mr-history-test-'),
    );
    if (directory == null) throw StateError('No temp directory');
    addTearDown(() => directory.delete(recursive: true));
    final store = await tester.runAsync(
      () => JournalStore.open(directory: directory),
    );
    if (store == null) throw StateError('No store');
    await tester.runAsync(
      () => store.putAll([
        WatchEntry(
          id: 'dated',
          title: '缘之空',
          kind: WatchKind.anime,
          status: WatchStatus.completed,
          historyOrder: 2,
          firstWatchDate: DateTime.utc(2025, 6, 24),
          updatedAt: DateTime.utc(2026),
        ),
        WatchEntry(
          id: 'series-one',
          title: '恶魔高校 第1季',
          kind: WatchKind.anime,
          status: WatchStatus.completed,
          seriesId: 'high-school',
          seriesName: '恶魔高校',
          historyOrder: 4,
          firstWatchDate: DateTime.utc(2025),
          firstWatchPrecision: DatePrecision.year,
          updatedAt: DateTime.utc(2026),
        ),
      ]),
    );
    await tester.pumpWidget(
      MemoryTaker(
        store: store,
        passwords: DavPasswordStore(),
        mtPassword: '',
        currentVersion: '1.4.1',
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('缘之空')).dy,
      lessThan(tester.getTopLeft(find.text('恶魔高校')).dy),
    );
  });

  testWidgets(
    'recent watch pins a series with a watching member even when reversed',
    (tester) async {
      tester.view.physicalSize = const Size(550, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({
        'updates.autoCheck': 'false',
        'bangumi.autoRefresh': 'false',
      });
      FlutterSecureStorage.setMockInitialValues({});
      final directory = await tester.runAsync(
        () => Directory.systemTemp.createTemp('mr-recent-test-'),
      );
      if (directory == null) throw StateError('No temp directory');
      addTearDown(() => directory.delete(recursive: true));
      final store = await tester.runAsync(
        () => JournalStore.open(directory: directory),
      );
      if (store == null) throw StateError('No store');
      await tester.runAsync(
        () => store.putAll([
          WatchEntry(
            id: 'group',
            title: '在看成员',
            kind: WatchKind.anime,
            status: WatchStatus.watching,
            seriesId: 'series',
            seriesName: '在看系列',
            firstWatchDate: DateTime.utc(2025),
            updatedAt: DateTime.utc(2025),
          ),
          WatchEntry(
            id: 'done',
            title: '已看作品',
            kind: WatchKind.anime,
            status: WatchStatus.completed,
            firstWatchDate: DateTime.utc(2026, 9, 28),
            finishDate: DateTime.utc(2026, 10, 3),
            rewatchSessions: [
              RewatchSession(startDate: DateTime.utc(2026, 11, 1)),
            ],
            lastWatchAt: DateTime.utc(2026, 11),
            updatedAt: DateTime.utc(2026, 11),
          ),
        ]),
      );
      await tester.pumpWidget(
        MemoryTaker(
          store: store,
          passwords: DavPasswordStore(),
          mtPassword: '',
          currentVersion: '1.3.7',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2026/9/28 → 10/3'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      await tester.tap(find.byTooltip('按时间排序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('最近观看'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('在看系列')).dy,
        lessThan(tester.getTopLeft(find.text('已看作品')).dy),
      );
      await tester.tap(find.byTooltip('当前：从新到旧，点击反转'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('在看系列')).dy,
        lessThan(tester.getTopLeft(find.text('已看作品')).dy),
      );
    },
  );

  test('series card dates use one compact range', () {
    expect(
      seriesDateRange(
        DateTime.utc(2026, 9, 10),
        DatePrecision.day,
        DateTime.utc(2026, 9, 15),
        DatePrecision.day,
      ),
      '2026/9/10 → 9/15',
    );
    expect(
      seriesDateRange(
        DateTime.utc(2026, 9, 28),
        DatePrecision.day,
        null,
        DatePrecision.day,
      ),
      '2026/9/28 →',
    );
    expect(
      seriesDateRange(
        DateTime.utc(2026, 9, 10),
        DatePrecision.day,
        DateTime.utc(2026, 9, 10),
        DatePrecision.day,
      ),
      '2026/9/10',
    );
    expect(
      seriesDateRange(
        DateTime.utc(2024, 8),
        DatePrecision.month,
        DateTime.utc(2024, 8),
        DatePrecision.month,
      ),
      '2024/8',
    );
    expect(
      seriesDateRange(
        DateTime.utc(2025, 12, 29),
        DatePrecision.day,
        DateTime.utc(2026, 1, 3),
        DatePrecision.day,
      ),
      '2025/12/29 → 2026/1/3',
    );
  });

  test('Bangumi selection finds an existing manual record without confusing seasons', () {
    const subject = BangumiSubject(
      id: 42,
      title: '孤独摇滚！',
      originalTitle: 'ぼっち・ざ・ろっく！',
      summary: '',
      coverUrl: '',
      type: 2,
      episodeCount: 12,
    );
    WatchEntry work(String id, String title, {int? bangumiId}) => WatchEntry(
      id: id,
      title: title,
      bangumiId: bangumiId,
      kind: WatchKind.anime,
      status: WatchStatus.completed,
      updatedAt: DateTime.utc(2026),
    );
    final manual = work('manual', '孤独摇滚');
    final nextSeason = work('next', '孤独摇滚 第2季');
    expect(
      matchingBangumiEntries([manual, nextSeason], subject).map((e) => e.id),
      ['manual'],
    );
    final linked = work('linked', '自定义标题', bangumiId: 42);
    expect(matchingBangumiEntries([manual, linked], subject).map((e) => e.id), [
      'linked',
    ]);
    expect(
      matchingBangumiEntries([manual, work('copy', '孤独摇滚！')], subject).length,
      2,
    );
  });

  testWidgets('series editor can search and select across statuses', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SeriesEditResult? saved;
    final entries = [
      WatchEntry(
        id: 'a',
        title: '第一季',
        kind: WatchKind.anime,
        status: WatchStatus.completed,
        updatedAt: DateTime.utc(2025),
      ),
      WatchEntry(
        id: 'b',
        title: '第二季',
        kind: WatchKind.anime,
        status: WatchStatus.watching,
        updatedAt: DateTime.utc(2025),
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                saved = await Navigator.push<SeriesEditResult>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => SeriesEditorPage(entries: entries),
                  ),
                );
              },
              child: const Text('创建'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '测试系列');
    await tester.tap(find.text('看完'));
    await tester.pumpAndSettle();
    expect(find.text('第一季'), findsOneWidget);
    expect(find.text('第二季'), findsNothing);
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.tap(find.text('在看'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '第二季');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CheckboxListTile).first);
    await tester.tap(find.textContaining('保存系列'));
    await tester.pumpAndSettle();
    expect(saved?.name, '测试系列');
    expect(saved?.ids, {'a', 'b'});
  });

  testWidgets('series name follows the earliest watched title until edited', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final entries = [
      WatchEntry(
        id: 'old',
        title: '第一季 完整标题',
        kind: WatchKind.anime,
        status: WatchStatus.completed,
        firstWatchDate: DateTime.utc(2025, 1),
        updatedAt: DateTime.utc(2025),
      ),
      WatchEntry(
        id: 'new',
        title: '第二季 完整标题',
        kind: WatchKind.anime,
        status: WatchStatus.completed,
        firstWatchDate: DateTime.utc(2025, 6),
        updatedAt: DateTime.utc(2025),
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(home: SeriesEditorPage(entries: entries)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('第二季 完整标题'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller?.text,
      '第二季 完整标题',
    );
    await tester.tap(find.text('第一季 完整标题'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller?.text,
      '第一季 完整标题',
    );
    await tester.enterText(find.byType(TextField).first, '我自己命名');
    await tester.tap(find.text('第一季 完整标题'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller?.text,
      '我自己命名',
    );
  });

  testWidgets('series is separate and opens the same work cards', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'updates.autoCheck': 'false',
      'bangumi.autoRefresh': 'false',
    });
    FlutterSecureStorage.setMockInitialValues({});
    final directory = await tester.runAsync(
      () => Directory.systemTemp.createTemp('mr-series-test-'),
    );
    if (directory == null) throw StateError('Unable to create test directory');
    addTearDown(() => directory.delete(recursive: true));
    final store = await tester.runAsync(
      () => JournalStore.open(directory: directory),
    );
    if (store == null) throw StateError('Unable to open journal store');
    await tester.runAsync(
      () => store.putAll([
        for (final (id, title) in [('s1', '第一季'), ('s2', 'OVA')])
          WatchEntry(
            id: id,
            title: title,
            kind: WatchKind.anime,
            status: WatchStatus.completed,
            seriesId: 'group-1',
            seriesName: '无职转生',
            firstWatchDate: DateTime.utc(2025, 6),
            finishDate: DateTime.utc(2025, 7),
            updatedAt: DateTime.utc(2025),
          ),
        WatchEntry(
          id: 'solo',
          title: '独立作品',
          kind: WatchKind.anime,
          status: WatchStatus.planned,
          updatedAt: DateTime.utc(2026),
        ),
      ]),
    );

    await tester.pumpWidget(
      MemoryTaker(
        store: store,
        passwords: DavPasswordStore(),
        mtPassword: '',
        currentVersion: '1.3.4',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('无职转生'), findsOneWidget);
    expect(find.text('独立作品'), findsOneWidget);
    expect(find.text('第一季'), findsNothing);
    await tester.enterText(find.byType(TextField).first, '第一季');
    await tester.pumpAndSettle();
    expect(find.text('无职转生'), findsOneWidget);
    expect(find.text('独立作品'), findsNothing);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('系列'));
    await tester.pumpAndSettle();
    expect(find.text('无职转生'), findsOneWidget);
    expect(find.text('独立作品'), findsNothing);
    expect(find.text('第一季'), findsNothing);
    await tester.tap(find.text('无职转生'));
    await tester.pumpAndSettle();
    expect(find.text('第一季'), findsOneWidget);
    expect(find.text('OVA'), findsOneWidget);
    await tester.tap(find.byTooltip('返回系列'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(find.text('无职转生'), findsOneWidget);
    expect(find.text('独立作品'), findsOneWidget);
    expect(find.text('第一季'), findsNothing);
    await tester.tap(find.text('看完'));
    await tester.pumpAndSettle();
    // Status tabs now keep series grouped by default; toggling expands individual works.
    expect(find.text('无职转生'), findsOneWidget);
    expect(find.text('全 2 部已看完'), findsOneWidget);
    expect(find.text('独立作品'), findsNothing);
    await tester.tap(find.byTooltip('当前：按系列合并，点击展开为单部作品'));
    await tester.pumpAndSettle();
    expect(find.text('第一季'), findsOneWidget);
    expect(find.text('OVA'), findsOneWidget);
    expect(find.text('无职转生'), findsNothing);
    await tester.tap(find.text('统计'));
    await tester.pumpAndSettle();
    expect(find.text('年度回顾'), findsOneWidget);
    // Series-merged default shows 2 works covering 3 entries; single-entry mode shows 3.
    expect(find.text('作品（共 3 季/篇）'), findsOneWidget);
    expect(find.text('2'), findsWidgets);
    await tester.tap(find.text('按单条目'));
    await tester.pumpAndSettle();
    expect(find.text('3'), findsWidgets);
  });
}
