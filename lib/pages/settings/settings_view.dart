import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/journal_store.dart';
import '../../data/update_service.dart';
import '../../logic/library_sort.dart';
import '../../model/watch_entry.dart';

class SettingsView extends StatelessWidget {
  const SettingsView({
    super.key,
    required this.store,
    required this.currentVersion,
    required this.sort,
    required this.onDefaultViewChanged,
    required this.onDefaultSortChanged,
    required this.onDefaultDescendingChanged,
    required this.onOrdersCleared,
    required this.availableUpdate,
    required this.checkingUpdate,
    required this.downloadingUpdate,
    required this.updateReceived,
    required this.updateTotal,
    required this.onCheckUpdate,
    required this.onOpenReleasePage,
    required this.onDownloadUpdate,
    required this.refreshingBangumi,
    required this.bangumiRefreshStatus,
    required this.onRefreshBangumi,
    required this.bangumiTokenController,
    required this.onBangumiTokenChanged,
    required this.connectingBangumiPersonal,
    required this.syncingBangumiPersonal,
    required this.bangumiPersonalStatus,
    required this.onSyncBangumiPersonal,
    required this.importing,
    required this.busy,
    required this.autoSyncRunning,
    required this.onImportMt,
    required this.onRestoreMt,
    required this.onReplaceAllMt,
    required this.onImportKazumi,
    required this.onExportRecords,
    required this.onClearCache,
    required this.onDeleteAllRecords,
    required this.mtPassword,
    required this.onMtPasswordChanged,
    required this.onSyncMt,
    required this.mtSyncStatus,
  });

  final JournalStore store;
  final String currentVersion;
  final LibrarySort sort;
  final ValueChanged<String> onDefaultViewChanged;
  final ValueChanged<String> onDefaultSortChanged;
  final ValueChanged<String> onDefaultDescendingChanged;
  final VoidCallback onOrdersCleared;

  final UpdateRelease? availableUpdate;
  final bool checkingUpdate;
  final bool downloadingUpdate;
  final int updateReceived;
  final int updateTotal;
  final VoidCallback onCheckUpdate;
  final VoidCallback onOpenReleasePage;
  final void Function(UpdateRelease release, ReleaseAsset asset)
  onDownloadUpdate;

  final bool refreshingBangumi;
  final String bangumiRefreshStatus;
  final VoidCallback onRefreshBangumi;

  final TextEditingController bangumiTokenController;
  final ValueChanged<String> onBangumiTokenChanged;
  final bool connectingBangumiPersonal;
  final bool syncingBangumiPersonal;
  final String bangumiPersonalStatus;
  final VoidCallback onSyncBangumiPersonal;

  final bool importing;
  final bool busy;
  final bool autoSyncRunning;
  final VoidCallback onImportMt;
  final VoidCallback onRestoreMt;
  final VoidCallback onReplaceAllMt;
  final VoidCallback onImportKazumi;
  final VoidCallback onExportRecords;
  final VoidCallback onClearCache;
  final VoidCallback onDeleteAllRecords;

  final String mtPassword;
  final ValueChanged<String> onMtPasswordChanged;
  final VoidCallback onSyncMt;
  final String? mtSyncStatus;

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

  Future<void> _chooseThemeMode(BuildContext context) async {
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
      await store.setString('appearance.themeMode', selected);
    }
  }

  Future<void> _chooseAccent(BuildContext context) async {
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
              for (final choice in accentColors.where(
                (e) => e.id != 'green' && e.id != 'purple',
              ))
                InkWell(
                  onTap: () async {
                    await store.setString('appearance.accent', choice.id);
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
                              store.getString('appearance.accent') == choice.id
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

  @override
  Widget build(BuildContext context) => Center(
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
                  trailing: Text(switch (store.getString(
                    'appearance.themeMode',
                  )) {
                    'light' => '关闭',
                    'dark' => '开启',
                    _ => '跟随系统',
                  }),
                  onTap: () => _chooseThemeMode(context),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.palette_outlined),
                  title: const Text('配色方案'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _chooseAccent(context),
                ),
                if (!Platform.isIOS) ...[
                  const Divider(height: 1),
                  SwitchListTile(
                    secondary: const Icon(Icons.auto_awesome_outlined),
                    title: const Text('动态配色'),
                    value: store.getString('appearance.dynamicColor') == 'true',
                    onChanged: (value) => unawaited(
                      store.setString('appearance.dynamicColor', '$value'),
                    ),
                  ),
                ],
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.font_download_outlined),
                  title: const Text('使用系统字体'),
                  value: store.getString('appearance.systemFont') == 'true',
                  onChanged: (value) => unawaited(
                    store.setString('appearance.systemFont', '$value'),
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: const Icon(Icons.contrast_outlined),
                  title: const Text('OLED 优化'),
                  subtitle: const Text('深色模式下使用纯黑背景'),
                  value: store.getString('appearance.oled') == 'true',
                  onChanged: (value) =>
                      unawaited(store.setString('appearance.oled', '$value')),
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
                    store.getString('appearance.defaultPage').isEmpty
                        ? 'records'
                        : store.getString('appearance.defaultPage'),
                    const {'records': '记录', 'statistics': '统计', 'last': '上次停留'},
                    (value) => store.setString('appearance.defaultPage', value),
                  ),
                  _settingChoice(
                    '默认记录',
                    store.getString('library.defaultView').isEmpty
                        ? 'all'
                        : store.getString('library.defaultView'),
                    {
                      'all': '全部',
                      'series': '系列',
                      for (final status in WatchStatus.values)
                        'status:${status.name}': statusName(status),
                    },
                    onDefaultViewChanged,
                  ),
                  _settingChoice(
                    '默认排序',
                    store.getString('library.defaultSort').isEmpty
                        ? sort.name
                        : store.getString('library.defaultSort'),
                    {
                      for (final value in LibrarySort.values)
                        value.name: librarySortName(value),
                    },
                    onDefaultSortChanged,
                  ),
                  _settingChoice(
                    '默认顺序',
                    store.getString('library.defaultDescending') == 'false'
                        ? 'false'
                        : 'true',
                    const {'true': '从新到旧 / 降序', 'false': '从旧到新 / 升序'},
                    onDefaultDescendingChanged,
                  ),
                  const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.restart_alt),
                    title: const Text('恢复默认顺序'),
                    subtitle: const Text('清除手动拖动的位置，按原排序规则显示'),
                    enabled: store.manualOrders.values.any(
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
                      await store.clearManualOrders();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已恢复默认顺序')),
                        );
                      }
                      onOrdersCleared();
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
          _updatePanel(context),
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
                    value: store.getString('bangumi.autoRefresh') != 'false',
                    onChanged: (value) => store.setString(
                      'bangumi.autoRefresh',
                      value.toString(),
                    ),
                  ),
                  if (bangumiRefreshStatus.isNotEmpty)
                    Text(bangumiRefreshStatus),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: refreshingBangumi ? null : onRefreshBangumi,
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
                    onChanged: onBangumiTokenChanged,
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
                    value: store.getString('bangumi.personalAuto') == 'true',
                    onChanged: (value) => store.setString(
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
                        : onSyncBangumiPersonal,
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
                        onPressed: importing ? null : onImportMt,
                        icon: const Icon(Icons.file_open_outlined),
                        label: const Text('导入记录文件'),
                      ),
                      OutlinedButton.icon(
                        onPressed: importing ? null : onRestoreMt,
                        icon: const Icon(Icons.restore_outlined),
                        label: const Text('从备份恢复'),
                      ),
                      OutlinedButton.icon(
                        onPressed: importing || busy || autoSyncRunning
                            ? null
                            : onReplaceAllMt,
                        icon: const Icon(Icons.file_copy_outlined),
                        label: const Text('用文件替换全部'),
                      ),
                      OutlinedButton.icon(
                        onPressed: importing ? null : onImportKazumi,
                        icon: const Icon(Icons.history_outlined),
                        label: const Text('导入 Kazumi 文件'),
                      ),
                      OutlinedButton.icon(
                        onPressed: onExportRecords,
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
              onTap: onClearCache,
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
              onTap: onDeleteAllRecords,
            ),
          ),
          const SizedBox(height: 16),
          _davPanel(
            context,
            'MRecorder 多端同步',
            'mt',
            mtPassword,
            onMtPasswordChanged,
            onSyncMt,
            mtSyncStatus,
          ),
          const SizedBox(height: 16),
        ],
      ),
    ),
  );

  Widget _updatePanel(BuildContext context) {
    final release = availableUpdate;
    final asset = release?.assetForPlatform(Platform.operatingSystem);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '当前版本 v$currentVersion',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('启动时检查更新'),
              value: store.getString('updates.autoCheck') != 'false',
              onChanged: (value) =>
                  store.setString('updates.autoCheck', value.toString()),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: checkingUpdate || downloadingUpdate
                      ? null
                      : onCheckUpdate,
                  icon: const Icon(Icons.system_update_outlined),
                  label: Text(checkingUpdate ? '正在检查…' : '检查更新'),
                ),
                OutlinedButton.icon(
                  onPressed: onOpenReleasePage,
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('打开 GitHub Releases'),
                ),
                if (release != null && asset != null)
                  OutlinedButton.icon(
                    onPressed: downloadingUpdate
                        ? null
                        : () => onDownloadUpdate(release, asset),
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
    BuildContext context,
    String title,
    String prefix,
    String password,
    ValueChanged<String> onPassword,
    VoidCallback onAction,
    String? syncStatus,
  ) {
    final currentUrl = store.getString('$prefix.url').trim();
    final parsedUri = Uri.tryParse(currentUrl);
    final isInsecureHttp =
        parsedUri != null &&
        parsedUri.scheme == 'http' &&
        parsedUri.host.isNotEmpty &&
        parsedUri.host != 'localhost' &&
        parsedUri.host != '127.0.0.1';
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
              value: store.getString('$prefix.autoSync') != 'false',
              onChanged: (value) =>
                  store.setString('$prefix.autoSync', value.toString()),
            ),
            const SizedBox(height: 8),
            TextFormField(
              initialValue: store.getString('$prefix.url'),
              decoration: const InputDecoration(
                labelText: 'WebDAV 地址',
                hintText: 'https://example.com/dav/',
              ),
              onChanged: (v) => store.setString('$prefix.url', v.trim()),
            ),
            if (isInsecureHttp) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.lock_open_outlined,
                      size: 18,
                      color: Theme.of(context).colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '当前使用未加密的 http:// 地址，WebDAV 账号密码与追番记录会以明文传输，建议改用 https://。',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            TextFormField(
              initialValue: store.getString('$prefix.user'),
              decoration: const InputDecoration(labelText: '用户名'),
              onChanged: (v) => store.setString('$prefix.user', v.trim()),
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
            if (syncStatus != null) ...[
              const SizedBox(height: 8),
              Text(
                syncStatus,
                style: TextStyle(
                  color: syncStatus.startsWith('失败')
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
