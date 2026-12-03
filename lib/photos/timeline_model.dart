import 'package:flutter/foundation.dart';

import '../core/core.dart';
import '../phone/phone_library.dart';

/// Which pictures the Photos tab shows.
enum Show { all, phone, server }

/// One day of the timeline.
class DaySection {
  const DaySection({
    required this.day,
    required this.label,
    required this.entries,
  });

  /// The local date (midnight), or null for pictures without a time.
  final DateTime? day;
  final String label;
  final List<TimelineEntry> entries;
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// "Today", "Yesterday", "Sat 28 Nov", or "Sun 1 Jun 2025" in another year.
String dayLabel(DateTime day, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  final base =
      '${_weekdays[day.weekday - 1]} ${day.day} ${_months[day.month - 1]}';
  return day.year == now.year ? base : '$base ${day.year}';
}

/// The merged timeline of the phone and the server, filtered and grouped by
/// day. A later refresh replaces an earlier one's result.
class TimelineModel extends ChangeNotifier {
  TimelineModel({
    required this.core,
    required this.phone,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Core core;
  final PhoneLibrary phone;
  final DateTime Function() _now;

  List<TimelineEntry> _all = const [];
  PhoneAccess access = PhoneAccess.granted;
  bool partial = false;
  bool loading = false;

  /// What went wrong at the last refresh: a core code, "phone" (the phone's
  /// pictures could not be read) or "other"; null when nothing did.
  String? error;
  int _generation = 0;

  /// Changes after each refresh that brought a timeline (the Library listens
  /// to it, not to the filters).
  final ValueNotifier<int> loaded = ValueNotifier(0);

  Show _show = Show.all;
  bool _favoritesOnly = false;
  List<DaySection>? _sections;

  Show get show => _show;
  set show(Show s) {
    _show = s;
    _sections = null;
    notifyListeners();
  }

  bool get favoritesOnly => _favoritesOnly;
  set favoritesOnly(bool v) {
    _favoritesOnly = v;
    _sections = null;
    notifyListeners();
  }

  /// Every entry, unfiltered (the Library counts from it).
  List<TimelineEntry> get all => _all;

  /// Reads the phone and asks the core; notifies once, when done. A failure
  /// of the phone's side still shows the server's pictures (error "phone"); a
  /// failure of the core keeps the last good timeline (error: its code).
  Future<void> refresh() async {
    final gen = ++_generation;
    // Each refresh is its own operation: the core runs one call per name, and
    // the earlier refresh's answer would be thrown away anyway.
    if (gen > 1) core.cancel('timeline-${gen - 1}').ignore();
    loading = true;
    String? phoneError;
    var a = PhoneAccess.denied;
    var assets = const <Asset>[];
    try {
      a = await phone.access();
      assets = await phone.assets();
    } catch (_) {
      phoneError = 'phone';
    }
    try {
      final t = await core.timeline(assets, op: 'timeline-$gen');
      if (gen != _generation) return;
      access = a;
      _all = t.entries;
      partial = t.partial;
      error = phoneError;
      loaded.value++;
    } on CoreException catch (e) {
      if (gen != _generation) return;
      error = e.code;
    } catch (_) {
      if (gen != _generation) return;
      error = 'other';
    } finally {
      if (gen == _generation) {
        loading = false;
        _sections = null;
        notifyListeners();
      }
    }
  }

  bool _shown(TimelineEntry e) {
    final inShow = switch (_show) {
      Show.all => true,
      Show.phone => e.phone != null,
      Show.server =>
        e.server != null ||
            (e.archive != null && e.archive!.restoredPath.isNotEmpty),
    };
    return inShow && (!_favoritesOnly || e.favorite);
  }

  List<DaySection> get sections => _sections ??= _group();

  int get count => sections.fold(0, (n, s) => n + s.entries.length);

  List<DaySection> _group() {
    final now = _now();
    final byDay = <DateTime?, List<TimelineEntry>>{};
    for (final e in _all.where(_shown)) {
      final w = e.when?.toLocal();
      final day = w == null ? null : DateTime(w.year, w.month, w.day);
      (byDay[day] ??= []).add(e);
    }
    final days = byDay.keys.whereType<DateTime>().toList()
      ..sort((a, b) => b.compareTo(a));
    final out = [
      for (final d in days)
        DaySection(
          day: d,
          label: dayLabel(d, now),
          entries: byDay[d]!..sort((a, b) => b.when!.compareTo(a.when!)),
        ),
    ];
    if (byDay.containsKey(null)) {
      out.add(DaySection(day: null, label: 'Undated', entries: byDay[null]!));
    }
    return out;
  }
}
