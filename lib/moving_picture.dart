// GIFs and moving stickers: find out if a picture moves, and make a GIF of it
// that fits in a text. All of it happens on the phone.
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'gif_writer.dart';

/// A GIF that had to be made smaller starts at this long side.
const _firstSide = 360;
const _smallestSide = 64;
const _mostFrames = 50;
const _mostTries = 6;

/// A tiny file can claim a giant size, and reading it would fill the memory.
/// Pictures.kt has the same limit for GIFs that arrive.
const _biggestSide = 1600;

/// [bytes] as a GIF of at most [maxBytes]. A GIF that already fits stays as it
/// is. Null if the picture does not move, or can't be made to fit.
Future<Uint8List?> movingGif(Uint8List bytes, int maxBytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  try {
    final longSide = max(descriptor.width, descriptor.height);
    if (longSide > _biggestSide || !await _moves(descriptor)) return null;
    if (_isGif(bytes) && bytes.length <= maxBytes) return bytes;
    return await _smallerGif(descriptor, longSide, maxBytes);
  } finally {
    descriptor.dispose();
    buffer.dispose();
  }
}

bool _isGif(Uint8List bytes) =>
    bytes.length > 4 && String.fromCharCodes(bytes, 0, 4) == 'GIF8';

Future<bool> _moves(ui.ImageDescriptor descriptor) async {
  final codec = await descriptor.instantiateCodec();
  final moves = codec.frameCount > 1;
  codec.dispose();
  return moves;
}

/// Make the GIF again, smaller each time, until it fits.
Future<Uint8List?> _smallerGif(
  ui.ImageDescriptor descriptor,
  int longSide,
  int maxBytes,
) async {
  var side = min(longSide, _firstSide);
  for (var tries = 0; tries < _mostTries; tries++) {
    final scale = side / longSide;
    final width = max(1, (descriptor.width * scale).round());
    final height = max(1, (descriptor.height * scale).round());
    final frames = await _readFrames(descriptor, width, height);
    final gif = await _writeInBackground(width, height, frames);
    if (gif.length <= maxBytes) return gif;
    if (side <= _smallestSide) return null;
    // A file grows with its area. Aim a little under the limit.
    final shrinkBy = sqrt(maxBytes / gif.length) * 0.9;
    side = max(_smallestSide, (side * shrinkBy).floor());
  }
  return null;
}

/// On its own, so the background work gets the frames and nothing else.
Future<Uint8List> _writeInBackground(
  int width,
  int height,
  List<GifFrame> frames,
) => Isolate.run(() => writeGif(width, height, frames));

/// At most [_mostFrames] frames, each [width] x [height]. A long GIF skips
/// frames, and the ones that stay show longer, so its speed is the same.
Future<List<GifFrame>> _readFrames(
  ui.ImageDescriptor descriptor,
  int width,
  int height,
) async {
  final codec = await descriptor.instantiateCodec();
  final step = (codec.frameCount / _mostFrames).ceil();
  final frames = <GifFrame>[];
  try {
    for (var i = 0; i < codec.frameCount; i++) {
      final frame = await codec.getNextFrame();
      final duration = _shownFor(frame.duration);
      if (i % step == 0) {
        final pixels = await _scaledPixels(frame.image, width, height);
        frames.add(GifFrame(pixels, duration));
      } else {
        final last = frames.removeLast();
        frames.add(GifFrame(last.pixels, last.duration + duration));
      }
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
  return frames;
}

/// Many GIFs name no time, or almost none. Browsers show those for 100 ms.
Duration _shownFor(Duration duration) =>
    duration.inMilliseconds < 20 ? const Duration(milliseconds: 100) : duration;

Future<Uint8List> _scaledPixels(ui.Image image, int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawImageRect(
    image,
    ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.medium,
  );
  final drawing = recorder.endRecording();
  final scaled = await drawing.toImage(width, height);
  drawing.dispose();
  final data = await scaled.toByteData();
  scaled.dispose();
  return data!.buffer.asUint8List();
}
