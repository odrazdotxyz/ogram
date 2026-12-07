import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/models.dart';
import 'package:ogram/phone/channel_phone_library.dart';
import 'package:ogram/phone/fake_phone_library.dart';
import 'package:ogram/phone/phone_library.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('xyz.odraz.ogram/media');
  final calls = <MethodCall>[];

  void answer(Object? Function(MethodCall call) f) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return f(call);
        });
  }

  setUp(calls.clear);

  test('the phone\'s assets are the core\'s assets', () async {
    answer(
      (c) => switch (c.method) {
        'access' => 'granted',
        'assets' =>
          '[{"id":"31","name":"IMG_1.jpg","folder":"Camera","size":2048,'
              '"taken":"2026-11-30T10:00:00Z","kind":"image"},'
              '{"id":"32","name":"clip.mp4","folder":"Camera","size":9000,"taken":"","kind":"video"}]',
        _ => null,
      },
    );
    final assets = await ChannelPhoneLibrary().assets();
    expect(assets.map((a) => a.id), ['31', '32']);
    expect(assets[0].size, 2048);
    expect(assets[0].taken, DateTime.utc(2026, 11, 30, 10));
    expect(assets[1].kind, Kind.video);
    expect(assets[1].taken, isNull);
  });

  test('denied: no assets, no error, the list is not asked for', () async {
    answer(
      (c) => c.method == 'access'
          ? 'denied'
          : throw PlatformException(code: 'denied'),
    );
    final lib = ChannelPhoneLibrary();
    expect(await lib.access(), PhoneAccess.denied);
    expect(await lib.assets(), isEmpty);
    expect(await lib.folders(), isEmpty);
    expect(calls.map((c) => c.method), isNot(contains('assets')));
  });

  test('limited access is reported as limited', () async {
    answer((c) => c.method == 'access' ? 'limited' : '[]');
    expect(await ChannelPhoneLibrary().access(), PhoneAccess.limited);
  });

  test('folders: Camera first, then by name, with counts', () async {
    answer(
      (c) => switch (c.method) {
        'access' => 'granted',
        'folders' =>
          '[{"id":"b2","name":"Screenshots","count":140},{"id":"b1","name":"Camera","count":812},'
              '{"id":"b3","name":"alps","count":3}]',
        _ => null,
      },
    );
    final f = await ChannelPhoneLibrary().folders();
    expect(f.map((x) => '${x.name}:${x.count}'), [
      'Camera:812',
      'alps:3',
      'Screenshots:140',
    ]);
  });

  test('a thumbnail is bytes; a missing one is null', () async {
    answer(
      (c) => c.arguments['id'] == '31' ? Uint8List.fromList([1, 2]) : null,
    );
    final lib = ChannelPhoneLibrary();
    expect(await lib.thumbnail('31', 256), [1, 2]);
    expect(await lib.thumbnail('99', 256), isNull);
    expect(calls.first.arguments, {'id': '31', 'edge': 256});
  });

  test('the fake answers as the real one', () async {
    final fake = FakePhoneLibrary(
      access: PhoneAccess.limited,
      assets: [
        Asset(
          id: '1',
          name: 'a.jpg',
          folder: 'Camera',
          size: 1,
          taken: DateTime.utc(2026),
          kind: Kind.image,
        ),
      ],
    );
    expect(await fake.access(), PhoneAccess.limited);
    expect(await fake.assets(), hasLength(1));
    expect(await fake.folders(), [
      isA<PhoneFolder>().having((f) => f.count, 'count', 1),
    ]);
    fake.accessValue = PhoneAccess.denied;
    expect(await fake.assets(), isEmpty);
  });

  test('details parse, and null for a gone picture', () async {
    Object? reply =
        '{"uri":"content://media/external/images/media/7","mime":"image/jpeg",'
        '"width":4032,"height":3024,"folderPath":"DCIM/Camera"}';
    answer((c) => reply);
    final lib = ChannelPhoneLibrary();
    final d = (await lib.details('7'))!;
    expect(d.uri, 'content://media/external/images/media/7');
    expect(d.mime, 'image/jpeg');
    expect(d.width, 4032);
    expect(d.height, 3024);
    expect(d.folderPath, 'DCIM/Camera');
    expect(d.duration, isNull);
    reply =
        '{"uri":"content://media/external/video/media/9","mime":"video/mp4",'
        '"width":1920,"height":1080,"folderPath":"DCIM/Camera","durationMs":65000}';
    expect((await lib.details('9'))!.duration, const Duration(seconds: 65));
    reply = null;
    expect(await lib.details('8'), isNull);
    expect(calls.last.arguments, {'id': '8'});
  });

  test('picture passes the id and the edge, share the id', () async {
    answer(
      (c) => switch (c.method) {
        'picture' => Uint8List.fromList([1, 2, 3]),
        'share' => true,
        _ => null,
      },
    );
    final lib = ChannelPhoneLibrary();
    expect(await lib.picture('7'), [1, 2, 3]);
    expect(await lib.picture('7', edge: 2400), [1, 2, 3]);
    expect(await lib.share('7'), isTrue);
    expect(calls.map((c) => c.method), ['picture', 'picture', 'share']);
    expect(calls.map((c) => c.arguments), [
      {'id': '7', 'edge': 4096},
      {'id': '7', 'edge': 2400},
      {'id': '7'},
    ]);
  });
}
