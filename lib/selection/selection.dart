import 'package:flutter/foundation.dart';

import '../core/models.dart';
import '../photos/photo_tile.dart';

/// The pictures picked with a long-press, by [PhotoTile.keyOf]. A selection
/// is active while one is picked.
class Selection extends ChangeNotifier {
  final Set<String> _keys = {};

  /// A picture with a phone or a server copy: one that can be deleted. An
  /// archive-only one belongs to the Archive tab.
  static bool selectable(TimelineEntry e) =>
      e.phone != null || e.server != null;

  bool get active => _keys.isNotEmpty;

  int get count => _keys.length;

  bool contains(TimelineEntry e) => _keys.contains(PhotoTile.keyOf(e));

  void toggle(TimelineEntry e) {
    if (!selectable(e)) return;
    final k = PhotoTile.keyOf(e);
    if (!_keys.remove(k)) _keys.add(k);
    notifyListeners();
  }

  void clear() {
    if (_keys.isEmpty) return;
    _keys.clear();
    notifyListeners();
  }

  /// After a refresh: what is no longer there is no longer selected.
  void keepOnly(Iterable<TimelineEntry> present) {
    final there = {for (final e in present) PhotoTile.keyOf(e)};
    final before = _keys.length;
    _keys.retainAll(there);
    if (_keys.length != before) notifyListeners();
  }

  /// The selected pictures among [shown], in its order.
  List<TimelineEntry> pick(Iterable<TimelineEntry> shown) => [
    for (final e in shown)
      if (contains(e)) e,
  ];
}
