import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';

import '../model/watch_entry.dart';
import '../model/manual_order.dart';

class JournalStore extends ChangeNotifier {
  JournalStore(this._prefs, this._file);
  final SharedPreferences _prefs;
  final File _file;
  final Map<String, WatchEntry> _entries = {};
  final Map<String, ManualOrder> _manualOrders = {};
  Future<void> _pendingSave = Future<void>.value();

  static Future<JournalStore> open({Directory? directory}) async {
    final base = directory ?? await getApplicationSupportDirectory();
    await base.create(recursive: true);
    final store = JournalStore(
      await SharedPreferences.getInstance(),
      File('${base.path}${Platform.pathSeparator}mt_records_v1.json'),
    );
    String? raw;
    if (await store._file.exists()) {
      raw = await store._file.readAsString();
    } else {
      raw = store._prefs.getString('mt.entries.v1');
    }
    if (raw != null) {
      try {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        for (final value in data['entries'] as List? ?? const []) {
          final entry = WatchEntry.fromJson(
            Map<String, dynamic>.from(value as Map),
          );
          store._entries[entry.id] = entry;
        }
        store._manualOrders.addAll(decodeManualOrders(data['manualOrders']));
      } catch (_) {
        final backup = File('${store._file.path}.bak');
        if (await backup.exists()) {
          final recovered = await backup.readAsString();
          final data = jsonDecode(recovered) as Map<String, dynamic>;
          for (final value in data['entries'] as List? ?? const []) {
            final entry = WatchEntry.fromJson(
              Map<String, dynamic>.from(value as Map),
            );
            store._entries[entry.id] = entry;
          }
          store._manualOrders.addAll(decodeManualOrders(data['manualOrders']));
          await store._file.writeAsString(recovered, flush: true);
        } else {
          rethrow;
        }
      }
    }
    return store;
  }

  List<WatchEntry> get entries =>
      _entries.values.where((e) => !e.deleted).toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  List<WatchEntry> get allEntries => _entries.values.toList();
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
    if (changed) await _save();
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

  Future<void> put(WatchEntry entry) async {
    _entries[entry.id] = entry;
    await _save();
  }

  Future<void> putAll(Iterable<WatchEntry> entries) async {
    for (final entry in entries) {
      _entries[entry.id] = entry;
    }
    await _save();
  }

  Future<void> remove(String id) async {
    final entry = _entries[id];
    if (entry == null) return;
    _entries[id] = entry.copyWith(deleted: true);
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
        final backups = await _file.parent
            .list()
            .where(
              (item) =>
                  item is File &&
                  item.path.startsWith('${_file.path}.before-') &&
                  item.path.endsWith('.bak'),
            )
            .cast<File>()
            .toList();
        backups.sort((a, b) => b.path.compareTo(a.path));
        for (final old in backups.skip(7)) {
          await old.delete();
        }
      }
      await _file.copy('${_file.path}.bak');
    }
    if (Platform.isWindows && await _file.exists()) {
      await _file.delete();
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
