import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/bangumi.dart';
import '../../data/bangumi_error.dart';
import '../../data/bangumi_metadata_sync.dart';
import '../../data/bangumi_personal_sync.dart';
import '../../data/content_cache.dart';
import '../../data/dav_password_store.dart';
import '../../data/external_import.dart';
import '../../data/journal_store.dart';
import '../../data/kazumi_import.dart';
import '../../data/mt_sync.dart';
import '../../data/update_service.dart';
import '../../data/webdav.dart';
import '../../features/statistics.dart';
import '../../logic/library_sort.dart';
import '../../model/manual_order.dart';
import '../../model/watch_entry.dart';
import '../../widgets/manual_drop_target.dart';
import '../../widgets/poster.dart';
import '../bangumi_search_page.dart';
import '../entry_editor.dart';
import '../series_editor_page.dart';
import '../settings/settings_view.dart';

typedef _LibraryViewCacheKey = ({
  int storeRevision,
  bool seriesOnly,
  String? openSeriesId,
  WatchStatus? filter,
  String query,
  LibrarySort sort,
  bool sortDescending,
});

typedef _LibraryViewData = ({
  Map<String, List<WatchEntry>> allSeries,
  List<WatchEntry> entries,
  List<List<WatchEntry>> seriesItems,
  List<Object> displayItems,
});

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

  _LibraryViewCacheKey? _cachedViewKey;
  _LibraryViewData? _cachedViewData;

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
          acceptedTypeGroups: const [importFileTypeGroup],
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
      final file = await openFile(
        acceptedTypeGroups: const [importFileTypeGroup],
      );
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
      final files = await openFiles(
        acceptedTypeGroups: const [importFileTypeGroup],
      );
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
                          '${statusName(entry.status)} · ${formatOptionalDate(entry.firstWatchDate, entry.firstWatchPrecision)}',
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
      _ => SettingsView(
        store: widget.store,
        currentVersion: widget.currentVersion,
        sort: sort,
        onDefaultViewChanged: (value) {
          setState(() {
            seriesOnly = value == 'series';
            openSeriesId = null;
            filter = null;
            for (final status in WatchStatus.values) {
              if (value == 'status:${status.name}') filter = status;
            }
          });
          unawaited(widget.store.setString('library.defaultView', value));
        },
        onDefaultSortChanged: (value) {
          setState(() => sort = LibrarySort.values.byName(value));
          unawaited(widget.store.setString('library.defaultSort', value));
        },
        onDefaultDescendingChanged: (value) {
          setState(() => sortDescending = value == 'true');
          unawaited(widget.store.setString('library.defaultDescending', value));
        },
        onOrdersCleared: () => unawaited(_backgroundSync()),
        availableUpdate: availableUpdate,
        checkingUpdate: checkingUpdate,
        downloadingUpdate: downloadingUpdate,
        updateReceived: updateReceived,
        updateTotal: updateTotal,
        onCheckUpdate: _checkUpdate,
        onOpenReleasePage: _openReleasePage,
        onDownloadUpdate: _downloadAndOpen,
        refreshingBangumi: refreshingBangumi,
        bangumiRefreshStatus: bangumiRefreshStatus,
        onRefreshBangumi: () => _refreshBangumiMetadata(force: true),
        bangumiTokenController: bangumiTokenController,
        onBangumiTokenChanged: (value) => _saveSecret(
          'bangumi',
          () => widget.passwords.writeBangumiToken(value.trim()),
        ),
        connectingBangumiPersonal: connectingBangumiPersonal,
        syncingBangumiPersonal: syncingBangumiPersonal,
        bangumiPersonalStatus: bangumiPersonalStatus,
        onSyncBangumiPersonal: _syncBangumiPersonal,
        importing: importing,
        busy: busy,
        autoSyncRunning: _autoSyncRunning,
        onImportMt: _importMtFile,
        onRestoreMt: () => _importMtFile(restoreDeleted: true),
        onReplaceAllMt: () => _importMtFile(replaceAll: true),
        onImportKazumi: _importKazumiFiles,
        onExportRecords: () => unawaited(_exportRecords()),
        onClearCache: _clearContentCache,
        onDeleteAllRecords: _deleteAllRecords,
        mtPassword: mtPassword,
        onMtPasswordChanged: (v) => _updatePassword('mt', v),
        onSyncMt: () => _run(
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
        mtSyncStatus: _syncStatus['mt'],
      ),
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
    if (!canArrangeLibrarySort(sort) || source == target) return;
    final allEntries = List<WatchEntry>.of(widget.store.entries)
      ..sort((a, b) => compareEntries(a, b, sort, sortDescending));
    final groups = <String, List<WatchEntry>>{};
    for (final entry in allEntries) {
      if (entry.seriesId.isNotEmpty) {
        groups.putIfAbsent(entry.seriesId, () => []).add(entry);
      }
    }
    final canonicalItems = <Object>[
      ...groups.values,
      ...allEntries.where((entry) => entry.seriesId.isEmpty),
    ]..sort((a, b) => compareLibraryItems(a, b, sort, sortDescending));
    final saved = widget.store.manualOrder(manualOrderKey);
    final orderedItems = applyManualOrder(
      canonicalItems,
      saved?.itemKeys ?? const [],
      libraryItemKey,
    );
    final orderedEntries = applyManualOrder(
      allEntries,
      saved?.entryIds ?? const [],
      (entry) => entry.id,
    );
    final itemKeys = orderedItems.map(libraryItemKey).toList();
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
        orderedItems.map((item) => libraryItemPlacement(item, sort)).toList(),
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
        orderedEntries.map((entry) => entryPlacement(entry, sort)).toList(),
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

  _LibraryViewData _computeLibraryView() {
    final storeEntries = widget.store.entries;
    final allSeriesCheck = <String>{
      for (final entry in storeEntries)
        if (entry.seriesId.isNotEmpty) entry.seriesId,
    };
    if (openSeriesId != null && !allSeriesCheck.contains(openSeriesId)) {
      openSeriesId = null;
    }
    final key = (
      storeRevision: widget.store.revision,
      seriesOnly: seriesOnly,
      openSeriesId: openSeriesId,
      filter: filter,
      query: query,
      sort: sort,
      sortDescending: sortDescending,
    );
    if (_cachedViewKey == key && _cachedViewData != null) {
      return _cachedViewData!;
    }

    final allSeries = <String, List<WatchEntry>>{};
    for (final entry in storeEntries) {
      if (entry.seriesId.isNotEmpty) {
        allSeries.putIfAbsent(entry.seriesId, () => []).add(entry);
      }
    }
    final lowerQuery = query.toLowerCase();
    var entries = storeEntries
        .where(
          (e) =>
              (openSeriesId != null
                  ? e.seriesId == openSeriesId
                  : seriesOnly || filter == null || e.status == filter) &&
              (lowerQuery.isEmpty ||
                  '${e.title} ${e.originalTitle} ${e.seriesName} ${e.notes} ${e.bangumiComment}'
                      .toLowerCase()
                      .contains(lowerQuery)),
        )
        .toList();
    entries.sort((a, b) => compareEntries(a, b, sort, sortDescending));
    final manualOrder = widget.store.manualOrder(manualOrderKey);
    if (canArrangeLibrarySort(sort) && manualOrder != null) {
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
              lowerQuery.isEmpty ||
              members.first.seriesName.toLowerCase().contains(lowerQuery) ||
              members.any(
                (entry) => entry.title.toLowerCase().contains(lowerQuery),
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
        (a, b) => compareLibraryItems(a, b, sort, sortDescending),
      );
    }
    if (canArrangeLibrarySort(sort) &&
        manualOrder != null &&
        openSeriesId == null &&
        (showingAll || showingSeries)) {
      displayItems = applyManualOrder(
        displayItems,
        manualOrder.itemKeys,
        libraryItemKey,
      );
    }
    final result = (
      allSeries: allSeries,
      entries: entries,
      seriesItems: seriesItems,
      displayItems: displayItems,
    );
    _cachedViewKey = key;
    _cachedViewData = result;
    return result;
  }

  Widget _library() {
    final view = _computeLibraryView();
    final allSeries = view.allSeries;
    final entries = view.entries;
    final seriesItems = view.seriesItems;
    final displayItems = view.displayItems;
    final showingSeries = seriesOnly && openSeriesId == null;
    final showingAll = !seriesOnly && filter == null && openSeriesId == null;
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
                            child: Text(librarySortName(value)),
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
                    _filterChip(statusName(status), status),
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
                                    child: Text(statusName(value)),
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
                                    child: Text(kindName(value)),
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
                            if (!selecting || !canArrangeLibrarySort(sort)) {
                              return card;
                            }
                            return ManualDropTarget(
                              itemKey: libraryItemKey(item),
                              onDrop: (source, after) => unawaited(
                                _moveLibraryItem(
                                  source,
                                  libraryItemKey(item),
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
        !canArrangeLibrarySort(sort) ||
        !libraryItemPlacement(item, sort).draggable) {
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
        data: libraryItemKey(item),
        maxSimultaneousDrags: 1,
        onDragUpdate: (details) => _scrollWhileDragging(details.globalPosition),
        onDragEnd: (_) => _stopDragScroll(),
        feedback: feedback,
        child: handle,
      );
    }
    return Draggable<String>(
      data: libraryItemKey(item),
      maxSimultaneousDrags: 1,
      onDragUpdate: (details) => _scrollWhileDragging(details.globalPosition),
      onDragEnd: (_) => _stopDragScroll(),
      feedback: feedback,
      child: handle,
    );
  }

  Widget _seriesCard(List<WatchEntry> members) {
    final ordered = [...members]
      ..sort((a, b) => compareEntries(a, b, LibrarySort.firstWatch, false));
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
                          '${kindName(item.kind)} · ${statusName(item.status)}',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        const Spacer(),
                        if (item.status == WatchStatus.watching &&
                            item.episode != null)
                          Text(
                            '看到第 ${item.episode} 集${item.episodeCount == null ? '' : ' / ${item.episodeCount} 集'}${formatDurationMs(item.progressMs).isEmpty ? '' : ' · ${formatDurationMs(item.progressMs)}'}',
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
}
