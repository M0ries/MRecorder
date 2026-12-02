import 'watch_entry.dart';

class ManualOrder {
  const ManualOrder({
    required this.itemKeys,
    required this.entryIds,
    required this.updatedAt,
  });

  final List<String> itemKeys;
  final List<String> entryIds;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() => {
    'itemKeys': itemKeys,
    'entryIds': entryIds,
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory ManualOrder.fromJson(Map<String, dynamic> json) => ManualOrder(
    itemKeys: (json['itemKeys'] as List? ?? const [])
        .whereType<String>()
        .toList(),
    entryIds: (json['entryIds'] as List? ?? const [])
        .whereType<String>()
        .toList(),
    updatedAt:
        DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  );
}

Map<String, ManualOrder> decodeManualOrders(dynamic raw) {
  if (raw is! Map) return {};
  final result = <String, ManualOrder>{};
  for (final item in raw.entries) {
    if (item.key is! String || item.value is! Map) continue;
    try {
      result[item.key as String] = ManualOrder.fromJson(
        Map<String, dynamic>.from(item.value as Map),
      );
    } catch (_) {
      // Ignore an individual damaged sort without losing the other modes.
    }
  }
  return result;
}

Map<String, dynamic> encodeManualOrders(Map<String, ManualOrder> orders) => {
  for (final item in orders.entries) item.key: item.value.toJson(),
};

Map<String, ManualOrder> remapManualOrderIds(
  Map<String, ManualOrder> orders,
  Map<String, String> idChanges,
) {
  if (idChanges.isEmpty) return orders;
  return {
    for (final item in orders.entries)
      item.key: ManualOrder(
        itemKeys: [
          for (final key in item.value.itemKeys)
            key.startsWith('e:')
                ? 'e:${idChanges[key.substring(2)] ?? key.substring(2)}'
                : key,
        ],
        entryIds: [for (final id in item.value.entryIds) idChanges[id] ?? id],
        updatedAt: item.value.updatedAt,
      ),
  };
}

/// Keeps existing custom positions and places new records by their date order.
List<T> applyManualOrder<T>(
  List<T> canonical,
  List<String> savedKeys,
  String Function(T) keyOf,
) {
  if (savedKeys.isEmpty) return canonical;
  final byKey = {for (final item in canonical) keyOf(item): item};
  final seen = <String>{};
  final keys = savedKeys
      .where((key) => byKey.containsKey(key) && seen.add(key))
      .toList();
  final present = keys.toSet();
  for (var i = 0; i < canonical.length; i++) {
    final key = keyOf(canonical[i]);
    if (!present.add(key)) continue;
    String? preceding;
    String? following;
    for (var j = i - 1; j >= 0; j--) {
      final candidate = keyOf(canonical[j]);
      if (keys.contains(candidate)) {
        preceding = candidate;
        break;
      }
    }
    if (preceding == null) {
      for (var j = i + 1; j < canonical.length; j++) {
        final candidate = keyOf(canonical[j]);
        if (keys.contains(candidate)) {
          following = candidate;
          break;
        }
      }
    }
    if (preceding != null) {
      keys.insert(keys.indexOf(preceding) + 1, key);
    } else if (following != null) {
      keys.insert(keys.indexOf(following), key);
    } else {
      keys.add(key);
    }
  }
  return [for (final key in keys) byKey[key]!];
}

class SortPlacement {
  const SortPlacement({
    required this.key,
    required this.date,
    required this.precision,
    this.watching = false,
    this.locked = false,
  });

  final String key;
  final DateTime? date;
  final DatePrecision precision;
  final bool watching;
  final bool locked;

  bool get draggable =>
      !locked && (date == null || precision != DatePrecision.day);
}

List<String>? movedOrder(
  List<SortPlacement> placements,
  String source,
  String target, {
  required bool after,
  required bool pinWatching,
}) {
  final byKey = {for (final item in placements) item.key: item};
  final moving = byKey[source];
  if (moving == null ||
      !moving.draggable ||
      !byKey.containsKey(target) ||
      source == target) {
    return null;
  }
  final keys = placements.map((item) => item.key).toList()..remove(source);
  keys.insert(keys.indexOf(target) + (after ? 1 : 0), source);
  final index = keys.indexOf(source);
  if (pinWatching) {
    if (moving.watching &&
        keys.take(index).any((key) => !byKey[key]!.watching)) {
      return null;
    }
    if (!moving.watching &&
        keys.skip(index + 1).any((key) => byKey[key]!.watching)) {
      return null;
    }
  }
  return keys;
}
