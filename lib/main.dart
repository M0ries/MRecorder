import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'data/bangumi.dart';
import 'data/bangumi_error.dart';
import 'data/bangumi_metadata_sync.dart';
import 'data/bangumi_personal_sync.dart';
import 'data/content_cache.dart';
import 'data/dav_password_store.dart';
import 'data/external_import.dart';
import 'data/journal_store.dart';
import 'data/kazumi_import.dart';
import 'data/mt_sync.dart';
import 'data/update_service.dart';
import 'data/webdav.dart';
import 'features/statistics.dart';
import 'model/watch_entry.dart';
import 'model/manual_order.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await JournalStore.open();
  final passwords = DavPasswordStore();
  final mtPassword =
      store.getString('mt.url').isNotEmpty &&
          store.getString('mt.autoSync') != 'false'
      ? await passwords.read('mt')
      : '';
  final currentVersion = (await PackageInfo.fromPlatform()).version;
  runApp(
    MemoryTaker(
      store: store,
      passwords: passwords,
      mtPassword: mtPassword,
      currentVersion: currentVersion,
    ),
  );
}

const _accentColors = <({String id, String name, Color color})>[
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
Color _accentFor(String id) {
  for (final choice in _accentColors) {
    if (choice.id == id) return choice.color;
  }
  return _accentColors.first.color;
}

const _importFiles = XTypeGroup(
  label: 'JSON 历史文件',
  extensions: ['json', 'jsonl'],
  uniformTypeIdentifiers: ['public.json', 'public.plain-text'],
);

class MemoryTaker extends StatelessWidget {
  const MemoryTaker({
    super.key,
    required this.store,
    required this.passwords,
    required this.mtPassword,
    required this.currentVersion,
  });
  final JournalStore store;
  final DavPasswordStore passwords;
  final String mtPassword;
  final String currentVersion;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final accent = _accentFor(store.getString('appearance.accent'));
      final mode = switch (store.getString('appearance.themeMode')) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      final oled = store.getString('appearance.oled') == 'true';
      final systemFont = store.getString('appearance.systemFont') == 'true';
      ThemeData theme(ColorScheme scheme) {
        final dark = scheme.brightness == Brightness.dark;
        final background = dark
            ? oled
                  ? Colors.black
                  : const Color(0xFF17191D)
            : Color.lerp(const Color(0xFFF7F8FC), accent, 0.045)!;
        return ThemeData(
          useMaterial3: true,
          colorScheme: scheme,
          fontFamily: systemFont
              ? (Platform.isMacOS || Platform.isIOS
                    ? '.AppleSystemUIFont'
                    : 'Segoe UI')
              : null,
          scaffoldBackgroundColor: background,
          appBarTheme: AppBarTheme(
            backgroundColor: background,
            surfaceTintColor: Colors.transparent,
          ),
          inputDecorationTheme: InputDecorationTheme(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
          ),
          cardTheme: CardThemeData(
            elevation: 0,
            color: dark
                ? (oled ? const Color(0xFF111111) : const Color(0xFF24262B))
                : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        );
      }

      return DynamicColorBuilder(
        builder: (lightDynamic, darkDynamic) => MaterialApp(
          title: 'MRecorder',
          debugShowCheckedModeBanner: false,
          themeMode: mode,
          theme: theme(
            store.getString('appearance.dynamicColor') == 'true' &&
                    lightDynamic != null
                ? lightDynamic
                : ColorScheme.fromSeed(seedColor: accent),
          ),
          darkTheme: theme(
            store.getString('appearance.dynamicColor') == 'true' &&
                    darkDynamic != null
                ? darkDynamic
                : ColorScheme.fromSeed(
                    seedColor: accent,
                    brightness: Brightness.dark,
                  ),
          ),
          home: HomePage(
            store: store,
            passwords: passwords,
            initialMtPassword: mtPassword,
            currentVersion: currentVersion,
          ),
        ),
      );
    },
  );
}

String _statusName(WatchStatus status) => switch (status) {
  WatchStatus.planned => '想看',
  WatchStatus.watching => '在看',
  WatchStatus.completed => '看完',
  WatchStatus.paused => '搁置',
  WatchStatus.dropped => '弃坑',
};
String _kindName(WatchKind kind) => switch (kind) {
  WatchKind.anime => '动漫',
  WatchKind.ova => 'OVA',
  WatchKind.movie => '电影',
  WatchKind.series => '剧集',
};
String _date(DateTime? value, [DatePrecision precision = DatePrecision.day]) {
  if (value == null) return '未设置';
  return _slashDate(value, precision);
}

String _duration(int? ms) {
  if (ms == null || ms <= 0) return '';
  final d = Duration(milliseconds: ms);
  return '${d.inHours.toString().padLeft(2, '0')}:${(d.inMinutes % 60).toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';
}

enum LibrarySort { updated, firstWatch, finish, lastWatch, title, history }

bool _canArrange(LibrarySort sort) =>
    sort != LibrarySort.updated && sort != LibrarySort.title;

String _libraryKey(Object item) => item is WatchEntry
    ? 'e:${item.id}'
    : 's:${(item as List<WatchEntry>).first.seriesId}';

SortPlacement _entryPlacement(WatchEntry entry, LibrarySort sort) {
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
    key: _libraryKey(entry),
    date: date,
    precision: precision,
    watching: entry.status == WatchStatus.watching,
  );
}

SortPlacement _itemPlacement(Object item, LibrarySort sort) {
  if (item is WatchEntry) return _entryPlacement(item, sort);
  final members = item as List<WatchEntry>;
  final parts = members.map((entry) => _entryPlacement(entry, sort)).toList();
  final dated = parts.where((part) => part.date != null).toList()
    ..sort((a, b) => a.date!.compareTo(b.date!));
  final chosen = dated.isEmpty
      ? null
      : sort == LibrarySort.firstWatch || sort == LibrarySort.history
      ? dated.first
      : dated.last;
  return SortPlacement(
    key: _libraryKey(item),
    date: chosen?.date,
    precision: chosen?.precision ?? DatePrecision.day,
    watching: parts.any((part) => part.watching),
    locked: parts.any(
      (part) => part.date != null && part.precision == DatePrecision.day,
    ),
  );
}

String _sortName(LibrarySort sort) => switch (sort) {
  LibrarySort.updated => '最近修改',
  LibrarySort.firstWatch => '开始日期',
  LibrarySort.finish => '结束日期',
  LibrarySort.lastWatch => '最近观看',
  LibrarySort.title => '作品名称',
  LibrarySort.history => '观看顺序',
};

DateTime? _recentWatchDate(WatchEntry entry) {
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

int _compareEntries(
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
    LibrarySort.lastWatch => _recentWatchDate(entry),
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

String _slashDate(DateTime value, DatePrecision precision) =>
    switch (precision) {
      DatePrecision.year => '${value.year}',
      DatePrecision.month => '${value.year}/${value.month}',
      DatePrecision.day => '${value.year}/${value.month}/${value.day}',
    };

String seriesDateRange(
  DateTime? start,
  DatePrecision startPrecision,
  DateTime? end,
  DatePrecision endPrecision,
) {
  if (start == null && end == null) return '';
  if (start == null) return '截至 ${_slashDate(end!, endPrecision)}';
  final first = _slashDate(start, startPrecision);
  if (end == null) return '$first →';
  final last = _slashDate(end, endPrecision);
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
      LibrarySort.lastWatch => _recentWatchDate(entry),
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

int _compareLibraryItems(
  Object a,
  Object b,
  LibrarySort sort,
  bool descending,
) {
  if (a is WatchEntry && b is WatchEntry) {
    return _compareEntries(a, b, sort, descending);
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

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.store,
    required this.passwords,
    required this.initialMtPassword,
    required this.currentVersion,
  });
  final JournalStore store;
  final DavPasswordStore passwords;
  final String initialMtPassword;
  final String currentVersion;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int page = 0;
  bool seriesOnly = false;
  String? openSeriesId;
  WatchStatus? filter;
  String query = '';
  final TextEditingController librarySearchController = TextEditingController();
  final FocusNode librarySearchFocus = FocusNode();
  final ScrollController libraryScrollController = ScrollController();
  final GlobalKey libraryGridKey = GlobalKey();
  Timer? manualOrderSyncTimer;
  Timer? dragScrollTimer;
  Offset? dragPointer;
  int dragEdgeDirection = 0;
  int dragEdgeTicks = 0;
  List<String> librarySearchHistory = [];
  bool librarySearchFocused = false;
  bool selecting = false;
  final Set<String> selectedIds = {};
  final Set<String> selectedSeriesIds = {};
  LibrarySort sort = LibrarySort.updated;
  bool sortDescending = true;
  String get manualOrderKey =>
      '${sort.name}:${sortDescending ? 'desc' : 'asc'}';
  late String mtPassword;
  UpdateRelease? availableUpdate;
  bool checkingUpdate = false;
  bool refreshingBangumi = false;
  bool connectingBangumiPersonal = false;
  bool syncingBangumiPersonal = false;
  final TextEditingController bangumiTokenController = TextEditingController();
  String bangumiPersonalStatus = '';
  String bangumiRefreshStatus = '';
  bool downloadingUpdate = false;
  int updateReceived = 0;
  int updateTotal = 0;
  final Map<String, Future<void>> _passwordWrites = {};
  final Map<String, String> _syncStatus = {};
  bool _autoSyncPending = false;
  bool _autoSyncRunning = false;
  bool busy = false;
  bool importing = false;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    librarySearchFocus.addListener(_onLibrarySearchFocus);
    unawaited(_loadLibrarySearchHistory());
    mtPassword = widget.initialMtPassword;
    final defaultView = widget.store.getString('library.defaultView');
    seriesOnly = defaultView == 'series';
    if (defaultView.startsWith('status:')) {
      final name = defaultView.substring(7);
      for (final status in WatchStatus.values) {
        if (status.name == name) filter = status;
      }
    }
    final defaultPage = widget.store.getString('appearance.defaultPage');
    page = defaultPage == 'statistics'
        ? 1
        : defaultPage == 'last'
        ? (int.tryParse(widget.store.getString('appearance.lastPage')) ?? 0)
              .clamp(0, 1)
        : 0;
    final preferredSort = widget.store.getString('library.defaultSort');
    sort = LibrarySort.values.firstWhere(
      (value) =>
          value.name ==
          (preferredSort.isEmpty
              ? widget.store.getString('library.sort')
              : preferredSort),
      orElse: () => LibrarySort.updated,
    );
    final preferredDirection = widget.store.getString(
      'library.defaultDescending',
    );
    sortDescending =
        (preferredDirection.isEmpty
            ? widget.store.getString('library.descending')
            : preferredDirection) !=
        'false';
    widget.store.addListener(_refresh);
    timer = Timer.periodic(const Duration(minutes: 10), (_) {
      unawaited(_periodicSync());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_startupSync());
      if (mounted && widget.store.getString('updates.autoCheck') != 'false') {
        unawaited(_checkUpdate(automatic: true));
      }
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    manualOrderSyncTimer?.cancel();
    dragScrollTimer?.cancel();
    libraryScrollController.dispose();
    if (query.trim().isNotEmpty) {
      unawaited(ContentCache.instance.addSearchHistory('library', query));
    }
    librarySearchController.dispose();
    librarySearchFocus.dispose();
    bangumiTokenController.dispose();
    widget.store.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _loadLibrarySearchHistory() async {
    try {
      final history = await ContentCache.instance.searchHistory('library');
      if (mounted) setState(() => librarySearchHistory = history);
    } catch (_) {
      // Search history is optional; the record library still works without it.
    }
  }

  Future<void> _rememberLibrarySearch(String value) async {
    if (value.trim().isEmpty) return;
    try {
      final history = await ContentCache.instance.addSearchHistory(
        'library',
        value,
      );
      if (mounted) setState(() => librarySearchHistory = history);
    } catch (_) {
      // A cache write failure must not interrupt editing records.
    }
  }

  void _onLibrarySearchFocus() {
    if (!librarySearchFocus.hasFocus && query.trim().isNotEmpty) {
      unawaited(_rememberLibrarySearch(query));
    }
    if (mounted) {
      setState(() => librarySearchFocused = librarySearchFocus.hasFocus);
    }
  }

  Future<void> _startupSync() async {
    await _backgroundSync();
    if (mounted) await _loadBangumiToken();
    if (mounted && widget.store.getString('bangumi.autoRefresh') != 'false') {
      unawaited(_refreshBangumiMetadata());
    }
  }

  Future<void> _periodicSync() async {
    await _backgroundSync();
    if (mounted && widget.store.getString('bangumi.personalAuto') == 'true') {
      await _syncBangumiPersonal(automatic: true);
    }
  }

  Future<void> _loadBangumiToken() async {
    try {
      final token = await widget.passwords.readBangumiToken();
      if (!mounted) return;
      if (bangumiTokenController.text.isEmpty) {
        bangumiTokenController.text = token;
      }
      if (bangumiTokenController.text == token &&
          token.isNotEmpty &&
          widget.store.getString('bangumi.personalAuto') == 'true' &&
          widget.store.getString('bangumi.personalUsername').isNotEmpty) {
        unawaited(_syncBangumiPersonal(automatic: true));
      }
    } catch (error) {
      if (mounted) {
        setState(() => bangumiPersonalStatus = '读取 Bangumi 凭据失败：$error');
      }
    }
  }

  Future<void> _syncBangumiPersonal({bool automatic = false}) async {
    if (connectingBangumiPersonal || syncingBangumiPersonal) return;
    if (automatic && widget.store.entries.isEmpty) {
      if (mounted) {
        setState(
          () => bangumiPersonalStatus = '本机记录为空，已暂停 Bangumi 自动同步；请先检查备份，再手动同步',
        );
      }
      return;
    }
    if (importing || busy || _autoSyncRunning) {
      if (!automatic && mounted) {
        setState(() => bangumiPersonalStatus = '其他同步尚未结束，请稍后重试');
      }
      return;
    }
    final token = bangumiTokenController.text.trim();
    if (token.isEmpty) {
      if (!automatic) {
        setState(() => bangumiPersonalStatus = '请先填写 Bangumi 访问令牌');
      }
      return;
    }
    var localWinsFirst = false;
    setState(() => connectingBangumiPersonal = true);
    try {
      final username = await BangumiPersonalClient(token).username();
      if (!mounted) return;
      final previousUsername = widget.store.getString(
        'bangumi.personalUsername',
      );
      if (previousUsername.isEmpty || previousUsername != username) {
        if (automatic) return;
        final source = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('首次同步同一部作品'),
            content: Text(
              '账号：$username。两边都有同一部作品时，以哪边的观看状态和评分为准？本地独有的记录会在 Bangumi 新建私密收藏，Bangumi 独有的作品会导入 MRecorder。私人笔记和观看日期不会上传。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('以 Bangumi 为准'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('以本地为准'),
              ),
            ],
          ),
        );
        if (source == null || !mounted) return;
        localWinsFirst = source;
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => bangumiPersonalStatus = error is BangumiRequestException
              ? '$error'
              : 'Bangumi 登录失败：$error',
        );
      }
      return;
    } finally {
      if (mounted) setState(() => connectingBangumiPersonal = false);
    }
    if (!mounted) return;
    if (importing || busy || _autoSyncRunning) {
      if (!automatic) {
        setState(() => bangumiPersonalStatus = '其他同步尚未结束，请稍后重试');
      }
      return;
    }
    setState(() {
      syncingBangumiPersonal = true;
      bangumiPersonalStatus = '正在读取 Bangumi 收藏…';
    });
    try {
      // Wait for the latest token edit to reach secure storage before sync.
      await (_passwordWrites['bangumi'] ?? Future<void>.value());
      var result = await const BangumiPersonalSync().sync(
        widget.store,
        token,
        localWinsFirst: localWinsFirst,
        allowAccountSwitch: !automatic,
        onProgress: (done, total) {
          if (mounted && (done == total || done % 10 == 0)) {
            setState(() => bangumiPersonalStatus = '同步 Bangumi $done/$total');
          }
        },
      );
      if (!mounted) return;
      var importedCount = result.imported;
      var uploadedCount = result.uploaded;
      var skippedCount = result.skipped;
      if (!automatic && result.conflicts > 0) {
        final choice = await showDialog<BangumiConflictResolution>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text('有 ${result.conflicts} 项同步冲突'),
            content: const Text(
              '同一项在两边都改过，暂时保留两边原值。可以选择这次由哪边覆盖；已删除记录和无法写入的集数仍会跳过。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: const Text('稍后处理'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(
                  dialog,
                  BangumiConflictResolution.preferBangumi,
                ),
                child: const Text('以 Bangumi 为准'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(
                  dialog,
                  BangumiConflictResolution.preferLocal,
                ),
                child: const Text('以本地为准'),
              ),
            ],
          ),
        );
        if (choice != null) {
          result = await const BangumiPersonalSync().sync(
            widget.store,
            token,
            conflictResolution: choice,
          );
          importedCount += result.imported;
          uploadedCount += result.uploaded;
          skippedCount += result.skipped;
        }
      }
      if (!mounted) return;
      setState(
        () => bangumiPersonalStatus =
            '已导入或更新 $importedCount 条，上传 $uploadedCount 条，冲突 ${result.conflicts} 项，跳过 $skippedCount 项',
      );
      if (importedCount > 0) unawaited(_backgroundSync());
    } catch (error) {
      if (mounted) {
        setState(() => bangumiPersonalStatus = 'Bangumi 同步失败：$error');
      }
    } finally {
      if (mounted) setState(() => syncingBangumiPersonal = false);
    }
  }

  Future<void> _refreshBangumiMetadata({bool force = false}) async {
    if (refreshingBangumi) return;
    setState(() {
      refreshingBangumi = true;
      bangumiRefreshStatus = '准备检查 Bangumi 资料…';
    });
    try {
      final result =
          await BangumiMetadataSync(
            client: BangumiClient(token: bangumiTokenController.text.trim()),
          ).sync(
            widget.store,
            force: force,
            onProgress: (done, total) {
              if (mounted) {
                setState(
                  () => bangumiRefreshStatus = '检查 Bangumi 资料 $done/$total',
                );
              }
            },
          );
      if (!mounted) return;
      setState(
        () => bangumiRefreshStatus =
            '已检查 ${result.checked} 部，更新 ${result.updated} 部${result.failed == 0 ? '' : '，失败 ${result.failed} 部'}',
      );
      if (result.updated > 0) unawaited(_backgroundSync());
    } catch (error) {
      if (mounted) setState(() => bangumiRefreshStatus = 'Bangumi 刷新失败：$error');
    } finally {
      if (mounted) setState(() => refreshingBangumi = false);
    }
  }

  void _updatePassword(String account, String value) {
    setState(() {
      mtPassword = value;
    });
    _saveSecret(account, () => widget.passwords.write(account, value));
  }

  void _saveSecret(String key, Future<void> Function() write) {
    final previous = _passwordWrites[key] ?? Future<void>.value();
    final next = previous.catchError((Object _) {}).then((_) => write());
    _passwordWrites[key] = next;
    unawaited(
      next.catchError((Object error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('凭据保存失败：$error')));
        }
      }),
    );
  }

  Future<void> _openReleasePage([Uri? page]) async {
    final url = page ?? Uri.parse(mRecorderReleasesUrl);
    try {
      if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
        throw StateError('无法打开浏览器');
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('打开 GitHub 失败：$error')));
      }
    }
  }

  Future<void> _checkUpdate({bool automatic = false}) async {
    if (checkingUpdate || downloadingUpdate) return;
    setState(() => checkingUpdate = true);
    try {
      final release = await UpdateService().checkLatest(
        currentVersion: widget.currentVersion,
      );
      if (!mounted) return;
      setState(() => availableUpdate = release);
      if (release == null) {
        if (!automatic) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('当前已经是最新版本')));
        }
      } else {
        await _showUpdateDialog(release);
      }
    } catch (error) {
      if (mounted && !automatic) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$error')));
      }
    } finally {
      if (mounted) setState(() => checkingUpdate = false);
    }
  }

  Future<void> _showUpdateDialog(UpdateRelease release) async {
    final asset = release.assetForPlatform(Platform.operatingSystem);
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('发现新版本 v${release.version}'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('当前版本 v${widget.currentVersion}'),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 190),
                child: SingleChildScrollView(
                  child: SelectableText(
                    release.notes.isEmpty ? '查看 GitHub 获取更新说明。' : release.notes,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('稍后'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'github'),
            child: const Text('在 GitHub 查看'),
          ),
          if (asset != null)
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, 'download'),
              icon: const Icon(Icons.download_outlined),
              label: const Text('下载并打开安装包'),
            ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'github') await _openReleasePage(release.page);
    if (action == 'download' && asset != null) {
      await _downloadAndOpen(release, asset);
    }
  }

  Future<void> _downloadAndOpen(
    UpdateRelease release,
    ReleaseAsset asset,
  ) async {
    if (downloadingUpdate) return;
    setState(() {
      downloadingUpdate = true;
      updateReceived = 0;
      updateTotal = asset.size;
    });
    try {
      final file = await UpdateService().downloadAsset(
        release,
        asset,
        onProgress: (received, total) {
          if (mounted) {
            setState(() {
              updateReceived = received;
              updateTotal = total;
            });
          }
        },
      );
      if (!mounted) return;
      if (!await launchUrl(
        Uri.file(file.path),
        mode: LaunchMode.externalApplication,
      )) {
        throw StateError('无法打开安装包');
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已打开安装包，请按系统提示完成更新')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('更新失败：$error')));
      }
    } finally {
      if (mounted) setState(() => downloadingUpdate = false);
    }
  }

  Future<DavCredentials> _credentialsFor(String prefix) async {
    var password = mtPassword;
    if (password.isEmpty) {
      password = await widget.passwords.read(prefix);
      if (mounted) {
        setState(() {
          mtPassword = password;
        });
      }
    }
    return DavCredentials(
      widget.store.getString('$prefix.url'),
      widget.store.getString('$prefix.user'),
      password,
    );
  }

  Future<void> _backgroundSync() async {
    _autoSyncPending = true;
    if (_autoSyncRunning || busy || importing) return;
    _autoSyncRunning = true;
    try {
      while (_autoSyncPending && mounted && !busy && !importing) {
        _autoSyncPending = false;
        await _syncOnce();
      }
    } finally {
      _autoSyncRunning = false;
      if (_autoSyncPending && mounted && !busy && !importing) {
        unawaited(_backgroundSync());
      }
    }
  }

  Future<void> _syncOnce() async {
    if (busy) {
      _autoSyncPending = true;
      return;
    }
    if (widget.store.getString('mt.url').isNotEmpty &&
        widget.store.getString('mt.autoSync') != 'false') {
      await _run(
        () async => const MtSyncService().sync(
          widget.store,
          await _credentialsFor('mt'),
          onProgress: (phase, done, total) {
            if (mounted) {
              setState(
                () => _syncStatus['mt'] = total > 0
                    ? '$phase $done/$total'
                    : phase,
              );
            }
          },
        ),
        quiet: true,
        syncKey: 'mt',
      );
    }
  }

  Future<T?> _run<T>(
    Future<T> Function() task, {
    bool quiet = false,
    String? syncKey,
  }) async {
    if (busy) return null;
    setState(() => busy = true);
    try {
      final result = await task();
      if (mounted && syncKey != null) {
        setState(
          () => _syncStatus[syncKey] = result is MtSyncResult
              ? '同步成功：下载 ${result.downloaded} 条，上传 ${result.uploaded} 条'
              : '导入成功：$result 条记录',
        );
      }
      if (mounted && !quiet) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result is MtSyncResult
                  ? '同步完成：下载 ${result.downloaded} 条，上传 ${result.uploaded} 条'
                  : '已导入 $result 条记录',
            ),
          ),
        );
      }
      return result;
    } catch (e) {
      if (mounted && syncKey != null) {
        setState(() => _syncStatus[syncKey] = '失败：$e');
      }
      if (mounted && !quiet) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
      }
      return null;
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (_autoSyncPending && !_autoSyncRunning) {
          unawaited(_backgroundSync());
        }
      }
    }
  }

  Future<void> _edit([WatchEntry? entry]) async {
    final result = await Navigator.push<WatchEntry>(
      context,
      MaterialPageRoute(
        builder: (_) => EntryEditor(
          entry: entry,
          bangumiToken: bangumiTokenController.text.trim(),
          seriesOptions: {
            for (final item in widget.store.entries)
              if (item.seriesId.isNotEmpty) item.seriesId: item.seriesName,
          },
        ),
      ),
    );
    if (result != null) {
      await _applyEntry(result, original: entry);
    }
  }

  Future<void> _applyEntry(WatchEntry result, {WatchEntry? original}) async {
    await widget.store.put(result);
    if (result.deleted && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已删除「${result.title}」'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () async {
              if (original == null) return;
              await widget.store.put(original.copyWith(deleted: false));
              unawaited(_backgroundSync());
            },
          ),
        ),
      );
    }
    await _backgroundSync();
  }

  Future<void> _deleteEntry(WatchEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这条记录？'),
        content: Text('「${entry.title}」的删除会同步到其他 MRecorder 设备。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _applyEntry(entry.copyWith(deleted: true), original: entry);
    }
  }

  List<WatchEntry> get _selectedEntries => widget.store.entries
      .where((item) => selectedIds.contains(item.id))
      .toList();

  void _toggleSelection(String id) {
    setState(() {
      if (!selectedIds.add(id)) selectedIds.remove(id);
    });
  }

  Future<void> _applyBulk(
    WatchEntry Function(WatchEntry entry, DateTime updatedAt) change, {
    bool deleting = false,
  }) async {
    final originals = _selectedEntries;
    if (originals.isEmpty) return;
    final now = DateTime.now().toUtc();
    final latest = originals
        .map((entry) => entry.updatedAt)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final updatedAt = now.isAfter(latest)
        ? now
        : latest.add(const Duration(milliseconds: 1));
    try {
      await widget.store.putAll(
        originals.map((entry) => change(entry, updatedAt)),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('批量操作失败：$error')));
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      selectedIds.clear();
      selecting = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          deleting
              ? '已删除 ${originals.length} 条记录'
              : '已更新 ${originals.length} 条记录',
        ),
        action: deleting
            ? SnackBarAction(
                label: '撤销',
                onPressed: () async {
                  final undoneAt = DateTime.now().toUtc();
                  final restoreAt = undoneAt.isAfter(updatedAt)
                      ? undoneAt
                      : updatedAt.add(const Duration(milliseconds: 1));
                  try {
                    await widget.store.putAll(
                      originals.map(
                        (entry) => entry.copyWith(
                          deleted: false,
                          updatedAt: restoreAt,
                        ),
                      ),
                    );
                    unawaited(_backgroundSync());
                  } catch (error) {
                    if (mounted) {
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text('撤销失败：$error')));
                    }
                  }
                },
              )
            : null,
      ),
    );
    await _backgroundSync();
  }

  Future<void> _deleteSelected() async {
    final count = _selectedEntries.length;
    if (count == 0) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除选中的 $count 条记录？'),
        content: const Text('删除会同步到其他 MRecorder 设备。操作后可立即撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _applyBulk(
        (entry, at) => entry.copyWith(deleted: true, updatedAt: at),
        deleting: true,
      );
    }
  }

  Future<void> _deleteAllRecords() async {
    final originals = widget.store.entries;
    if (originals.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('没有可删除的记录')));
      return;
    }
    var backupCreated = false;
    while (mounted) {
      final action = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('删除全部 ${originals.length} 条记录？'),
          content: Text(
            '这会删除所有现存记录，与搜索和筛选无关，并在下次 MRecorder 同步时同步到其他设备。${backupCreated ? '备份已导出。' : '建议先导出备份。'}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'cancel'),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'backup'),
              child: const Text('导出备份'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'continue'),
              child: const Text('继续确认'),
            ),
          ],
        ),
      );
      if (action == 'backup') {
        backupCreated = await _exportRecords();
        continue;
      }
      if (action != 'continue') return;
      break;
    }
    if (!mounted) return;
    final phrase = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('再次确认删除全部记录'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('将删除 ${originals.length} 条记录。请输入“删除全部记录”以确认。'),
              const SizedBox(height: 12),
              TextField(
                controller: phrase,
                autofocus: true,
                onChanged: (_) => update(() {}),
                decoration: const InputDecoration(labelText: '确认文字'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: phrase.text == '删除全部记录'
                  ? () => Navigator.pop(context, true)
                  : null,
              child: const Text('删除全部'),
            ),
          ],
        ),
      ),
    );
    phrase.dispose();
    if (confirmed != true || !mounted) return;
    final current = widget.store.entries;
    if (current.length != originals.length ||
        !current.every((entry) => originals.any((old) => old.id == entry.id))) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('记录已发生变化，请重新确认删除数量')));
      return;
    }
    final now = DateTime.now().toUtc();
    final latest = current
        .map((entry) => entry.updatedAt)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final updatedAt = now.isAfter(latest)
        ? now
        : latest.add(const Duration(milliseconds: 1));
    try {
      await widget.store.putAll(
        current.map(
          (entry) => entry.copyWith(deleted: true, updatedAt: updatedAt),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('删除全部失败：$error')));
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      selectedIds.clear();
      selecting = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已删除 ${originals.length} 条记录。可通过“从备份恢复”找回。')),
    );
    await _backgroundSync();
  }

  Future<bool> _exportRecords({Iterable<WatchEntry>? selection}) async {
    final records = selection?.toList() ?? widget.store.entries;
    final today = DateTime.now();
    final label = selection == null ? 'backup' : 'selection';
    final name =
        'MRecorder-$label-${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}-${records.length}.json';
    try {
      final contents = selection == null
          ? jsonEncode({
              'schemaVersion': 1,
              'entries': records.map((entry) => entry.toJson()).toList(),
              'manualOrders': encodeManualOrders(widget.store.manualOrders),
            })
          : encodeEntries(records);
      if (Platform.isIOS) {
        final directory = await getApplicationDocumentsDirectory();
        final destination = '${directory.path}${Platform.pathSeparator}$name';
        await File(destination).writeAsString(contents, flush: true);
        if (!mounted) return false;
        final box = context.findRenderObject() as RenderBox?;
        final center = box == null
            ? MediaQuery.sizeOf(context).center(Offset.zero)
            : box.localToGlobal(box.size.center(Offset.zero));
        final result = await SharePlus.instance.share(
          ShareParams(
            files: [XFile(destination, mimeType: 'application/json')],
            fileNameOverrides: [name],
            sharePositionOrigin: Rect.fromCenter(
              center: center,
              width: 1,
              height: 1,
            ),
          ),
        );
        if (result.status == ShareResultStatus.dismissed) return false;
        if (result.status == ShareResultStatus.unavailable) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('无法确认备份是否保存，请在“文件”中检查')),
            );
          }
          return false;
        }
      } else {
        final location = await getSaveLocation(
          suggestedName: name,
          acceptedTypeGroups: const [_importFiles],
        );
        if (location == null) return false;
        await XFile.fromData(
          Uint8List.fromList(utf8.encode(contents)),
          mimeType: 'application/json',
          name: name,
        ).saveTo(location.path);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              Platform.isIOS
                  ? '已分享 ${records.length} 条记录；选择“存储到文件”后可在“文件”中查看'
                  : '已导出 ${records.length} 条记录',
            ),
          ),
        );
      }
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导出失败：$error')));
      }
      return false;
    }
  }

  Future<void> _clearContentCache() async {
    try {
      await ContentCache.instance.clear();
      imageCache.clear();
      imageCache.clearLiveImages();
      if (mounted) {
        setState(() => librarySearchHistory = []);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已清除封面、Bangumi 内容与搜索历史，追番记录仍保留')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('清除缓存失败：$error')));
      }
    }
  }

  Future<void> _importMtFile({
    bool restoreDeleted = false,
    bool replaceAll = false,
  }) async {
    if (importing || (replaceAll && (busy || _autoSyncRunning))) return;
    setState(() => importing = true);
    try {
      final file = await openFile(acceptedTypeGroups: const [_importFiles]);
      if (file == null) return;
      if (replaceAll) {
        if (!mounted) return;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('用文件替换全部记录？'),
            content: const Text(
              '文件里的记录将成为新的完整清单，其他记录会删除。若已启用 MRecorder 同步，替换前会先读取云端记录；同步失败时不会替换。请先导出当前记录作为备份。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('确认替换'),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
      } else if (restoreDeleted) {
        if (!mounted) return;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('从备份恢复记录？'),
            content: const Text(
              '备份中已删除的记录会重新出现，并在下次 MRecorder 同步时恢复到其他设备。已有的较新记录仍会保留。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('恢复'),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
      }
      await _runLocalImport(() async {
        final raw = await file.readAsString();
        if (replaceAll &&
            widget.store.getString('mt.url').isNotEmpty &&
            widget.store.getString('mt.autoSync') != 'false') {
          await const MtSyncService().sync(
            widget.store,
            await _credentialsFor('mt'),
          );
        }
        final imported = await const ExternalImportService().importMtJson(
          widget.store,
          raw,
          restoreDeleted: restoreDeleted,
          replaceAll: replaceAll,
        );
        final data = jsonDecode(raw);
        if (data is Map && data['preferredSort'] == 'history') {
          await widget.store.setString('library.sort', 'history');
          await widget.store.setString('library.descending', 'false');
          await widget.store.setString('library.defaultSort', 'history');
          await widget.store.setString('library.defaultDescending', 'false');
          if (mounted) {
            setState(() {
              sort = LibrarySort.history;
              sortDescending = false;
            });
          }
        }
        return imported;
      }, replaced: replaceAll);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('无法打开文件：$e')));
      }
    } finally {
      if (mounted) {
        setState(() => importing = false);
        if (_autoSyncPending) unawaited(_backgroundSync());
      }
    }
  }

  Future<void> _importKazumiFiles() async {
    if (importing) return;
    setState(() => importing = true);
    try {
      final files = await openFiles(acceptedTypeGroups: const [_importFiles]);
      if (files.isEmpty) return;
      await _runLocalImport(() async {
        String? snapshot;
        final changes = <String>[];
        for (final file in files) {
          final name = file.name.toLowerCase();
          final content = await file.readAsString();
          if (name.endsWith('.jsonl')) {
            changes.add(content);
          } else if (name.endsWith('.json')) {
            if (snapshot != null) {
              throw const FormatException('一次只能选择一个 Kazumi snapshot.json');
            }
            snapshot = content;
          } else {
            throw const FormatException('请选择 JSON 或 JSONL 历史文件');
          }
        }
        return const KazumiImportService().importLocal(
          widget.store,
          snapshot: snapshot,
          changeLogs: changes,
        );
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('无法打开文件：$e')));
      }
    } finally {
      if (mounted) {
        setState(() => importing = false);
        if (_autoSyncPending) unawaited(_backgroundSync());
      }
    }
  }

  Future<void> _runLocalImport(
    Future<int> Function() task, {
    bool replaced = false,
  }) async {
    try {
      final count = await task();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(replaced ? '已替换为 $count 条记录' : '已导入 $count 条记录'),
          ),
        );
        unawaited(_backgroundSync());
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导入失败：$error')));
      }
    }
  }

  Future<void> _add() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.search),
                title: const Text('从 Bangumi 搜索'),
                subtitle: const Text('带入封面和简介'),
                onTap: () => Navigator.pop(context, 'search'),
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('手动添加'),
                onTap: () => Navigator.pop(context, 'manual'),
              ),
              ListTile(
                leading: const Icon(Icons.create_new_folder_outlined),
                title: const Text('添加系列'),
                onTap: () => Navigator.pop(context, 'series'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'manual') await _edit();
    if (choice == 'series') await _editSeries();
    if (choice == 'search') {
      if (!mounted) return;
      final subject = await Navigator.push<BangumiSubject>(
        context,
        MaterialPageRoute(
          builder: (_) =>
              BangumiSearchPage(token: bangumiTokenController.text.trim()),
        ),
      );
      if (subject == null || !mounted) return;
      final matches = matchingBangumiEntries(widget.store.entries, subject);
      if (matches.isNotEmpty) {
        WatchEntry? existing;
        if (matches.length == 1) {
          existing = matches.single;
        } else {
          existing = await showDialog<WatchEntry>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('选择已有记录'),
              content: SizedBox(
                width: 420,
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final entry in matches)
                      ListTile(
                        title: Text(entry.title),
                        subtitle: Text(
                          '${_statusName(entry.status)} · ${_date(entry.firstWatchDate, entry.firstWatchPrecision)}',
                        ),
                        onTap: () => Navigator.pop(dialogContext, entry),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('取消'),
                ),
              ],
            ),
          );
        }
        if (existing != null && mounted) await _edit(existing);
      } else {
        await _edit(
          WatchEntry(
            id: 'b${subject.id}',
            bangumiId: subject.id,
            title: subject.title,
            originalTitle: subject.originalTitle,
            summary: subject.summary,
            coverUrl: subject.coverUrl,
            kind: subject.type == 6
                ? WatchKind.series
                : subject.isOva
                ? WatchKind.ova
                : WatchKind.anime,
            status: WatchStatus.planned,
            episodeCount: subject.episodeCount,
            updatedAt: DateTime.now().toUtc(),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final body = switch (page) {
      0 => _library(),
      1 => StatisticsPage(
        entries: widget.store.entries,
        onOpen: (entry) => unawaited(_edit(entry)),
      ),
      _ => _settings(),
    };
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerMove: (event) {
        if (dragScrollTimer != null) _scrollWhileDragging(event.position);
      },
      onPointerUp: (_) => _stopDragScroll(),
      onPointerCancel: (_) => _stopDragScroll(),
      child: Scaffold(
        appBar: AppBar(
          title: const Text(
            'MRecorder',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
          actions: [
            if (busy)
              const Padding(
                padding: EdgeInsets.only(right: 20),
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
          ],
        ),
        body: Row(
          children: [
            if (wide)
              NavigationRail(
                selectedIndex: page,
                onDestinationSelected: _selectPage,
                labelType: NavigationRailLabelType.all,
                destinations: const [
                  NavigationRailDestination(
                    icon: Icon(Icons.collections_bookmark_outlined),
                    selectedIcon: Icon(Icons.collections_bookmark),
                    label: Text('记录'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.bar_chart_outlined),
                    selectedIcon: Icon(Icons.bar_chart),
                    label: Text('统计'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings),
                    label: Text('设置'),
                  ),
                ],
              ),
            Expanded(child: body),
          ],
        ),
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                selectedIndex: page,
                onDestinationSelected: _selectPage,
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.collections_bookmark_outlined),
                    label: '记录',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.bar_chart_outlined),
                    label: '统计',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.settings_outlined),
                    label: '设置',
                  ),
                ],
              ),
        floatingActionButton: page == 0 && !selecting
            ? FloatingActionButton.extended(
                onPressed: _add,
                icon: const Icon(Icons.add),
                label: const Text('添加'),
              )
            : null,
      ),
    );
  }

  void _selectPage(int value) {
    setState(() => page = value);
    if (value < 2) {
      unawaited(widget.store.setString('appearance.lastPage', '$value'));
    }
  }

  Future<void> _writeSeries(
    List<WatchEntry> entries,
    String seriesId,
    String seriesName,
  ) async {
    if (entries.isEmpty) return;
    final latest = entries
        .map((entry) => entry.updatedAt)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final now = DateTime.now().toUtc();
    final updatedAt = now.isAfter(latest)
        ? now
        : latest.add(const Duration(milliseconds: 1));
    await widget.store.putAll(
      entries.map(
        (entry) => entry.copyWith(
          seriesId: seriesId,
          seriesName: seriesName,
          updatedAt: updatedAt,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {
      selecting = false;
      selectedIds.clear();
    });
    unawaited(_backgroundSync());
  }

  Future<void> _chooseSeries(List<WatchEntry> target) async {
    if (target.isEmpty) return;
    final names = <String, String>{};
    for (final entry in widget.store.entries) {
      if (entry.seriesId.isNotEmpty) names[entry.seriesId] = entry.seriesName;
    }
    final chosen = await showSeriesPicker(
      context,
      names,
      currentId: target.length == 1 ? target.first.seriesId : '',
      suggestedName: target.first.title,
    );
    if (chosen == null || !mounted) return;
    final moving = target
        .where(
          (entry) => entry.seriesId.isNotEmpty && entry.seriesId != chosen.id,
        )
        .length;
    if (chosen.id.isNotEmpty &&
        moving > 0 &&
        !await confirmSeriesMove(context, moving, chosen.name)) {
      return;
    }
    if (!mounted) return;
    await _writeSeries(target, chosen.id, chosen.name);
  }

  Future<void> _renameSeries(String id, String name) async {
    await _editSeries(id: id, name: name);
  }

  Future<void> _editSeries({String? id, String name = ''}) async {
    final result = await Navigator.push<SeriesEditResult>(
      context,
      MaterialPageRoute(
        builder: (_) => SeriesEditorPage(
          entries: widget.store.entries,
          initialName: name,
          editingSeriesId: id ?? '',
          selectedIds: widget.store.entries
              .where((entry) => entry.seriesId == id && id != null)
              .map((entry) => entry.id)
              .toSet(),
        ),
      ),
    );
    if (result == null || !mounted) return;
    final seriesId = id ?? newEntryId();
    final touched = widget.store.entries
        .where(
          (entry) =>
              entry.seriesId == seriesId || result.ids.contains(entry.id),
        )
        .toList();
    if (touched.isEmpty) return;
    final latest = touched
        .map((e) => e.updatedAt)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final now = DateTime.now().toUtc();
    final updatedAt = now.isAfter(latest)
        ? now
        : latest.add(const Duration(milliseconds: 1));
    await widget.store.putAll(
      touched.map((entry) {
        final included = result.ids.contains(entry.id);
        return entry.copyWith(
          seriesId: included ? seriesId : '',
          seriesName: included ? result.name : '',
          updatedAt: updatedAt,
        );
      }),
    );
    unawaited(_backgroundSync());
  }

  Future<void> _ungroupSeries(String id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('解散系列？'),
        content: const Text('作品记录会保留，只取消分组。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('解散'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _writeSeries(
        widget.store.entries.where((e) => e.seriesId == id).toList(),
        '',
        '',
      );
    }
  }

  Future<void> _disbandSelectedSeries() async {
    if (selectedSeriesIds.isEmpty) return;
    final count = selectedSeriesIds.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('解散 $count 个系列？'),
        content: const Text('系列内的作品记录和观看日期都会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('解散'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final members = widget.store.entries
        .where((entry) => selectedSeriesIds.contains(entry.seriesId))
        .toList();
    await _writeSeries(members, '', '');
    if (mounted) setState(() => selectedSeriesIds.clear());
  }

  void _scrollWhileDragging(Offset globalPosition) {
    dragPointer = globalPosition;
    dragScrollTimer ??= Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _tickDragScroll(),
    );
    _tickDragScroll();
  }

  void _stopDragScroll() {
    dragScrollTimer?.cancel();
    dragScrollTimer = null;
    dragPointer = null;
    dragEdgeDirection = 0;
    dragEdgeTicks = 0;
  }

  void _tickDragScroll() {
    if (!libraryScrollController.hasClients || dragPointer == null) return;
    final box = libraryGridKey.currentContext?.findRenderObject();
    if (box is! RenderBox) return;
    final local = box.globalToLocal(dragPointer!);
    if (local.dx < 0 || local.dx > box.size.width) {
      dragEdgeDirection = 0;
      dragEdgeTicks = 0;
      return;
    }
    final edge = (box.size.height / 3).clamp(32.0, 96.0);
    int direction;
    double distance;
    if (local.dy < edge && local.dy > -32) {
      direction = -1;
      distance = local.dy;
    } else if (local.dy > box.size.height - edge &&
        local.dy < box.size.height + 32) {
      direction = 1;
      distance = box.size.height - local.dy;
    } else {
      dragEdgeDirection = 0;
      dragEdgeTicks = 0;
      return;
    }
    if (direction != dragEdgeDirection) {
      dragEdgeDirection = direction;
      dragEdgeTicks = 0;
    }
    dragEdgeTicks++;
    final proximity = 1 - distance.clamp(0.0, edge) / edge;
    final acceleration = 1 + (dragEdgeTicks / 90).clamp(0.0, 1.5);
    final step = (3 + 16 * proximity * proximity) * acceleration;
    final max = libraryScrollController.position.maxScrollExtent;
    final current = libraryScrollController.offset;
    final next = (current + direction * step).clamp(0.0, max);
    if (next != current) {
      libraryScrollController.jumpTo(next);
    }
  }

  Future<void> _moveLibraryItem(
    String source,
    String target,
    bool after,
  ) async {
    if (!_canArrange(sort) || source == target) return;
    final allEntries = widget.store.entries
      ..sort((a, b) => _compareEntries(a, b, sort, sortDescending));
    final groups = <String, List<WatchEntry>>{};
    for (final entry in allEntries) {
      if (entry.seriesId.isNotEmpty) {
        groups.putIfAbsent(entry.seriesId, () => []).add(entry);
      }
    }
    final canonicalItems = <Object>[
      ...groups.values,
      ...allEntries.where((entry) => entry.seriesId.isEmpty),
    ]..sort((a, b) => _compareLibraryItems(a, b, sort, sortDescending));
    final saved = widget.store.manualOrder(manualOrderKey);
    final orderedItems = applyManualOrder(
      canonicalItems,
      saved?.itemKeys ?? const [],
      _libraryKey,
    );
    final orderedEntries = applyManualOrder(
      allEntries,
      saved?.entryIds ?? const [],
      (entry) => entry.id,
    );
    final itemKeys = orderedItems.map(_libraryKey).toList();
    final entryIds = orderedEntries.map((entry) => entry.id).toList();
    final byId = {for (final entry in allEntries) entry.id: entry};
    final sourceEntry = source.startsWith('e:')
        ? byId[source.substring(2)]
        : null;
    final targetEntry = target.startsWith('e:')
        ? byId[target.substring(2)]
        : null;
    final sourceGroup = source.startsWith('s:')
        ? groups[source.substring(2)]
        : null;
    final targetGroup = target.startsWith('s:')
        ? groups[target.substring(2)]
        : null;
    if (sourceEntry == null && sourceGroup == null) return;
    if (targetEntry == null && targetGroup == null) return;

    List<String>? nextItems;
    if (sourceGroup != null || sourceEntry?.seriesId.isEmpty == true) {
      final targetItemKey = targetGroup != null
          ? 's:${targetGroup.first.seriesId}'
          : targetEntry?.seriesId.isNotEmpty == true
          ? 's:${targetEntry!.seriesId}'
          : target;
      nextItems = movedOrder(
        orderedItems.map((item) => _itemPlacement(item, sort)).toList(),
        source,
        targetItemKey,
        after: after,
        pinWatching: sort == LibrarySort.lastWatch,
      );
      if (nextItems == null && source != targetItemKey) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('在看作品需要保持在前面')));
        }
        return;
      }
    }

    List<String>? nextEntries;
    if (sourceEntry != null) {
      final targetId = targetGroup == null
          ? targetEntry!.id
          : (after
                ? entryIds.lastWhere(
                    (id) => byId[id]?.seriesId == targetGroup.first.seriesId,
                  )
                : entryIds.firstWhere(
                    (id) => byId[id]?.seriesId == targetGroup.first.seriesId,
                  ));
      nextEntries = movedOrder(
        orderedEntries.map((entry) => _entryPlacement(entry, sort)).toList(),
        'e:${sourceEntry.id}',
        'e:$targetId',
        after: after,
        pinWatching: sort == LibrarySort.lastWatch,
      )?.map((key) => key.substring(2)).toList();
      if (nextEntries == null && sourceEntry.id != targetId) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('在看作品需要保持在前面')));
        }
        return;
      }
    } else if (sourceGroup != null) {
      final movingIds = sourceGroup.map((entry) => entry.id).toSet();
      nextEntries = [...entryIds]..removeWhere(movingIds.contains);
      final targetIds =
          targetGroup?.map((entry) => entry.id).toSet() ?? {targetEntry!.id};
      final positions = [
        for (var i = 0; i < nextEntries.length; i++)
          if (targetIds.contains(nextEntries[i])) i,
      ];
      if (positions.isEmpty) return;
      final insertion = after ? positions.last + 1 : positions.first;
      nextEntries.insertAll(insertion, entryIds.where(movingIds.contains));
    }
    final finalItems = nextItems ?? itemKeys;
    final finalEntries = nextEntries ?? entryIds;
    if (listEquals(finalItems, itemKeys) &&
        listEquals(finalEntries, entryIds)) {
      return;
    }
    await widget.store.putManualOrder(
      manualOrderKey,
      itemKeys: finalItems,
      entryIds: finalEntries,
    );
    manualOrderSyncTimer?.cancel();
    manualOrderSyncTimer = Timer(
      const Duration(seconds: 2),
      () => unawaited(_backgroundSync()),
    );
  }

  Widget _library() {
    final allSeries = <String, List<WatchEntry>>{};
    for (final entry in widget.store.entries) {
      if (entry.seriesId.isNotEmpty) {
        allSeries.putIfAbsent(entry.seriesId, () => []).add(entry);
      }
    }
    if (openSeriesId != null && !allSeries.containsKey(openSeriesId)) {
      openSeriesId = null;
    }
    var entries = widget.store.entries
        .where(
          (e) =>
              (openSeriesId != null
                  ? e.seriesId == openSeriesId
                  : seriesOnly || filter == null || e.status == filter) &&
              (query.isEmpty ||
                  '${e.title} ${e.originalTitle} ${e.seriesName} ${e.notes} ${e.bangumiComment}'
                      .toLowerCase()
                      .contains(query.toLowerCase())),
        )
        .toList();
    entries.sort((a, b) => _compareEntries(a, b, sort, sortDescending));
    final manualOrder = widget.store.manualOrder(manualOrderKey);
    if (_canArrange(sort) && manualOrder != null) {
      entries = applyManualOrder(
        entries,
        manualOrder.entryIds,
        (entry) => entry.id,
      );
    }
    final showingSeries = seriesOnly && openSeriesId == null;
    final showingAll = !seriesOnly && filter == null && openSeriesId == null;
    final seriesItems = allSeries.values
        .where(
          (members) =>
              query.isEmpty ||
              members.first.seriesName.toLowerCase().contains(
                query.toLowerCase(),
              ) ||
              members.any(
                (entry) =>
                    entry.title.toLowerCase().contains(query.toLowerCase()),
              ),
        )
        .toList();
    var displayItems = <Object>[
      if (showingSeries || showingAll) ...seriesItems,
      if (!showingSeries)
        ...entries.where((entry) => !showingAll || entry.seriesId.isEmpty),
    ];
    if (showingAll || showingSeries) {
      displayItems.sort(
        (a, b) => _compareLibraryItems(a, b, sort, sortDescending),
      );
    }
    if (_canArrange(sort) &&
        manualOrder != null &&
        openSeriesId == null &&
        (showingAll || showingSeries)) {
      displayItems = applyManualOrder(
        displayItems,
        manualOrder.itemKeys,
        _libraryKey,
      );
    }
    final allVisibleSelected =
        displayItems.isNotEmpty &&
        displayItems.every(
          (item) => item is WatchEntry
              ? selectedIds.contains(item.id)
              : selectedSeriesIds.contains(
                  (item as List<WatchEntry>).first.seriesId,
                ),
        );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1180),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      selecting
                          ? '已选 ${selectedIds.length} 部作品 · ${selectedSeriesIds.length} 个系列'
                          : openSeriesId != null
                          ? allSeries[openSeriesId]!.first.seriesName
                          : showingSeries
                          ? '${seriesItems.length} 个系列'
                          : showingAll
                          ? '${widget.store.entries.length} 部作品 · ${allSeries.length} 个系列'
                          : '${entries.length} 部作品',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),
                  ),
                  if (selecting) ...[
                    TextButton(
                      onPressed: displayItems.isEmpty
                          ? null
                          : () => setState(() {
                              final visibleEntries = displayItems
                                  .whereType<WatchEntry>();
                              final visibleSeries = displayItems
                                  .whereType<List<WatchEntry>>()
                                  .map((members) => members.first.seriesId);
                              if (allVisibleSelected) {
                                selectedIds.removeAll(
                                  visibleEntries.map((e) => e.id),
                                );
                                selectedSeriesIds.removeAll(visibleSeries);
                              } else {
                                selectedIds.addAll(
                                  visibleEntries.map((e) => e.id),
                                );
                                selectedSeriesIds.addAll(visibleSeries);
                              }
                            }),
                      child: Text(allVisibleSelected ? '取消当前选择' : '全选当前结果'),
                    ),
                    IconButton(
                      tooltip: '退出批量处理',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() {
                        selecting = false;
                        selectedIds.clear();
                        selectedSeriesIds.clear();
                      }),
                    ),
                  ] else
                    IconButton(
                      tooltip: '批量处理',
                      icon: const Icon(Icons.checklist),
                      onPressed: () => setState(() => selecting = true),
                    ),
                  if (!selecting) ...[
                    if (openSeriesId != null)
                      IconButton(
                        tooltip: '返回系列',
                        icon: const Icon(Icons.arrow_back),
                        onPressed: () {
                          librarySearchController.clear();
                          setState(() {
                            openSeriesId = null;
                            query = '';
                          });
                        },
                      ),
                    PopupMenuButton<LibrarySort>(
                      tooltip: '按时间排序',
                      icon: const Icon(Icons.sort),
                      initialValue: sort,
                      onSelected: (value) {
                        setState(() {
                          sort = value;
                          if (value == LibrarySort.history) {
                            sortDescending = false;
                          }
                        });
                        unawaited(
                          widget.store.setString('library.sort', value.name),
                        );
                        if (value == LibrarySort.history) {
                          unawaited(
                            widget.store.setString(
                              'library.descending',
                              'false',
                            ),
                          );
                        }
                      },
                      itemBuilder: (_) => [
                        for (final value in LibrarySort.values)
                          PopupMenuItem(
                            value: value,
                            child: Text(_sortName(value)),
                          ),
                      ],
                    ),
                    IconButton(
                      tooltip: sortDescending ? '当前：从新到旧，点击反转' : '当前：从旧到新，点击反转',
                      icon: Icon(
                        sortDescending
                            ? Icons.arrow_downward
                            : Icons.arrow_upward,
                      ),
                      onPressed: () {
                        setState(() => sortDescending = !sortDescending);
                        unawaited(
                          widget.store.setString(
                            'library.descending',
                            sortDescending.toString(),
                          ),
                        );
                      },
                    ),
                    if (widget.store.getString('mt.url').isNotEmpty)
                      IconButton(
                        tooltip: '同步 MRecorder',
                        icon: const Icon(Icons.sync),
                        onPressed: busy
                            ? null
                            : () => unawaited(
                                _run(
                                  () async => const MtSyncService().sync(
                                    widget.store,
                                    await _credentialsFor('mt'),
                                    onProgress: (phase, done, total) {
                                      if (mounted) {
                                        setState(
                                          () => _syncStatus['mt'] = total > 0
                                              ? '$phase $done/$total'
                                              : phase,
                                        );
                                      }
                                    },
                                  ),
                                  syncKey: 'mt',
                                ),
                              ),
                      ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: TextField(
                key: ValueKey(
                  'library-search-${openSeriesId ?? (seriesOnly ? 'series' : 'works')}',
                ),
                controller: librarySearchController,
                focusNode: librarySearchFocus,
                textInputAction: TextInputAction.search,
                onChanged: (v) => setState(() {
                  query = v;
                  selectedIds.clear();
                }),
                onSubmitted: (value) {
                  unawaited(_rememberLibrarySearch(value));
                  librarySearchFocus.unfocus();
                },
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: '搜索我的记录',
                  filled: true,
                  fillColor: Theme.of(context).cardColor,
                ),
              ),
            ),
            if (librarySearchFocused &&
                query.trim().isEmpty &&
                librarySearchHistory.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Card(
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 8, 0),
                        child: Row(
                          children: [
                            const Expanded(child: Text('最近搜索')),
                            TextButton(
                              onPressed: () async {
                                await ContentCache.instance.clearSearchHistory(
                                  'library',
                                );
                                if (mounted) {
                                  setState(() => librarySearchHistory = []);
                                }
                              },
                              child: const Text('清空'),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        height:
                            MediaQuery.sizeOf(context).height -
                                    MediaQuery.viewInsetsOf(context).bottom <
                                600
                            ? 48
                            : librarySearchHistory.length.clamp(1, 4) * 48.0,
                        child: ListView.builder(
                          itemCount: librarySearchHistory.length,
                          itemBuilder: (context, index) {
                            final term = librarySearchHistory[index];
                            return ListTile(
                              dense: true,
                              leading: const Icon(Icons.history, size: 20),
                              title: Text(
                                term,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: IconButton(
                                tooltip: '删除搜索记录',
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () async {
                                  final next = await ContentCache.instance
                                      .removeSearchHistory('library', term);
                                  if (mounted) {
                                    setState(() => librarySearchHistory = next);
                                  }
                                },
                              ),
                              onTap: () {
                                librarySearchController.text = term;
                                setState(() => query = term);
                                unawaited(_rememberLibrarySearch(term));
                                librarySearchFocus.unfocus();
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            SizedBox(
              height: 46,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                children: [
                  _filterChip('全部', null),
                  _seriesFilterChip(),
                  for (final status in WatchStatus.values)
                    _filterChip(_statusName(status), status),
                ],
              ),
            ),
            if (selecting)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: (selectedSeriesIds.isEmpty && selectedIds.isEmpty)
                    ? const Align(
                        alignment: Alignment.centerLeft,
                        child: Text('点击卡片选择'),
                      )
                    : Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (selectedSeriesIds.isNotEmpty)
                            OutlinedButton.icon(
                              onPressed: _disbandSelectedSeries,
                              icon: const Icon(Icons.folder_off_outlined),
                              label: const Text('解散所选系列'),
                            ),
                          if (selectedIds.isNotEmpty) ...[
                            PopupMenuButton<WatchStatus>(
                              tooltip: '批量修改状态',
                              onSelected: (value) => unawaited(
                                _applyBulk(
                                  (entry, at) => entry.copyWith(
                                    status: value,
                                    updatedAt: at,
                                  ),
                                ),
                              ),
                              itemBuilder: (_) => [
                                for (final value in WatchStatus.values)
                                  PopupMenuItem(
                                    value: value,
                                    child: Text(_statusName(value)),
                                  ),
                              ],
                              child: const Chip(label: Text('修改状态 ▾')),
                            ),
                            PopupMenuButton<WatchKind>(
                              tooltip: '批量修改类型',
                              onSelected: (value) => unawaited(
                                _applyBulk(
                                  (entry, at) => entry.copyWith(
                                    kind: value,
                                    updatedAt: at,
                                  ),
                                ),
                              ),
                              itemBuilder: (_) => [
                                for (final value in WatchKind.values)
                                  PopupMenuItem(
                                    value: value,
                                    child: Text(_kindName(value)),
                                  ),
                              ],
                              child: const Chip(label: Text('修改类型 ▾')),
                            ),
                            PopupMenuButton<bool>(
                              tooltip: '批量修改收藏',
                              onSelected: (value) => unawaited(
                                _applyBulk(
                                  (entry, at) => entry.copyWith(
                                    favorite: value,
                                    updatedAt: at,
                                  ),
                                ),
                              ),
                              itemBuilder: (_) => const [
                                PopupMenuItem(value: true, child: Text('加入收藏')),
                                PopupMenuItem(
                                  value: false,
                                  child: Text('取消收藏'),
                                ),
                              ],
                              child: const Chip(label: Text('收藏 ▾')),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => _chooseSeries(_selectedEntries),
                              icon: const Icon(
                                Icons.create_new_folder_outlined,
                              ),
                              label: const Text('加入系列'),
                            ),
                            TextButton(
                              onPressed: () =>
                                  _writeSeries(_selectedEntries, '', ''),
                              child: const Text('移出系列'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => unawaited(
                                _exportRecords(selection: _selectedEntries),
                              ),
                              icon: const Icon(Icons.ios_share_outlined),
                              label: const Text('导出所选'),
                            ),
                            TextButton.icon(
                              onPressed: _deleteSelected,
                              icon: const Icon(Icons.delete_outline),
                              label: const Text('删除所选作品'),
                            ),
                          ],
                        ],
                      ),
              ),
            Expanded(
              child: displayItems.isEmpty
                  ? _empty()
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final columns = constraints.maxWidth >= 920
                            ? 3
                            : constraints.maxWidth >= 610
                            ? 2
                            : 1;
                        return GridView.builder(
                          key: libraryGridKey,
                          controller: libraryScrollController,
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                mainAxisExtent: 146,
                                crossAxisSpacing: 4,
                                mainAxisSpacing: 4,
                              ),
                          itemCount: displayItems.length,
                          itemBuilder: (_, i) {
                            final item = displayItems[i];
                            final card = switch (item) {
                              WatchEntry entry => _entryCard(entry),
                              List<WatchEntry> members => _seriesCard(members),
                              _ => const SizedBox.shrink(),
                            };
                            if (!selecting || !_canArrange(sort)) return card;
                            return ManualDropTarget(
                              itemKey: _libraryKey(item),
                              onDrop: (source, after) => unawaited(
                                _moveLibraryItem(
                                  source,
                                  _libraryKey(item),
                                  after,
                                ),
                              ),
                              child: card,
                            );
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterChip(String label, WatchStatus? value) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: ChoiceChip(
      label: Text(label),
      selected: !seriesOnly && filter == value,
      onSelected: (_) => setState(() {
        seriesOnly = false;
        openSeriesId = null;
        filter = value;
        selectedIds.clear();
        selectedSeriesIds.clear();
        selecting = false;
      }),
    ),
  );

  Widget _seriesFilterChip() => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: ChoiceChip(
      label: const Text('系列'),
      selected: seriesOnly,
      onSelected: (_) => setState(() {
        seriesOnly = true;
        openSeriesId = null;
        filter = null;
        selectedIds.clear();
        selectedSeriesIds.clear();
        selecting = false;
      }),
    ),
  );

  Widget _empty() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.movie_filter_outlined,
          size: 54,
          color: Colors.blueGrey.shade300,
        ),
        const SizedBox(height: 12),
        Text(
          query.isEmpty && seriesOnly
              ? '还没有系列'
              : query.isEmpty && filter == null
              ? '还没有记录'
              : '没有匹配的记录',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        if (query.isEmpty && seriesOnly)
          const Text('点击“添加”创建系列')
        else if (query.isEmpty && filter == null)
          const Text('从 Bangumi 搜索，或手动添加一部作品'),
      ],
    ),
  );

  Widget? _dragHandle(Object item) {
    if (!selecting ||
        !_canArrange(sort) ||
        !_itemPlacement(item, sort).draggable) {
      return null;
    }
    final title = item is WatchEntry
        ? item.title
        : (item as List<WatchEntry>).first.seriesName;
    final feedback = Material(
      elevation: 8,
      borderRadius: BorderRadius.circular(12),
      color: Theme.of(context).colorScheme.surface,
      child: SizedBox(
        width: 240,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
    const handle = Padding(
      padding: EdgeInsets.all(8),
      child: Icon(Icons.drag_indicator, semanticLabel: '拖动排序'),
    );
    if (Platform.isIOS || Platform.isAndroid) {
      return LongPressDraggable<String>(
        data: _libraryKey(item),
        maxSimultaneousDrags: 1,
        onDragUpdate: (details) => _scrollWhileDragging(details.globalPosition),
        onDragEnd: (_) => _stopDragScroll(),
        feedback: feedback,
        child: handle,
      );
    }
    return Draggable<String>(
      data: _libraryKey(item),
      maxSimultaneousDrags: 1,
      onDragUpdate: (details) => _scrollWhileDragging(details.globalPosition),
      onDragEnd: (_) => _stopDragScroll(),
      feedback: feedback,
      child: handle,
    );
  }

  Widget _seriesCard(List<WatchEntry> members) {
    final ordered = [...members]
      ..sort((a, b) => _compareEntries(a, b, LibrarySort.firstWatch, false));
    final first = ordered.first;
    final completed = members
        .where((entry) => entry.status == WatchStatus.completed)
        .length;
    final starts = members.where((e) => e.firstWatchDate != null).toList()
      ..sort((a, b) => a.firstWatchDate!.compareTo(b.firstWatchDate!));
    final ends =
        members
            .where((e) => e.finishDate != null || e.dropDate != null)
            .toList()
          ..sort(
            (a, b) => (b.finishDate ?? b.dropDate!).compareTo(
              a.finishDate ?? a.dropDate!,
            ),
          );
    final end = ends.isEmpty ? null : ends.first;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          if (selecting) {
            setState(() {
              if (!selectedSeriesIds.add(first.seriesId)) {
                selectedSeriesIds.remove(first.seriesId);
              }
            });
          } else {
            librarySearchController.clear();
            setState(() {
              openSeriesId = first.seriesId;
              query = '';
            });
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              SizedBox(
                width: 98,
                height: 118,
                child: Stack(
                  children: [
                    for (var i = ordered.take(4).length - 1; i >= 0; i--)
                      Positioned(
                        left: i * 5.0,
                        top: i * 3.0,
                        child: Poster(
                          url: ordered[i].coverUrl,
                          width: 82,
                          height: 118 - i * 3.0,
                        ),
                      ),
                    if (selecting)
                      Positioned(
                        top: 0,
                        left: 0,
                        child: Checkbox(
                          value: selectedSeriesIds.contains(first.seriesId),
                          onChanged: (_) => setState(() {
                            if (!selectedSeriesIds.add(first.seriesId)) {
                              selectedSeriesIds.remove(first.seriesId);
                            }
                          }),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            first.seriesName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        if (!selecting)
                          PopupMenuButton<String>(
                            tooltip: '系列操作',
                            icon: const Icon(Icons.more_vert, size: 19),
                            onSelected: (action) {
                              if (action == 'rename') {
                                unawaited(
                                  _renameSeries(
                                    first.seriesId,
                                    first.seriesName,
                                  ),
                                );
                              }
                              if (action == 'ungroup') {
                                unawaited(_ungroupSeries(first.seriesId));
                              }
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'rename',
                                child: Text('编辑系列'),
                              ),
                              PopupMenuItem(
                                value: 'ungroup',
                                child: Text('解散系列'),
                              ),
                            ],
                          ),
                        ?_dragHandle(members),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${members.length} 部作品 · 看完 $completed 部',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                    const Spacer(),
                    if (starts.isNotEmpty || end != null)
                      Text(
                        seriesDateRange(
                          starts.isEmpty ? null : starts.first.firstWatchDate,
                          starts.isEmpty
                              ? DatePrecision.day
                              : starts.first.firstWatchPrecision,
                          end?.finishDate ?? end?.dropDate,
                          end?.finishDate != null
                              ? end!.finishPrecision
                              : end?.dropPrecision ?? DatePrecision.day,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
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

  Widget _entryCard(WatchEntry item) {
    final rewatchCount = item.effectiveRewatchSessions
        .where(
          (session) => session.startDate != null || session.endDate != null,
        )
        .length;
    final borderColor = Theme.of(context).colorScheme.primary;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Card(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: rewatchCount > 0
                ? BorderSide(color: borderColor, width: 1.5)
                : BorderSide.none,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => selecting ? _toggleSelection(item.id) : _edit(item),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Stack(
                    children: [
                      Poster(url: item.coverUrl, width: 82, height: 118),
                      if (selecting)
                        Positioned(
                          top: 0,
                          left: 0,
                          child: Checkbox(
                            value: selectedIds.contains(item.id),
                            onChanged: (_) => _toggleSelection(item.id),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                item.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 16,
                                ),
                              ),
                            ),
                            if (item.favorite)
                              Icon(
                                Icons.favorite,
                                color: Theme.of(context).colorScheme.error,
                                size: 19,
                              ),
                            if (!selecting)
                              PopupMenuButton<String>(
                                tooltip: '记录操作',
                                padding: EdgeInsets.zero,
                                icon: const Icon(Icons.more_vert, size: 19),
                                onSelected: (value) {
                                  if (value == 'delete') {
                                    unawaited(_deleteEntry(item));
                                  } else if (value == 'series') {
                                    unawaited(_chooseSeries([item]));
                                  } else if (value == 'ungroup') {
                                    unawaited(_writeSeries([item], '', ''));
                                  }
                                },
                                itemBuilder: (_) => [
                                  const PopupMenuItem(
                                    value: 'series',
                                    child: Text('加入系列'),
                                  ),
                                  if (item.seriesId.isNotEmpty)
                                    const PopupMenuItem(
                                      value: 'ungroup',
                                      child: Text('移出系列'),
                                    ),
                                  const PopupMenuItem(
                                    value: 'delete',
                                    child: Text('删除记录'),
                                  ),
                                ],
                              ),
                            ?_dragHandle(item),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '${_kindName(item.kind)} · ${_statusName(item.status)}',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        const Spacer(),
                        if (item.status == WatchStatus.watching &&
                            item.episode != null)
                          Text(
                            '看到第 ${item.episode} 集${item.episodeCount == null ? '' : ' / ${item.episodeCount} 集'}${_duration(item.progressMs).isEmpty ? '' : ' · ${_duration(item.progressMs)}'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                        if (item.status == WatchStatus.completed ||
                            item.status == WatchStatus.dropped ||
                            item.status == WatchStatus.paused)
                          Text(
                            seriesDateRange(
                              item.firstWatchDate,
                              item.firstWatchPrecision,
                              item.status == WatchStatus.completed
                                  ? item.finishDate
                                  : item.status == WatchStatus.dropped
                                  ? item.dropDate
                                  : null,
                              item.status == WatchStatus.completed
                                  ? item.finishPrecision
                                  : item.dropPrecision,
                            ),
                            style: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                        if (item.rating != null)
                          Text(
                            '我的评分  ${item.rating!.toStringAsFixed(1)} / 10',
                            style: TextStyle(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (rewatchCount > 0)
          Positioned(
            top: -2,
            left: 22,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              color:
                  Theme.of(context).cardTheme.color ??
                  Theme.of(context).cardColor,
              child: Text(
                '${rewatchCount + 1}',
                style: TextStyle(
                  color: borderColor,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _settingChoice(
    String label,
    String value,
    Map<String, String> choices,
    ValueChanged<String> onChanged,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        SizedBox(width: 112, child: Text(label)),
        Expanded(
          child: DropdownButton<String>(
            value: choices.containsKey(value) ? value : choices.keys.first,
            isExpanded: true,
            items: [
              for (final choice in choices.entries)
                DropdownMenuItem(value: choice.key, child: Text(choice.value)),
            ],
            onChanged: (next) {
              if (next != null) onChanged(next);
            },
          ),
        ),
      ],
    ),
  );

  Future<void> _chooseThemeMode() async {
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('深色模式'),
        children: [
          for (final option in const [
            ('system', '跟随系统'),
            ('light', '关闭'),
            ('dark', '开启'),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, option.$1),
              child: Text(option.$2),
            ),
        ],
      ),
    );
    if (selected != null) {
      await widget.store.setString('appearance.themeMode', selected);
    }
  }

  Future<void> _chooseAccent() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('配色方案'),
        content: SizedBox(
          width: 550,
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final choice in _accentColors.where(
                (e) => e.id != 'green' && e.id != 'purple',
              ))
                InkWell(
                  onTap: () async {
                    await widget.store.setString(
                      'appearance.accent',
                      choice.id,
                    );
                    if (dialogContext.mounted) Navigator.pop(dialogContext);
                  },
                  child: SizedBox(
                    width: 82,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircleAvatar(
                          radius: 25,
                          backgroundColor: choice.color,
                          child:
                              widget.store.getString('appearance.accent') ==
                                  choice.id
                              ? const Icon(Icons.check, color: Colors.white)
                              : null,
                        ),
                        const SizedBox(height: 5),
                        Text(
                          choice.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _settings() => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
        children: [
          Text(
            '外观与个性化',
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.dark_mode_outlined),
                  title: const Text('深色模式'),
                  trailing: Text(switch (widget.store.getString(
                    'appearance.themeMode',
                  )) {
                    'light' => '关闭',
                    'dark' => '开启',
                    _ => '跟随系统',
                  }),
                  onTap: _chooseThemeMode,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.palette_outlined),
                  title: const Text('配色方案'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _chooseAccent,
                ),
                if (!Platform.isIOS) ...[
                  const Divider(height: 1),
                  SwitchListTile(
                    secondary: const Icon(Icons.auto_awesome_outlined),
                    title: const Text('动态配色'),
                    value:
                        widget.store.getString('appearance.dynamicColor') ==
                        'true',
                    onChanged: (value) => unawaited(
                      widget.store.setString(
                        'appearance.dynamicColor',
                        '$value',
                      ),
                    ),
                  ),
                ],
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.font_download_outlined),
                  title: const Text('使用系统字体'),
                  value:
                      widget.store.getString('appearance.systemFont') == 'true',
                  onChanged: (value) => unawaited(
                    widget.store.setString('appearance.systemFont', '$value'),
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.contrast_outlined),
                  title: const Text('OLED 优化'),
                  subtitle: const Text('深色模式下使用纯黑背景'),
                  value: widget.store.getString('appearance.oled') == 'true',
                  onChanged: (value) => unawaited(
                    widget.store.setString('appearance.oled', '$value'),
                  ),
                ),
                if (Platform.isMacOS) ...[
                  const Divider(height: 1),
                  const ListTile(
                    leading: Icon(Icons.web_asset_outlined),
                    title: Text('使用系统标题栏'),
                    trailing: Text('已启用'),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '打开应用时',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  _settingChoice(
                    '默认页面',
                    widget.store.getString('appearance.defaultPage').isEmpty
                        ? 'records'
                        : widget.store.getString('appearance.defaultPage'),
                    const {'records': '记录', 'statistics': '统计', 'last': '上次停留'},
                    (value) =>
                        widget.store.setString('appearance.defaultPage', value),
                  ),
                  _settingChoice(
                    '默认记录',
                    widget.store.getString('library.defaultView').isEmpty
                        ? 'all'
                        : widget.store.getString('library.defaultView'),
                    {
                      'all': '全部',
                      'series': '系列',
                      for (final status in WatchStatus.values)
                        'status:${status.name}': _statusName(status),
                    },
                    (value) {
                      setState(() {
                        seriesOnly = value == 'series';
                        openSeriesId = null;
                        filter = null;
                        for (final status in WatchStatus.values) {
                          if (value == 'status:${status.name}') filter = status;
                        }
                      });
                      unawaited(
                        widget.store.setString('library.defaultView', value),
                      );
                    },
                  ),
                  _settingChoice(
                    '默认排序',
                    widget.store.getString('library.defaultSort').isEmpty
                        ? sort.name
                        : widget.store.getString('library.defaultSort'),
                    {
                      for (final value in LibrarySort.values)
                        value.name: _sortName(value),
                    },
                    (value) {
                      setState(() => sort = LibrarySort.values.byName(value));
                      unawaited(
                        widget.store.setString('library.defaultSort', value),
                      );
                    },
                  ),
                  _settingChoice(
                    '默认顺序',
                    widget.store.getString('library.defaultDescending') ==
                            'false'
                        ? 'false'
                        : 'true',
                    const {'true': '从新到旧 / 降序', 'false': '从旧到新 / 升序'},
                    (value) {
                      setState(() => sortDescending = value == 'true');
                      unawaited(
                        widget.store.setString(
                          'library.defaultDescending',
                          value,
                        ),
                      );
                    },
                  ),
                  const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.restart_alt),
                    title: const Text('恢复默认顺序'),
                    subtitle: const Text('清除手动拖动的位置，按原排序规则显示'),
                    enabled: widget.store.manualOrders.values.any(
                      (order) =>
                          order.itemKeys.isNotEmpty ||
                          order.entryIds.isNotEmpty,
                    ),
                    onTap: () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (dialogContext) => AlertDialog(
                          title: const Text('恢复默认顺序？'),
                          content: const Text('所有时间排序中的手动调整将清除，作品日期和记录会保留。'),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, false),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              onPressed: () =>
                                  Navigator.pop(dialogContext, true),
                              child: const Text('恢复'),
                            ),
                          ],
                        ),
                      );
                      if (confirmed != true) return;
                      await widget.store.clearManualOrders();
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已恢复默认顺序')),
                        );
                      }
                      unawaited(_backgroundSync());
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            '应用更新',
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          _updatePanel(),
          const SizedBox(height: 24),
          Text(
            '数据与同步',
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Bangumi 作品资料',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('打开 MRecorder 时自动检查'),
                    subtitle: const Text('只刷新已关联的作品；三天内的资料使用缓存'),
                    value:
                        widget.store.getString('bangumi.autoRefresh') !=
                        'false',
                    onChanged: (value) => widget.store.setString(
                      'bangumi.autoRefresh',
                      value.toString(),
                    ),
                  ),
                  if (bangumiRefreshStatus.isNotEmpty)
                    Text(bangumiRefreshStatus),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: refreshingBangumi
                        ? null
                        : () => _refreshBangumiMetadata(force: true),
                    icon: const Icon(Icons.refresh),
                    label: Text(
                      refreshingBangumi ? '正在刷新…' : '立即刷新 Bangumi 资料',
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Bangumi 个人收藏',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '同步想看、在看、看过、搁置、弃坑、整数评分、简评和已看集数。新建 Bangumi 收藏默认为私密；收藏星标、私人笔记、观看日期与播放位置只保存在 MRecorder。',
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: bangumiTokenController,
                    obscureText: true,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'Bangumi 访问令牌',
                      helperText: '也用于搜索和刷新账号可访问的受限作品',
                    ),
                    onChanged: (value) => _saveSecret(
                      'bangumi',
                      () => widget.passwords.writeBangumiToken(value.trim()),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => launchUrl(
                      Uri.parse('https://next.bgm.tv/demo/access-token'),
                      mode: LaunchMode.externalApplication,
                    ),
                    child: const Text('创建 Bangumi 个人令牌'),
                  ),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('自动同步个人收藏'),
                    subtitle: const Text('首次请手动同步并选择合并方式'),
                    value:
                        widget.store.getString('bangumi.personalAuto') ==
                        'true',
                    onChanged: (value) => widget.store.setString(
                      'bangumi.personalAuto',
                      value.toString(),
                    ),
                  ),
                  if (bangumiPersonalStatus.isNotEmpty)
                    Text(bangumiPersonalStatus),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed:
                        syncingBangumiPersonal || connectingBangumiPersonal
                        ? null
                        : _syncBangumiPersonal,
                    icon: const Icon(Icons.sync),
                    label: Text(
                      connectingBangumiPersonal
                          ? '正在连接…'
                          : syncingBangumiPersonal
                          ? '正在同步…'
                          : '立即同步个人收藏',
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '外部导入',
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  const Text('普通导入保留较新记录；需要以文件为准时选择“用文件替换全部”。'),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: importing ? null : _importMtFile,
                        icon: const Icon(Icons.file_open_outlined),
                        label: const Text('导入记录文件'),
                      ),
                      OutlinedButton.icon(
                        onPressed: importing
                            ? null
                            : () => _importMtFile(restoreDeleted: true),
                        icon: const Icon(Icons.restore_outlined),
                        label: const Text('从备份恢复'),
                      ),
                      OutlinedButton.icon(
                        onPressed: importing || busy || _autoSyncRunning
                            ? null
                            : () => _importMtFile(replaceAll: true),
                        icon: const Icon(Icons.file_copy_outlined),
                        label: const Text('用文件替换全部'),
                      ),
                      OutlinedButton.icon(
                        onPressed: importing ? null : _importKazumiFiles,
                        icon: const Icon(Icons.history_outlined),
                        label: const Text('导入 Kazumi 文件'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => unawaited(_exportRecords()),
                        icon: const Icon(Icons.ios_share_outlined),
                        label: const Text('导出记录'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: ListTile(
              leading: const Icon(Icons.cleaning_services_outlined),
              title: const Text('清除内容缓存'),
              subtitle: const Text('删除本机封面、Bangumi 内容和搜索历史；追番记录不会删除'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _clearContentCache,
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: ListTile(
              leading: Icon(
                Icons.delete_forever_outlined,
                color: Theme.of(context).colorScheme.error,
              ),
              title: Text(
                '删除全部记录',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              subtitle: const Text('删除所有现存记录；需要两次确认'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _deleteAllRecords,
            ),
          ),
          const SizedBox(height: 16),
          _davPanel(
            'MRecorder 多端同步',
            'mt',
            mtPassword,
            (v) => _updatePassword('mt', v),
            () => _run(
              () async => const MtSyncService().sync(
                widget.store,
                await _credentialsFor('mt'),
                onProgress: (phase, done, total) {
                  if (mounted) {
                    setState(
                      () => _syncStatus['mt'] = total > 0
                          ? '$phase $done/$total'
                          : phase,
                    );
                  }
                },
              ),
              syncKey: 'mt',
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    ),
  );

  Widget _updatePanel() {
    final release = availableUpdate;
    final asset = release?.assetForPlatform(Platform.operatingSystem);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '当前版本 v${widget.currentVersion}',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('启动时检查更新'),
              value: widget.store.getString('updates.autoCheck') != 'false',
              onChanged: (value) =>
                  widget.store.setString('updates.autoCheck', value.toString()),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: checkingUpdate || downloadingUpdate
                      ? null
                      : () => _checkUpdate(),
                  icon: const Icon(Icons.system_update_outlined),
                  label: Text(checkingUpdate ? '正在检查…' : '检查更新'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _openReleasePage(),
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('打开 GitHub Releases'),
                ),
                if (release != null && asset != null)
                  OutlinedButton.icon(
                    onPressed: downloadingUpdate
                        ? null
                        : () => _downloadAndOpen(release, asset),
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('下载并打开安装包'),
                  ),
              ],
            ),
            if (release != null) ...[
              const SizedBox(height: 12),
              Text('可更新至 v${release.version}'),
            ],
            if (downloadingUpdate) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: updateTotal > 0
                    ? (updateReceived / updateTotal).clamp(0.0, 1.0)
                    : null,
              ),
              const SizedBox(height: 4),
              Text('正在下载：${(updateReceived / 1048576).toStringAsFixed(1)} MB'),
            ],
          ],
        ),
      ),
    );
  }

  Widget _davPanel(
    String title,
    String prefix,
    String password,
    ValueChanged<String> onPassword,
    VoidCallback onAction,
  ) {
    return Card(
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
            const SizedBox(height: 12),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('自动同步 MRecorder'),
              subtitle: const Text('关闭后仍可使用下方按钮手动操作'),
              value: widget.store.getString('$prefix.autoSync') != 'false',
              onChanged: (value) =>
                  widget.store.setString('$prefix.autoSync', value.toString()),
            ),
            const SizedBox(height: 8),
            TextFormField(
              initialValue: widget.store.getString('$prefix.url'),
              decoration: const InputDecoration(
                labelText: 'WebDAV 地址',
                hintText: 'https://example.com/dav/',
              ),
              onChanged: (v) => widget.store.setString('$prefix.url', v.trim()),
            ),
            const SizedBox(height: 10),
            TextFormField(
              initialValue: widget.store.getString('$prefix.user'),
              decoration: const InputDecoration(labelText: '用户名'),
              onChanged: (v) =>
                  widget.store.setString('$prefix.user', v.trim()),
            ),
            const SizedBox(height: 10),
            TextFormField(
              initialValue: password,
              obscureText: true,
              onChanged: onPassword,
              decoration: const InputDecoration(
                labelText: '密码或应用专用密码（保存在本机）',
                helperText: '已保存的密码会在需要同步时读取',
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: busy ? null : onAction,
                icon: const Icon(Icons.sync),
                label: const Text('立即同步'),
              ),
            ),
            if (_syncStatus[prefix] case final status?) ...[
              const SizedBox(height: 8),
              Text(
                status,
                style: TextStyle(
                  color: status.startsWith('失败')
                      ? Theme.of(context).colorScheme.error
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class SeriesEditResult {
  const SeriesEditResult(this.name, this.ids);
  final String name;
  final Set<String> ids;
}

class ManualDropTarget extends StatefulWidget {
  const ManualDropTarget({
    super.key,
    required this.itemKey,
    required this.onDrop,
    required this.child,
  });

  final String itemKey;
  final void Function(String source, bool after) onDrop;
  final Widget child;

  @override
  State<ManualDropTarget> createState() => _ManualDropTargetState();
}

class _ManualDropTargetState extends State<ManualDropTarget> {
  bool after = false;

  void _updateSide(Offset globalPosition) {
    final box = context.findRenderObject();
    if (box is! RenderBox) return;
    final next = box.globalToLocal(globalPosition).dy >= box.size.height / 2;
    if (next != after) setState(() => after = next);
  }

  @override
  Widget build(BuildContext context) => DragTarget<String>(
    onWillAcceptWithDetails: (details) => details.data != widget.itemKey,
    onMove: (details) => _updateSide(details.offset),
    onAcceptWithDetails: (details) {
      _updateSide(details.offset);
      widget.onDrop(details.data, after);
    },
    builder: (context, candidates, rejected) => Stack(
      children: [
        widget.child,
        if (candidates.isNotEmpty)
          Positioned(
            left: 4,
            right: 4,
            top: after ? null : 0,
            bottom: after ? 0 : null,
            child: Container(
              height: 3,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
      ],
    ),
  );
}

typedef SeriesSelection = ({String id, String name});

Future<bool> confirmSeriesMove(
  BuildContext context,
  int count,
  String targetName,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('移动作品到其他系列？'),
        content: Text('将 $count 部作品移入「$targetName」？原系列的其他作品会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('移动'),
          ),
        ],
      ),
    ) ??
    false;

Future<SeriesSelection?> showSeriesPicker(
  BuildContext context,
  Map<String, String> series, {
  String currentId = '',
  String suggestedName = '',
}) async {
  final choice = await showDialog<String>(
    context: context,
    builder: (dialogContext) {
      String search = '';
      return StatefulBuilder(
        builder: (context, update) {
          final visible =
              series.entries
                  .where(
                    (entry) => entry.value.toLowerCase().contains(
                      search.trim().toLowerCase(),
                    ),
                  )
                  .toList()
                ..sort((a, b) {
                  if (a.key == currentId) return -1;
                  if (b.key == currentId) return 1;
                  return a.value.compareTo(b.value);
                });
          return AlertDialog(
            title: const Text('所属系列'),
            content: SizedBox(
              width: 420,
              height: 340,
              child: Column(
                children: [
                  TextField(
                    key: const ValueKey('series-picker-search'),
                    autofocus: true,
                    onChanged: (value) => update(() => search = value),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: '搜索系列',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.create_new_folder_outlined),
                          title: const Text('新建系列'),
                          onTap: () => Navigator.pop(dialogContext, '__new__'),
                        ),
                        if (currentId.isNotEmpty)
                          ListTile(
                            leading: const Icon(Icons.folder_off_outlined),
                            title: const Text('移出系列'),
                            onTap: () =>
                                Navigator.pop(dialogContext, '__remove__'),
                          ),
                        for (final entry in visible)
                          ListTile(
                            leading: Icon(
                              entry.key == currentId
                                  ? Icons.check_circle_outline
                                  : Icons.folder_outlined,
                            ),
                            title: Text(entry.value),
                            onTap: () =>
                                Navigator.pop(dialogContext, entry.key),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('取消'),
              ),
            ],
          );
        },
      );
    },
  );
  if (choice == null || !context.mounted) return null;
  if (choice == '__remove__') return (id: '', name: '');
  if (choice != '__new__') {
    final name = series[choice];
    return name == null ? null : (id: choice, name: name);
  }
  var draftName = suggestedName;
  final name = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('新建系列'),
      content: TextFormField(
        key: const ValueKey('new-series-name'),
        initialValue: suggestedName,
        autofocus: true,
        maxLength: 60,
        decoration: const InputDecoration(labelText: '系列名称'),
        onChanged: (value) => draftName = value,
        onFieldSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, draftName.trim()),
          child: const Text('创建'),
        ),
      ],
    ),
  );
  if (name == null || name.trim().isEmpty) return null;
  return (id: newEntryId(), name: name.trim());
}

class SeriesEditorPage extends StatefulWidget {
  const SeriesEditorPage({
    super.key,
    required this.entries,
    this.initialName = '',
    this.editingSeriesId = '',
    this.selectedIds = const {},
  });
  final List<WatchEntry> entries;
  final String initialName;
  final String editingSeriesId;
  final Set<String> selectedIds;

  @override
  State<SeriesEditorPage> createState() => _SeriesEditorPageState();
}

class _SeriesEditorPageState extends State<SeriesEditorPage> {
  late final TextEditingController nameController = TextEditingController(
    text: widget.initialName,
  );
  late final Set<String> chosen = {...widget.selectedIds};
  late bool nameEdited = widget.initialName.isNotEmpty;
  WatchStatus? filter;
  String search = '';
  bool onlyUnassigned = false;

  String _suggestName() {
    final selected = [
      for (final id in chosen)
        for (final entry in widget.entries)
          if (entry.id == id) entry,
    ];
    if (selected.isEmpty) return '';
    final dated = selected
        .where((entry) => entry.firstWatchDate != null)
        .toList();
    if (dated.isNotEmpty) {
      dated.sort(
        (a, b) => _compareEntries(a, b, LibrarySort.firstWatch, false),
      );
      return dated.first.title;
    }
    final ordered = selected
        .where((entry) => entry.historyOrder != null)
        .toList();
    if (ordered.isNotEmpty) {
      ordered.sort((a, b) => a.historyOrder!.compareTo(b.historyOrder!));
      return ordered.first.title;
    }
    return selected.first.title;
  }

  void _toggleChosen(WatchEntry entry, bool selected) {
    setState(() {
      if (selected) {
        chosen.add(entry.id);
      } else {
        chosen.remove(entry.id);
      }
      if (!nameEdited) nameController.text = _suggestName();
    });
  }

  @override
  void dispose() {
    nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible =
        widget.entries
            .where(
              (entry) =>
                  (filter == null || entry.status == filter) &&
                  (!onlyUnassigned ||
                      entry.seriesId.isEmpty ||
                      chosen.contains(entry.id)) &&
                  (search.isEmpty ||
                      '${entry.title} ${entry.originalTitle}'
                          .toLowerCase()
                          .contains(search.toLowerCase())),
            )
            .toList()
          ..sort((a, b) {
            int rank(WatchEntry entry) => chosen.contains(entry.id)
                ? 0
                : entry.seriesId.isEmpty ||
                      entry.seriesId == widget.editingSeriesId
                ? 1
                : 2;
            final group = rank(a).compareTo(rank(b));
            return group != 0
                ? group
                : _compareEntries(a, b, LibrarySort.firstWatch, false);
          });
    return Scaffold(
      appBar: AppBar(title: Text(widget.initialName.isEmpty ? '添加系列' : '编辑系列')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: TextField(
                  controller: nameController,
                  onChanged: (_) => nameEdited = true,
                  maxLength: 60,
                  decoration: const InputDecoration(labelText: '系列名称'),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  onChanged: (value) => setState(() => search = value),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: '搜索作品',
                  ),
                ),
              ),
              SizedBox(
                height: 54,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: const Text('全部'),
                        selected: filter == null,
                        onSelected: (_) => setState(() => filter = null),
                      ),
                    ),
                    for (final status in WatchStatus.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(_statusName(status)),
                          selected: filter == status,
                          onSelected: (_) => setState(() => filter = status),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilterChip(
                        label: const Text('只看未加入'),
                        selected: onlyUnassigned,
                        onSelected: (value) =>
                            setState(() => onlyUnassigned = value),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final entry = visible[index];
                    final inOtherSeries =
                        entry.seriesId.isNotEmpty &&
                        entry.seriesId != widget.editingSeriesId;
                    return Opacity(
                      opacity: inOtherSeries ? 0.72 : 1,
                      child: CheckboxListTile(
                        value: chosen.contains(entry.id),
                        onChanged: (value) =>
                            _toggleChosen(entry, value == true),
                        secondary: Poster(
                          url: entry.coverUrl,
                          width: 40,
                          height: 56,
                        ),
                        title: Text(entry.title),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${_statusName(entry.status)} · ${_date(entry.firstWatchDate, entry.firstWatchPrecision)}',
                            ),
                            if (inOtherSeries)
                              Text(
                                entry.seriesName,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () async {
                        final name = nameController.text.trim();
                        if (name.isEmpty || chosen.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('请填写系列名称并选择至少一部作品')),
                          );
                          return;
                        }
                        final moving = widget.entries
                            .where(
                              (entry) =>
                                  chosen.contains(entry.id) &&
                                  entry.seriesId.isNotEmpty &&
                                  entry.seriesId != widget.editingSeriesId,
                            )
                            .length;
                        if (moving > 0 &&
                            !await confirmSeriesMove(context, moving, name)) {
                          return;
                        }
                        if (!context.mounted) return;
                        Navigator.pop(
                          context,
                          SeriesEditResult(name, {...chosen}),
                        );
                      },
                      child: Text('保存系列 · ${chosen.length} 部作品'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class Poster extends StatelessWidget {
  const Poster({
    super.key,
    required this.url,
    required this.width,
    required this.height,
  });
  final String url;
  final double width, height;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(9),
    child: SizedBox(
      width: width,
      height: height,
      child: url.isEmpty
          ? ColoredBox(
              color: const Color(0xFFE7EBF5),
              child: Icon(
                Icons.movie_outlined,
                size: 32,
                color: Colors.blueGrey.shade300,
              ),
            )
          : FutureBuilder<File?>(
              future: ContentCache.instance.cover(url),
              builder: (context, snapshot) => snapshot.data == null
                  ? const ColoredBox(
                      color: Color(0xFFE7EBF5),
                      child: Icon(Icons.movie_outlined),
                    )
                  : Image.file(
                      snapshot.data!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const ColoredBox(
                        color: Color(0xFFE7EBF5),
                        child: Icon(Icons.movie_outlined),
                      ),
                    ),
            ),
    ),
  );
}

class BangumiSearchPage extends StatefulWidget {
  const BangumiSearchPage({super.key, this.token = ''});
  final String token;
  @override
  State<BangumiSearchPage> createState() => _BangumiSearchPageState();
}

class _BangumiSearchPageState extends State<BangumiSearchPage> {
  final queryController = TextEditingController();
  List<String> recentSearches = [];
  List<BangumiSubject> results = [];
  bool loading = false;
  String? error;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadHistory());
  }

  Future<void> _loadHistory() async {
    try {
      final history = await ContentCache.instance.searchHistory('bangumi');
      if (mounted) setState(() => recentSearches = history);
    } catch (_) {
      // Bangumi search remains available when local cache cannot be read.
    }
  }

  Future<void> _remember(String term) async {
    try {
      final history = await ContentCache.instance.addSearchHistory(
        'bangumi',
        term,
      );
      if (mounted) setState(() => recentSearches = history);
    } catch (_) {
      // Search requests do not depend on saving their history.
    }
  }

  @override
  void dispose() {
    queryController.dispose();
    super.dispose();
  }

  Future<void> search(String query) async {
    final current = ++generation;
    final term = query.trim();
    if (term.isEmpty) {
      setState(() {
        results = [];
        error = null;
      });
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    unawaited(_remember(term));
    try {
      final found = await BangumiClient(token: widget.token).search(term);
      if (mounted && current == generation) setState(() => results = found);
    } catch (e) {
      if (mounted && current == generation) setState(() => error = '$e');
    } finally {
      if (mounted && current == generation) setState(() => loading = false);
    }
  }

  Future<void> select(BangumiSubject subject) async {
    setState(() => loading = true);
    try {
      final detail = await BangumiClient(token: widget.token)
          .detail(subject.id);
      if (mounted) Navigator.pop(context, detail);
    } catch (_) {
      if (mounted) Navigator.pop(context, subject);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('搜索 Bangumi')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                autofocus: true,
                controller: queryController,
                textInputAction: TextInputAction.search,
                onSubmitted: search,
                onChanged: (value) => setState(() {
                  if (value.isEmpty) results = [];
                }),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: '输入动画、电影或剧集名称',
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.arrow_forward),
                    onPressed: () => search(queryController.text),
                  ),
                ),
              ),
            ),
            if (loading) const LinearProgressIndicator(),
            if (error != null)
              Padding(padding: const EdgeInsets.all(16), child: Text(error!)),
            if (queryController.text.isEmpty && recentSearches.isNotEmpty)
              Expanded(
                child: ListView(
                  children: [
                    ListTile(
                      title: const Text('最近搜索'),
                      trailing: TextButton(
                        onPressed: () async {
                          await ContentCache.instance.clearSearchHistory(
                            'bangumi',
                          );
                          if (mounted) setState(() => recentSearches = []);
                        },
                        child: const Text('清空'),
                      ),
                    ),
                    for (final term in recentSearches)
                      ListTile(
                        leading: const Icon(Icons.history),
                        title: Text(term),
                        trailing: IconButton(
                          tooltip: '删除搜索记录',
                          icon: const Icon(Icons.close),
                          onPressed: () async {
                            final next = await ContentCache.instance
                                .removeSearchHistory('bangumi', term);
                            if (mounted) setState(() => recentSearches = next);
                          },
                        ),
                        onTap: () {
                          queryController.text = term;
                          search(term);
                        },
                      ),
                  ],
                ),
              )
            else
              Expanded(
                child: ListView.builder(
                  itemCount: results.length,
                  itemBuilder: (_, i) {
                    final subject = results[i];
                    return ListTile(
                      leading: Poster(
                        url: subject.coverUrl,
                        width: 46,
                        height: 64,
                      ),
                      title: Text(subject.title),
                      subtitle: Text(
                        subject.originalTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => select(subject),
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

class EntryEditor extends StatefulWidget {
  const EntryEditor({
    super.key,
    this.entry,
    this.bangumiToken = '',
    this.seriesOptions = const {},
  });
  final WatchEntry? entry;
  final String bangumiToken;
  final Map<String, String> seriesOptions;
  @override
  State<EntryEditor> createState() => _EntryEditorState();
}

class _EntryEditorState extends State<EntryEditor> {
  final formKey = GlobalKey<FormState>();
  late final TextEditingController title;
  late final TextEditingController notes;
  late final TextEditingController bangumiComment;
  late final TextEditingController episode;
  late final TextEditingController episodeCount;
  late final TextEditingController cover;
  late final TextEditingController summary;
  late WatchKind kind;
  late WatchStatus status;
  late String seriesId;
  late String seriesName;
  late bool favorite;
  late bool episodeCountManual;
  bool refreshingEpisodeCount = false;
  double? rating;
  DateTime? first, finish, drop;
  late DatePrecision firstPrecision, finishPrecision, dropPrecision;
  late List<RewatchSession> rewatches;

  @override
  void initState() {
    super.initState();
    final e = widget.entry;
    title = TextEditingController(text: e?.title ?? '');
    notes = TextEditingController(text: e?.notes ?? '');
    bangumiComment = TextEditingController(text: e?.bangumiComment ?? '');
    episode = TextEditingController(text: e?.episode?.toString() ?? '');
    episodeCount = TextEditingController(
      text: e?.episodeCount?.toString() ?? '',
    );
    cover = TextEditingController(text: e?.coverUrl ?? '');
    summary = TextEditingController(text: e?.summary ?? '');
    kind = e?.kind ?? WatchKind.anime;
    status = e?.status ?? WatchStatus.planned;
    seriesId = e?.seriesId ?? '';
    seriesName = e?.seriesName ?? '';
    favorite = e?.favorite ?? false;
    episodeCountManual = e?.episodeCountManual ?? false;
    rating = e?.rating;
    first = e?.firstWatchDate;
    firstPrecision = e?.firstWatchPrecision ?? DatePrecision.day;
    finish = e?.finishDate;
    finishPrecision = e?.finishPrecision ?? DatePrecision.day;
    drop = e?.dropDate;
    dropPrecision = e?.dropPrecision ?? DatePrecision.day;
    rewatches = [...?e?.effectiveRewatchSessions];
    final initialTotal = int.tryParse(episodeCount.text);
    if (status == WatchStatus.completed &&
        initialTotal != null &&
        initialTotal > 0) {
      episode.text = '$initialTotal';
    }
    if (e?.bangumiId != null && !episodeCountManual) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_refreshEpisodeCount());
      });
    }
  }

  Future<void> _refreshEpisodeCount({bool force = false}) async {
    final id = widget.entry?.bangumiId;
    if (id == null || refreshingEpisodeCount) return;
    setState(() => refreshingEpisodeCount = true);
    try {
      final subject = await BangumiClient(token: widget.bangumiToken)
          .detail(id, refresh: force);
      if (mounted && subject.episodeCount > 0 && !episodeCountManual) {
        setState(() {
          episodeCount.text = subject.episodeCount.toString();
          if (status == WatchStatus.completed) {
            episode.text = subject.episodeCount.toString();
          }
          if (subject.summary.isNotEmpty) summary.text = subject.summary;
          if (subject.coverUrl.isNotEmpty) cover.text = subject.coverUrl;
        });
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Bangumi 集数更新失败：$error')));
      }
    } finally {
      if (mounted) setState(() => refreshingEpisodeCount = false);
    }
  }

  @override
  void dispose() {
    for (final c in [
      title,
      notes,
      bangumiComment,
      episode,
      episodeCount,
      cover,
      summary,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<({DateTime date, DatePrecision precision})?> pick(
    DateTime? existing,
    DatePrecision precision,
  ) => showDialog<({DateTime date, DatePrecision precision})>(
    context: context,
    builder: (_) =>
        PartialDatePicker(initialDate: existing, initialPrecision: precision),
  );

  Widget dateField(
    String label,
    DateTime? value,
    DatePrecision precision,
    void Function(DateTime?, DatePrecision) change,
  ) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    subtitle: Text(_date(value, precision)),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (value != null)
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: '清除',
            onPressed: () => setState(() => change(null, precision)),
          ),
        const Icon(Icons.calendar_month_outlined),
      ],
    ),
    onTap: () async {
      final next = await pick(value, precision);
      if (next != null) setState(() => change(next.date, next.precision));
    },
  );

  Future<void> save() async {
    if (!formKey.currentState!.validate()) return;
    final old = widget.entry;
    final count = int.tryParse(episodeCount.text);
    final watched = int.tryParse(episode.text);
    final savedEpisode = status == WatchStatus.completed && count != null
        ? count
        : watched;
    if (count != null && savedEpisode != null && savedEpisode > count) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('看到第几集不能超过总集数 $count')));
      return;
    }
    final sessions = rewatches
        .where(
          (session) => session.startDate != null || session.endDate != null,
        )
        .toList();
    if (sessions.length > 99) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('最多记录 100 刷')));
      return;
    }
    for (var i = 0; i < sessions.length; i++) {
      final session = sessions[i];
      if (session.startDate == null ||
          (session.endDate != null &&
              session.endDate!.isBefore(session.startDate!))) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('请检查第 ${i + 2} 刷的开始和结束日期')));
        return;
      }
    }
    final oldSeriesId = old?.seriesId ?? '';
    if (oldSeriesId.isNotEmpty &&
        seriesId.isNotEmpty &&
        oldSeriesId != seriesId &&
        !await confirmSeriesMove(context, 1, seriesName)) {
      return;
    }
    if (!mounted) return;
    final now = DateTime.now().toUtc();
    Navigator.pop(
      context,
      WatchEntry(
        id: old?.id ?? newEntryId(),
        bangumiId: old?.bangumiId,
        title: title.text.trim(),
        originalTitle: old?.originalTitle ?? '',
        summary: summary.text.trim(),
        coverUrl: cover.text.trim(),
        kind: kind,
        status: status,
        firstWatchDate: first,
        firstWatchPrecision: firstPrecision,
        finishDate: finish,
        finishPrecision: finishPrecision,
        dropDate: drop,
        dropPrecision: dropPrecision,
        rewatchDates: old?.rewatchDates ?? const [],
        rewatchDatePrecisions: old?.rewatchDatePrecisions ?? const [],
        rewatchSessions: sessions,
        historyOrder: old?.historyOrder,
        rating: rating,
        favorite: favorite,
        notes: notes.text.trim(),
        bangumiComment: bangumiComment.text.trim(),
        episode: savedEpisode,
        episodeCount: count,
        episodeCountManual: old?.bangumiId == null || episodeCountManual,
        progressMs: old?.progressMs,
        lastWatchAt:
            status == WatchStatus.watching &&
                (old?.status != WatchStatus.watching ||
                    old?.episode != savedEpisode)
            ? now
            : old?.lastWatchAt,
        kazumiSource: old?.kazumiSource ?? '',
        seriesId: seriesId,
        seriesName: seriesName,
        updatedAt: now,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bangumiLinked = widget.entry?.bangumiId != null;
    final watched = status != WatchStatus.planned;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.entry == null ? '添加记录' : '编辑记录'),
        actions: [
          if (widget.entry != null)
            IconButton(
              tooltip: '删除',
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                final yes = await showDialog<bool>(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: const Text('删除这条记录？'),
                    content: const Text('删除会同步到其他 MRecorder 设备。'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('取消'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('删除'),
                      ),
                    ],
                  ),
                );
                if (yes == true && context.mounted) {
                  Navigator.pop(context, widget.entry!.copyWith(deleted: true));
                }
              },
            ),
          TextButton(onPressed: save, child: const Text('保存')),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: Form(
            key: formKey,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 80),
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Poster(url: cover.text, width: 96, height: 132),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextFormField(
                            controller: title,
                            decoration: const InputDecoration(
                              labelText: '作品名称 *',
                            ),
                            validator: (v) =>
                                v == null || v.trim().isEmpty ? '请输入名称' : null,
                          ),
                          const SizedBox(height: 12),
                          if (bangumiLinked) ...[
                            Text(
                              '简介',
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                            const SizedBox(height: 4),
                            SelectableText(
                              summary.text.isEmpty ? '暂无简介' : summary.text,
                            ),
                          ] else
                            TextFormField(
                              controller: summary,
                              maxLines: 4,
                              decoration: const InputDecoration(
                                labelText: '简介',
                                alignLabelWithHint: true,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (!bangumiLinked) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: cover,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(labelText: '封面图片链接'),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<WatchKind>(
                        initialValue: kind,
                        decoration: const InputDecoration(labelText: '类型'),
                        items: WatchKind.values
                            .map(
                              (k) => DropdownMenuItem(
                                value: k,
                                child: Text(_kindName(k)),
                              ),
                            )
                            .toList(),
                        onChanged: (v) => setState(() => kind = v!),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<WatchStatus>(
                        initialValue: status,
                        decoration: const InputDecoration(labelText: '状态'),
                        items: WatchStatus.values
                            .map(
                              (s) => DropdownMenuItem(
                                value: s,
                                child: Text(_statusName(s)),
                              ),
                            )
                            .toList(),
                        onChanged: (v) => setState(() {
                          status = v!;
                          final total = int.tryParse(episodeCount.text);
                          if (status == WatchStatus.completed &&
                              total != null &&
                              total > 0) {
                            episode.text = '$total';
                          }
                        }),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: favorite,
                  title: const Text('收藏'),
                  onChanged: (v) => setState(() => favorite = v),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.folder_outlined),
                  title: const Text('所属系列'),
                  subtitle: Text(seriesName.isEmpty ? '未加入系列' : seriesName),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final selected = await showSeriesPicker(
                      context,
                      {
                        ...widget.seriesOptions,
                        if (seriesId.isNotEmpty) seriesId: seriesName,
                      },
                      currentId: seriesId,
                      suggestedName: title.text.trim(),
                    );
                    if (selected != null && mounted) {
                      setState(() {
                        seriesId = selected.id;
                        seriesName = selected.name;
                      });
                    }
                  },
                ),
                if (watched) ...[
                  const Divider(),
                  dateField('首看日期', first, firstPrecision, (v, p) {
                    first = v;
                    firstPrecision = p;
                  }),
                  if (status == WatchStatus.completed)
                    dateField('看完日期', finish, finishPrecision, (v, p) {
                      finish = v;
                      finishPrecision = p;
                    }),
                  if (status == WatchStatus.dropped)
                    dateField('弃坑日期', drop, dropPrecision, (v, p) {
                      drop = v;
                      dropPrecision = p;
                    }),
                ],
                if (status == WatchStatus.completed) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Expanded(
                        child: Text('多刷日期', style: TextStyle(fontSize: 16)),
                      ),
                      TextButton.icon(
                        onPressed: rewatches.length >= 99
                            ? null
                            : () => setState(
                                () => rewatches.add(const RewatchSession()),
                              ),
                        icon: const Icon(Icons.add),
                        label: const Text('添加'),
                      ),
                    ],
                  ),
                  for (var i = 0; i < rewatches.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(child: Text('${i + 2}刷')),
                                  IconButton(
                                    tooltip: '删除这次多刷',
                                    icon: const Icon(Icons.close),
                                    onPressed: () =>
                                        setState(() => rewatches.removeAt(i)),
                                  ),
                                ],
                              ),
                              dateField(
                                '开始日期',
                                rewatches[i].startDate,
                                rewatches[i].startPrecision,
                                (date, precision) {
                                  rewatches[i] = rewatches[i].copyWith(
                                    startDate: date,
                                    startPrecision: precision,
                                    clearStart: date == null,
                                  );
                                },
                              ),
                              dateField(
                                '结束日期',
                                rewatches[i].endDate,
                                rewatches[i].endPrecision,
                                (date, precision) {
                                  rewatches[i] = rewatches[i].copyWith(
                                    endDate: date,
                                    endPrecision: precision,
                                    clearEnd: date == null,
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
                const Divider(),
                Row(
                  children: [
                    if (watched) ...[
                      Expanded(
                        child: TextFormField(
                          controller: episode,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          decoration: const InputDecoration(labelText: '看到第几集'),
                          onChanged: (value) {
                            final maximum = int.tryParse(episodeCount.text);
                            final current = int.tryParse(value);
                            if (maximum != null &&
                                current != null &&
                                current > maximum) {
                              final limited = '$maximum';
                              episode.value = TextEditingValue(
                                text: limited,
                                selection: TextSelection.collapsed(
                                  offset: limited.length,
                                ),
                              );
                            }
                          },
                          validator: (value) {
                            final current = int.tryParse(value ?? '');
                            final maximum = int.tryParse(episodeCount.text);
                            return current != null &&
                                    maximum != null &&
                                    current > maximum
                                ? '最多 $maximum 集'
                                : null;
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: bangumiLinked && !episodeCountManual
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('总集数'),
                                Text(
                                  episodeCount.text.isEmpty
                                      ? '等待 Bangumi 数据'
                                      : '${episodeCount.text} 集',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                              ],
                            )
                          : TextFormField(
                              controller: episodeCount,
                              onChanged: (value) {
                                final total = int.tryParse(value);
                                if (status == WatchStatus.completed &&
                                    total != null) {
                                  episode.text = '$total';
                                }
                                setState(() => episodeCountManual = true);
                              },
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: const InputDecoration(
                                labelText: '总集数',
                              ),
                            ),
                    ),
                  ],
                ),
                if (bangumiLinked)
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('从 Bangumi 同步总集数'),
                    subtitle: Text(
                      episodeCountManual
                          ? '已使用自定义集数'
                          : refreshingEpisodeCount
                          ? '正在更新集数…'
                          : '可随时改为自定义',
                    ),
                    value: !episodeCountManual,
                    onChanged: (value) {
                      setState(() => episodeCountManual = !value);
                      if (value) unawaited(_refreshEpisodeCount(force: true));
                    },
                  ),
                if (bangumiLinked && !episodeCountManual)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: refreshingEpisodeCount
                          ? null
                          : () => _refreshEpisodeCount(force: true),
                      icon: const Icon(Icons.refresh),
                      label: const Text('刷新 Bangumi 集数'),
                    ),
                  ),
                if (watched && widget.entry?.progressMs != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Kazumi 播放位置：${_duration(widget.entry!.progressMs)}',
                      style: TextStyle(color: Colors.blueGrey.shade600),
                    ),
                  ),
                if (watched) ...[
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      const Text('我的评分'),
                      const Spacer(),
                      Text(
                        rating == null
                            ? '未评分'
                            : '${rating!.toStringAsFixed(1)} / 10',
                      ),
                    ],
                  ),
                  Slider(
                    value: rating ?? 0,
                    min: 0,
                    max: 10,
                    divisions: widget.entry?.bangumiId == null ? 20 : 10,
                    label: rating?.toStringAsFixed(1),
                    onChanged: (v) => setState(() => rating = v),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => setState(() => rating = null),
                      child: const Text('清除评分'),
                    ),
                  ),
                  TextFormField(
                    controller: notes,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: '私人笔记',
                      alignLabelWithHint: true,
                    ),
                  ),
                  if (bangumiLinked) ...[
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: bangumiComment,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        labelText: 'Bangumi 简评',
                        helperText: '同步后会显示在 Bangumi；请勿填写私人内容',
                        alignLabelWithHint: true,
                      ),
                    ),
                  ],
                ],
                const SizedBox(height: 18),
                FilledButton(onPressed: save, child: const Text('保存记录')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PartialDatePicker extends StatefulWidget {
  const PartialDatePicker({
    super.key,
    required this.initialDate,
    required this.initialPrecision,
  });

  final DateTime? initialDate;
  final DatePrecision initialPrecision;

  @override
  State<PartialDatePicker> createState() => _PartialDatePickerState();
}

class _PartialDatePickerState extends State<PartialDatePicker> {
  late final TextEditingController year;
  late DatePrecision precision;
  late int month;
  late int day;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialDate ?? DateTime.now();
    year = TextEditingController(text: initial.year.toString());
    precision = widget.initialPrecision;
    month = initial.month;
    day = initial.day;
  }

  @override
  void dispose() {
    year.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selectedYear = int.tryParse(year.text);
    final validYear =
        selectedYear != null && selectedYear >= 1900 && selectedYear <= 2100;
    final days = DateTime(validYear ? selectedYear : 2000, month + 1, 0).day;
    if (day > days) day = days;
    return AlertDialog(
      title: const Text('选择日期'),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              children: [
                for (final value in DatePrecision.values)
                  ChoiceChip(
                    label: Text(switch (value) {
                      DatePrecision.year => '只到年',
                      DatePrecision.month => '到月份',
                      DatePrecision.day => '完整日期',
                    }),
                    selected: precision == value,
                    onSelected: (_) => setState(() => precision = value),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: year,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(4),
              ],
              decoration: InputDecoration(
                labelText: '年份',
                errorText: year.text.isNotEmpty && !validYear
                    ? '请输入 1900–2100 年'
                    : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (precision != DatePrecision.year) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: month,
                      decoration: const InputDecoration(labelText: '月份'),
                      items: [
                        for (var value = 1; value <= 12; value++)
                          DropdownMenuItem(
                            value: value,
                            child: Text('$value 月'),
                          ),
                      ],
                      onChanged: (value) => setState(() => month = value!),
                    ),
                  ),
                  if (precision == DatePrecision.day) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        key: ValueKey('$selectedYear-$month-$days'),
                        initialValue: day,
                        decoration: const InputDecoration(labelText: '日期'),
                        items: [
                          for (var value = 1; value <= days; value++)
                            DropdownMenuItem(
                              value: value,
                              child: Text('$value 日'),
                            ),
                        ],
                        onChanged: (value) => setState(() => day = value!),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: validYear
              ? () => Navigator.pop(context, (
                  date: DateTime(
                    selectedYear,
                    precision == DatePrecision.year ? 1 : month,
                    precision == DatePrecision.day ? day : 1,
                  ),
                  precision: precision,
                ))
              : null,
          child: const Text('确定'),
        ),
      ],
    );
  }
}
