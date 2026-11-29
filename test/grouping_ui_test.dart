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
  testWidgets('series view folds works while statistics still counts both', (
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
    await tester.tap(find.byTooltip('当前：全部作品'));
    await tester.pumpAndSettle();
    expect(find.text('无职转生'), findsOneWidget);
    expect(find.text('第一季'), findsNothing);
    await tester.tap(find.text('无职转生'));
    await tester.pumpAndSettle();
    expect(find.text('第一季'), findsOneWidget);
    expect(find.text('OVA'), findsOneWidget);
    await tester.tapAt(const Offset(1100, 100));
    await tester.pumpAndSettle();
    await tester.tap(find.text('统计'));
    await tester.pumpAndSettle();
    expect(find.text('年度回顾'), findsOneWidget);
    expect(find.text('2'), findsWidgets);
  });
}
