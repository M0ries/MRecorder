import 'package:flutter/material.dart';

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
