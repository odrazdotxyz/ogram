import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/fake_core.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/phone/fake_phone_library.dart';
import 'package:ogram/photos/timeline_model.dart';

import 'fixtures.dart';

final now = DateTime(2026, 12, 3, 15, 0); // local time

TimelineModel model(List<TimelineEntry> entries, {bool partial = false}) {
  final core = FakeCore()
    ..timelineResult = Timeline(entries: entries, partial: partial);
  return TimelineModel(core: core, phone: FakePhoneLibrary(), now: () => now);
}

void main() {
  test('sections by day, newest first, with their labels', () async {
    final m = model([
      phoneOnly('a', DateTime(2026, 12, 3, 9)),
      phoneOnly('b', DateTime(2026, 12, 3, 14)),
      phoneOnly('c', DateTime(2026, 12, 2, 20)),
      phoneOnly('d', DateTime(2026, 11, 28, 10)),
      phoneOnly('e', DateTime(2025, 6, 1, 10)),
    ]);
    await m.refresh();
    expect(m.sections.map((s) => s.label), [
      'Today',
      'Yesterday',
      'Sat 28 Nov',
      'Sun 1 Jun 2025',
    ]);
    expect(m.sections.first.entries.map((e) => e.phone!.id), ['b', 'a']);
    expect(m.count, 5);
  });

  test('an entry without a time goes last, under "Undated"', () async {
    final m = model([
      const TimelineEntry(
        state: EntryState.phone,
        phone: Asset(
          id: 'x',
          name: 'x',
          folder: '',
          size: 1,
          taken: null,
          kind: Kind.image,
        ),
      ),
      phoneOnly('a', DateTime(2026, 12, 3, 9)),
    ]);
    await m.refresh();
    expect(m.sections.map((s) => s.label), ['Today', 'Undated']);
  });

  test('filters', () async {
    final t = DateTime(2026, 12, 3, 9);
    final m = model([
      phoneOnly('p', t),
      serverOnly('/s.jpg', t, favorite: true),
      both('b', '/b.jpg', t),
      archivedOnly('r', t),
      archivedOnly('back', t, restoredPath: '/back.jpg', favorite: true),
    ]);
    await m.refresh();
    String ids() => m.sections
        .expand((s) => s.entries)
        .map((e) => e.phone?.id ?? e.server?.path ?? e.archive!.id)
        .join(',');
    expect(ids().split(',')..sort(), ['/s.jpg', 'b', 'back', 'p', 'r']);
    expect(m.count, 5);
    m.show = Show.phone;
    expect(ids().split(',')..sort(), ['b', 'p']);
    m.show = Show.server;
    expect(ids().split(',')..sort(), ['/s.jpg', 'b', 'back']);
    m.favoritesOnly = true;
    expect(ids().split(',')..sort(), ['/s.jpg', 'back']);
    m.show = Show.all;
    expect(ids().split(',')..sort(), ['/s.jpg', 'back']);
    expect(m.count, 2);
  });

  test('an error keeps the last good timeline and says why', () async {
    final core = FakeCore()
      ..timelineResult = Timeline(
        entries: [phoneOnly('a', DateTime(2026, 12, 3))],
        partial: false,
      );
    final m = TimelineModel(
      core: core,
      phone: FakePhoneLibrary(),
      now: () => now,
    );
    await m.refresh();
    core.failWith = 'offline';
    await m.refresh();
    expect(m.count, 1);
    expect(m.error, 'offline');
    core.failWith = null;
    await m.refresh();
    expect(m.error, isNull);
  });

  test('the phone\'s assets are sent once per refresh', () async {
    final core = FakeCore();
    final phone = FakePhoneLibrary(assets: [asset('a', DateTime(2026))]);
    final m = TimelineModel(core: core, phone: phone, now: () => now);
    await m.refresh();
    expect(core.timelineCalls.single.single.id, 'a');
  });

  test('two refreshes at once: the later one wins', () async {
    final core = FakeCore();
    final m = TimelineModel(
      core: core,
      phone: FakePhoneLibrary(),
      now: () => now,
    );
    core.timelineResult = Timeline(
      entries: [phoneOnly('first', DateTime(2026, 12, 3))],
      partial: false,
    );
    final first = m.refresh();
    core.timelineResult = Timeline(
      entries: [phoneOnly('second', DateTime(2026, 12, 3))],
      partial: false,
    );
    final second = m.refresh();
    await Future.wait([first, second]);
    expect(m.sections.single.entries.single.phone!.id, 'second');
  });

  test(
    'a refresh during a slow one: no error, the later result, the earlier cancelled',
    () async {
      final core = FakeCore();
      final m = TimelineModel(
        core: core,
        phone: FakePhoneLibrary(),
        now: () => now,
      );
      final gate = Completer<void>();
      core.timelineDelay = gate.future;
      core.timelineResult = Timeline(
        entries: [phoneOnly('first', DateTime(2026, 12, 3))],
        partial: false,
      );
      final first = m.refresh();
      await Future<void>.delayed(Duration.zero);
      core.timelineResult = Timeline(
        entries: [phoneOnly('second', DateTime(2026, 12, 3))],
        partial: false,
      );
      final second = m.refresh();
      gate.complete();
      await Future.wait([first, second]);
      expect(m.error, isNull);
      expect(m.sections.single.entries.single.phone!.id, 'second');
      expect(core.calls.where((c) => c.startsWith('cancel:')), isNotEmpty);
    },
  );
}
