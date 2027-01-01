import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memory_taker/data/bangumi.dart';
import 'package:memory_taker/data/dav_password_store.dart';
import 'package:memory_taker/data/journal_store.dart';
import 'package:memory_taker/features/statistics.dart';
import 'package:memory_taker/main.dart';
import 'package:memory_taker/model/watch_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('RecoveryApp renders and can initialize fresh empty library', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('mr-recovery-ui-'),
    );
    if (dir == null) throw StateError('No temp dir');
    addTearDown(() => dir.delete(recursive: true));
    final corruptFile = File('${dir.path}/mt_records_v1.corrupt-test.json');
    await tester.runAsync(() => corruptFile.writeAsString('bad'));

    final preOpenedStore = await tester.runAsync(
      () => JournalStore.open(directory: dir, resetIfCorrupt: true),
    );
    if (preOpenedStore == null) throw StateError('No store');

    JournalStore? recoveredStore;
    await tester.pumpWidget(
      RecoveryApp(
        error: CorruptJournalException(
          directory: dir,
          corruptedFile: corruptFile,
          cause: const FormatException('bad json'),
        ),
        openFreshStore: (_) async => preOpenedStore,
        onRecovered: (store) => recoveredStore = store,
      ),
    );
    expect(find.text('本地记录文件与自动备份均无法解析'), findsOneWidget);
    expect(find.text('从备份文件恢复'), findsOneWidget);

    await tester.tap(find.text('以空记录库启动'));
    await tester.pumpAndSettle();
    expect(find.text('继续启动'), findsOneWidget);
    await tester.tap(find.text('继续启动'));
    await tester.pumpAndSettle();
    expect(recoveredStore, isNotNull);
    expect(await tester.runAsync(() => corruptFile.exists()), isTrue);
  });

  testWidgets('Settings shows plaintext HTTP warning for non-HTTPS WebDAV URL', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'updates.autoCheck': 'false',
      'bangumi.autoRefresh': 'false',
      'mt.url': 'http://nas.example.com/dav/',
      'mt.autoSync': 'false',
    });
    FlutterSecureStorage.setMockInitialValues({});
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('mr-http-warn-'),
    );
    if (dir == null) throw StateError('No temp dir');
    addTearDown(() => dir.delete(recursive: true));
    final store = await tester.runAsync(
      () => JournalStore.open(directory: dir),
    );
    if (store == null) throw StateError('No store');

    await tester.pumpWidget(
      MemoryTaker(
        store: store,
        passwords: DavPasswordStore(),
        mtPassword: '',
        currentVersion: '1.4.8',
      ),
    );
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('多端同步 (WebDAV)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('未加密的 http:// 地址'), findsOneWidget);
  });

  testWidgets(
    'Single entry delete skips confirmation dialog, shows Undo SnackBar, and settings displays last sync time',
    (tester) async {
      final recentSync = DateTime.now()
          .toUtc()
          .subtract(const Duration(minutes: 5))
          .toIso8601String();
      SharedPreferences.setMockInitialValues({
        'updates.autoCheck': 'false',
        'bangumi.autoRefresh': 'false',
        'mt.autoSync': 'false',
        'mt.lastSyncedAt': recentSync,
      });
      FlutterSecureStorage.setMockInitialValues({});
      final dir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('mr-batch2-ui-'),
      );
      if (dir == null) throw StateError('No temp dir');
      addTearDown(() => dir.delete(recursive: true));
      final store = await tester.runAsync(
        () => JournalStore.open(directory: dir),
      );
      if (store == null) throw StateError('No store');
      await tester.runAsync(
        () => store.put(
          WatchEntry(
            id: 'del-1',
            title: '测试即时删除',
            kind: WatchKind.anime,
            status: WatchStatus.watching,
            updatedAt: DateTime.utc(2026, 6, 1),
          ),
        ),
      );

      await tester.pumpWidget(
        MemoryTaker(
          store: store,
          passwords: DavPasswordStore(),
          mtPassword: '',
          currentVersion: '1.5.0',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('测试即时删除'), findsOneWidget);

      await tester.tap(find.byTooltip('记录操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除记录'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      // Deleted immediately without a confirmation dialog, with Undo SnackBar
      expect(find.text('删除这条记录？'), findsNothing);
      expect(find.text('测试即时删除'), findsNothing);
      expect(find.text('已删除「测试即时删除」'), findsOneWidget);
      expect(find.text('撤销'), findsOneWidget);

      // Check last sync time in Settings (kept out of main library page)
      expect(find.textContaining('上次同步：'), findsNothing);
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('多端同步 (WebDAV)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('上次同步：5 分钟前'), findsOneWidget);
    },
  );

  testWidgets(
    'Settings 5-section navigation, Poster Hero transition, and non-selecting FLIP sort reversal work cleanly',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'updates.autoCheck': 'false',
        'bangumi.autoRefresh': 'false',
        'mt.autoSync': 'false',
        'library.defaultSort': 'firstWatch',
        'library.defaultDescending': 'false',
      });
      FlutterSecureStorage.setMockInitialValues({});
      final dir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('mr-batch3-ui-'),
      );
      if (dir == null) throw StateError('No temp dir');
      addTearDown(() => dir.delete(recursive: true));
      final store = await tester.runAsync(
        () => JournalStore.open(directory: dir),
      );
      if (store == null) throw StateError('No store');
      await tester.runAsync(
        () => store.putAll([
          WatchEntry(
            id: 'hero-1',
            title: '早期作品',
            kind: WatchKind.anime,
            status: WatchStatus.planned,
            firstWatchDate: DateTime.utc(2024, 1, 1),
            updatedAt: DateTime.utc(2026, 1, 1),
          ),
          WatchEntry(
            id: 'hero-2',
            title: '近期作品',
            kind: WatchKind.anime,
            status: WatchStatus.completed,
            firstWatchDate: DateTime.utc(2025, 6, 1),
            finishDate: DateTime.utc(2025, 6, 15),
            updatedAt: DateTime.utc(2026, 2, 1),
          ),
        ]),
      );

      await tester.pumpWidget(
        MemoryTaker(
          store: store,
          passwords: DavPasswordStore(),
          mtPassword: '',
          currentVersion: '1.5.0',
        ),
      );
      await tester.pumpAndSettle();

      // Ascending firstWatch in 2-column desktop grid: 早期作品 to the left of 近期作品
      expect(
        tester.getTopLeft(find.text('早期作品')).dx,
        lessThan(tester.getTopLeft(find.text('近期作品')).dx),
      );

      // Trigger FLIP sort direction reversal
      await tester.tap(find.byTooltip('当前：从旧到新，点击反转'));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('近期作品')).dx,
        lessThan(tester.getTopLeft(find.text('早期作品')).dx),
      );

      // Tap card -> Hero poster transition into EntryEditor + AnimatedSize field toggle
      expect(
        find.byWidgetPredicate(
          (w) => w is Hero && '${w.tag}'.startsWith('entry-poster-'),
        ),
        findsNWidgets(2),
      );
      await tester.tap(find.text('早期作品'));
      await tester.pumpAndSettle();
      expect(find.text('编辑记录'), findsOneWidget);
      expect(find.text('首看日期'), findsNothing);
      await tester.tap(find.text('想看').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('看完').last);
      await tester.pumpAndSettle();
      expect(find.text('首看日期'), findsOneWidget);
      expect(find.text('看完日期'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // Verify all 5 Settings categories exist
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      for (final category in [
        '外观与启动',
        '多端同步 (WebDAV)',
        'Bangumi 联动',
        '数据与备份',
        '应用更新与关于',
      ]) {
        expect(find.text(category), findsOneWidget);
      }
    },
  );

  testWidgets(
    'StatisticsPage deduplicates series tags/studios and toggles to single-entry mode',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final entries = [
        WatchEntry(
          id: 's1',
          bangumiId: 1,
          title: '芙莉莲 S1',
          kind: WatchKind.anime,
          status: WatchStatus.completed,
          seriesId: 'series-frieren',
          seriesName: '葬送的芙莉莲',
          bangumiTags: const ['奇幻', '治愈'],
          bangumiStudios: const ['MADHOUSE'],
          airDate: '2023-09-29',
          episode: 28,
          episodeCount: 28,
          rating: 9,
          bangumiScore: 8.5,
          firstWatchDate: DateTime.utc(2026, 6, 10),
          updatedAt: DateTime.utc(2026, 6, 10),
        ),
        WatchEntry(
          id: 's2',
          bangumiId: 2,
          title: '芙莉莲 S2',
          kind: WatchKind.anime,
          status: WatchStatus.completed,
          seriesId: 'series-frieren',
          seriesName: '葬送的芙莉莲',
          bangumiTags: const ['奇幻', '冒险'],
          bangumiStudios: const ['MADHOUSE'],
          airDate: '2026-01-10',
          episode: 12,
          episodeCount: 12,
          rating: 8,
          bangumiScore: 8.3,
          firstWatchDate: DateTime.utc(2026, 5, 1),
          firstWatchPrecision: DatePrecision.month,
          updatedAt: DateTime.utc(2026, 6, 10),
        ),
        WatchEntry(
          id: 's3',
          bangumiId: 3,
          title: '芙莉莲 OVA',
          kind: WatchKind.ova,
          status: WatchStatus.completed,
          seriesId: 'series-frieren',
          seriesName: '葬送的芙莉莲',
          bangumiTags: const ['奇幻'],
          bangumiStudios: const ['MADHOUSE'],
          episode: 1,
          episodeCount: 1,
          updatedAt: DateTime.utc(2026, 6, 10),
        ),
      ];

      WatchEntry? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatisticsPage(
              entries: entries,
              onOpen: (entry) => opened = entry,
              referenceToday: DateTime.utc(2026, 6, 15),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Series-merged mode (default): 1 work with subtitle 共 3 季/篇
      expect(find.text('作品（共 3 季/篇）'), findsOneWidget);
      expect(find.text('1 部'), findsWidgets);
      expect(find.text('41'), findsOneWidget); // total episodes 28 + 12 + 1

      // Heatmap shows fuzzy caption and responds to day cell tap
      expect(find.text('另有 1 条仅记录到年/月的动态未计入单日格'), findsOneWidget);
      final dayCell = find.byKey(const ValueKey('heatmap-day-2026-6-10'));
      await tester.ensureVisible(dayCell);
      await tester.tap(dayCell);
      await tester.pumpAndSettle();
      expect(find.text('2026/6/10 · 1 条动态'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find
              .ancestor(
                of: find.text('2026/6/10 · 1 条动态'),
                matching: find.byType(Material),
              )
              .first,
          matching: find.text('芙莉莲 S1'),
        ),
      );
      await tester.pumpAndSettle();
      expect(opened?.id, 's1');

      // Switch to single-entry mode: count jumps from 1 部 to 3 条
      await tester.ensureVisible(find.text('按单条目'));
      await tester.tap(find.text('按单条目'));
      await tester.pumpAndSettle();
      expect(find.text('作品（共 3 季/篇）'), findsNothing);
      expect(find.text('3 条'), findsWidgets);
    },
  );

  testWidgets(
    'Smart series suggestion dialog displays group, allows rename, and returns updates',
    (tester) async {
      final entries = [
        WatchEntry(
          id: 'a1',
          bangumiId: 11,
          title: '进击的巨人 第一季',
          kind: WatchKind.anime,
          status: WatchStatus.completed,
          airDate: '2013-04-07',
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        WatchEntry(
          id: 'a2',
          bangumiId: 12,
          title: '进击的巨人 第二季',
          kind: WatchKind.anime,
          status: WatchStatus.completed,
          airDate: '2017-04-01',
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
      ];
      List<WatchEntry>? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showSmartSeriesSuggestionDialog(
                    context,
                    entries: entries,
                    fetchRelations: (id) async => id == 11
                        ? const [
                            BangumiRelatedSubject(
                              id: 12,
                              type: 2,
                              relation: '续集',
                              title: '进击的巨人 第二季',
                              originalTitle: 'S2',
                            ),
                          ]
                        : const [],
                  );
                },
                child: const Text('扫描系列'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('扫描系列'));
      await tester.pumpAndSettle();
      expect(find.text('智能识别多季与 OVA 系列'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '进击的巨人');
      await tester.tap(find.text('一键归类 (1 组)'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.length, 2);
      expect(result!.map((e) => e.seriesName).toSet(), {'进击的巨人'});
      expect(result!.map((e) => e.seriesId).toSet().length, 1);
    },
  );

  testWidgets(
    'EntryEditor shows Kazumi-style Bangumi external link and actions menu',
    (tester) async {
      Uri? launched;
      await tester.pumpWidget(
        MaterialApp(
          home: EntryEditor(
            entry: WatchEntry(
              id: 'b42',
              bangumiId: 42,
              title: '星际牛仔',
              kind: WatchKind.anime,
              status: WatchStatus.completed,
              coverUrl: 'https://example.com/cowboy.jpg',
              updatedAt: DateTime.utc(2026, 1, 1),
            ),
            launchExternalUrl: (url) async {
              launched = url;
              return true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // No standalone button — actions live solely inside the three-dots menu.
      expect(find.byTooltip('在 Bangumi 打开'), findsNothing);

      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      expect(find.text('保存封面'), findsOneWidget);
      expect(find.text('复制标题'), findsOneWidget);
      expect(find.text('复制 Bangumi 链接'), findsOneWidget);
      expect(find.text('在 Bangumi 打开'), findsOneWidget);
      await tester.tap(find.text('在 Bangumi 打开'));
      await tester.pumpAndSettle();
      expect(launched, Uri.parse('https://bangumi.tv/subject/42'));

      // Unlinked manual record hides Bangumi menu items
      await tester.pumpWidget(
        MaterialApp(
          home: EntryEditor(
            key: const ValueKey('manual'),
            entry: WatchEntry(
              id: 'm1',
              title: '手动作品',
              kind: WatchKind.anime,
              status: WatchStatus.planned,
              updatedAt: DateTime.utc(2026, 1, 1),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('在 Bangumi 打开'), findsNothing);
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      expect(find.text('保存封面'), findsOneWidget);
      expect(find.text('复制标题'), findsOneWidget);
      expect(find.text('复制 Bangumi 链接'), findsNothing);
      expect(find.text('在 Bangumi 打开'), findsNothing);
    },
  );
}
