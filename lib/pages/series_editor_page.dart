import 'dart:async';

import 'package:flutter/material.dart';

import '../data/bangumi.dart';
import '../data/series_suggester.dart';
import '../logic/library_sort.dart';
import '../model/watch_entry.dart';
import '../widgets/poster.dart';

class SeriesEditResult {
  const SeriesEditResult(this.name, this.ids);
  final String name;
  final Set<String> ids;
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
        (a, b) => compareEntries(a, b, LibrarySort.firstWatch, false),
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
                : compareEntries(a, b, LibrarySort.firstWatch, false);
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
                          label: Text(statusName(status)),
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
                              '${statusName(entry.status)} · ${formatOptionalDate(entry.firstWatchDate, entry.firstWatchPrecision)}',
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

Future<List<WatchEntry>?> showSmartSeriesSuggestionDialog(
  BuildContext context, {
  required List<WatchEntry> entries,
  String bangumiToken = '',
  Future<List<BangumiRelatedSubject>> Function(int bangumiId)? fetchRelations,
}) => showDialog<List<WatchEntry>>(
  context: context,
  builder: (_) => _SmartSeriesSuggestionDialog(
    entries: entries,
    bangumiToken: bangumiToken,
    fetchRelations: fetchRelations,
  ),
);

class _SmartSeriesSuggestionDialog extends StatefulWidget {
  const _SmartSeriesSuggestionDialog({
    required this.entries,
    required this.bangumiToken,
    this.fetchRelations,
  });

  final List<WatchEntry> entries;
  final String bangumiToken;
  final Future<List<BangumiRelatedSubject>> Function(int bangumiId)?
  fetchRelations;

  @override
  State<_SmartSeriesSuggestionDialog> createState() =>
      _SmartSeriesSuggestionDialogState();
}

class _SmartSeriesSuggestionDialogState
    extends State<_SmartSeriesSuggestionDialog> {
  bool loading = true;
  int done = 0;
  int total = 0;
  List<SeriesSuggestionGroup> groups = const [];
  final Set<int> selectedIndices = {};
  final List<TextEditingController> nameControllers = [];

  @override
  void initState() {
    super.initState();
    total = widget.entries
        .where((e) => !e.deleted && e.bangumiId != null)
        .map((e) => e.bangumiId!)
        .toSet()
        .length;
    unawaited(_scan());
  }

  Future<void> _scan() async {
    final found = await SeriesSuggester(
      token: widget.bangumiToken,
      fetchRelations: widget.fetchRelations,
    ).analyze(
      widget.entries,
      onProgress: (d, t) {
        if (mounted) {
          setState(() {
            done = d;
            total = t;
          });
        }
      },
    );
    if (!mounted) return;
    setState(() {
      loading = false;
      groups = found;
      for (var i = 0; i < found.length; i++) {
        selectedIndices.add(i);
        nameControllers.add(TextEditingController(text: found[i].suggestedName));
      }
    });
  }

  @override
  void dispose() {
    for (final controller in nameControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  void _apply() {
    final updates = <WatchEntry>[];
    final now = DateTime.now().toUtc();
    for (final index in selectedIndices.toList()..sort()) {
      final group = groups[index];
      final rawName = nameControllers[index].text.trim();
      final seriesName = rawName.isEmpty ? group.suggestedName : rawName;
      final seriesId = group.existingSeriesId.isNotEmpty
          ? group.existingSeriesId
          : newEntryId();
      final latest = group.members
          .map((e) => e.updatedAt)
          .reduce((a, b) => a.isAfter(b) ? a : b);
      final updatedAt = now.isAfter(latest)
          ? now
          : latest.add(const Duration(milliseconds: 1));
      for (final member in group.members) {
        if (member.seriesId == seriesId && member.seriesName == seriesName) {
          continue;
        }
        updates.add(
          member.copyWith(
            seriesId: seriesId,
            seriesName: seriesName,
            updatedAt: updatedAt,
          ),
        );
      }
    }
    Navigator.pop(context, updates);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('智能识别多季与 OVA 系列'),
      content: SizedBox(
        width: 540,
        child: loading
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LinearProgressIndicator(
                      value: total > 0 ? (done / total).clamp(0.0, 1.0) : null,
                    ),
                    const SizedBox(height: 14),
                    Text('正在根据 Bangumi 作品关联分析系列 ($done / $total)…'),
                  ],
                ),
              )
            : groups.isEmpty
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  '没有发现需要合并的多季、番外或剧场版作品。\n（已归入同一系列的作品会自动跳过；仅识别已关联 Bangumi 的前传、续集、番外篇与总集篇）',
                ),
              )
            : ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 460),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: groups.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final group = groups[index];
                    final checked = selectedIndices.contains(index);
                    return Card(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Checkbox(
                                  value: checked,
                                  onChanged: (value) => setState(() {
                                    if (value == true) {
                                      selectedIndices.add(index);
                                    } else {
                                      selectedIndices.remove(index);
                                    }
                                  }),
                                ),
                                Expanded(
                                  child: TextField(
                                    controller: nameControllers[index],
                                    decoration: InputDecoration(
                                      isDense: true,
                                      labelText:
                                          group.existingSeriesId.isNotEmpty
                                          ? '并入已有系列（${group.members.length} 部）'
                                          : '新建系列（${group.members.length} 部）',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final member in group.members)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: scheme.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      [
                                        member.title,
                                        if (member.kind == WatchKind.ova)
                                          'OVA'
                                        else if (member.kind == WatchKind.movie)
                                          '剧场版',
                                        if (member.seriesName.isNotEmpty)
                                          '原:${member.seriesName}',
                                      ].join(' · '),
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(loading || groups.isNotEmpty ? '取消' : '关闭'),
        ),
        if (!loading && groups.isNotEmpty)
          FilledButton.icon(
            onPressed: selectedIndices.isEmpty ? null : _apply,
            icon: const Icon(Icons.auto_awesome_outlined, size: 18),
            label: Text('一键归类 (${selectedIndices.length} 组)'),
          ),
      ],
    );
  }
}
