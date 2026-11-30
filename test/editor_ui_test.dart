import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memory_taker/main.dart';
import 'package:memory_taker/model/watch_entry.dart';

WatchEntry _entry(WatchStatus status, {int? bangumiId}) => WatchEntry(
  id: 'test',
  title: '作品',
  kind: WatchKind.anime,
  status: status,
  bangumiId: bangumiId,
  summary: 'Bangumi 官方简介',
  episodeCount: 12,
  episode: 3,
  episodeCountManual: bangumiId != null,
  updatedAt: DateTime.utc(2026),
);

void main() {
  testWidgets(
    'editor keeps basic fields and shows dates only for relevant statuses',
    (tester) async {
      tester.view.physicalSize = const Size(850, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: EntryEditor(
            key: const ValueKey('planned'),
            entry: _entry(WatchStatus.planned),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('作品名称 *'), findsOneWidget);
      expect(find.text('简介'), findsOneWidget);
      expect(find.text('封面图片链接'), findsOneWidget);
      expect(find.text('总集数'), findsOneWidget);
      expect(find.text('首看日期'), findsNothing);
      expect(find.text('我的评分'), findsNothing);
      expect(find.text('看到第几集'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: EntryEditor(
            key: const ValueKey('dropped'),
            entry: _entry(WatchStatus.dropped),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('首看日期'), findsOneWidget);
      expect(find.text('弃坑日期'), findsOneWidget);
      expect(find.text('看完日期'), findsNothing);
      expect(find.text('多刷日期'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: EntryEditor(
            key: const ValueKey('completed'),
            entry: _entry(WatchStatus.completed),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('看完日期'), findsOneWidget);
      expect(find.text('弃坑日期'), findsNothing);
      expect(find.text('多刷日期'), findsOneWidget);
      final episodeField = tester.widget<TextFormField>(
        find.ancestor(
          of: find.text('看到第几集'),
          matching: find.byType(TextFormField),
        ).first,
      );
      expect(episodeField.controller?.text, '12');
    },
  );

  testWidgets(
    'Bangumi editor shows official summary without editable cover or summary fields',
    (tester) async {
      tester.view.physicalSize = const Size(850, 1300);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: EntryEditor(entry: _entry(WatchStatus.planned, bangumiId: 42)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Bangumi 官方简介'), findsOneWidget);
      expect(find.text('封面图片链接'), findsNothing);
      expect(find.byType(TextFormField), findsNWidgets(2));
      expect(find.text('作品名称 *'), findsOneWidget);
    },
  );

  testWidgets('rewatch editor stops at 100 total watches', (tester) async {
    tester.view.physicalSize = const Size(850, 1300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: EntryEditor(
          entry: _entry(WatchStatus.completed).copyWith(
            rewatchSessions: List.generate(
              99,
              (_) => RewatchSession(startDate: DateTime.utc(2026, 1, 1)),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final add = tester.widget<TextButton>(
      find.ancestor(
        of: find.text('添加'),
        matching: find.byType(TextButton),
      ).first,
    );
    expect(add.onPressed, isNull);
  });
}
