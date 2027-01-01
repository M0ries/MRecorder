import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memory_taker/data/dav_password_store.dart';
import 'package:memory_taker/data/journal_store.dart';
import 'package:memory_taker/main.dart';
import 'package:memory_taker/model/watch_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

WatchEntry work(
  String id,
  String title, {
  DateTime? start,
  DatePrecision startPrecision = DatePrecision.day,
  DateTime? finish,
  DatePrecision finishPrecision = DatePrecision.day,
  String seriesId = '',
}) => WatchEntry(
  id: id,
  title: title,
  kind: WatchKind.anime,
  status: WatchStatus.completed,
  firstWatchDate: start,
  firstWatchPrecision: startPrecision,
  finishDate: finish,
  finishPrecision: finishPrecision,
  seriesId: seriesId,
  seriesName: seriesId.isEmpty ? '' : '模糊日期系列',
  updatedAt: DateTime.utc(2026, 12, 1),
);

Finder handleFor(String title) {
  final card = find
      .ancestor(of: find.text(title), matching: find.byType(Card))
      .first;
  return find.descendant(of: card, matching: find.byIcon(Icons.drag_indicator));
}

void main() {
  testWidgets('drag handles depend on the selected date field', (tester) async {
    tester.view.physicalSize = const Size(550, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'updates.autoCheck': 'false',
      'bangumi.autoRefresh': 'false',
      'library.defaultSort': 'firstWatch',
      'library.defaultDescending': 'false',
    });
    FlutterSecureStorage.setMockInitialValues({});
    final directory = await tester.runAsync(
      () => Directory.systemTemp.createTemp('mr-manual-ui-'),
    );
    if (directory == null) throw StateError('No temporary directory');
    addTearDown(() => directory.delete(recursive: true));
    final store = await tester.runAsync(
      () => JournalStore.open(directory: directory),
    );
    if (store == null) throw StateError('No store');
    await tester.runAsync(
      () => store.putAll([
        work(
          'exact-start',
          '确定开始',
          start: DateTime.utc(2025, 8, 1),
          finish: DateTime.utc(2025, 8),
          finishPrecision: DatePrecision.month,
        ),
        work(
          'exact-end',
          '确定结束',
          start: DateTime.utc(2025, 8),
          startPrecision: DatePrecision.month,
          finish: DateTime.utc(2025, 8, 20),
        ),
        work(
          'grouped',
          '系列成员',
          start: DateTime.utc(2025, 8),
          startPrecision: DatePrecision.month,
          finish: DateTime.utc(2025, 8),
          finishPrecision: DatePrecision.month,
          seriesId: 'group',
        ),
      ]),
    );
    await tester.pumpWidget(
      MemoryTaker(
        store: store,
        passwords: DavPasswordStore(),
        mtPassword: '',
        currentVersion: '1.4.6',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('批量处理'));
    await tester.pumpAndSettle();
    expect(handleFor('确定开始'), findsNothing);
    expect(handleFor('确定结束'), findsOneWidget);
    expect(handleFor('模糊日期系列'), findsOneWidget);

    await tester.tap(find.byTooltip('退出批量处理'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('按时间排序'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('结束日期').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('批量处理'));
    await tester.pumpAndSettle();
    expect(handleFor('确定开始'), findsOneWidget);
    expect(handleFor('确定结束'), findsNothing);
    expect(handleFor('模糊日期系列'), findsOneWidget);

    await tester.tap(find.byTooltip('退出批量处理'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('按时间排序'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始日期').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('批量处理'));
    await tester.pumpAndSettle();
    final targetCard = find
        .ancestor(of: find.text('确定开始'), matching: find.byType(Card))
        .first;
    final gesture = await tester.startGesture(
      tester.getCenter(handleFor('确定结束')),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveBy(const Offset(0, -24));
    await tester.pump();
    expect(find.text('确定结束'), findsNWidgets(2));
    await gesture.moveTo(tester.getTopLeft(targetCard) + const Offset(30, 10));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    final order = store.manualOrder('firstWatch:asc')?.itemKeys;
    expect(order, isNotNull);
    expect(
      order!.indexOf('e:exact-end'),
      lessThan(order.indexOf('e:exact-start')),
    );
    await tester.tap(find.byTooltip('退出批量处理'));
    await tester.pumpAndSettle();
    final completed = find.widgetWithText(ChoiceChip, '看完');
    await tester.ensureVisible(completed);
    await tester.tap(completed);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('确定结束')).dy,
      lessThan(tester.getTopLeft(find.text('确定开始')).dy),
    );
    await tester.tap(find.widgetWithText(ChoiceChip, '全部'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('批量处理'));
    await tester.pumpAndSettle();
    final exactCard = find
        .ancestor(of: find.text('确定开始'), matching: find.byType(Card))
        .first;
    final seriesGesture = await tester.startGesture(
      tester.getCenter(handleFor('模糊日期系列')),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await seriesGesture.moveBy(const Offset(0, -24));
    await tester.pump();
    await seriesGesture.moveTo(
      tester.getTopLeft(exactCard) + const Offset(30, 10),
    );
    await tester.pump();
    await seriesGesture.up();
    await tester.pumpAndSettle();
    final movedSeriesOrder = store.manualOrder('firstWatch:asc');
    expect(
      movedSeriesOrder!.entryIds.indexOf('grouped'),
      lessThan(movedSeriesOrder.entryIds.indexOf('exact-start')),
    );
    await tester.tap(find.byTooltip('退出批量处理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观与启动'));
    await tester.pumpAndSettle();
    final reset = find.text('恢复默认顺序');
    await tester.ensureVisible(reset);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复').last);
    await tester.pumpAndSettle();
    expect(store.manualOrder('firstWatch:asc')?.itemKeys, isEmpty);
  });

  testWidgets('dragging near either edge keeps scrolling and accelerates', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(550, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'updates.autoCheck': 'false',
      'bangumi.autoRefresh': 'false',
      'library.defaultSort': 'firstWatch',
      'library.defaultDescending': 'false',
    });
    FlutterSecureStorage.setMockInitialValues({});
    final directory = await tester.runAsync(
      () => Directory.systemTemp.createTemp('mr-drag-scroll-'),
    );
    if (directory == null) throw StateError('No temporary directory');
    addTearDown(() => directory.delete(recursive: true));
    final store = await tester.runAsync(
      () => JournalStore.open(directory: directory),
    );
    if (store == null) throw StateError('No store');
    await tester.runAsync(
      () => store.putAll([
        for (var i = 0; i < 40; i++)
          work(
            'work-$i',
            '模糊作品 $i',
            start: DateTime.utc(2025),
            startPrecision: DatePrecision.year,
          ),
      ]),
    );
    await tester.pumpWidget(
      MemoryTaker(
        store: store,
        passwords: DavPasswordStore(),
        mtPassword: '',
        currentVersion: '1.4.7',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('批量处理'));
    await tester.pumpAndSettle();
    final grid = find.byType(GridView);
    final controller = tester.widget<GridView>(grid).controller!;
    final rect = tester.getRect(grid);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byIcon(Icons.drag_indicator).first),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveBy(const Offset(0, 24));
    await tester.pump();
    await gesture.moveTo(Offset(rect.center.dx, rect.bottom - 12));
    await tester.pump(const Duration(milliseconds: 300));
    final firstDown = controller.offset;
    await tester.pump(const Duration(milliseconds: 300));
    final secondDown = controller.offset;
    await tester.pump(const Duration(milliseconds: 300));
    final thirdDown = controller.offset;
    expect(firstDown, greaterThan(0));
    expect(thirdDown - secondDown, greaterThan(secondDown - firstDown));
    await tester.pump(const Duration(milliseconds: 500));
    final finalDown = controller.offset;
    await gesture.moveTo(Offset(rect.center.dx, rect.top + 12));
    await tester.pump(const Duration(milliseconds: 300));
    final firstUp = controller.offset;
    await tester.pump(const Duration(milliseconds: 300));
    final secondUp = controller.offset;
    await tester.pump(const Duration(milliseconds: 300));
    final thirdUp = controller.offset;
    expect(firstUp, lessThan(finalDown));
    expect(secondUp - thirdUp, greaterThan(firstUp - secondUp));
    await gesture.moveTo(Offset(rect.center.dx, rect.bottom - 12));
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      store.manualOrder('firstWatch:asc')?.itemKeys.indexOf('e:work-0'),
      greaterThan(5),
    );
  });

  testWidgets('a year-only work can be dropped after later exact dates', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(550, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'updates.autoCheck': 'false',
      'bangumi.autoRefresh': 'false',
      'library.defaultSort': 'firstWatch',
      'library.defaultDescending': 'false',
    });
    FlutterSecureStorage.setMockInitialValues({});
    final directory = await tester.runAsync(
      () => Directory.systemTemp.createTemp('mr-global-drag-'),
    );
    if (directory == null) throw StateError('No temporary directory');
    addTearDown(() => directory.delete(recursive: true));
    final store = await tester.runAsync(
      () => JournalStore.open(directory: directory),
    );
    if (store == null) throw StateError('No store');
    await tester.runAsync(
      () => store.putAll([
        work(
          'fuzzy',
          '只记2025年',
          start: DateTime.utc(2025),
          startPrecision: DatePrecision.year,
        ),
        work('exact-2026', '确定2026年', start: DateTime.utc(2026, 1, 1)),
        work('exact-2027', '确定2027年', start: DateTime.utc(2027, 1, 1)),
      ]),
    );
    await tester.pumpWidget(
      MemoryTaker(
        store: store,
        passwords: DavPasswordStore(),
        mtPassword: '',
        currentVersion: '1.4.8',
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('批量处理'));
    await tester.pumpAndSettle();
    expect(handleFor('确定2027年'), findsNothing);
    final targetCard = find
        .ancestor(of: find.text('确定2027年'), matching: find.byType(Card))
        .first;
    final gesture = await tester.startGesture(
      tester.getCenter(handleFor('只记2025年')),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveBy(const Offset(0, 24));
    await tester.pump();
    await gesture.moveTo(
      tester.getBottomLeft(targetCard) + const Offset(30, -10),
    );
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(store.manualOrder('firstWatch:asc')?.itemKeys.last, 'e:fuzzy');
  });
}
