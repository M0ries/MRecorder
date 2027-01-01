import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memory_taker/data/dav_password_store.dart';
import 'package:memory_taker/data/journal_store.dart';
import 'package:memory_taker/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('RecoveryApp renders and can initialize fresh empty library', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('mr-recovery-ui-'),
    );
    if (dir == null) throw StateError('No temp dir');
    addTearDown(() => dir.delete(recursive: true));
    final corruptFile = File('${dir.path}/mt_records_v1.corrupt-test.json');
    await tester.runAsync(() => corruptFile.writeAsString('bad'));

    final preOpenedStore = await tester.runAsync(
      () => JournalStore.open(directory: dir, resetIfCorrupt: true),
    );
    if (preOpenedStore == null) throw StateError('No store');

    JournalStore? recoveredStore;
    await tester.pumpWidget(
      RecoveryApp(
        error: CorruptJournalException(
          directory: dir,
          corruptedFile: corruptFile,
          cause: const FormatException('bad json'),
        ),
        openFreshStore: (_) async => preOpenedStore,
        onRecovered: (store) => recoveredStore = store,
      ),
    );
    expect(find.text('本地记录文件与自动备份均无法解析'), findsOneWidget);
    expect(find.text('从备份文件恢复'), findsOneWidget);

    await tester.tap(find.text('以空记录库启动'));
    await tester.pumpAndSettle();
    expect(find.text('继续启动'), findsOneWidget);
    await tester.tap(find.text('继续启动'));
    await tester.pumpAndSettle();
    expect(recoveredStore, isNotNull);
    expect(await tester.runAsync(() => corruptFile.exists()), isTrue);
  });

  testWidgets('Settings shows plaintext HTTP warning for non-HTTPS WebDAV URL', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'updates.autoCheck': 'false',
      'bangumi.autoRefresh': 'false',
      'mt.url': 'http://nas.example.com/dav/',
      'mt.autoSync': 'false',
    });
    FlutterSecureStorage.setMockInitialValues({});
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('mr-http-warn-'),
    );
    if (dir == null) throw StateError('No temp dir');
    addTearDown(() => dir.delete(recursive: true));
    final store = await tester.runAsync(
      () => JournalStore.open(directory: dir),
    );
    if (store == null) throw StateError('No store');

    await tester.pumpWidget(
      MemoryTaker(
        store: store,
        passwords: DavPasswordStore(),
        mtPassword: '',
        currentVersion: '1.4.8',
      ),
    );
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('未加密的 http:// 地址'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('未加密的 http:// 地址'), findsOneWidget);
  });
}
