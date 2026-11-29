import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memory_taker/data/dav_password_store.dart';
import 'package:memory_taker/data/journal_store.dart';
import 'package:memory_taker/main.dart';
import 'package:memory_taker/model/watch_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('series editor can search and select across statuses', (tester) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SeriesEditResult? saved;
    final entries = [
      WatchEntry(id: 'a', title: '第一季', kind: WatchKind.anime,
        status: WatchStatus.completed, updatedAt: DateTime.utc(2025)),
      WatchEntry(id: 'b', title: '第二季', kind: WatchKind.anime,
        status: WatchStatus.watching, updatedAt: DateTime.utc(2025)),
    ];
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) =>
      Scaffold(body: TextButton(onPressed: () async {
        saved = await Navigator.push<SeriesEditResult>(context,
          MaterialPageRoute(builder: (_) => SeriesEditorPage(entries: entries)));
      }, child: const Text('创建')),
    ))));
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
      ]),
    );

    await tester.pumpWidget(
      MemoryTaker(
        store: store,
        passwords: DavPasswordStore(),
        mtPassword: '',
        kazumiPassword: '',
        currentVersion: '1.3.4',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('第一季'), findsOneWidget);
    expect(find.text('OVA'), findsOneWidget);
    await tester.tap(find.text('系列'));
    await tester.pumpAndSettle();
    expect(find.text('无职转生'), findsOneWidget);
    expect(find.text('第一季'), findsNothing);
    await tester.tap(find.text('无职转生'));
    await tester.pumpAndSettle();
    expect(find.text('第一季'), findsOneWidget);
    expect(find.text('OVA'), findsOneWidget);
    await tester.tap(find.byTooltip('返回系列'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(find.text('第一季'), findsOneWidget);
    expect(find.text('OVA'), findsOneWidget);
    expect(find.text('无职转生'), findsNothing);
    await tester.tap(find.text('统计'));
    await tester.pumpAndSettle();
    expect(find.text('年度回顾'), findsOneWidget);
    expect(find.text('2'), findsWidgets);
  });
}
