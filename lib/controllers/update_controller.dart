import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/update_service.dart';

class UpdateController extends ChangeNotifier {
  UpdateController({
    required this.currentVersion,
    UpdateService? service,
  }) : _service = service ?? UpdateService();

  final String currentVersion;
  final UpdateService _service;

  UpdateRelease? availableUpdate;
  bool checkingUpdate = false;
  bool downloadingUpdate = false;
  int updateReceived = 0;
  int updateTotal = 0;
  bool _disposed = false;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> openReleasePage([
    Uri? page,
    void Function(String message)? onError,
  ]) async {
    final url = page ?? Uri.parse(mRecorderReleasesUrl);
    try {
      if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
        throw StateError('无法打开浏览器');
      }
    } catch (error) {
      onError?.call('打开 GitHub 失败：$error');
    }
  }

  Future<UpdateRelease?> checkUpdate({
    bool automatic = false,
    void Function(String message)? onMessage,
  }) async {
    if (checkingUpdate || downloadingUpdate) return null;
    checkingUpdate = true;
    _notify();
    try {
      final release = await _service.checkLatest(
        currentVersion: currentVersion,
      );
      availableUpdate = release;
      _notify();
      if (release == null && !automatic) {
        onMessage?.call('当前已经是最新版本');
      }
      return release;
    } catch (error) {
      if (!automatic) {
        onMessage?.call('$error');
      }
      return null;
    } finally {
      checkingUpdate = false;
      _notify();
    }
  }

  Future<void> downloadAndOpen(
    UpdateRelease release,
    ReleaseAsset asset, {
    void Function(String message)? onMessage,
    Future<bool> Function(File file)? openInstaller,
  }) async {
    if (downloadingUpdate) return;
    downloadingUpdate = true;
    updateReceived = 0;
    updateTotal = asset.size;
    _notify();
    try {
      final file = await _service.downloadAsset(
        release,
        asset,
        onProgress: (received, total) {
          updateReceived = received;
          updateTotal = total;
          _notify();
        },
      );
      if (_disposed) return;
      final opened = openInstaller != null
          ? await openInstaller(file)
          : await launchUrl(
              Uri.file(file.path),
              mode: LaunchMode.externalApplication,
            );
      if (!opened) {
        throw StateError('无法打开安装包');
      }
      onMessage?.call('已打开安装包，请按系统提示完成更新');
    } catch (error) {
      onMessage?.call('更新失败：$error');
    } finally {
      downloadingUpdate = false;
      _notify();
    }
  }
}
