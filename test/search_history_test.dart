import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:memory_taker/data/content_cache.dart';

void main() {
  test(
    'search history is local, bounded, and cleared with content cache',
    () async {
      final directory = await Directory.systemTemp.createTemp('mr-search-');
      addTearDown(() => directory.delete(recursive: true));
      final cache = ContentCache.inDirectory(directory);
      for (var i = 0; i < 12; i++) {
        await cache.addSearchHistory('library', '作品 $i');
      }
      await cache.addSearchHistory('library', '作品 5');
      await cache.addSearchHistory('bangumi', 'Clannad');
      final reopened = ContentCache.inDirectory(directory);
      final library = await reopened.searchHistory('library');
      expect(library.length, 10);
      expect(library.first, '作品 5');
      expect(library.where((value) => value == '作品 5').length, 1);
      expect(await reopened.searchHistory('bangumi'), ['Clannad']);
      await reopened.removeSearchHistory('library', '作品 5');
      expect((await reopened.searchHistory('library')).contains('作品 5'), false);
      await reopened.clearSearchHistory('bangumi');
      expect(await reopened.searchHistory('bangumi'), isEmpty);
      await reopened.clear();
      expect(await reopened.searchHistory('library'), isEmpty);
    },
  );

  test('simultaneous searches do not overwrite each other', () async {
    final directory = await Directory.systemTemp.createTemp('mr-search-');
    addTearDown(() => directory.delete(recursive: true));
    final cache = ContentCache.inDirectory(directory);
    await Future.wait([
      cache.addSearchHistory('library', '第一部'),
      cache.addSearchHistory('library', '第二部'),
      cache.addSearchHistory('library', '第三部'),
    ]);
    expect(await cache.searchHistory('library'), ['第三部', '第二部', '第一部']);
  });
}
