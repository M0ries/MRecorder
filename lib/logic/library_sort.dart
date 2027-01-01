import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../data/bangumi.dart';
import '../model/manual_order.dart';
import '../model/watch_entry.dart';

const accentColors = <({String id, String name, Color color})>[
  (id: 'default', name: '默认', color: Color(0xFF5065B8)),
  (id: 'teal', name: '青色', color: Color(0xFF148B83)),
  (id: 'blue', name: '蓝色', color: Color(0xFF5065B8)),
  (id: 'indigo', name: '靛蓝色', color: Color(0xFF6775B1)),
  (id: 'violet', name: '紫罗兰色', color: Color(0xFF8262AE)),
  (id: 'pink', name: '粉红色', color: Color(0xFFBA6287)),
  (id: 'yellow', name: '黄色', color: Color(0xFFB99836)),
  (id: 'orange', name: '橙色', color: Color(0xFFC66B39)),
  (id: 'deepOrange', name: '深橙色', color: Color(0xFFAE6248)),
  // Keep older saved choices valid.
  (id: 'green', name: '绿色', color: Color(0xFF4E8061)),
  (id: 'purple', name: '紫色', color: Color(0xFF8464B2)),
];

Color accentFor(String id) {
  for (final choice in accentColors) {
    if (choice.id == id) return choice.color;
  }
  return accentColors.first.color;
}

const importFileTypeGroup = XTypeGroup(
  label: 'JSON 历史文件',
  extensions: ['json', 'jsonl'],
  uniformTypeIdentifiers: ['public.json', 'public.plain-text'],
);

String statusName(WatchStatus status) => switch (status) {
  WatchStatus.planned => '想看',
  WatchStatus.watching => '在看',
  WatchStatus.completed => '看完',
  WatchStatus.paused => '搁置',
  WatchStatus.dropped => '弃坑',
};

String kindName(WatchKind kind) => switch (kind) {
  WatchKind.anime => '动漫',
  WatchKind.ova => 'OVA',
  WatchKind.movie => '电影',
  WatchKind.series => '剧集',
};

String formatSlashDate(DateTime value, DatePrecision precision) =>
    switch (precision) {
      DatePrecision.year => '${value.year}',
      DatePrecision.month => '${value.year}/${value.month}',
      DatePrecision.day => '${value.year}/${value.month}/${value.day}',
    };

String formatOptionalDate(
  DateTime? value, [
  DatePrecision precision = DatePrecision.day,
]) {
  if (value == null) return '未设置';
  return formatSlashDate(value, precision);
}

String formatDurationMs(int? ms) {
  if (ms == null || ms <= 0) return '';
  final d = Duration(milliseconds: ms);
  return '${d.inHours.toString().padLeft(2, '0')}:${(d.inMinutes % 60).toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
}

enum LibrarySort { updated, firstWatch, finish, lastWatch, title, history }

bool canArrangeLibrarySort(LibrarySort sort) =>
    sort != LibrarySort.updated && sort != LibrarySort.title;

String libraryItemKey(Object item) => item is WatchEntry
    ? 'e:${item.id}'
    : 's:${(item as List<WatchEntry>).first.seriesId}';

SortPlacement entryPlacement(WatchEntry entry, LibrarySort sort) {
  DateTime? date;
  var precision = DatePrecision.day;
  if (sort == LibrarySort.firstWatch || sort == LibrarySort.history) {
    date = entry.firstWatchDate;
    precision = entry.firstWatchPrecision;
  } else if (sort == LibrarySort.finish) {
    date = entry.status == WatchStatus.dropped
        ? entry.dropDate
        : entry.finishDate;
    precision = entry.status == WatchStatus.dropped
        ? entry.dropPrecision
        : entry.finishPrecision;
  } else if (sort == LibrarySort.lastWatch) {
    final recent = <({DateTime date, DatePrecision precision})>[
      if (entry.lastWatchAt != null)
        (date: entry.lastWatchAt!, precision: DatePrecision.day),
      if (entry.firstWatchDate != null)
        (date: entry.firstWatchDate!, precision: entry.firstWatchPrecision),
      if (entry.finishDate != null)
        (date: entry.finishDate!, precision: entry.finishPrecision),
      if (entry.dropDate != null)
        (date: entry.dropDate!, precision: entry.dropPrecision),
      for (final session in entry.effectiveRewatchSessions)
        if (session.endDate != null)
          (date: session.endDate!, precision: session.endPrecision)
        else if (session.startDate != null)
          (date: session.startDate!, precision: session.startPrecision),
    ]..sort((a, b) => a.date.compareTo(b.date));
    if (recent.isNotEmpty) {
      date = recent.last.date;
      precision = recent.last.precision;
    } else if (entry.status == WatchStatus.watching) {
      date = entry.updatedAt;
    }
  }
  return SortPlacement(
    key: libraryItemKey(entry),
    date: date,
    precision: precision,
    watching: entry.status == WatchStatus.watching,
  );
}

SortPlacement libraryItemPlacement(Object item, LibrarySort sort) {
  if (item is WatchEntry) return entryPlacement(item, sort);
  final members = item as List<WatchEntry>;
  final parts = members.map((entry) => entryPlacement(entry, sort)).toList();
  final dated = parts.where((part) => part.date != null).toList()
    ..sort((a, b) => a.date!.compareTo(b.date!));
  final chosen = dated.isEmpty
      ? null
      : sort == LibrarySort.firstWatch || sort == LibrarySort.history
      ? dated.first
      : dated.last;
  return SortPlacement(
    key: libraryItemKey(item),
    date: chosen?.date,
    precision: chosen?.precision ?? DatePrecision.day,
    watching: parts.any((part) => part.watching),
    locked: parts.any(
      (part) => part.date != null && part.precision == DatePrecision.day,
    ),
  );
}

String librarySortName(LibrarySort sort) => switch (sort) {
  LibrarySort.updated => '最近修改',
  LibrarySort.firstWatch => '开始日期',
  LibrarySort.finish => '结束日期',
  LibrarySort.lastWatch => '最近观看',
  LibrarySort.title => '作品名称',
  LibrarySort.history => '观看顺序',
};

DateTime? recentWatchDate(WatchEntry entry) {
  final dates = <DateTime>[
    if (entry.lastWatchAt != null) entry.lastWatchAt!,
    if (entry.firstWatchDate != null) entry.firstWatchDate!,
    if (entry.finishDate != null) entry.finishDate!,
    if (entry.dropDate != null) entry.dropDate!,
    for (final session in entry.effectiveRewatchSessions)
      if (session.endDate != null)
        session.endDate!
      else if (session.startDate != null)
        session.startDate!,
  ];
  if (dates.isEmpty) {
    return entry.status == WatchStatus.watching ? entry.updatedAt : null;
  }
  dates.sort();
  return dates.last;
}

int compareEntries(
  WatchEntry a,
  WatchEntry b,
  LibrarySort sort,
  bool descending,
) {
  if (sort == LibrarySort.lastWatch &&
      (a.status == WatchStatus.watching) !=
          (b.status == WatchStatus.watching)) {
    return a.status == WatchStatus.watching ? -1 : 1;
  }
  if (sort == LibrarySort.title) {
    final result = a.title.compareTo(b.title);
    return result == 0
        ? a.id.compareTo(b.id)
        : descending
        ? -result
        : result;
  }
  if (sort == LibrarySort.history &&
      a.historyOrder != null &&
      b.historyOrder != null) {
    final ordered = a.historyOrder!.compareTo(b.historyOrder!);
    if (ordered != 0) return descending ? -ordered : ordered;
  }
  DateTime? value(WatchEntry entry) => switch (sort) {
    LibrarySort.updated => entry.updatedAt,
    LibrarySort.firstWatch => entry.firstWatchDate,
    LibrarySort.finish =>
      entry.status == WatchStatus.dropped ? entry.dropDate : entry.finishDate,
    LibrarySort.lastWatch => recentWatchDate(entry),
    LibrarySort.title => null,
    LibrarySort.history => entry.firstWatchDate,
  };
  DatePrecision precisionOf(WatchEntry entry) => switch (sort) {
    LibrarySort.firstWatch => entry.firstWatchPrecision,
    LibrarySort.history => entry.firstWatchPrecision,
    LibrarySort.finish =>
      entry.status == WatchStatus.dropped
          ? entry.dropPrecision
          : entry.finishPrecision,
    _ => DatePrecision.day,
  };
  final first = value(a), second = value(b);
  int tieBreak() {
    if (a.historyOrder != null && b.historyOrder != null) {
      final ordered = a.historyOrder!.compareTo(b.historyOrder!);
      if (ordered != 0) return descending ? -ordered : ordered;
    }
    return a.title.compareTo(b.title);
  }

  if (first == null && second == null) return tieBreak();
  if (first == null) return 1;
  if (second == null) return -1;
  if (first.year == second.year &&
      a.historyOrder != null &&
      b.historyOrder != null &&
      (precisionOf(a) == DatePrecision.year ||
          precisionOf(b) == DatePrecision.year ||
          (first.month == second.month &&
              (precisionOf(a) == DatePrecision.month ||
                  precisionOf(b) == DatePrecision.month)))) {
    return tieBreak();
  }
  final result = first.compareTo(second);
  return result == 0
      ? tieBreak()
      : descending
      ? -result
      : result;
}

String seriesDateRange(
  DateTime? start,
  DatePrecision startPrecision,
  DateTime? end,
  DatePrecision endPrecision,
) {
  if (start == null && end == null) return '';
  if (start == null) return '截至 ${formatSlashDate(end!, endPrecision)}';
  final first = formatSlashDate(start, startPrecision);
  if (end == null) return '$first →';
  final last = formatSlashDate(end, endPrecision);
  if (first == last) return first;
  final compactEnd = start.year == end.year
      ? switch (endPrecision) {
          DatePrecision.year => '${end.year}',
          DatePrecision.month => '${end.month}',
          DatePrecision.day => '${end.month}/${end.day}',
        }
      : last;
  return '$first → $compactEnd';
}

String _normalizedWorkTitle(String title) => title.toLowerCase().replaceAll(
  RegExp(r'[\s\u3000·・!！?？。、，,.:：\-—_（）()\[\]【】]+'),
  '',
);

List<WatchEntry> matchingBangumiEntries(
  Iterable<WatchEntry> entries,
  BangumiSubject subject,
) {
  final visible = entries.where((entry) => !entry.deleted).toList();
  final byId = visible.where((entry) => entry.bangumiId == subject.id).toList();
  if (byId.isNotEmpty) return byId;
  final names = {
    _normalizedWorkTitle(subject.title),
    _normalizedWorkTitle(subject.originalTitle),
  }..remove('');
  return visible.where((entry) {
    if (entry.bangumiId != null) return false;
    return names.contains(_normalizedWorkTitle(entry.title)) ||
        names.contains(_normalizedWorkTitle(entry.originalTitle));
  }).toList();
}

DateTime? _libraryItemDate(Object item, LibrarySort sort) {
  final entries = item is WatchEntry ? [item] : item as List<WatchEntry>;
  final dates = <DateTime>[];
  for (final entry in entries) {
    final date = switch (sort) {
      LibrarySort.updated => entry.updatedAt,
      LibrarySort.firstWatch => entry.firstWatchDate,
      LibrarySort.finish => entry.finishDate ?? entry.dropDate,
      LibrarySort.lastWatch => recentWatchDate(entry),
      LibrarySort.title => null,
      LibrarySort.history => entry.firstWatchDate,
    };
    if (date != null) dates.add(date);
  }
  if (dates.isEmpty) return null;
  dates.sort();
  return sort == LibrarySort.firstWatch || sort == LibrarySort.history
      ? dates.first
      : dates.last;
}

int compareLibraryItems(
  Object a,
  Object b,
  LibrarySort sort,
  bool descending,
) {
  if (a is WatchEntry && b is WatchEntry) {
    return compareEntries(a, b, sort, descending);
  }
  if (sort == LibrarySort.history) {
    int? order(Object item) {
      final entries = item is WatchEntry ? [item] : item as List<WatchEntry>;
      final values = entries
          .map((entry) => entry.historyOrder)
          .whereType<int>()
          .toList();
      if (values.isEmpty) return null;
      values.sort();
      return values.first;
    }

    final firstOrder = order(a), secondOrder = order(b);
    if (firstOrder != null && secondOrder != null) {
      final result = firstOrder.compareTo(secondOrder);
      if (result != 0) return descending ? -result : result;
    }
  }
  if (sort == LibrarySort.lastWatch) {
    bool watching(Object item) => item is WatchEntry
        ? item.status == WatchStatus.watching
        : (item as List<WatchEntry>).any(
            (entry) => entry.status == WatchStatus.watching,
          );
    if (watching(a) != watching(b)) return watching(a) ? -1 : 1;
  }
  String title(Object item) => item is WatchEntry
      ? item.title
      : (item as List<WatchEntry>).first.seriesName;
  int compareTitle() {
    final result = title(a).compareTo(title(b));
    return descending ? -result : result;
  }

  if (sort == LibrarySort.title) return compareTitle();
  final first = _libraryItemDate(a, sort);
  final second = _libraryItemDate(b, sort);
  if (first == null && second == null) return compareTitle();
  if (first == null) return 1;
  if (second == null) return -1;
  final result = first.compareTo(second);
  return result == 0
      ? compareTitle()
      : descending
      ? -result
      : result;
}
