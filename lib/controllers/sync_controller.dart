import 'dart:async';

import 'package:flutter/widgets.dart';

import '../data/bangumi.dart';
import '../data/bangumi_error.dart';
import '../data/bangumi_metadata_sync.dart';
import '../data/bangumi_personal_sync.dart';
import '../data/dav_password_store.dart';
import '../data/journal_store.dart';
import '../data/mt_sync.dart';
import '../data/webdav.dart';

class SyncController extends ChangeNotifier {
  SyncController({
    required this.store,
    required this.passwords,
    required String initialMtPassword,
    this.enablePeriodicTimer = true,
    this.bangumiAutoSyncDelay = const Duration(seconds: 3),
  }) : mtPassword = initialMtPassword {
    final savedLastSync = store.getString('mt.lastSyncedAt');
    if (savedLastSync.isNotEmpty) {
      lastSyncedAt = DateTime.tryParse(savedLastSync);
    }
    if (enablePeriodicTimer) {
      _periodicTimer = Timer.periodic(const Duration(minutes: 10), (_) {
        unawaited(periodicSync());
      });
    }
  }

  final JournalStore store;
  final DavPasswordStore passwords;
  final bool enablePeriodicTimer;
  final Duration bangumiAutoSyncDelay;

  String mtPassword;
  DateTime? lastSyncedAt;
  bool hasUnreadSyncError = false;

  bool refreshingBangumi = false;
  bool connectingBangumiPersonal = false;
  bool syncingBangumiPersonal = false;
  final TextEditingController bangumiTokenController = TextEditingController();
  String bangumiPersonalStatus = '';
  String bangumiRefreshStatus = '';

  final Map<String, Future<void>> _passwordWrites = {};
  final Map<String, String> _syncStatus = {};
  bool _autoSyncPending = false;
  bool _autoSyncRunning = false;
  bool busy = false;
  bool importing = false;
  Timer? _periodicTimer;
  Timer? _bangumiAutoTimer;
  bool _bangumiPersonalPending = false;
  bool _disposed = false;

  bool get autoSyncRunning => _autoSyncRunning;
  String? syncStatusFor(String key) => _syncStatus[key];
  String get bangumiToken => bangumiTokenController.text.trim();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void clearUnreadSyncError() {
    if (hasUnreadSyncError) {
      hasUnreadSyncError = false;
      _notify();
    }
  }

  void setImporting(bool value) {
    if (importing == value) return;
    importing = value;
    _notify();
    if (!importing && _autoSyncPending) {
      unawaited(backgroundSync());
    } else if (!importing) {
      _drainPendingBangumiPersonalSync();
    }
  }

  void scheduleBangumiPersonalSync() {
    if (_disposed) return;
    if (store.getString('bangumi.personalAuto') != 'true' ||
        store.getString('bangumi.personalUsername').isEmpty ||
        bangumiToken.isEmpty) {
      return;
    }
    _bangumiAutoTimer?.cancel();
    _bangumiAutoTimer = Timer(bangumiAutoSyncDelay, () {
      if (_disposed) return;
      if (importing ||
          busy ||
          _autoSyncRunning ||
          connectingBangumiPersonal ||
          syncingBangumiPersonal) {
        _bangumiPersonalPending = true;
        return;
      }
      _bangumiPersonalPending = false;
      unawaited(syncBangumiPersonal(automatic: true));
    });
  }

  void _drainPendingBangumiPersonalSync() {
    if (!_bangumiPersonalPending || _disposed) return;
    if (importing ||
        busy ||
        _autoSyncRunning ||
        connectingBangumiPersonal ||
        syncingBangumiPersonal) {
      return;
    }
    _bangumiPersonalPending = false;
    unawaited(syncBangumiPersonal(automatic: true));
  }

  @override
  void dispose() {
    _disposed = true;
    _periodicTimer?.cancel();
    _bangumiAutoTimer?.cancel();
    bangumiTokenController.dispose();
    super.dispose();
  }

  Future<void> startupSync() async {
    await backgroundSync();
    if (_disposed) return;
    await loadBangumiToken();
    if (!_disposed && store.getString('bangumi.autoRefresh') != 'false') {
      unawaited(refreshBangumiMetadata());
    }
  }

  Future<void> periodicSync() async {
    await backgroundSync();
    if (!_disposed && store.getString('bangumi.personalAuto') == 'true') {
      await syncBangumiPersonal(automatic: true);
    }
  }

  Future<void> loadBangumiToken() async {
    try {
      final token = await passwords.readBangumiToken();
      if (_disposed) return;
      if (bangumiTokenController.text.isEmpty) {
        bangumiTokenController.text = token;
      }
      if (bangumiTokenController.text == token &&
          token.isNotEmpty &&
          store.getString('bangumi.personalAuto') == 'true' &&
          store.getString('bangumi.personalUsername').isNotEmpty) {
        unawaited(syncBangumiPersonal(automatic: true));
      }
    } catch (error) {
      bangumiPersonalStatus = '读取 Bangumi 凭据失败：$error';
      hasUnreadSyncError = true;
      _notify();
    }
  }

  void updatePassword(
    String account,
    String value, {
    void Function(String message)? onError,
  }) {
    mtPassword = value;
    _notify();
    saveSecret(account, () => passwords.write(account, value), onError: onError);
  }

  void updateBangumiToken(
    String value, {
    void Function(String message)? onError,
  }) {
    saveSecret(
      'bangumi',
      () => passwords.writeBangumiToken(value.trim()),
      onError: onError,
    );
  }

  void saveSecret(
    String key,
    Future<void> Function() write, {
    void Function(String message)? onError,
  }) {
    final previous = _passwordWrites[key] ?? Future<void>.value();
    final next = previous.catchError((Object _) {}).then((_) => write());
    _passwordWrites[key] = next;
    unawaited(
      next.catchError((Object error) {
        onError?.call('凭据保存失败：$error');
      }),
    );
  }

  Future<DavCredentials> credentialsFor(String prefix) async {
    var password = mtPassword;
    if (password.isEmpty) {
      password = await passwords.read(prefix);
      if (!_disposed) {
        mtPassword = password;
        _notify();
      }
    }
    return DavCredentials(
      store.getString('$prefix.url'),
      store.getString('$prefix.user'),
      password,
    );
  }

  Future<void> backgroundSync() async {
    _autoSyncPending = true;
    if (_autoSyncRunning || busy || importing) return;
    _autoSyncRunning = true;
    try {
      while (_autoSyncPending && !_disposed && !busy && !importing) {
        _autoSyncPending = false;
        await _syncOnce();
      }
    } finally {
      _autoSyncRunning = false;
      if (_autoSyncPending && !_disposed && !busy && !importing) {
        unawaited(backgroundSync());
      } else {
        _drainPendingBangumiPersonalSync();
      }
    }
  }

  Future<void> _syncOnce() async {
    if (busy) {
      _autoSyncPending = true;
      return;
    }
    if (store.getString('mt.url').isNotEmpty &&
        store.getString('mt.autoSync') != 'false') {
      await runTask(
        () async => const MtSyncService().sync(
          store,
          await credentialsFor('mt'),
          onProgress: (phase, done, total) {
            _syncStatus['mt'] = total > 0 ? '$phase $done/$total' : phase;
            _notify();
          },
        ),
        quiet: true,
        syncKey: 'mt',
      );
    }
  }

  Future<MtSyncResult?> syncMtNow({
    void Function(String message)? onMessage,
  }) => runTask(
    () async => const MtSyncService().sync(
      store,
      await credentialsFor('mt'),
      onProgress: (phase, done, total) {
        _syncStatus['mt'] = total > 0 ? '$phase $done/$total' : phase;
        _notify();
      },
    ),
    syncKey: 'mt',
    onMessage: onMessage,
  );

  Future<T?> runTask<T>(
    Future<T> Function() task, {
    bool quiet = false,
    String? syncKey,
    void Function(String message)? onMessage,
  }) async {
    if (busy) return null;
    busy = true;
    _notify();
    try {
      final result = await task();
      if (syncKey != null) {
        if (result is MtSyncResult) {
          final now = DateTime.now().toUtc();
          lastSyncedAt = now;
          hasUnreadSyncError = false;
          unawaited(
            store
                .setString('mt.lastSyncedAt', now.toIso8601String())
                .catchError((Object _) {}),
          );
          _syncStatus[syncKey] =
              '同步成功：下载 ${result.downloaded} 条，上传 ${result.uploaded} 条';
        } else {
          _syncStatus[syncKey] = '导入成功：$result 条记录';
        }
        _notify();
      }
      if (!quiet) {
        onMessage?.call(
          result is MtSyncResult
              ? '同步完成：下载 ${result.downloaded} 条，上传 ${result.uploaded} 条'
              : '已导入 $result 条记录',
        );
      }
      return result;
    } catch (e) {
      if (syncKey != null) {
        _syncStatus[syncKey] = '失败：$e';
        hasUnreadSyncError = true;
        _notify();
      }
      if (!quiet) {
        onMessage?.call('$e');
      }
      return null;
    } finally {
      busy = false;
      _notify();
      if (_autoSyncPending && !_autoSyncRunning && !_disposed) {
        unawaited(backgroundSync());
      } else {
        _drainPendingBangumiPersonalSync();
      }
    }
  }

  Future<void> refreshBangumiMetadata({
    bool force = false,
    bool onlyMissingMetadata = false,
  }) async {
    if (refreshingBangumi) return;
    refreshingBangumi = true;
    bangumiRefreshStatus = '准备检查 Bangumi 资料…';
    _notify();
    try {
      final result =
          await BangumiMetadataSync(
            client: BangumiClient(token: bangumiToken),
          ).sync(
            store,
            force: force,
            onlyMissingMetadata: onlyMissingMetadata,
            onProgress: (done, total) {
              bangumiRefreshStatus = '检查 Bangumi 资料 $done/$total';
              _notify();
            },
          );
      if (_disposed) return;
      bangumiRefreshStatus =
          '已检查 ${result.checked} 部，更新 ${result.updated} 部${result.failed == 0 ? '' : '，失败 ${result.failed} 部'}';
      _notify();
      if (result.updated > 0) unawaited(backgroundSync());
    } catch (error) {
      bangumiRefreshStatus = 'Bangumi 刷新失败：$error';
      hasUnreadSyncError = true;
      _notify();
    } finally {
      refreshingBangumi = false;
      _notify();
    }
  }

  Future<void> syncBangumiPersonal({
    bool automatic = false,
    Future<bool?> Function(String username)? askFirstSyncLocalWins,
    Future<BangumiConflictResolution?> Function(int conflicts)?
    askConflictResolution,
  }) async {
    if (connectingBangumiPersonal || syncingBangumiPersonal) return;
    if (automatic && store.entries.isEmpty) {
      bangumiPersonalStatus = '本机记录为空，已暂停 Bangumi 自动同步；请先检查备份，再手动同步';
      _notify();
      return;
    }
    if (importing || busy || _autoSyncRunning) {
      if (!automatic) {
        bangumiPersonalStatus = '其他同步尚未结束，请稍后重试';
        _notify();
      }
      return;
    }
    final token = bangumiToken;
    if (token.isEmpty) {
      if (!automatic) {
        bangumiPersonalStatus = '请先填写 Bangumi 访问令牌';
        _notify();
      }
      return;
    }
    var localWinsFirst = false;
    connectingBangumiPersonal = true;
    _notify();
    try {
      final username = await BangumiPersonalClient(token).username();
      if (_disposed) return;
      final previousUsername = store.getString('bangumi.personalUsername');
      if (previousUsername.isEmpty || previousUsername != username) {
        if (automatic || askFirstSyncLocalWins == null) return;
        final source = await askFirstSyncLocalWins(username);
        if (source == null || _disposed) return;
        localWinsFirst = source;
      }
    } catch (error) {
      bangumiPersonalStatus = error is BangumiRequestException
          ? '$error'
          : 'Bangumi 登录失败：$error';
      hasUnreadSyncError = true;
      _notify();
      return;
    } finally {
      connectingBangumiPersonal = false;
      _notify();
    }
    if (_disposed) return;
    if (importing || busy || _autoSyncRunning) {
      if (!automatic) {
        bangumiPersonalStatus = '其他同步尚未结束，请稍后重试';
        _notify();
      }
      return;
    }
    syncingBangumiPersonal = true;
    bangumiPersonalStatus = '正在读取 Bangumi 收藏…';
    _notify();
    try {
      await (_passwordWrites['bangumi'] ?? Future<void>.value());
      var result = await const BangumiPersonalSync().sync(
        store,
        token,
        localWinsFirst: localWinsFirst,
        allowAccountSwitch: !automatic,
        onProgress: (done, total) {
          if (done == total || done % 10 == 0) {
            bangumiPersonalStatus = '同步 Bangumi $done/$total';
            _notify();
          }
        },
      );
      if (_disposed) return;
      var importedCount = result.imported;
      var uploadedCount = result.uploaded;
      var skippedCount = result.skipped;
      if (!automatic &&
          result.conflicts > 0 &&
          askConflictResolution != null) {
        final choice = await askConflictResolution(result.conflicts);
        if (choice != null && !_disposed) {
          result = await const BangumiPersonalSync().sync(
            store,
            token,
            conflictResolution: choice,
          );
          importedCount += result.imported;
          uploadedCount += result.uploaded;
          skippedCount += result.skipped;
        }
      }
      if (_disposed) return;
      hasUnreadSyncError = false;
      bangumiPersonalStatus =
          '已导入或更新 $importedCount 条，上传 $uploadedCount 条，冲突 ${result.conflicts} 项，跳过 $skippedCount 项';
      _notify();
      if (importedCount > 0) unawaited(backgroundSync());
    } catch (error) {
      bangumiPersonalStatus = 'Bangumi 同步失败：$error';
      hasUnreadSyncError = true;
      _notify();
    } finally {
      syncingBangumiPersonal = false;
      _notify();
      _drainPendingBangumiPersonalSync();
    }
  }
}
