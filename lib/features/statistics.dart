import 'package:flutter/material.dart';

import '../model/watch_entry.dart';

class WatchEvent {
  const WatchEvent(
    this.entry,
    this.date,
    this.precision,
    this.label, {
    this.countsRewatch = false,
  });
  final WatchEntry entry;
  final DateTime date;
  final DatePrecision precision;
  final String label;
  final bool countsRewatch;
}

typedef WatchPeriod = ({int year, int? month});

WatchPeriod periodForEvent(WatchEvent event) => (
  year: event.date.year,
  month: event.precision == DatePrecision.year ? null : event.date.month,
);

List<WatchPeriod> watchPeriods(Iterable<WatchEvent> events) {
  final periods = events.map(periodForEvent).toSet().toList();
  periods.sort((a, b) {
    final yearOrder = b.year.compareTo(a.year);
    if (yearOrder != 0) return yearOrder;
    if (a.month == null) return b.month == null ? 0 : 1;
    if (b.month == null) return -1;
    return b.month!.compareTo(a.month!);
  });
  return periods;
}

class RecordIssue {
  const RecordIssue(this.entry, this.message);
  final WatchEntry entry;
  final String message;
}

String formatWatchDate(DateTime date, DatePrecision precision) =>
    precision == DatePrecision.year
    ? '${date.year}'
    : precision == DatePrecision.month
    ? '${date.year}/${date.month}'
    : '${date.year}/${date.month}/${date.day}';

List<WatchEvent> watchEvents(Iterable<WatchEntry> entries) {
  final events = <WatchEvent>[];
  for (final entry in entries.where((entry) => !entry.deleted)) {
    if (entry.firstWatchDate case final date?) {
      events.add(WatchEvent(entry, date, entry.firstWatchPrecision, '开始'));
    }
    if (entry.finishDate case final date?) {
      events.add(WatchEvent(entry, date, entry.finishPrecision, '看完'));
    }
    if (entry.dropDate case final date?) {
      events.add(WatchEvent(entry, date, entry.dropPrecision, '弃坑'));
    }
    final sessions = entry.effectiveRewatchSessions;
    for (var i = 0; i < sessions.length; i++) {
      final session = sessions[i];
      final count = i + 2;
      if (session.startDate != null &&
          session.endDate != null &&
          session.startDate!.isAtSameMomentAs(session.endDate!) &&
          session.startPrecision == session.endPrecision) {
        events.add(
          WatchEvent(
            entry,
            session.startDate!,
            session.startPrecision,
            '$count刷',
            countsRewatch: true,
          ),
        );
      } else {
        if (session.startDate case final start?) {
          events.add(
            WatchEvent(
              entry,
              start,
              session.startPrecision,
              '$count刷开始',
              countsRewatch: true,
            ),
          );
        }
        if (session.endDate case final end?) {
          events.add(
            WatchEvent(
              entry,
              end,
              session.endPrecision,
              '$count刷看完',
              countsRewatch: session.startDate == null,
            ),
          );
        }
      }
    }
  }
  events.sort((a, b) {
    final order = b.date.compareTo(a.date);
    if (order != 0) return order;
    return (a.entry.historyOrder ?? 0).compareTo(b.entry.historyOrder ?? 0);
  });
  return events;
}

DateTime _latest(DateTime date, DatePrecision precision) => switch (precision) {
  DatePrecision.year => DateTime.utc(
    date.year + 1,
  ).subtract(const Duration(days: 1)),
  DatePrecision.month => DateTime.utc(
    date.year,
    date.month + 1,
  ).subtract(const Duration(days: 1)),
  DatePrecision.day => DateTime.utc(date.year, date.month, date.day),
};

List<RecordIssue> checkRecords(Iterable<WatchEntry> entries) {
  final visible = entries.where((entry) => !entry.deleted).toList();
  final byBangumi = <int, List<WatchEntry>>{};
  for (final entry in visible) {
    if (entry.bangumiId case final id?) {
      byBangumi.putIfAbsent(id, () => []).add(entry);
    }
  }
  final issues = <RecordIssue>[];
  final optional = <RecordIssue>[];
  for (final entry in visible) {
    if (entry.bangumiId == null) {
      optional.add(RecordIssue(entry, '可选：关联 Bangumi 资料'));
    }
    if (entry.status == WatchStatus.completed && entry.finishDate == null) {
      issues.add(RecordIssue(entry, '看完，但未填写结束日期'));
    }
    if (entry.status == WatchStatus.dropped && entry.dropDate == null) {
      issues.add(RecordIssue(entry, '弃坑，但未填写弃坑日期'));
    }
    if (entry.episode != null &&
        entry.episodeCount != null &&
        entry.episode! > entry.episodeCount!) {
      issues.add(RecordIssue(entry, '已看集数超过总集数'));
    }
    if (entry.firstWatchDate case final start?) {
      final finalDate = entry.status == WatchStatus.dropped
          ? entry.dropDate
          : entry.finishDate;
      final precision = entry.status == WatchStatus.dropped
          ? entry.dropPrecision
          : entry.finishPrecision;
      if (finalDate != null &&
          _latest(
            finalDate,
            precision,
          ).isBefore(DateTime.utc(start.year, start.month, start.day))) {
        issues.add(RecordIssue(entry, '结束日期早于开始日期'));
      }
    }
    for (var i = 0; i < entry.effectiveRewatchSessions.length; i++) {
      final session = entry.effectiveRewatchSessions[i];
      if (session.startDate != null &&
          session.endDate != null &&
          _latest(session.endDate!, session.endPrecision).isBefore(
            DateTime.utc(
              session.startDate!.year,
              session.startDate!.month,
              session.startDate!.day,
            ),
          )) {
        issues.add(RecordIssue(entry, '${i + 2}刷结束日期早于开始日期'));
      }
    }
    if (entry.bangumiId case final id?) {
      if (byBangumi[id]!.length > 1 && byBangumi[id]!.first.id != entry.id) {
        issues.add(RecordIssue(entry, '可能与另一条记录重复关联 Bangumi'));
      }
    }
  }
  issues.addAll(optional);
  return issues;
}

class StatisticsPage extends StatefulWidget {
  const StatisticsPage({
    super.key,
    required this.entries,
    required this.onOpen,
  });
  final List<WatchEntry> entries;
  final ValueChanged<WatchEntry> onOpen;

  @override
  State<StatisticsPage> createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage> {
  static const double _timelineItemExtent = 72;
  final ScrollController _eventScroll = ScrollController();
  final FixedExtentScrollController _periodScroll =
      FixedExtentScrollController();
  List<WatchEvent> _timelineEvents = const [];
  List<WatchPeriod> _timelinePeriods = const [];
  bool _movingPeriodFromEvents = false;
  int? year;
  WatchPeriod? selectedPeriod;
  bool showAllIssues = false;

  @override
  void initState() {
    super.initState();
    _eventScroll.addListener(_syncPeriodFromEvents);
  }

  @override
  void dispose() {
    _eventScroll.dispose();
    _periodScroll.dispose();
    super.dispose();
  }

  void _syncPeriodFromEvents() {
    if (_timelineEvents.isEmpty || !_eventScroll.hasClients) return;
    final index = (_eventScroll.offset / _timelineItemExtent).floor().clamp(
      0,
      _timelineEvents.length - 1,
    );
    final period = periodForEvent(_timelineEvents[index]);
    if (selectedPeriod == period) return;
    setState(() => selectedPeriod = period);
    final wheelIndex = _timelinePeriods.indexOf(period);
    if (wheelIndex >= 0 && _periodScroll.hasClients) {
      _movingPeriodFromEvents = true;
      _periodScroll.jumpToItem(wheelIndex);
      _movingPeriodFromEvents = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final allEvents = watchEvents(widget.entries);
    final years = allEvents.map((event) => event.date.year).toSet().toList()
      ..sort((a, b) => b.compareTo(a));
    final events = year == null
        ? allEvents
        : allEvents.where((event) => event.date.year == year).toList();
    final ids = events.map((event) => event.entry.id).toSet();
    final entries = year == null
        ? widget.entries
        : widget.entries.where((entry) => ids.contains(entry.id)).toList();
    final issues = checkRecords(entries);
    final started = events.where((event) => event.label == '开始').length;
    final finished = events.where((event) => event.label == '看完').length;
    final rewatches = events.where((event) => event.countsRewatch).length;
    final completedByMonth = List<int>.filled(12, 0);
    var yearOnlyCompletions = 0;
    for (final event in events.where((event) => event.label == '看完')) {
      if (event.precision == DatePrecision.year) {
        yearOnlyCompletions++;
      } else if (year != null) {
        completedByMonth[event.date.month - 1]++;
      }
    }
    final statuses = {
      for (final status in WatchStatus.values)
        status: entries.where((entry) => entry.status == status).length,
    };
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 80),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '年度回顾',
                    style: Theme.of(context).textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                DropdownButton<int?>(
                  value: year,
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('全部年份'),
                    ),
                    for (final value in years)
                      DropdownMenuItem<int?>(
                        value: value,
                        child: Text('$value 年'),
                      ),
                  ],
                  onChanged: (value) => setState(() {
                    year = value;
                    selectedPeriod = null;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (_eventScroll.hasClients) _eventScroll.jumpTo(0);
                      if (_periodScroll.hasClients) _periodScroll.jumpToItem(0);
                    });
                  }),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _numberCard(context, '作品', entries.length),
                _numberCard(context, '开始', started),
                _numberCard(context, '看完', finished),
                _numberCard(context, '二刷', rewatches),
              ],
            ),
            const SizedBox(height: 18),
            _section(
              context,
              '状态概览',
              Column(
                children: [
                  for (final status in WatchStatus.values)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 48,
                            child: Text(_statusLabel(status)),
                          ),
                          Expanded(
                            child: LinearProgressIndicator(
                              value: entries.isEmpty
                                  ? 0
                                  : statuses[status]! / entries.length,
                              minHeight: 7,
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          SizedBox(
                            width: 42,
                            child: Text(
                              '${statuses[status]}',
                              textAlign: TextAlign.end,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (year != null) ...[
              const SizedBox(height: 16),
              _section(
                context,
                '每月看完',
                Column(
                  children: [
                    for (var month = 1; month <= 12; month++)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            SizedBox(width: 48, child: Text('$month 月')),
                            Expanded(
                              child: LinearProgressIndicator(
                                value:
                                    completedByMonth[month - 1] /
                                    (completedByMonth
                                        .reduce((a, b) => a > b ? a : b)
                                        .clamp(1, 999999)),
                                minHeight: 7,
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            SizedBox(
                              width: 42,
                              child: Text(
                                '${completedByMonth[month - 1]}',
                                textAlign: TextAlign.end,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (yearOnlyCompletions > 0)
                      Text(
                        '$yearOnlyCompletions 条只记了年份，未分配到月份',
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            _section(context, '观看时间线', _timelinePanel(events)),
            const SizedBox(height: 16),
            _section(
              context,
              '记录检查 · ${issues.length}',
              Column(
                children: [
                  if (issues.isEmpty)
                    const ListTile(title: Text('没有发现需要核对的记录')),
                  for (final issue
                      in (showAllIssues ? issues : issues.take(12)))
                    ListTile(
                      dense: true,
                      title: Text(
                        issue.entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(issue.message),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => widget.onOpen(issue.entry),
                    ),
                  if (issues.length > 12)
                    TextButton(
                      onPressed: () =>
                          setState(() => showAllIssues = !showAllIssues),
                      child: Text(
                        showAllIssues ? '收起' : '查看全部 ${issues.length} 项',
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _timelinePanel(List<WatchEvent> events) {
    _timelineEvents = events;
    if (events.isEmpty) {
      _timelinePeriods = const [];
      return const ListTile(title: Text('还没有带日期的记录'));
    }
    final periods = watchPeriods(events);
    _timelinePeriods = periods;
    final active = periods.contains(selectedPeriod)
        ? selectedPeriod!
        : periods.first;
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 390,
      child: Row(
        children: [
          SizedBox(
            width: 88,
            child: ListWheelScrollView.useDelegate(
              key: ValueKey('timeline-month-wheel-${year ?? 'all'}'),
              controller: _periodScroll,
              itemExtent: 62,
              diameterRatio: 1.8,
              physics: const FixedExtentScrollPhysics(),
              overAndUnderCenterOpacity: 0.45,
              onSelectedItemChanged: (index) {
                if (_movingPeriodFromEvents ||
                    index < 0 ||
                    index >= periods.length) {
                  return;
                }
                final period = periods[index];
                if (selectedPeriod != period) {
                  setState(() => selectedPeriod = period);
                }
                final eventIndex = events.indexWhere(
                  (event) => periodForEvent(event) == period,
                );
                if (eventIndex >= 0 && _eventScroll.hasClients) {
                  _eventScroll.jumpTo(eventIndex * _timelineItemExtent);
                }
              },
              childDelegate: ListWheelChildBuilderDelegate(
                childCount: periods.length,
                builder: (context, index) {
                  final period = periods[index];
                  final selected = period == active;
                  return Center(
                    child: Container(
                      key: selected
                          ? ValueKey(
                              'timeline-active-${period.year}-${period.month}',
                            )
                          : null,
                      width: 82,
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      decoration: BoxDecoration(
                        color: selected ? colors.primaryContainer : null,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${period.year}',
                            style: TextStyle(
                              fontWeight: selected
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                          Text(
                            period.month == null ? '未记月' : '${period.month} 月',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: selected
                                      ? colors.onPrimaryContainer
                                      : colors.onSurfaceVariant,
                                ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          const VerticalDivider(width: 16),
          Expanded(
            child: ListView.builder(
              key: const ValueKey('timeline-all-events'),
              controller: _eventScroll,
              padding: const EdgeInsets.only(bottom: 318),
              itemExtent: _timelineItemExtent,
              itemCount: events.length,
              itemBuilder: (context, index) {
                final event = events[index];
                return ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  title: Text(
                    event.entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${formatWatchDate(event.date, event.precision)} · ${event.label}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => widget.onOpen(event.entry),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _numberCard(BuildContext context, String label, int value) => SizedBox(
    width: 138,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$value',
              style: Theme.of(context).textTheme.headlineMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            Text(label),
          ],
        ),
      ),
    ),
  );

  Widget _section(BuildContext context, String title, Widget child) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    ),
  );
}

String _statusLabel(WatchStatus status) => switch (status) {
  WatchStatus.planned => '想看',
  WatchStatus.watching => '在看',
  WatchStatus.completed => '看完',
  WatchStatus.paused => '搁置',
  WatchStatus.dropped => '弃坑',
};
