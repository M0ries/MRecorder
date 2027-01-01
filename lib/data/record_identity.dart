import 'dart:convert';

import '../model/watch_entry.dart';

/// Reconcile the same work even when older clients gave it different local IDs.
/// Manual records have no Bangumi identity and remain separate.
Map<String, WatchEntry> reconcileRecordIdentities(
  Iterable<WatchEntry> entries, {
  DateTime? now,
}) {
  final byId = <String, WatchEntry>{};
  for (final entry in entries) {
    final existing = byId[entry.id];
    if (existing == null ||
        entry.updatedAt.isAfter(existing.updatedAt) ||
        (entry.updatedAt.isAtSameMomentAs(existing.updatedAt) &&
            jsonEncode(entry.toJson())
                    .compareTo(jsonEncode(existing.toJson())) >
                0)) {
      byId[entry.id] = entry;
    }
  }
  final groups = <int, List<WatchEntry>>{};
  for (final entry in byId.values) {
    if (!entry.deleted && entry.bangumiId != null) {
      groups.putIfAbsent(entry.bangumiId!, () => []).add(entry);
    }
  }
  var clock = (now ?? DateTime.now()).toUtc();
  for (final group in groups.values.where((group) => group.length > 1)) {
    // The surviving ID must be independent of edit time. Otherwise two devices
    // can choose opposite survivors and upload tombstones for both IDs.
    final survivorId = group.map((entry) => entry.id).reduce((a, b) {
      final aRank = a.startsWith('m') ? 0 : 1;
      final bRank = b.startsWith('m') ? 0 : 1;
      if (aRank != bRank) return aRank < bRank ? a : b;
      return a.compareTo(b) <= 0 ? a : b;
    });
    group.sort((a, b) {
      final time = b.updatedAt.compareTo(a.updatedAt);
      return time != 0 ? time : a.id.compareTo(b.id);
    });
    var primary = group.first;
    for (final secondary in group.skip(1)) {
      primary = _fillMissing(primary, secondary);
    }
    for (final entry in group) {
      if (entry.updatedAt.isAfter(clock)) clock = entry.updatedAt;
    }
    clock = clock.add(const Duration(microseconds: 1));
    final survivor = WatchEntry.fromJson({
      ...primary.toJson(),
      'id': survivorId,
      'updatedAt': clock.toIso8601String(),
    });
    byId[survivorId] = survivor;
    for (final entry in group.where((entry) => entry.id != survivorId)) {
      byId[entry.id] = entry.copyWith(deleted: true, updatedAt: clock);
    }
  }
  return byId;
}

/// Preserve the latest edit while recovering information absent from that copy.
WatchEntry mergeRecordVersions(WatchEntry a, WatchEntry b) {
  final aNewer =
      a.updatedAt.isAfter(b.updatedAt) ||
      (a.updatedAt.isAtSameMomentAs(b.updatedAt) &&
          jsonEncode(a.toJson()).compareTo(jsonEncode(b.toJson())) >= 0);
  final primary = aNewer ? a : b;
  final secondary = aNewer ? b : a;
  if (primary.deleted || secondary.deleted) return primary;
  final merged = _fillMissing(primary, secondary);
  if (sameRecord(merged, primary)) return primary;
  final bump = primary.updatedAt.add(const Duration(microseconds: 1));
  return merged.copyWith(updatedAt: bump);
}

WatchEntry _fillMissing(WatchEntry primary, WatchEntry secondary) {
  String text(String a, String b) => a.isNotEmpty ? a : b;
  List<T> list<T>(List<T> a, List<T> b) => a.isNotEmpty ? a : b;
  final sameStatus = primary.status == secondary.status;
  return WatchEntry(
    id: primary.id,
    bangumiId: primary.bangumiId,
    title: primary.title,
    originalTitle: text(primary.originalTitle, secondary.originalTitle),
    summary: text(primary.summary, secondary.summary),
    coverUrl: text(primary.coverUrl, secondary.coverUrl),
    kind: primary.kind,
    status: primary.status,
    firstWatchDate:
        primary.firstWatchDate ??
        (primary.status == WatchStatus.planned
            ? null
            : secondary.firstWatchDate),
    firstWatchPrecision: primary.firstWatchDate == null
        ? secondary.firstWatchPrecision
        : primary.firstWatchPrecision,
    finishDate:
        primary.finishDate ??
        (sameStatus && primary.status == WatchStatus.completed
            ? secondary.finishDate
            : null),
    finishPrecision: primary.finishDate == null
        ? secondary.finishPrecision
        : primary.finishPrecision,
    dropDate:
        primary.dropDate ??
        (sameStatus && primary.status == WatchStatus.dropped
            ? secondary.dropDate
            : null),
    dropPrecision: primary.dropDate == null
        ? secondary.dropPrecision
        : primary.dropPrecision,
    rewatchDates: sameStatus
        ? list(primary.rewatchDates, secondary.rewatchDates)
        : primary.rewatchDates,
    rewatchDatePrecisions: sameStatus
        ? list(primary.rewatchDatePrecisions, secondary.rewatchDatePrecisions)
        : primary.rewatchDatePrecisions,
    rewatchSessions: sameStatus && primary.effectiveRewatchSessions.isEmpty
        ? secondary.rewatchSessions
        : primary.rewatchSessions,
    historyOrder: primary.historyOrder ?? secondary.historyOrder,
    rating: primary.rating ?? secondary.rating,
    favorite: primary.favorite,
    notes: text(primary.notes, secondary.notes),
    bangumiComment: text(primary.bangumiComment, secondary.bangumiComment),
    episode: primary.episode ?? (sameStatus ? secondary.episode : null),
    episodeCount: primary.episodeCount ?? secondary.episodeCount,
    episodeCountManual: primary.episodeCountManual,
    progressMs:
        primary.progressMs ?? (sameStatus ? secondary.progressMs : null),
    lastWatchAt:
        primary.lastWatchAt ?? (sameStatus ? secondary.lastWatchAt : null),
    kazumiSource: text(primary.kazumiSource, secondary.kazumiSource),
    seriesId: text(primary.seriesId, secondary.seriesId),
    seriesName: text(primary.seriesName, secondary.seriesName),
    bangumiTags: list(primary.bangumiTags, secondary.bangumiTags),
    bangumiStudios: list(primary.bangumiStudios, secondary.bangumiStudios),
    airDate: text(primary.airDate, secondary.airDate),
    bangumiScore: primary.bangumiScore ?? secondary.bangumiScore,
    bangumiRank: primary.bangumiRank ?? secondary.bangumiRank,
    updatedAt: primary.updatedAt,
  );
}

bool sameRecord(WatchEntry? a, WatchEntry? b) =>
    a != null && b != null && jsonEncode(a.toJson()) == jsonEncode(b.toJson());
