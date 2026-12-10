import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/fake_core.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/phone/fake_phone_library.dart';
import 'package:ogram/phone/phone_library.dart';
import 'package:ogram/photos/photo_tile.dart';
import 'package:ogram/services.dart';

import '../photos/fixtures.dart';

/// A valid 4 × 3 PNG (red).
final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAQAAAADCAIAAAA7ljmRAAAAEElEQVR4nGP4z8AARww4OQD1MQv1NXv7ggAAAABJRU5ErkJggg==',
);

/// Another valid PNG (2 × 2, blue), to tell a thumbnail from the picture.
final thumbPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAD0lEQVR4nGNgYPgPRmAKABf2A/1+6zfzAAAAAElFTkSuQmCC',
);

/// A third valid PNG (3 × 3, green): the viewer's large thumbnail.
final largeThumbPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAMAAAADCAIAAADZSiLoAAAAD0lEQVR4nGNgOMEARVhYAGmWBwm+B8cVAAAAAElFTkSuQmCC',
);

final t0 = DateTime.now().subtract(const Duration(hours: 1));

/// [n] minutes before [t0], so a list is in the timeline's order.
DateTime at(int n) => t0.subtract(Duration(minutes: n));

PhoneDetails picture({int width = 4, int height = 3, String id = '1'}) =>
    PhoneDetails(
      uri: 'content://media/external/images/media/$id',
      mime: 'image/jpeg',
      width: width,
      height: height,
      folderPath: 'DCIM/Camera',
    );

PhoneDetails video({String id = '9', int seconds = 65}) => PhoneDetails(
  uri: 'content://media/external/video/media/$id',
  mime: 'video/mp4',
  width: 1920,
  height: 1080,
  folderPath: 'DCIM/Camera',
  duration: Duration(seconds: seconds),
);

TimelineEntry phoneVideo(String id, DateTime t) => TimelineEntry(
  state: EntryState.phone,
  phone: asset(id, t, kind: Kind.video),
);

/// Services whose timeline is [entries] and whose phone knows every phone
/// copy among them (a picture: [png] as its picture; a video: [video], with
/// [png] as its first frame).
Services viewerServices(List<TimelineEntry> entries) {
  final core = FakeCore()
    ..timelineResult = Timeline(entries: entries, partial: false);
  final phone = FakePhoneLibrary(assets: [for (final e in entries) ?e.phone])
    ..thumbnailBytes = thumbPng;
  for (final e in entries) {
    final a = e.phone;
    if (a == null) continue;
    if (a.kind == Kind.video) {
      phone.detailsById[a.id] = video(id: a.id);
      phone.frames[a.id] = png;
    } else {
      phone.detailsById[a.id] = picture(id: a.id);
      phone.pictures[a.id] = png;
    }
  }
  return Services.fake(core: core, phone: phone);
}

FakePhoneLibrary fakePhone(Services s) => s.phone as FakePhoneLibrary;

FakeCore fakeCore(Services s) => s.core as FakeCore;

Finder tileOf(TimelineEntry e) => find.byKey(ValueKey(PhotoTile.keyOf(e)));

Finder pageOf(TimelineEntry e) =>
    find.byKey(ValueKey('page:${PhotoTile.keyOf(e)}'));

/// Lets real image decoding finish, then settles.
Future<void> settleImages(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  }
}

Uint8List bytesOf(Image image) {
  var p = image.image;
  if (p is ResizeImage) p = p.imageProvider;
  return (p as MemoryImage).bytes;
}
