// The JSON contract with the core: its golden files (core/mobile/testdata) must
// decode with the app's models. A field renamed on either side fails here.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/models.dart';

dynamic golden(String name) =>
    jsonDecode(File('core/mobile/testdata/$name').readAsStringSync());

void main() {
  test('timeline.json', () {
    final t = Timeline.fromJson(golden('timeline.json'));
    expect(t.partial, isTrue);
    expect(t.entries, hasLength(2));
    final both = t.entries[0];
    expect(both.state, EntryState.both);
    expect(both.confirmed, isTrue);
    expect(both.phone!.id, 'A');
    expect(both.phone!.taken, DateTime.utc(2026, 11, 30, 10));
    expect(both.phone!.kind, Kind.image);
    expect(both.server!.path, '/Pictures/IMG_1.jpg');
    expect(both.server!.favorite, isTrue);
    expect(both.server!.etag, 'e1');
    final arch = t.entries[1];
    expect(arch.state, EntryState.archived);
    expect(arch.archive!.originalPath, '/Pictures/old.jpg');
    expect(arch.phone, isNull);
  });

  test('server.json', () {
    final s = Server.fromJson(golden('server.json'));
    expect(s.adapter, 'nextcloud');
    expect(s.url, 'https://cloud.example.org');
    expect(s.ownerId, 'alice');
  });

  test('folders.json', () {
    final f = Folder.listFromJson(golden('folders.json'));
    expect(f.map((x) => x.path), ['/Photos/Alps', '/Photos/Trips']);
  });

  test('backup.json', () {
    final b = BackupResult.fromJson(golden('backup.json'));
    expect(b.serverPath, '/Photos/ogram/2026/11/IMG_1.jpg');
    expect(b.renamed, isTrue);
    expect(b.skipped, isFalse);
  });

  test('trash.json', () {
    final items = TrashItem.listFromJson(golden('trash.json'));
    expect(items.single.deleted, DateTime.utc(2026, 11, 30, 11));
  });

  test('status.json', () {
    final s = SyncStatus.fromJson(golden('status.json'));
    expect(s.stopped, 'budget');
    expect(s.left, 3);
  });

  test('settings.json', () {
    final s = SyncSettings.fromJson(golden('settings.json'));
    expect(s.wifiOnly, isTrue);
    expect(s.base, '/Photos/ogram');
    expect(s.trashDays, 30);
    expect(s.folders, isEmpty);
  });

  test('an asset is sent with the core\'s field names', () {
    final phone = (golden('timeline.json')['entries'][0]['phone'] as Map)
        .cast<String, dynamic>();
    final a = Asset.fromJson(phone);
    expect(a.toJson(), phone);
  });

  test('a missing field is an error, not a silent default', () {
    final raw = Map<String, dynamic>.from(golden('server.json'))..remove('url');
    expect(() => Server.fromJson(raw), throwsFormatException);
  });
}
