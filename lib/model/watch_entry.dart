import 'dart:convert';
import 'dart:math';

enum WatchKind { anime, ova, movie, series }

enum WatchStatus { planned, watching, completed, paused, dropped }

enum DatePrecision { year, month, day }

class RewatchSession {
  const RewatchSession({
    this.startDate,
    this.startPrecision = DatePrecision.day,
    this.endDate,
    this.endPrecision = DatePrecision.day,
  });

  final DateTime? startDate;
  final DatePrecision startPrecision;
  final DateTime? endDate;
  final DatePrecision endPrecision;

  RewatchSession copyWith({
    DateTime? startDate,
    DatePrecision? startPrecision,
    DateTime? endDate,
    DatePrecision? endPrecision,
    bool clearStart = false,
    bool clearEnd = false,
  }) => RewatchSession(
    startDate: clearStart ? null : startDate ?? this.startDate,
    startPrecision: startPrecision ?? this.startPrecision,
    endDate: clearEnd ? null : endDate ?? this.endDate,
    endPrecision: endPrecision ?? this.endPrecision,
  );

  Map<String, dynamic> toJson() => {
    'startDate': startDate?.toIso8601String(),
    'startPrecision': startPrecision.name,
    'endDate': endDate?.toIso8601String(),
    'endPrecision': endPrecision.name,
  };

  factory RewatchSession.fromJson(Map<String, dynamic> json) {
    DateTime? date(dynamic value) =>
        value is String ? DateTime.tryParse(value) : null;
    DatePrecision precision(dynamic value) => DatePrecision.values.firstWhere(
      (item) => item.name == value,
      orElse: () => DatePrecision.day,
    );
    return RewatchSession(
      startDate: date(json['startDate']),
      startPrecision: precision(json['startPrecision']),
      endDate: date(json['endDate']),
      endPrecision: precision(json['endPrecision']),
    );
  }
}

String newEntryId() {
  final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
  return 'm${bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join()}';
}

class WatchEntry {
  const WatchEntry({
    required this.id,
    required this.title,
    required this.kind,
    required this.status,
    required this.updatedAt,
    this.bangumiId,
    this.originalTitle = '',
    this.summary = '',
    this.coverUrl = '',
    this.firstWatchDate,
    this.firstWatchPrecision = DatePrecision.day,
    this.finishDate,
    this.finishPrecision = DatePrecision.day,
    this.dropDate,
    this.dropPrecision = DatePrecision.day,
    this.rewatchDates = const [],
    this.rewatchDatePrecisions = const [],
    this.rewatchSessions,
    this.historyOrder,
    this.rating,
    this.favorite = false,
    this.notes = '',
    this.bangumiComment = '',
    this.episode,
    this.episodeCount,
    this.episodeCountManual = false,
    this.progressMs,
    this.lastWatchAt,
    this.kazumiSource = '',
    this.seriesId = '',
    this.seriesName = '',
    this.bangumiTags = const [],
    this.bangumiStudios = const [],
    this.airDate = '',
    this.bangumiScore,
    this.bangumiRank,
    this.deleted = false,
  });

  final String id;
  final int? bangumiId;
  final String title;
  final String originalTitle;
  final String summary;
  final String coverUrl;
  final WatchKind kind;
  final WatchStatus status;
  final DateTime? firstWatchDate;
  final DatePrecision firstWatchPrecision;
  final DateTime? finishDate;
  final DatePrecision finishPrecision;
  final DateTime? dropDate;
  final DatePrecision dropPrecision;
  final List<DateTime> rewatchDates;
  final List<DatePrecision> rewatchDatePrecisions;
  final List<RewatchSession>? rewatchSessions;

  List<RewatchSession> get effectiveRewatchSessions {
    if (rewatchSessions != null) return rewatchSessions!;
    return [
      for (var i = 0; i < rewatchDates.length; i++)
        RewatchSession(
          startDate: rewatchDates[i],
          startPrecision: i < rewatchDatePrecisions.length
              ? rewatchDatePrecisions[i]
              : DatePrecision.day,
          endDate: rewatchDates[i],
          endPrecision: i < rewatchDatePrecisions.length
              ? rewatchDatePrecisions[i]
              : DatePrecision.day,
        ),
    ];
  }

  final int? historyOrder;
  final double? rating;
  final bool favorite;
  final String notes;

  /// Public Bangumi collection comment; local notes remain private to MR.
  final String bangumiComment;
  final int? episode;
  final int? episodeCount;
  final bool episodeCountManual;
  final int? progressMs;
  final DateTime? lastWatchAt;
  final String kazumiSource;

  /// Local display group. Individual Bangumi subjects stay independent.
  final String seriesId;
  final String seriesName;

  /// Cached official Bangumi metadata for statistics and filtering.
  final List<String> bangumiTags;
  final List<String> bangumiStudios;
  final String airDate;
  final double? bangumiScore;
  final int? bangumiRank;

  final DateTime updatedAt;
  final bool deleted;

  WatchEntry copyWith({
    String? title,
    String? originalTitle,
    String? summary,
    String? coverUrl,
    WatchKind? kind,
    WatchStatus? status,
    DateTime? firstWatchDate,
    DatePrecision? firstWatchPrecision,
    DateTime? finishDate,
    DatePrecision? finishPrecision,
    DateTime? dropDate,
    DatePrecision? dropPrecision,
    List<DateTime>? rewatchDates,
    List<DatePrecision>? rewatchDatePrecisions,
    List<RewatchSession>? rewatchSessions,
    int? historyOrder,
    double? rating,
    bool? favorite,
    String? notes,
    String? bangumiComment,
    int? episode,
    int? episodeCount,
    bool? episodeCountManual,
    int? progressMs,
    DateTime? lastWatchAt,
    String? kazumiSource,
    String? seriesId,
    String? seriesName,
    List<String>? bangumiTags,
    List<String>? bangumiStudios,
    String? airDate,
    double? bangumiScore,
    int? bangumiRank,
    DateTime? updatedAt,
    bool? deleted,
  }) => WatchEntry(
    id: id,
    bangumiId: bangumiId,
    title: title ?? this.title,
    originalTitle: originalTitle ?? this.originalTitle,
    summary: summary ?? this.summary,
    coverUrl: coverUrl ?? this.coverUrl,
    kind: kind ?? this.kind,
    status: status ?? this.status,
    firstWatchDate: firstWatchDate ?? this.firstWatchDate,
    firstWatchPrecision: firstWatchPrecision ?? this.firstWatchPrecision,
    finishDate: finishDate ?? this.finishDate,
    finishPrecision: finishPrecision ?? this.finishPrecision,
    dropDate: dropDate ?? this.dropDate,
    dropPrecision: dropPrecision ?? this.dropPrecision,
    rewatchDates: rewatchDates ?? this.rewatchDates,
    rewatchDatePrecisions: rewatchDatePrecisions ?? this.rewatchDatePrecisions,
    rewatchSessions: rewatchSessions ?? this.rewatchSessions,
    historyOrder: historyOrder ?? this.historyOrder,
    rating: rating ?? this.rating,
    favorite: favorite ?? this.favorite,
    notes: notes ?? this.notes,
    bangumiComment: bangumiComment ?? this.bangumiComment,
    episode: episode ?? this.episode,
    episodeCount: episodeCount ?? this.episodeCount,
    episodeCountManual: episodeCountManual ?? this.episodeCountManual,
    progressMs: progressMs ?? this.progressMs,
    lastWatchAt: lastWatchAt ?? this.lastWatchAt,
    kazumiSource: kazumiSource ?? this.kazumiSource,
    seriesId: seriesId ?? this.seriesId,
    seriesName: seriesName ?? this.seriesName,
    bangumiTags: bangumiTags ?? this.bangumiTags,
    bangumiStudios: bangumiStudios ?? this.bangumiStudios,
    airDate: airDate ?? this.airDate,
    bangumiScore: bangumiScore ?? this.bangumiScore,
    bangumiRank: bangumiRank ?? this.bangumiRank,
    updatedAt: updatedAt ?? DateTime.now().toUtc(),
    deleted: deleted ?? this.deleted,
  );

  Map<String, dynamic> toJson() {
    final sessions = effectiveRewatchSessions;
    final legacyDates = sessions
        .map((session) => session.endDate ?? session.startDate)
        .whereType<DateTime>()
        .toList();
    final legacyPrecisions = sessions
        .where(
          (session) => session.endDate != null || session.startDate != null,
        )
        .map(
          (session) => session.endDate != null
              ? session.endPrecision.name
              : session.startPrecision.name,
        )
        .toList();
    return {
      'schemaVersion': 1,
      'id': id,
      'bangumiId': bangumiId,
      'title': title,
      'originalTitle': originalTitle,
      'summary': summary,
      'coverUrl': coverUrl,
      // Keep the legacy kind readable by older clients while storing OVA as a type.
      'kind': kind == WatchKind.ova ? WatchKind.anime.name : kind.name,
      'mediaSubtype': kind == WatchKind.ova ? 'ova' : '',
      'ovaOverride': kind == WatchKind.ova,
      'status': status.name,
      'firstWatchDate': firstWatchDate?.toIso8601String(),
      'firstWatchPrecision': firstWatchPrecision.name,
      'finishDate': finishDate?.toIso8601String(),
      'finishPrecision': finishPrecision.name,
      'dropDate': dropDate?.toIso8601String(),
      'dropPrecision': dropPrecision.name,
      'rewatchDates': legacyDates.map((e) => e.toIso8601String()).toList(),
      'rewatchDatePrecisions': legacyPrecisions,
      'rewatchSessions': sessions.map((session) => session.toJson()).toList(),
      'historyOrder': historyOrder,
      'rating': rating,
      'favorite': favorite,
      'notes': notes,
      'bangumiComment': bangumiComment,
      'episode': episode,
      'episodeCount': episodeCount,
      'episodeCountManual': episodeCountManual,
      'progressMs': progressMs,
      'lastWatchAt': lastWatchAt?.toIso8601String(),
      'kazumiSource': kazumiSource,
      'seriesId': seriesId,
      'seriesName': seriesName,
      'bangumiTags': bangumiTags,
      'bangumiStudios': bangumiStudios,
      'airDate': airDate,
      'bangumiScore': bangumiScore,
      'bangumiRank': bangumiRank,
      'updatedAt': updatedAt.toIso8601String(),
      'deleted': deleted,
    };
  }

  static DateTime? _date(dynamic value) =>
      value is String && value.isNotEmpty ? DateTime.tryParse(value) : null;

  static DatePrecision _precision(dynamic value) =>
      DatePrecision.values.firstWhere(
        (item) => item.name == value,
        orElse: () => DatePrecision.day,
      );

  static WatchKind _kind(Map<String, dynamic> json) {
    final raw = json['kind'] as String? ?? 'anime';
    if (json.containsKey('mediaSubtype')) {
      return json['mediaSubtype'] == 'ova'
          ? WatchKind.ova
          : WatchKind.values.byName(raw);
    }
    // Convert records written by v1.1.0, where OVA was only a display tag.
    final override = json['ovaOverride'] as bool?;
    final title = json['title'] as String? ?? '';
    final oldTag =
        override ??
        RegExp(
          r'(^|[^A-Za-z])OVA([^A-Za-z]|$)',
          caseSensitive: false,
        ).hasMatch(title);
    return oldTag || raw == 'ova'
        ? WatchKind.ova
        : WatchKind.values.byName(raw);
  }

  factory WatchEntry.fromJson(Map<String, dynamic> json) {
    if (json['schemaVersion'] != 1) {
      throw const FormatException('Unsupported MT record');
    }
    return WatchEntry(
      id: json['id'] as String,
      bangumiId: (json['bangumiId'] as num?)?.toInt(),
      title: json['title'] as String? ?? '',
      originalTitle: json['originalTitle'] as String? ?? '',
      summary: json['summary'] as String? ?? '',
      coverUrl: json['coverUrl'] as String? ?? '',
      kind: _kind(json),
      status: WatchStatus.values.byName(json['status'] as String? ?? 'planned'),
      firstWatchDate: _date(json['firstWatchDate']),
      firstWatchPrecision: _precision(json['firstWatchPrecision']),
      finishDate: _date(json['finishDate']),
      finishPrecision: _precision(json['finishPrecision']),
      dropDate: _date(json['dropDate']),
      dropPrecision: _precision(json['dropPrecision']),
      rewatchDates: (json['rewatchDates'] as List? ?? const [])
          .map(_date)
          .whereType<DateTime>()
          .toList(),
      rewatchDatePrecisions:
          (json['rewatchDatePrecisions'] as List? ?? const [])
              .map(_precision)
              .toList(),
      rewatchSessions: json.containsKey('rewatchSessions')
          ? (json['rewatchSessions'] as List? ?? const [])
                .whereType<Map>()
                .map(
                  (item) =>
                      RewatchSession.fromJson(Map<String, dynamic>.from(item)),
                )
                .toList()
          : null,
      historyOrder: (json['historyOrder'] as num?)?.toInt(),
      rating: (json['rating'] as num?)?.toDouble(),
      favorite: json['favorite'] == true,
      notes: json['notes'] as String? ?? '',
      bangumiComment: json['bangumiComment'] as String? ?? '',
      episode: (json['episode'] as num?)?.toInt(),
      episodeCount: (json['episodeCount'] as num?)?.toInt(),
      episodeCountManual:
          json['episodeCountManual'] as bool? ?? json['episodeCount'] != null,
      progressMs: (json['progressMs'] as num?)?.toInt(),
      lastWatchAt: _date(json['lastWatchAt']),
      kazumiSource: json['kazumiSource'] as String? ?? '',
      seriesId: json['seriesId'] as String? ?? '',
      seriesName: json['seriesName'] as String? ?? '',
      bangumiTags: (json['bangumiTags'] as List? ?? const [])
          .whereType<String>()
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toList(),
      bangumiStudios: (json['bangumiStudios'] as List? ?? const [])
          .whereType<String>()
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toList(),
      airDate: (json['airDate'] as String? ?? '').trim(),
      bangumiScore: (json['bangumiScore'] as num?)?.toDouble(),
      bangumiRank: (json['bangumiRank'] as num?)?.toInt(),
      updatedAt:
          _date(json['updatedAt']) ?? DateTime.fromMillisecondsSinceEpoch(0),
      deleted: json['deleted'] == true,
    );
  }
}

String encodeEntries(Iterable<WatchEntry> entries) => jsonEncode({
  'schemaVersion': 1,
  'entries': entries.map((e) => e.toJson()).toList(),
});
