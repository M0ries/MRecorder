import '../logic/library_sort.dart';
import '../model/watch_entry.dart';
import 'bangumi.dart';

/// Direct franchise relations on Bangumi that belong to the same series ("一部").
/// Deliberately excludes loose crossover/shared-universe relations.
const Set<String> kDirectSeriesRelations = {
  '前传',
  '续集',
  '番外篇',
  '总集篇',
  '全集',
  '主线故事',
  '衍生',
};

class SeriesSuggestionGroup {
  const SeriesSuggestionGroup({
    required this.members,
    required this.suggestedName,
    this.existingSeriesId = '',
    this.memberRelations = const {},
  });

  final List<WatchEntry> members;
  final String suggestedName;
  final String existingSeriesId;
  final Map<String, Set<String>> memberRelations;
}

class SeriesSuggester {
  const SeriesSuggester({
    this.fetchRelations,
    this.token = '',
  });

  final Future<List<BangumiRelatedSubject>> Function(int bangumiId)?
  fetchRelations;
  final String token;

  static int _compareChronological(WatchEntry a, WatchEntry b) {
    final aAir = a.airDate;
    final bAir = b.airDate;
    if (aAir.isNotEmpty && bAir.isNotEmpty) {
      final cmp = aAir.compareTo(bAir);
      if (cmp != 0) return cmp;
    } else if (aAir.isNotEmpty != bAir.isNotEmpty) {
      return aAir.isNotEmpty ? -1 : 1;
    }
    if (a.firstWatchDate != null || b.firstWatchDate != null) {
      final cmp = compareEntries(a, b, LibrarySort.firstWatch, false);
      if (cmp != 0) return cmp;
    }
    final aId = a.bangumiId ?? 0;
    final bId = b.bangumiId ?? 0;
    if (aId != bId) return aId.compareTo(bId);
    return a.title.compareTo(b.title);
  }

  Future<List<SeriesSuggestionGroup>> analyze(
    Iterable<WatchEntry> entries, {
    void Function(int done, int total)? onProgress,
  }) async {
    final byBangumiId = <int, List<WatchEntry>>{};
    for (final entry in entries) {
      if (!entry.deleted && entry.bangumiId != null) {
        byBangumiId.putIfAbsent(entry.bangumiId!, () => []).add(entry);
      }
    }
    final ids = byBangumiId.keys.toList()..sort();
    if (ids.length < 2) return const [];

    final api = fetchRelations == null ? BangumiClient(token: token) : null;
    final fetcher = fetchRelations ?? (int id) => api!.relations(id);

    final adjacency = <int, Set<int>>{for (final id in ids) id: <int>{}};
    final relationBySubject = <int, Set<String>>{};

    var done = 0;
    for (var offset = 0; offset < ids.length; offset += 4) {
      final batch = ids.skip(offset).take(4).toList();
      final results = await Future.wait(
        batch.map((id) async {
          try {
            return await fetcher(id);
          } catch (_) {
            return const <BangumiRelatedSubject>[];
          }
        }),
      );
      for (var i = 0; i < batch.length; i++) {
        final sourceId = batch[i];
        for (final related in results[i]) {
          if (related.id == sourceId) continue;
          if (!{2, 6}.contains(related.type)) continue;
          if (!kDirectSeriesRelations.contains(related.relation)) continue;
          if (!byBangumiId.containsKey(related.id)) continue;
          adjacency[sourceId]!.add(related.id);
          adjacency[related.id]!.add(sourceId);
          relationBySubject
              .putIfAbsent(related.id, () => <String>{})
              .add(related.relation);
        }
      }
      done += batch.length;
      onProgress?.call(done, ids.length);
    }

    final visited = <int>{};
    final groups = <SeriesSuggestionGroup>[];

    for (final startId in ids) {
      if (!visited.add(startId)) continue;
      final queue = <int>[startId];
      final componentIds = <int>[];
      while (queue.isNotEmpty) {
        final current = queue.removeLast();
        componentIds.add(current);
        for (final next in adjacency[current] ?? const <int>{}) {
          if (visited.add(next)) queue.add(next);
        }
      }
      final members = <WatchEntry>[
        for (final subjectId in componentIds) ...byBangumiId[subjectId]!,
      ];
      if (members.length < 2) continue;

      final existingCounts = <String, int>{};
      final existingNames = <String, String>{};
      for (final member in members) {
        if (member.seriesId.isNotEmpty) {
          existingCounts[member.seriesId] =
              (existingCounts[member.seriesId] ?? 0) + 1;
          existingNames[member.seriesId] = member.seriesName;
        }
      }
      // Skip when every member already belongs to the exact same series.
      if (existingCounts.length == 1 &&
          existingCounts.values.single == members.length) {
        continue;
      }

      members.sort(_compareChronological);

      String existingSeriesId = '';
      String suggestedName = '';
      if (existingCounts.isNotEmpty) {
        final ranked = existingCounts.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
        existingSeriesId = ranked.first.key;
        suggestedName = existingNames[existingSeriesId] ?? '';
      }
      if (suggestedName.trim().isEmpty) {
        final mainCandidates = members
            .where((e) => e.kind == WatchKind.anime || e.kind == WatchKind.series)
            .toList();
        final anchor = mainCandidates.isNotEmpty
            ? mainCandidates.first
            : members.first;
        suggestedName = anchor.title;
      }

      final memberRelations = <String, Set<String>>{};
      for (final member in members) {
        final labels = relationBySubject[member.bangumiId];
        if (labels != null && labels.isNotEmpty) {
          memberRelations[member.id] = labels;
        }
      }

      groups.add(
        SeriesSuggestionGroup(
          members: members,
          suggestedName: suggestedName,
          existingSeriesId: existingSeriesId,
          memberRelations: memberRelations,
        ),
      );
    }

    groups.sort((a, b) {
      final bySize = b.members.length.compareTo(a.members.length);
      return bySize != 0 ? bySize : a.suggestedName.compareTo(b.suggestedName);
    });
    return groups;
  }
}
