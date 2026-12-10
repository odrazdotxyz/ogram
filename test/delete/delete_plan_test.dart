import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/delete/delete_plan.dart';
import 'package:ogram/photos/timeline_model.dart';

import '../photos/fixtures.dart';

void main() {
  final t = DateTime.utc(2026, 12, 1);
  final p = phoneOnly('p', t);
  final s = serverOnly('/s.jpg', t);
  final b = both('b', '/b.jpg', t);
  final r = archivedOnly('r', t);

  List<String> paths(DeletePlan d) => d.server.map((f) => f.path).toList();

  test('the view says which copy', () {
    expect(scopeOf(Show.all), DeleteScope.all);
    expect(scopeOf(Show.phone), DeleteScope.phone);
    expect(scopeOf(Show.server), DeleteScope.server);
  });

  test('Phone: only phone copies', () {
    final d = planDelete([p, s, b], DeleteScope.phone);
    expect(d.phoneIds, ['p', 'b']);
    expect(d.server, isEmpty);
    expect(d.needsAsking, isFalse);
  });

  test('Server: only server copies', () {
    final d = planDelete([p, s, b], DeleteScope.server);
    expect(d.phoneIds, isEmpty);
    expect(paths(d), ['/s.jpg', '/b.jpg']);
  });

  test('All, each with one copy: that copy, without asking', () {
    final d = planDelete([p, s, r], DeleteScope.all);
    expect(d.phoneIds, ['p']);
    expect(paths(d), ['/s.jpg']);
    expect(d.bothCount, 0);
    expect(d.needsAsking, isFalse);
  });

  test('All, one on both: asks, and the answer goes for it', () {
    expect(planDelete([p, b], DeleteScope.all).needsAsking, isTrue);
    expect(planDelete([p, b], DeleteScope.all).bothCount, 1);
    final phone = planDelete([p, s, b], DeleteScope.all, copies: Copies.phone);
    expect(phone.phoneIds, ['p', 'b']);
    expect(paths(phone), ['/s.jpg']);
    final server = planDelete(
      [p, s, b],
      DeleteScope.all,
      copies: Copies.server,
    );
    expect(server.phoneIds, ['p']);
    expect(paths(server), ['/s.jpg', '/b.jpg']);
    final both2 = planDelete([p, s, b], DeleteScope.all, copies: Copies.both);
    expect(both2.phoneIds, ['p', 'b']);
    expect(paths(both2), ['/s.jpg', '/b.jpg']);
  });

  test('an archive-only picture is never in a plan', () {
    final d = planDelete([r], DeleteScope.all);
    expect(d.phoneIds, isEmpty);
    expect(d.server, isEmpty);
    expect(d.isEmpty, isTrue);
  });
}
