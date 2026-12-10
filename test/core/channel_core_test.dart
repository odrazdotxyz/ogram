import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ogram/core/channel_core.dart';
import 'package:ogram/core/core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('xyz.odraz.ogram/core');
  final calls = <MethodCall>[];

  void answer(Object? Function(MethodCall call) f) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return f(call);
        });
  }

  setUp(calls.clear);

  test('a core error becomes a CoreException with its code', () async {
    answer(
      (_) => throw PlatformException(code: 'offline', message: 'no network'),
    );
    final core = ChannelCore();
    await expectLater(
      core.photosFolder(),
      throwsA(
        isA<CoreException>()
            .having((e) => e.code, 'code', 'offline')
            .having((e) => e.message, 'message', 'no network'),
      ),
    );
  });

  test('thumbnail returns the bytes', () async {
    answer((_) => Uint8List.fromList([1, 2, 3]));
    final bytes = await ChannelCore().thumbnail('/P/a.jpg', 'e1', 256);
    expect(bytes, [1, 2, 3]);
    expect(calls.single.method, 'thumbnail');
    expect(calls.single.arguments, {
      'op': '',
      'path': '/P/a.jpg',
      'etag': 'e1',
      'edge': 256,
    });
  });

  test('timeline sends the assets as one JSON string with the op', () async {
    answer((_) => '{"entries":[],"partial":false}');
    final a = Asset(
      id: 'A',
      name: 'a.jpg',
      folder: 'Camera',
      size: 1,
      taken: DateTime.utc(2026),
      kind: Kind.image,
    );
    final t = await ChannelCore().timeline([a], op: 'timeline');
    expect(t.entries, isEmpty);
    final args = calls.single.arguments as Map;
    expect(args['op'], 'timeline');
    expect(jsonDecode(args['assets'] as String), [a.toJson()]);
  });

  test('deleteServer sends the path and the version the user saw', () async {
    answer((_) => null);
    await ChannelCore().deleteServer('/Photos/a.jpg', '"e1"', op: 'delete-1');
    expect(calls.single.method, 'deleteServer');
    expect(calls.single.arguments, {
      'op': 'delete-1',
      'path': '/Photos/a.jpg',
      'etag': '"e1"',
    });
  });

  test('a file changed since it was shown is the code changed', () async {
    answer((_) => throw PlatformException(code: 'changed', message: 'x'));
    await expectLater(
      ChannelCore().deleteServer('/Photos/a.jpg', 'e1', op: 'delete-1'),
      throwsA(isA<CoreException>().having((e) => e.code, 'code', 'changed')),
    );
  });

  test('server is null when none is connected', () async {
    answer((_) => 'null');
    expect(await ChannelCore().server(), isNull);
  });
}
