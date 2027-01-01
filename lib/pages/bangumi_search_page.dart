import 'dart:async';

import 'package:flutter/material.dart';

import '../data/bangumi.dart';
import '../data/content_cache.dart';
import '../widgets/poster.dart';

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
