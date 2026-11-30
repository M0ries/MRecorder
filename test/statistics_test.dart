import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memory_taker/features/statistics.dart';
import 'package:memory_taker/model/watch_entry.dart';

WatchEntry entry(
  String id, {
  WatchStatus status = WatchStatus.completed,
  DateTime? start,
  DatePrecision startPrecision = DatePrecision.day,
  DateTime? finish,
  DatePrecision finishPrecision = DatePrecision.day,
  int? episode,
  int? episodeCount,
  int? bangumiId,
}) => WatchEntry(
  id: id,
  title: id,
  kind: WatchKind.anime,
  status: status,
  firstWatchDate: start,
  firstWatchPrecision: startPrecision,
  finishDate: finish,
  finishPrecision: finishPrecision,
  episode: episode,
  episodeCount: episodeCount,
  bangumiId: bangumiId,
  updatedAt: DateTime.utc(2026),
);

void main() {
  testWidgets('timeline scroll stays continuous and updates its month wheel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatisticsPage(
            entries: [
              for (var day = 1; day <= 8; day++)
                entry(
                  '十一月作品$day',
                  status: WatchStatus.watching,
                  start: DateTime.utc(2026, 11, day),
                ),
              for (var day = 1; day <= 8; day++)
                entry(
                  '十月作品$day',
                  status: WatchStatus.watching,
                  start: DateTime.utc(2026, 10, day),
                ),
            ],
            onOpen: (_) {},
          ),
        ),
      ),
    );
    await tester.ensureVisible(find.text('观看时间线'));
    await tester.pumpAndSettle();
    final list = find.byKey(const ValueKey('timeline-all-events'));
    expect(list, findsOneWidget);
    expect(
      find.byKey(const ValueKey('timeline-active-2026-11')),
      findsOneWidget,
    );
    expect(find.text('查看全部'), findsNothing);
    await tester.drag(list, const Offset(0, -650));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('timeline-active-2026-10')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: list, matching: find.text('十月作品8')),
      findsWidgets,
    );
    await tester.drag(find.byType(ListWheelScrollView), const Offset(0, 80));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('timeline-active-2026-11')),
      findsOneWidget,
    );
  });

  test('series survives JSON backup without changing independent subjects', () {
    final first = entry(
      'season 1',
      bangumiId: 12,
    ).copyWith(seriesId: 'series-1', seriesName: '无职转生');
    final second = entry(
      'OVA',
      bangumiId: 13,
    ).copyWith(seriesId: 'series-1', seriesName: '无职转生');
    final restored = [
      first,
      second,
    ].map((value) => WatchEntry.fromJson(value.toJson())).toList();
    expect(restored.map((value) => value.seriesId).toSet(), {'series-1'});
    expect(restored.map((value) => value.bangumiId).toList(), [12, 13]);
    expect(restored.first.copyWith(seriesId: '', seriesName: '').bangumiId, 12);
  });

  test(
    'timeline keeps year and month precision instead of inventing a day',
    () {
      final events = watchEvents([
        entry(
          'old',
          start: DateTime.utc(2024, 1),
          startPrecision: DatePrecision.year,
        ),
        entry(
          'new',
          start: DateTime.utc(2025, 8),
          startPrecision: DatePrecision.month,
        ),
      ]);
      expect(
        events
            .map((value) => formatWatchDate(value.date, value.precision))
            .toList(),
        ['2025/8', '2024'],
      );
      expect(watchPeriods(events), [
        (year: 2025, month: 8),
        (year: 2024, month: null),
      ]);
    },
  );

  test('record checks flag definite errors but not imprecise dates', () {
    final valid = entry(
      'approximate',
      start: DateTime.utc(2025, 1),
      startPrecision: DatePrecision.year,
      finish: DateTime.utc(2025, 1),
      finishPrecision: DatePrecision.year,
    );
    final invalid = entry(
      'impossible',
      bangumiId: 99,
      start: DateTime.utc(2026, 5, 3),
      finish: DateTime.utc(2026, 4, 30),
      episode: 13,
      episodeCount: 12,
    );
    final issues = checkRecords([valid, invalid]);
    expect(
      issues.where(
        (issue) =>
            issue.entry.id == 'approximate' && issue.message.contains('日期'),
      ),
      isEmpty,
    );
    expect(issues.where((issue) => issue.message == '结束日期早于开始日期').length, 1);
    expect(issues.where((issue) => issue.message == '已看集数超过总集数').length, 1);
  });

  test('rewatch ranges create start and finish events without double counting a same-day legacy date', () {
    final record = entry('rewatched', start: DateTime.utc(2025, 1)).copyWith(
      rewatchSessions: [
        RewatchSession(
          startDate: DateTime.utc(2026, 1, 2),
          endDate: DateTime.utc(2026, 1, 2),
        ),
        RewatchSession(
          startDate: DateTime.utc(2026, 2, 1),
          endDate: DateTime.utc(2026, 2, 7),
        ),
      ],
    );
    final events = watchEvents([record]);
    expect(events.where((event) => event.countsRewatch).length, 2);
    expect(
      events.map((event) => event.label),
      containsAll(['2刷', '3刷开始', '3刷看完']),
    );
  });
}
