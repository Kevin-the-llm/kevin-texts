// GIFs and moving stickers are made to fit in a text, and still move after it.
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/gif_writer.dart';
import 'package:kevintexts/moving_picture.dart';
import 'package:kevintexts/texts.dart';

const _tenth = Duration(milliseconds: 100);

/// A frame of one color. [alpha] 0 is see-through.
GifFrame solidFrame(int width, int height, List<int> color, {int alpha = 255}) {
  final pixels = Uint8List(width * height * 4);
  for (var offset = 0; offset < pixels.length; offset += 4) {
    pixels.setAll(offset, color);
    pixels[offset + 3] = alpha;
  }
  return GifFrame(pixels, _tenth);
}

/// A frame of noise: the hardest kind to make small.
GifFrame noiseFrame(int width, int height, Random random) {
  final pixels = Uint8List(width * height * 4);
  for (var i = 0; i < pixels.length; i++) {
    pixels[i] = i % 4 == 3 ? 255 : random.nextInt(256);
  }
  return GifFrame(pixels, _tenth);
}

/// A phone that keeps each picture under the number 7. [launch] is the share
/// it was opened with. The names of the calls it got go in the list it gives.
List<String> fakePhone({Map<String, Object?>? launch}) {
  final calls = <String>[];
  const channel = MethodChannel('io.github.kevin_the_llm.kevintexts/texts');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        switch (call.method) {
          case 'takeLaunch':
            return launch;
          case 'pictureLimit':
            return 100000;
          case 'keepGif':
            return 7;
          case 'keepPicture':
            return {'token': 7, 'small': Uint8List(1)};
        }
        return null;
      });
  return calls;
}

Uint8List redAndBlueGif() => writeGif(8, 8, [
  solidFrame(8, 8, [255, 0, 0]),
  solidFrame(8, 8, [0, 0, 255]),
]);

/// Read a GIF with Flutter's own reader: each frame's pixels and time.
Future<List<GifFrame>> readGif(Uint8List gif) async {
  final codec = await ui.instantiateImageCodec(gif);
  final frames = <GifFrame>[];
  for (var i = 0; i < codec.frameCount; i++) {
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData();
    frames.add(GifFrame(data!.buffer.asUint8List(), frame.duration));
  }
  return frames;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a written GIF shows the same colors and times', () async {
    final gif = writeGif(8, 8, [
      solidFrame(8, 8, [255, 0, 0]),
      solidFrame(8, 8, [0, 0, 255]),
      solidFrame(8, 8, [0, 0, 255]),
    ]);
    final frames = await readGif(gif);
    expect(frames, hasLength(3));
    expect(frames[0].pixels.sublist(0, 4), [255, 0, 0, 255]);
    expect(frames[1].pixels.sublist(0, 4), [0, 0, 255, 255]);
    expect(frames[2].pixels.sublist(0, 4), [0, 0, 255, 255]);
    expect(frames[1].duration, _tenth);
  });

  test('a see-through sticker stays see-through', () async {
    final gif = writeGif(8, 8, [
      solidFrame(8, 8, [255, 0, 0]),
      solidFrame(8, 8, [0, 0, 0], alpha: 0),
    ]);
    final frames = await readGif(gif);
    expect(frames[0].pixels[3], 255);
    expect(frames[1].pixels[3], 0);
  });

  test('each pixel of a busy GIF comes back close to its color', () async {
    // Big enough to fill the packing table many times.
    final random = Random(1);
    final before = [
      for (var i = 0; i < 2; i++) noiseFrame(150, 110, random),
    ];
    final after = await readGif(writeGif(150, 110, before));
    for (var i = 0; i < before.length; i++) {
      var difference = 0;
      for (var at = 0; at < before[i].pixels.length; at++) {
        difference += (before[i].pixels[at] - after[i].pixels[at]).abs();
      }
      expect(difference / before[i].pixels.length, lessThan(20));
    }
  });

  test('any number of pixels can be read back', () async {
    final random = Random(2);
    for (var width = 1; width <= 1200; width += 37) {
      final frame = noiseFrame(width, 1, random);
      final frames = await readGif(writeGif(width, 1, [frame]));
      expect(frames.single.pixels.length, width * 4);
    }
  });

  test('a GIF that fits is sent as it is', () async {
    final gif = writeGif(8, 8, [
      solidFrame(8, 8, [255, 0, 0]),
      solidFrame(8, 8, [0, 0, 255]),
    ]);
    expect(await movingGif(gif, 100000), same(gif));
  });

  test('a GIF that is too big gets smaller and keeps its time', () async {
    final random = Random(3);
    final big = writeGif(200, 100, [
      for (var i = 0; i < 60; i++) noiseFrame(200, 100, random),
    ]);
    const maxBytes = 200000;
    expect(big.length, greaterThan(maxBytes));

    final small = await movingGif(big, maxBytes);

    expect(small, isNotNull);
    expect(small!.length, lessThanOrEqualTo(maxBytes));
    final frames = await readGif(small);
    expect(frames.length, inInclusiveRange(2, 50));
    var total = Duration.zero;
    for (final frame in frames) {
      total += frame.duration;
    }
    expect(total, _tenth * 60);
  });

  test('a picture that does not move is no GIF', () async {
    final still = writeGif(8, 8, [
      solidFrame(8, 8, [255, 0, 0]),
    ]);
    expect(await movingGif(still, 100000), isNull);
  });

  test('a GIF that claims a giant size is not read', () async {
    final gif = writeGif(8, 8, [
      solidFrame(8, 8, [255, 0, 0]),
      solidFrame(8, 8, [0, 0, 255]),
    ]);
    // The width in the header: 0xFFFF.
    gif.setAll(6, [0xFF, 0xFF]);
    expect(await movingGif(gif, 10), isNull);
  });

  test('a moving GIF is kept as a GIF, a still one as a picture', () async {
    final calls = fakePhone();
    final moving = await Texts().insertPicture(redAndBlueGif());
    expect(moving!.gif, isTrue);
    expect(calls, ['pictureLimit', 'keepGif']);

    calls.clear();
    final still = await Texts().insertPicture(
      writeGif(8, 8, [
        solidFrame(8, 8, [255, 0, 0]),
      ]),
    );
    expect(still!.gif, isFalse);
    expect(calls, ['pictureLimit', 'keepPicture']);
  });

  test('a shared GIF moves, and one that can\'t be read is counted', () async {
    fakePhone(
      launch: {
        'share': true,
        'failed': 0,
        'pictures': [
          {'gif': redAndBlueGif()},
          {'gif': Uint8List.fromList([1, 2, 3])},
        ],
      },
    );
    final launch = await Texts().takeLaunch();
    expect(launch!.pictures.single.token, 7);
    expect(launch.pictures.single.gif, isTrue);
    expect(launch.failed, 1);
  });
}
