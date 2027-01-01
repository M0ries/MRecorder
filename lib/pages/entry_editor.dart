import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/bangumi.dart';
import '../logic/library_sort.dart';
import '../model/watch_entry.dart';
import '../widgets/partial_date_picker.dart';
import '../widgets/poster.dart';
import 'series_editor_page.dart';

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
    subtitle: Text(formatOptionalDate(value, precision)),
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
                                child: Text(kindName(k)),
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
                                child: Text(statusName(s)),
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
                      'Kazumi 播放位置：${formatDurationMs(widget.entry!.progressMs)}',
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
