import 'dart:async';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'app.dart';
import 'data/app_version.dart';
import 'data/dav_password_store.dart';
import 'data/journal_store.dart';
import 'pages/recovery_page.dart';

export 'app.dart';
export 'controllers/sync_controller.dart';
export 'controllers/update_controller.dart';
export 'data/series_suggester.dart';
export 'logic/library_sort.dart';
export 'pages/bangumi_search_page.dart';
export 'pages/entry_editor.dart';
export 'pages/home/home_page.dart';
export 'pages/recovery_page.dart';
export 'pages/series_editor_page.dart';
export 'widgets/manual_drop_target.dart';
export 'widgets/partial_date_picker.dart';
export 'widgets/poster.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final passwords = DavPasswordStore();
  final currentVersion = (await PackageInfo.fromPlatform()).version;
  AppVersion.current = currentVersion;

  Future<void> launchMain(JournalStore store) async {
    final mtPassword =
        store.getString('mt.url').isNotEmpty &&
            store.getString('mt.autoSync') != 'false'
        ? await passwords.read('mt')
        : '';
    runApp(
      MemoryTaker(
        store: store,
        passwords: passwords,
        mtPassword: mtPassword,
        currentVersion: currentVersion,
      ),
    );
  }

  try {
    final store = await JournalStore.open();
    await launchMain(store);
  } on CorruptJournalException catch (error) {
    runApp(
      RecoveryApp(
        error: error,
        onRecovered: (recovered) => unawaited(launchMain(recovered)),
      ),
    );
  }
}
