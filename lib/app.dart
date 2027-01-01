import 'dart:io';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';

import 'data/dav_password_store.dart';
import 'data/journal_store.dart';
import 'logic/library_sort.dart';
import 'pages/home/home_page.dart';

class MemoryTaker extends StatelessWidget {
  const MemoryTaker({
    super.key,
    required this.store,
    required this.passwords,
    required this.mtPassword,
    required this.currentVersion,
  });
  final JournalStore store;
  final DavPasswordStore passwords;
  final String mtPassword;
  final String currentVersion;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final accent = accentFor(store.getString('appearance.accent'));
      final mode = switch (store.getString('appearance.themeMode')) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      final oled = store.getString('appearance.oled') == 'true';
      final systemFont = store.getString('appearance.systemFont') == 'true';
      ThemeData theme(ColorScheme scheme) {
        final dark = scheme.brightness == Brightness.dark;
        final background = dark
            ? oled
                  ? Colors.black
                  : const Color(0xFF17191D)
            : Color.lerp(const Color(0xFFF7F8FC), accent, 0.045)!;
        return ThemeData(
          useMaterial3: true,
          colorScheme: scheme,
          fontFamily: systemFont
              ? (Platform.isMacOS || Platform.isIOS
                    ? '.AppleSystemUIFont'
                    : 'Segoe UI')
              : null,
          scaffoldBackgroundColor: background,
          appBarTheme: AppBarTheme(
            backgroundColor: background,
            surfaceTintColor: Colors.transparent,
          ),
          inputDecorationTheme: InputDecorationTheme(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
          ),
          cardTheme: CardThemeData(
            elevation: 0,
            color: dark
                ? (oled ? const Color(0xFF111111) : const Color(0xFF24262B))
                : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        );
      }

      return DynamicColorBuilder(
        builder: (lightDynamic, darkDynamic) => MaterialApp(
          title: 'MRecorder',
          debugShowCheckedModeBanner: false,
          themeMode: mode,
          theme: theme(
            store.getString('appearance.dynamicColor') == 'true' &&
                    lightDynamic != null
                ? lightDynamic
                : ColorScheme.fromSeed(seedColor: accent),
          ),
          darkTheme: theme(
            store.getString('appearance.dynamicColor') == 'true' &&
                    darkDynamic != null
                ? darkDynamic
                : ColorScheme.fromSeed(
                    seedColor: accent,
                    brightness: Brightness.dark,
                  ),
          ),
          home: HomePage(
            store: store,
            passwords: passwords,
            initialMtPassword: mtPassword,
            currentVersion: currentVersion,
          ),
        ),
      );
    },
  );
}
