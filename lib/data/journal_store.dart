import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../model/manual_order.dart';
import '../model/watch_entry.dart';

class CorruptJournalException implements Exception {
  const CorruptJournalException({
    required this.directory,
    required this.corruptedFile,
    required this.cause,
  });

  final Directory directory;
  final File corruptedFile;
  final Object cause;

  @override
  String toString() =>
      '本地记录文件无法读取（已保留为 ${corruptedFile.path}）：$cause';
}

class JournalStore extends ChangeNotifier {
  JournalStore(this._prefs, this._file);
  final SharedPreferences _prefs;
  final File _file;
  final Map<String, WatchEntry> _entries = {};
  final Map<String, ManualOrder> _manualOrders = {};
  List<WatchEntry>? _cachedEntries;
  List<WatchEntry>? _cachedAllEntries;
  int _revision = 0;
  Future<void> _pendingSave = Future<void>.value();

  Directory get storageDirectory => _file.parent;
  int get revision => _revision;

  void _invalidateCache() {
    _cachedEntries = null;
    _cachedAllEntries = null;
    _revision++;
  }

  static Future<List<File>> _dailyBackups(File mainFile) async {
    if (!await mainFile.parent.exists()) return const [];
    final prefix = '${mainFile.path}.before-';
    final backups = await mainFile.parent
        .list()
        .where(
          (item) =>
              item is File &&
              item.path.startsWith(prefix) &&
              item.path.endsWith('.bak'),
        )
        .cast<File>()
        .toList();
    backups.sort((a, b) => b.path.compareTo(a.path));
    return backups;
  }

  void _loadRaw(String raw) {
    final parsedEntries = <String, WatchEntry>{};
    final data = jsonDecode(raw) as Map<String, dynamic>;
    for (final value in data['entries'] as List? ?? const []) {
      final entry = WatchEntry.fromJson(
        Map<String, dynamic>.from(value as Map),
      );
      parsedEntries[entry.id] = entry;
    }
    final parsedOrders = decodeManualOrders(data['manualOrders']);
    _entries
      ..clear()
      ..addAll(parsedEntries);
    _manualOrders
      ..clear()
      ..addAll(parsedOrders);
    _invalidateCache();
  }

  static Future<JournalStore> open({
    Directory? directory,
    bool resetIfCorrupt = false,
  }) async {
    final base = directory ?? await getApplicationSupportDirectory();
    await base.create(recursive: true);
    final mainFile = File(
      '${base.path}${Platform.pathSeparator}mt_records_v1.json',
    );
    final store = JournalStore(await SharedPreferences.getInstance(), mainFile);

    if (resetIfCorrupt) {
      await store._save();
      return store;
    }

    final tmpFile = File('${mainFile.path}.tmp');
    final bakFile = File('${mainFile.path}.bak');
    final daily = await _dailyBackups(mainFile);
    final candidates = <File>[
      if (await mainFile.exists()) mainFile,
      if (await tmpFile.exists()) tmpFile,
      if (await bakFile.exists()) bakFile,
      ...daily,
    ];

    if (candidates.isEmpty) {
      final legacy = store._prefs.getString('mt.entries.v1');
      if (legacy != null) {
        store._loadRaw(legacy);
      }
      return store;
    }

    Object? firstError;
    for (final candidate in candidates) {
      try {
        final raw = await candidate.readAsString();
        store._loadRaw(raw);
        if (candidate.path != mainFile.path) {
          final promoteTmp = File('${mainFile.path}.recover.tmp');
          await promoteTmp.writeAsString(raw, flush: true);
          await promoteTmp.rename(mainFile.path);
          if (candidate.path == tmpFile.path && await tmpFile.exists()) {
            try {
              await tmpFile.delete();
            } catch (_) {}
          }
        }
        return store;
      } catch (error) {
        firstError ??= error;
        store._entries.clear();
        store._manualOrders.clear();
        store._invalidateCache();
      }
    }

    final stamp = DateTime.now()
        .toUtc()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    final preserved = File(
      '${base.path}${Platform.pathSeparator}mt_records_v1.corrupt-$stamp.json',
    );
    final source = await mainFile.exists() ? mainFile : candidates.first;
    await source.copy(preserved.path);
    if (await mainFile.exists()) {
      await mainFile.delete();
    }
    throw CorruptJournalException(
      directory: base,
      corruptedFile: preserved,
      cause: firstError ?? const FormatException('记录文件损坏'),
    );
  }

  List<WatchEntry> get entries => _cachedEntries ??= List.unmodifiable(
    _entries.values.where((e) => !e.deleted).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)),
  );

  List<WatchEntry> get allEntries =>
      _cachedAllEntries ??= List.unmodifiable(_entries.values.toList());
  Map<String, ManualOrder> get manualOrders => Map.unmodifiable(_manualOrders);
  ManualOrder? manualOrder(String mode) => _manualOrders[mode];

  Future<void> putManualOrder(
    String mode, {
    required List<String> itemKeys,
    required List<String> entryIds,
  }) async {
    final previous = _manualOrders[mode]?.updatedAt;
    final now = DateTime.now().toUtc();
    _manualOrders[mode] = ManualOrder(
      itemKeys: List.of(itemKeys),
      entryIds: List.of(entryIds),
      updatedAt: previous != null && !now.isAfter(previous)
          ? previous.add(const Duration(microseconds: 1))
          : now,
    );
    _invalidateCache();
    await _save();
  }

  Future<void> mergeManualOrders(Map<String, ManualOrder> incoming) async {
    var changed = false;
    for (final item in incoming.entries) {
      final old = _manualOrders[item.key];
      if (old == null ||
          item.value.updatedAt.isAfter(old.updatedAt) ||
          (item.value.updatedAt.isAtSameMomentAs(old.updatedAt) &&
              jsonEncode(item.value.toJson())
                      .compareTo(jsonEncode(old.toJson())) >
                  0)) {
        _manualOrders[item.key] = item.value;
        changed = true;
      }
    }
    if (changed) {
      _invalidateCache();
      await _save();
    }
  }

  Future<void> clearManualOrders() async {
    if (_manualOrders.isEmpty) return;
    final now = DateTime.now().toUtc();
    for (final mode in _manualOrders.keys.toList()) {
      final previous = _manualOrders[mode]!.updatedAt;
      _manualOrders[mode] = ManualOrder(
        itemKeys: const [],
        entryIds: const [],
        updatedAt: now.isAfter(previous)
            ? now
            : previous.add(const Duration(microseconds: 1)),
      );
    }
    _invalidateCache();
    await _save();
  }

  Future<void> replaceManualOrders(Map<String, ManualOrder> incoming) async {
    final modes = {..._manualOrders.keys, ...incoming.keys};
    if (modes.isEmpty) return;
    var clock = DateTime.now().toUtc();
    for (final mode in modes) {
      final previous = _manualOrders[mode]?.updatedAt;
      final imported = incoming[mode];
      if (previous != null && !clock.isAfter(previous)) {
        clock = previous.add(const Duration(microseconds: 1));
      }
      if (imported != null && !clock.isAfter(imported.updatedAt)) {
        clock = imported.updatedAt.add(const Duration(microseconds: 1));
      }
      _manualOrders[mode] = ManualOrder(
        itemKeys: imported?.itemKeys ?? const [],
        entryIds: imported?.entryIds ?? const [],
        updatedAt: clock,
      );
      clock = clock.add(const Duration(microseconds: 1));
    }
    _invalidateCache();
    await _save();
  }

  WatchEntry? byId(String id) => _entries[id];
  WatchEntry? byBangumiId(int id, {bool includeDeleted = false}) {
    for (final item in _entries.values) {
      if ((includeDeleted || !item.deleted) && item.bangumiId == id) {
        return item;
      }
    }
    return null;
  }

  static WatchEntry _clampFutureTimestamp(WatchEntry entry) {
    final maxAllowed = DateTime.now().toUtc().add(const Duration(minutes: 5));
    if (entry.updatedAt.isAfter(maxAllowed)) {
      return entry.copyWith(updatedAt: DateTime.now().toUtc());
    }
    return entry;
  }

  Future<void> put(WatchEntry entry) async {
    final normalized = _clampFutureTimestamp(entry);
    _entries[normalized.id] = normalized;
    _invalidateCache();
    notifyListeners();
    await _save();
  }

  Future<void> putAll(Iterable<WatchEntry> entries) async {
    for (final entry in entries) {
      final normalized = _clampFutureTimestamp(entry);
      _entries[normalized.id] = normalized;
    }
    _invalidateCache();
    notifyListeners();
    await _save();
  }

  Future<void> remove(String id) async {
    final entry = _entries[id];
    if (entry == null) return;
    _entries[id] = entry.copyWith(deleted: true);
    _invalidateCache();
    notifyListeners();
    await _save();
  }

  Future<void> _save() {
    final next = _pendingSave
        .catchError((Object _) {})
        .then((_) => _writeSnapshot());
    _pendingSave = next;
    return next;
  }

  Future<void> _writeSnapshot() async {
    final temporary = File('${_file.path}.tmp');
    await temporary.writeAsString(
      jsonEncode({
        'schemaVersion': 1,
        'entries': _entries.values.map((entry) => entry.toJson()).toList(),
        'manualOrders': encodeManualOrders(_manualOrders),
      }),
      flush: true,
    );
    if (await _file.exists()) {
      final day = DateTime.now().toUtc().toIso8601String().substring(0, 10);
      final daily = File('${_file.path}.before-$day.bak');
      if (!await daily.exists()) {
        await _file.copy(daily.path);
        final backups = await _dailyBackups(_file);
        for (final old in backups.skip(7)) {
          await old.delete();
        }
      }
      await _file.copy('${_file.path}.bak');
    }
    await temporary.rename(_file.path);
    notifyListeners();
  }

  String getString(String key) => _prefs.getString(key) ?? '';
  Future<void> setString(String key, String value) async {
    final ok = await _prefs.setString(key, value);
    if (!ok) throw StateError('Settings save failed');
    notifyListeners();
  }
}
