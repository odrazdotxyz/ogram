import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/selection/selection.dart';

import '../photos/fixtures.dart';

void main() {
  final t = DateTime.utc(2026, 12, 1);
  final p = phoneOnly('p', t);
  final s = serverOnly('/s.jpg', t);
  final b = both('b', '/b.jpg', t);
  final r = archivedOnly('r', t);

  test('a tap toggles; the first one starts a selection', () {
    final sel = Selection();
    expect(sel.active, isFalse);
    sel.toggle(p);
    expect(sel.active, isTrue);
    expect(sel.count, 1);
    expect(sel.contains(p), isTrue);
    sel.toggle(p);
    expect(sel.active, isFalse);
  });

  test('an archive-only picture cannot be selected', () {
    final sel = Selection();
    expect(Selection.selectable(r), isFalse);
    expect(Selection.selectable(s), isTrue);
    sel.toggle(r);
    expect(sel.active, isFalse);
  });

  test('keepOnly drops what is gone, and tells', () {
    final sel = Selection()
      ..toggle(p)
      ..toggle(s);
    var told = 0;
    sel.addListener(() => told++);
    sel.keepOnly([s, b]);
    expect(sel.contains(p), isFalse);
    expect(sel.count, 1);
    expect(told, 1);
    sel.keepOnly([b]);
    expect(sel.active, isFalse);
    sel.keepOnly([b]); // nothing changed
    expect(told, 2);
  });

  test('pick keeps the order shown', () {
    final sel = Selection()
      ..toggle(b)
      ..toggle(p);
    expect(sel.pick([p, s, b]), [p, b]);
  });

  test('clear ends the selection', () {
    final sel = Selection()..toggle(p);
    sel.clear();
    expect(sel.active, isFalse);
  });
}
