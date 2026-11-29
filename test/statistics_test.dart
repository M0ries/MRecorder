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
        ['2025-08', '2024'],
      );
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
}
