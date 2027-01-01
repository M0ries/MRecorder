import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/external_import.dart';
import '../data/journal_store.dart';
import '../logic/library_sort.dart';

class RecoveryApp extends StatefulWidget {
  const RecoveryApp({
    super.key,
    required this.error,
    required this.onRecovered,
    this.openFreshStore,
  });

  final CorruptJournalException error;
  final ValueChanged<JournalStore> onRecovered;
  final Future<JournalStore> Function(Directory directory)? openFreshStore;

  @override
  State<RecoveryApp> createState() => _RecoveryAppState();
}

class _RecoveryAppState extends State<RecoveryApp> {
  bool working = false;
  String? message;

  Future<void> _restoreFromFile() async {
    if (working) return;
    setState(() {
      working = true;
      message = null;
    });
    try {
      final selected = await openFile(
        acceptedTypeGroups: const [importFileTypeGroup],
      );
      if (selected == null) return;
      final raw = await selected.readAsString();
      final store = widget.openFreshStore != null
          ? await widget.openFreshStore!(widget.error.directory)
          : await JournalStore.open(
              directory: widget.error.directory,
              resetIfCorrupt: true,
            );
      final count = await const ExternalImportService().importMtJson(
        store,
        raw,
        restoreDeleted: true,
      );
      if (!mounted) return;
      setState(() => message = '已恢复 $count 条记录');
      widget.onRecovered(store);
    } catch (error) {
      if (mounted) {
        setState(() => message = '恢复失败：$error');
      }
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> _startFresh(BuildContext dialogHostContext) async {
    if (working) return;
    final confirmed = await showDialog<bool>(
      context: dialogHostContext,
      builder: (dialogContext) => AlertDialog(
        title: const Text('以空记录库启动？'),
        content: Text(
          '原损坏文件已保留在：\n${widget.error.corruptedFile.path}\n\n启动后仍可在“设置”中从备份或 WebDAV 同步恢复。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('继续启动'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      working = true;
      message = null;
    });
    try {
      final store = widget.openFreshStore != null
          ? await widget.openFreshStore!(widget.error.directory)
          : await JournalStore.open(
              directory: widget.error.directory,
              resetIfCorrupt: true,
            );
      if (mounted) widget.onRecovered(store);
    } catch (error) {
      if (mounted) setState(() => message = '初始化失败：$error');
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> _openDirectory() async {
    try {
      await launchUrl(
        Uri.directory(widget.error.directory.path),
        mode: LaunchMode.externalApplication,
      );
    } catch (error) {
      if (mounted) setState(() => message = '打开目录失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'MRecorder 恢复模式',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF5065B8)),
    ),
    home: Builder(
      builder: (innerContext) => Scaffold(
        appBar: AppBar(title: const Text('MRecorder 数据恢复')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 580),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            color: Theme.of(innerContext).colorScheme.error,
                            size: 28,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '本地记录文件与自动备份均无法解析',
                              style: Theme.of(innerContext)
                                  .textTheme
                                  .titleLarge
                                  ?.copyWith(fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        '为防止覆盖损坏现场，损坏的数据文件已重命名保留。你可以从导出的 JSON 备份恢复，或打开数据目录手动检查。',
                      ),
                      const SizedBox(height: 12),
                      SelectableText(
                        '已保留文件：${widget.error.corruptedFile.path}',
                        style: Theme.of(innerContext).textTheme.bodySmall,
                      ),
                      if (message != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          message!,
                          style: TextStyle(
                            color: Theme.of(innerContext).colorScheme.error,
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          FilledButton.icon(
                            onPressed: working ? null : _restoreFromFile,
                            icon: const Icon(Icons.restore_outlined),
                            label: const Text('从备份文件恢复'),
                          ),
                          if (!Platform.isIOS && !Platform.isAndroid)
                            OutlinedButton.icon(
                              onPressed: working ? null : _openDirectory,
                              icon: const Icon(Icons.folder_open_outlined),
                              label: const Text('打开数据目录'),
                            ),
                          TextButton(
                            onPressed: working
                                ? null
                                : () => _startFresh(innerContext),
                            child: const Text('以空记录库启动'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
