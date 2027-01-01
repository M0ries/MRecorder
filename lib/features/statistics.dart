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

class _WorkUnit {
  const _WorkUnit({
    required this.title,
    required this.members,
    required this.effectiveStatus,
    required this.tags,
    required this.studios,
    required this.airYear,
    required this.userRating,
    required this.bangumiScore,
  });

  final String title;
  final List<WatchEntry> members;
  final WatchStatus effectiveStatus;
  final List<String> tags;
  final List<String> studios;
  final int? airYear;
  final double? userRating;
  final double? bangumiScore;

  WatchEntry get primaryEntry => members.first;
  bool get isSeries => members.length > 1;
}

final RegExp _yearPrefixPattern = RegExp(r'^(\d{4})');

WatchStatus _aggregateSeriesStatus(List<WatchEntry> members) {
  if (members.length == 1) return members.first.status;
  final statuses = members.map((e) => e.status).toSet();
  for (final priority in const [
    WatchStatus.watching,
    WatchStatus.paused,
    WatchStatus.completed,
    WatchStatus.planned,
    WatchStatus.dropped,
  ]) {
    if (statuses.contains(priority)) return priority;
  }
  return members.first.status;
}

_WorkUnit _buildUnit(List<WatchEntry> members, {String? titleOverride}) {
  final tagSeen = <String>{};
  final tags = <String>[];
  final studioSeen = <String>{};
  final studios = <String>[];
  int? earliestAirYear;
  final userRatings = <double>[];
  final bgmScores = <double>[];

  for (final member in members) {
    for (final tag in member.bangumiTags) {
      final clean = tag.trim();
      if (clean.isNotEmpty && tagSeen.add(clean.toLowerCase())) {
        tags.add(clean);
      }
    }
    for (final studio in member.bangumiStudios) {
      final clean = studio.trim();
      if (clean.isNotEmpty && studioSeen.add(clean.toLowerCase())) {
        studios.add(clean);
      }
    }
    final match = _yearPrefixPattern.firstMatch(member.airDate);
    if (match != null) {
      final parsed = int.tryParse(match.group(1)!);
      if (parsed != null &&
          parsed >= 1900 &&
          parsed <= 2100 &&
          (earliestAirYear == null || parsed < earliestAirYear)) {
        earliestAirYear = parsed;
      }
    }
    if (member.rating != null && member.rating! > 0) {
      userRatings.add(member.rating!);
    }
    if (member.bangumiScore != null && member.bangumiScore! > 0) {
      bgmScores.add(member.bangumiScore!);
    }
  }

  final avgUser = userRatings.isEmpty
      ? null
      : userRatings.reduce((a, b) => a + b) / userRatings.length;
  final avgBgm = bgmScores.isEmpty
      ? null
      : bgmScores.reduce((a, b) => a + b) / bgmScores.length;

  final title = (titleOverride != null && titleOverride.trim().isNotEmpty)
      ? titleOverride.trim()
      : members.first.title;

  return _WorkUnit(
    title: title,
    members: members,
    effectiveStatus: _aggregateSeriesStatus(members),
    tags: tags,
    studios: studios,
    airYear: earliestAirYear,
    userRating: avgUser,
    bangumiScore: avgBgm,
  );
}

List<_WorkUnit> _buildWorkUnits(
  List<WatchEntry> entries, {
  required bool groupBySeries,
}) {
  if (!groupBySeries) {
    return [for (final entry in entries) _buildUnit([entry])];
  }
  final bySeries = <String, List<WatchEntry>>{};
  final singles = <WatchEntry>[];
  for (final entry in entries) {
    if (entry.seriesId.isNotEmpty) {
      bySeries.putIfAbsent(entry.seriesId, () => []).add(entry);
    } else {
      singles.add(entry);
    }
  }
  return [
    for (final members in bySeries.values)
      _buildUnit(members, titleOverride: members.first.seriesName),
    for (final entry in singles) _buildUnit([entry]),
  ];
}

int _computeTotalEpisodes(List<WatchEntry> entries, int? year) {
  var total = 0;
  for (final entry in entries) {
    final baseWatched =
        entry.episode ??
        (entry.status == WatchStatus.completed
            ? entry.episodeCount ?? 0
            : 0);
    if (year == null) {
      total += baseWatched;
      final rewatchCount = entry.effectiveRewatchSessions
          .where((s) => s.startDate != null || s.endDate != null)
          .length;
      if (rewatchCount > 0) {
        total += rewatchCount * (entry.episodeCount ?? baseWatched);
      }
    } else {
      final baseInYear =
          entry.finishDate?.year == year ||
          entry.firstWatchDate?.year == year ||
          entry.dropDate?.year == year;
      if (baseInYear) {
        total += baseWatched;
      }
      final rewatchInYear = entry.effectiveRewatchSessions.where((s) {
        final refYear = s.endDate?.year ?? s.startDate?.year;
        return refYear == year;
      }).length;
      if (rewatchInYear > 0) {
        total += rewatchInYear * (entry.episodeCount ?? baseWatched);
      }
    }
  }
  return total;
}

String _decadeLabel(int year) {
  if (year < 1990) return '1980s 及更早';
  final decade = (year ~/ 10) * 10;
  return '${decade}s';
}

int _decadeOrder(String label) => switch (label) {
  '1980s 及更早' => 1980,
  _ => int.tryParse(label.substring(0, 4)) ?? 0,
};

DateTime _dateOnlyUtc(DateTime value) =>
    DateTime.utc(value.year, value.month, value.day);

class StatisticsPage extends StatefulWidget {
  const StatisticsPage({
    super.key,
    required this.entries,
    required this.onOpen,
    this.onRefreshBangumiMetadata,
    this.refreshingBangumiMetadata = false,
    this.referenceToday,
    this.initialGroupBySeries = true,
  });
  final List<WatchEntry> entries;
  final ValueChanged<WatchEntry> onOpen;
  final VoidCallback? onRefreshBangumiMetadata;
  final bool refreshingBangumiMetadata;
  final DateTime? referenceToday;
  final bool initialGroupBySeries;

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
  late bool groupBySeries = widget.initialGroupBySeries;
  DateTime? selectedHeatmapDay;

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

  void _showEntriesSheet(String title, List<WatchEntry> items) {
    if (items.isEmpty) return;
    final unique = <String, WatchEntry>{
      for (final item in items) item.id: item,
    }.values.toList();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.65,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  '$title · ${unique.length} 项',
                  style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: unique.length,
                  itemBuilder: (_, index) {
                    final item = unique[index];
                    final details = <String>[
                      _kindLabel(item.kind),
                      _statusLabel(item.status),
                      if (item.rating != null && item.rating! > 0)
                        '${item.rating!.toStringAsFixed(1)} 分',
                      if (item.seriesName.isNotEmpty) item.seriesName,
                    ];
                    return ListTile(
                      title: Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(details.join(' · ')),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        widget.onOpen(item);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showUnitsSheet(String title, List<_WorkUnit> units) {
    final entries = <WatchEntry>[
      for (final unit in units) ...unit.members,
    ];
    if (!groupBySeries) {
      _showEntriesSheet(title, entries);
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.65,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  '$title · ${units.length} 部',
                  style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: units.length,
                  itemBuilder: (_, index) {
                    final unit = units[index];
                    final details = <String>[
                      _statusLabel(unit.effectiveStatus),
                      if (unit.isSeries) '共 ${unit.members.length} 季/篇',
                      if (unit.userRating != null)
                        '我的 ${unit.userRating!.toStringAsFixed(1)} 分',
                      if (unit.bangumiScore != null)
                        'Bgm ${unit.bangumiScore!.toStringAsFixed(1)}',
                    ];
                    return ListTile(
                      title: Text(
                        unit.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(details.join(' · ')),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        if (unit.isSeries) {
                          _showEntriesSheet(unit.title, unit.members);
                        } else {
                          widget.onOpen(unit.primaryEntry);
                        }
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visibleEntries = widget.entries.where((e) => !e.deleted).toList();
    final allEvents = watchEvents(visibleEntries);
    final years = allEvents.map((event) => event.date.year).toSet().toList()
      ..sort((a, b) => b.compareTo(a));
    final events = year == null
        ? allEvents
        : allEvents.where((event) => event.date.year == year).toList();
    final eventEntryIds = events.map((event) => event.entry.id).toSet();
    final entries = year == null
        ? visibleEntries
        : visibleEntries
              .where((entry) => eventEntryIds.contains(entry.id))
              .toList();
    final workUnits = _buildWorkUnits(entries, groupBySeries: groupBySeries);
    final issues = checkRecords(entries);
    final started = events.where((event) => event.label == '开始').length;
    final finished = events.where((event) => event.label == '看完').length;
    final rewatches = events.where((event) => event.countsRewatch).length;
    final totalEpisodes = _computeTotalEpisodes(entries, year);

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
        status: workUnits
            .where((unit) => unit.effectiveStatus == status)
            .length,
    };

    final bangumiLinkedCount = entries.where((e) => e.bangumiId != null).length;
    final missingBangumiMetaCount = entries
        .where(
          (e) =>
              e.bangumiId != null &&
              e.bangumiTags.isEmpty &&
              e.bangumiStudios.isEmpty,
        )
        .length;

    // Aggregations across _WorkUnit (deduplicated per series when enabled)
    final tagMap = <String, List<_WorkUnit>>{};
    final tagLabels = <String, String>{};
    final studioMap = <String, List<_WorkUnit>>{};
    final studioLabels = <String, String>{};
    final decadeMap = <String, List<_WorkUnit>>{};
    final userRatedUnits = <_WorkUnit>[];
    final bgmRatedUnits = <_WorkUnit>[];
    final dualRatedUnits = <_WorkUnit>[];
    final scoreBuckets = {
      for (var s = 10; s >= 1; s--) s: <_WorkUnit>[],
    };

    for (final unit in workUnits) {
      for (final tag in unit.tags) {
        final key = tag.toLowerCase();
        tagLabels.putIfAbsent(key, () => tag);
        tagMap.putIfAbsent(key, () => []).add(unit);
      }
      for (final studio in unit.studios) {
        final key = studio.toLowerCase();
        studioLabels.putIfAbsent(key, () => studio);
        studioMap.putIfAbsent(key, () => []).add(unit);
      }
      if (unit.airYear case final airYear?) {
        final label = _decadeLabel(airYear);
        decadeMap.putIfAbsent(label, () => []).add(unit);
      }
      if (unit.userRating != null) {
        userRatedUnits.add(unit);
        final bucket = unit.userRating!.round().clamp(1, 10);
        scoreBuckets[bucket]!.add(unit);
      }
      if (unit.bangumiScore != null) {
        bgmRatedUnits.add(unit);
      }
      if (unit.userRating != null && unit.bangumiScore != null) {
        dualRatedUnits.add(unit);
      }
    }

    final topTags = tagMap.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.length.compareTo(a.value.length);
        return byCount != 0
            ? byCount
            : tagLabels[a.key]!.compareTo(tagLabels[b.key]!);
      });
    final topStudios = studioMap.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.length.compareTo(a.value.length);
        return byCount != 0
            ? byCount
            : studioLabels[a.key]!.compareTo(studioLabels[b.key]!);
      });
    final sortedDecades = decadeMap.entries.toList()
      ..sort((a, b) => _decadeOrder(b.key).compareTo(_decadeOrder(a.key)));

    final kindMap = {
      for (final kind in WatchKind.values)
        kind: entries.where((entry) => entry.kind == kind).toList(),
    };

    final userAvg = userRatedUnits.isEmpty
        ? null
        : userRatedUnits
                  .map((u) => u.userRating!)
                  .reduce((a, b) => a + b) /
              userRatedUnits.length;
    final bgmAvg = bgmRatedUnits.isEmpty
        ? null
        : bgmRatedUnits
                  .map((u) => u.bangumiScore!)
                  .reduce((a, b) => a + b) /
              bgmRatedUnits.length;
    final dualDelta = dualRatedUnits.isEmpty
        ? null
        : dualRatedUnits
                  .map((u) => u.userRating! - u.bangumiScore!)
                  .reduce((a, b) => a + b) /
              dualRatedUnits.length;

    final colors = Theme.of(context).colorScheme;
    final workLabel = groupBySeries && workUnits.length != entries.length
        ? '作品（共 ${entries.length} 季/篇）'
        : '作品';
    final hasScorePanel = userAvg != null || bgmAvg != null;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 80),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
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
                    selectedHeatmapDay = null;
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (_eventScroll.hasClients) _eventScroll.jumpTo(0);
                      if (_periodScroll.hasClients) _periodScroll.jumpToItem(0);
                    });
                  }),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment<bool>(
                      value: true,
                      icon: Icon(Icons.folder_copy_outlined, size: 16),
                      label: Text('按系列合并'),
                    ),
                    ButtonSegment<bool>(
                      value: false,
                      icon: Icon(Icons.view_module_outlined, size: 16),
                      label: Text('按单条目'),
                    ),
                  ],
                  selected: {groupBySeries},
                  onSelectionChanged: (selection) => setState(() {
                    groupBySeries = selection.first;
                  }),
                ),
                if (missingBangumiMetaCount > 0 &&
                    widget.onRefreshBangumiMetadata != null)
                  OutlinedButton.icon(
                    onPressed: widget.refreshingBangumiMetadata
                        ? null
                        : widget.onRefreshBangumiMetadata,
                    icon: widget.refreshingBangumiMetadata
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_awesome_outlined, size: 16),
                    label: Text(
                      widget.refreshingBangumiMetadata
                          ? '正在补齐标签…'
                          : '补齐 Bangumi 标签资料 ($missingBangumiMetaCount)',
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _rollingIntCard(
                  context,
                  id: 'works',
                  label: workLabel,
                  value: workUnits.length,
                  wide: workLabel.length > 4,
                ),
                _rollingIntCard(
                  context,
                  id: 'episodes',
                  label: '累计集数',
                  value: totalEpisodes,
                ),
                _rollingIntCard(
                  context,
                  id: 'started',
                  label: '开始',
                  value: started,
                ),
                _rollingIntCard(
                  context,
                  id: 'finished',
                  label: '看完',
                  value: finished,
                ),
                _rollingIntCard(
                  context,
                  id: 'rewatches',
                  label: '多刷',
                  value: rewatches,
                ),
                if (userAvg != null)
                  _rollingDoubleCard(
                    context,
                    id: 'avg-rating',
                    label: '我的均分',
                    value: userAvg,
                  ),
              ],
            ),
            const SizedBox(height: 18),
            _section(
              context,
              year == null ? '追番热力图 · 最近 365 天' : '追番热力图 · $year 年',
              _heatmapPanel(context, events),
            ),
            const SizedBox(height: 16),
            _section(
              context,
              'Bangumi 偏好标签 Top 12',
              topTags.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        bangumiLinkedCount == 0
                            ? '关联 Bangumi 作品后，这里会自动统计题材与属性偏好。'
                            : '当前还没有缓存到 Bangumi 标签资料，点击上方「补齐 Bangumi 标签资料」即可加载。',
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                    )
                  : Column(
                      children: [
                        for (final entry in topTags.take(12))
                          _interactiveBarRow(
                            context,
                            label: tagLabels[entry.key]!,
                            count: entry.value.length,
                            maxCount: topTags.first.value.length,
                            labelWidth: 96,
                            suffix: groupBySeries ? '部' : '条',
                            onTap: () => _showUnitsSheet(
                              '标签：${tagLabels[entry.key]!}',
                              entry.value,
                            ),
                          ),
                      ],
                    ),
            ),
            if (topStudios.isNotEmpty) ...[
              const SizedBox(height: 16),
              _section(
                context,
                '常看动画制作公司 Top 8',
                Column(
                  children: [
                    for (final entry in topStudios.take(8))
                      _interactiveBarRow(
                        context,
                        label: studioLabels[entry.key]!,
                        count: entry.value.length,
                        maxCount: topStudios.first.value.length,
                        labelWidth: 120,
                        suffix: groupBySeries ? '部' : '条',
                        onTap: () => _showUnitsSheet(
                          '制作公司：${studioLabels[entry.key]!}',
                          entry.value,
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            _section(
              context,
              '作品类型与首播年代',
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '类型分布（按单条目）',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  for (final kind in WatchKind.values)
                    _interactiveBarRow(
                      context,
                      label: _kindLabel(kind),
                      count: kindMap[kind]!.length,
                      maxCount: entries.isEmpty
                          ? 1
                          : kindMap.values
                                .map((list) => list.length)
                                .reduce((a, b) => a > b ? a : b)
                                .clamp(1, 999999),
                      labelWidth: 72,
                      suffix: '条',
                      onTap: kindMap[kind]!.isEmpty
                          ? null
                          : () => _showEntriesSheet(
                              '类型：${_kindLabel(kind)}',
                              kindMap[kind]!,
                            ),
                    ),
                  if (sortedDecades.isNotEmpty) ...[
                    const Divider(height: 24),
                    Text(
                      groupBySeries ? '首播年代（按系列最早）' : '首播年代',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final entry in sortedDecades)
                      _interactiveBarRow(
                        context,
                        label: entry.key,
                        count: entry.value.length,
                        maxCount: sortedDecades
                            .map((e) => e.value.length)
                            .reduce((a, b) => a > b ? a : b)
                            .clamp(1, 999999),
                        labelWidth: 96,
                        suffix: groupBySeries ? '部' : '条',
                        onTap: () => _showUnitsSheet(
                          '年代：${entry.key}',
                          entry.value,
                        ),
                      ),
                  ],
                ],
              ),
            ),
            if (hasScorePanel) ...[
              const SizedBox(height: 16),
              _section(
                context,
                '评分分布与社区对比',
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 16,
                      runSpacing: 8,
                      children: [
                        if (userAvg != null)
                          Text(
                            '我的均分：${userAvg.toStringAsFixed(2)}（${userRatedUnits.length} ${groupBySeries ? '部' : '条'}）',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        if (bgmAvg != null)
                          Text(
                            'Bangumi 均分：${bgmAvg.toStringAsFixed(2)}（${bgmRatedUnits.length} ${groupBySeries ? '部' : '条'}）',
                            style: TextStyle(color: colors.onSurfaceVariant),
                          ),
                        if (dualDelta != null)
                          Text(
                            '同项差值：${dualDelta >= 0 ? '+' : ''}${dualDelta.toStringAsFixed(2)}',
                            style: TextStyle(color: colors.primary),
                          ),
                      ],
                    ),
                    if (userRatedUnits.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      for (var score = 10; score >= 1; score--)
                        _interactiveBarRow(
                          context,
                          label: '$score 分',
                          count: scoreBuckets[score]!.length,
                          maxCount: scoreBuckets.values
                              .map((list) => list.length)
                              .reduce((a, b) => a > b ? a : b)
                              .clamp(1, 999999),
                          labelWidth: 54,
                          suffix: groupBySeries ? '部' : '条',
                          onTap: scoreBuckets[score]!.isEmpty
                              ? null
                              : () => _showUnitsSheet(
                                  '$score 分作品',
                                  scoreBuckets[score]!,
                                ),
                        ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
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
                              value: workUnits.isEmpty
                                  ? 0
                                  : statuses[status]! / workUnits.length,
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
      ),
    );
  }

  Widget _heatmapPanel(BuildContext context, List<WatchEvent> events) {
    final colors = Theme.of(context).colorScheme;
    final today = _dateOnlyUtc(widget.referenceToday ?? DateTime.now());
    final DateTime rangeStart;
    final DateTime rangeEnd;
    if (year != null) {
      rangeStart = DateTime.utc(year!, 1, 1);
      rangeEnd = DateTime.utc(year!, 12, 31);
    } else {
      rangeEnd = today;
      rangeStart = today.subtract(const Duration(days: 364));
    }

    final byDay = <DateTime, List<WatchEvent>>{};
    var fuzzyEventCount = 0;
    for (final event in events) {
      if (event.precision != DatePrecision.day) {
        fuzzyEventCount++;
        continue;
      }
      final day = _dateOnlyUtc(event.date);
      if (day.isBefore(rangeStart) || day.isAfter(rangeEnd)) continue;
      byDay.putIfAbsent(day, () => []).add(event);
    }

    final gridStart = rangeStart.subtract(
      Duration(days: rangeStart.weekday - DateTime.monday),
    );
    final totalDaysFromGridStart =
        rangeEnd.difference(gridStart).inDays + 1;
    final weekCount = (totalDaysFromGridStart / 7).ceil().clamp(52, 54);

    Color levelColor(int count) {
      if (count <= 0) return colors.surfaceContainerHighest.withValues(alpha: 0.55);
      if (count == 1) return colors.primary.withValues(alpha: 0.28);
      if (count == 2) return colors.primary.withValues(alpha: 0.50);
      if (count == 3) return colors.primary.withValues(alpha: 0.74);
      return colors.primary;
    }

    final activeDayCount = byDay.length;
    final exactEventCount = byDay.values.fold<int>(
      0,
      (sum, list) => sum + list.length,
    );
    const cellSize = 11.0;
    const cellGap = 3.0;
    const colWidth = cellSize + cellGap;
    final selectedEvents = selectedHeatmapDay == null
        ? const <WatchEvent>[]
        : (byDay[selectedHeatmapDay!] ?? const <WatchEvent>[]);

    final monthLabels = <int, String>{};
    int? lastMonth;
    for (var w = 0; w < weekCount; w++) {
      final weekStart = gridStart.add(Duration(days: w * 7));
      for (var d = 0; d < 7; d++) {
        final day = weekStart.add(Duration(days: d));
        if (day.isBefore(rangeStart) || day.isAfter(rangeEnd)) continue;
        if (day.day == 1 || (lastMonth == null && w == 0)) {
          if (day.month != lastMonth) {
            monthLabels[w] = '${day.month}月';
            lastMonth = day.month;
            break;
          }
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 18, right: 6),
                child: Column(
                  children: const [
                    SizedBox(height: cellSize, child: Text('一', style: TextStyle(fontSize: 9))),
                    SizedBox(height: cellGap),
                    SizedBox(height: cellSize),
                    SizedBox(height: cellGap),
                    SizedBox(height: cellSize, child: Text('三', style: TextStyle(fontSize: 9))),
                    SizedBox(height: cellGap),
                    SizedBox(height: cellSize),
                    SizedBox(height: cellGap),
                    SizedBox(height: cellSize, child: Text('五', style: TextStyle(fontSize: 9))),
                    SizedBox(height: cellGap),
                    SizedBox(height: cellSize),
                    SizedBox(height: cellGap),
                    SizedBox(height: cellSize, child: Text('日', style: TextStyle(fontSize: 9))),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: weekCount * colWidth,
                    height: 16,
                    child: Stack(
                      children: [
                        for (final entry in monthLabels.entries)
                          Positioned(
                            left: entry.key * colWidth,
                            child: Text(
                              entry.value,
                              style: TextStyle(
                                fontSize: 10,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var w = 0; w < weekCount; w++)
                        Padding(
                          padding: const EdgeInsets.only(right: cellGap),
                          child: Column(
                            children: [
                              for (var d = 0; d < 7; d++)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    bottom: cellGap,
                                  ),
                                  child: () {
                                    final day = gridStart.add(
                                      Duration(days: w * 7 + d),
                                    );
                                    final inRange =
                                        !day.isBefore(rangeStart) &&
                                        !day.isAfter(rangeEnd);
                                    if (!inRange) {
                                      return const SizedBox(
                                        width: cellSize,
                                        height: cellSize,
                                      );
                                    }
                                    final count = byDay[day]?.length ?? 0;
                                    final isSelected =
                                        selectedHeatmapDay == day;
                                    return Tooltip(
                                      message:
                                          '${day.year}/${day.month}/${day.day} · $count 条动态',
                                      child: GestureDetector(
                                        key: ValueKey(
                                          'heatmap-day-${day.year}-${day.month}-${day.day}',
                                        ),
                                        onTap: () => setState(() {
                                          selectedHeatmapDay = isSelected
                                              ? null
                                              : day;
                                        }),
                                        child: Container(
                                          width: cellSize,
                                          height: cellSize,
                                          decoration: BoxDecoration(
                                            color: levelColor(count),
                                            borderRadius: BorderRadius.circular(
                                              2.5,
                                            ),
                                            border: isSelected
                                                ? Border.all(
                                                    color: colors.onSurface,
                                                    width: 1.5,
                                                  )
                                                : null,
                                          ),
                                        ),
                                      ),
                                    );
                                  }(),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '活跃 $activeDayCount 天 · 共 $exactEventCount 条精确到日的动态',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '少 ',
                  style: TextStyle(
                    fontSize: 11,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                for (final sample in const [0, 1, 2, 3, 4])
                  Container(
                    width: 10,
                    height: 10,
                    margin: const EdgeInsets.symmetric(horizontal: 1.5),
                    decoration: BoxDecoration(
                      color: levelColor(sample),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                Text(
                  ' 多',
                  style: TextStyle(
                    fontSize: 11,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
        if (fuzzyEventCount > 0) ...[
          const SizedBox(height: 4),
          Text(
            '另有 $fuzzyEventCount 条仅记录到年/月的动态未计入单日格',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: selectedHeatmapDay == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Material(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    clipBehavior: Clip.antiAlias,
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${selectedHeatmapDay!.year}/${selectedHeatmapDay!.month}/${selectedHeatmapDay!.day} · ${selectedEvents.length} 条动态',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () =>
                                    setState(() => selectedHeatmapDay = null),
                              ),
                            ],
                          ),
                          if (selectedEvents.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Text(
                                '这一天没有记录动态',
                                style: TextStyle(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            )
                          else
                            for (final event in selectedEvents)
                              ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                title: Text(
                                  event.entry.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(event.label),
                                trailing: const Icon(
                                  Icons.chevron_right,
                                  size: 18,
                                ),
                                onTap: () => widget.onOpen(event.entry),
                              ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _interactiveBarRow(
    BuildContext context, {
    required String label,
    required int count,
    required int maxCount,
    required double labelWidth,
    required String suffix,
    VoidCallback? onTap,
  }) {
    final safeMax = maxCount <= 0 ? 1 : maxCount;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
        child: Row(
          children: [
            SizedBox(
              width: labelWidth,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: LinearProgressIndicator(
                value: (count / safeMax).clamp(0.0, 1.0),
                minHeight: 8,
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 52,
              child: Text(
                '$count $suffix',
                textAlign: TextAlign.end,
                style: Theme.of(context).textTheme.bodySmall,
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

  Widget _rollingIntCard(
    BuildContext context, {
    required String id,
    required String label,
    required int value,
    bool wide = false,
  }) => SizedBox(
    width: wide ? 178 : 138,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TweenAnimationBuilder<double>(
              key: ValueKey('stat-metric-$id-$year-$groupBySeries'),
              tween: Tween<double>(begin: 0, end: value.toDouble()),
              duration: const Duration(milliseconds: 600),
              curve: Curves.easeOutCubic,
              builder: (context, animated, _) => Text(
                '${animated.round()}',
                style: Theme.of(context).textTheme.headlineMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    ),
  );

  Widget _rollingDoubleCard(
    BuildContext context, {
    required String id,
    required String label,
    required double value,
  }) => SizedBox(
    width: 138,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TweenAnimationBuilder<double>(
              key: ValueKey('stat-metric-$id-$year-$groupBySeries'),
              tween: Tween<double>(begin: 0, end: value),
              duration: const Duration(milliseconds: 600),
              curve: Curves.easeOutCubic,
              builder: (context, animated, _) => Text(
                animated.toStringAsFixed(1),
                style: Theme.of(context).textTheme.headlineMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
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

String _kindLabel(WatchKind kind) => switch (kind) {
  WatchKind.anime => '动漫',
  WatchKind.ova => 'OVA',
  WatchKind.movie => '电影',
  WatchKind.series => '剧集',
};
