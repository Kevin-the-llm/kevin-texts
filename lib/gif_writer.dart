// Writes a small GIF. Android and Flutter can read GIFs but not write them,
// and a GIF that is too big for a text has to be made again, smaller.
import 'dart:math';
import 'dart:typed_data';

/// One picture of a GIF: [width] x [height] pixels of 4 bytes (red, green,
/// blue, and how solid it is). The colors are already mixed with that last
/// byte, as in Flutter's `rawRgba`.
class GifFrame {
  const GifFrame(this.pixels, this.duration);
  final Uint8List pixels;
  final Duration duration;
}

/// The GIF's table has 256 places. The last one means "see-through".
const _clearIndex = 255;
const _mostColors = 255;

/// A GIF of [frames] that plays again and again.
Uint8List writeGif(int width, int height, List<GifFrame> frames) {
  final palette = _Palette.of(frames);
  final hasClearPixels = frames.any(_hasClearPixels);
  final out = BytesBuilder();
  _writeStart(out, width, height, palette);
  Uint8List? shownBefore;
  for (final frame in frames) {
    final indexes = palette.indexesOf(frame);
    // A see-through GIF clears the screen before each frame, so each frame
    // is whole. Any other GIF only needs the pixels that changed.
    final pixels = hasClearPixels
        ? indexes
        : _changedPixels(indexes, shownBefore);
    _writeFrame(out, width, height, pixels, frame.duration, hasClearPixels);
    shownBefore = indexes;
  }
  out.addByte(0x3B);
  return out.takeBytes();
}

bool _isClear(Uint8List pixels, int offset) => pixels[offset + 3] < 128;

bool _hasClearPixels(GifFrame frame) {
  for (var offset = 0; offset < frame.pixels.length; offset += 4) {
    if (_isClear(frame.pixels, offset)) return true;
  }
  return false;
}

/// [indexes], with each pixel that stays the same as see-through. Long runs
/// of one value take almost no room in the file.
Uint8List _changedPixels(Uint8List indexes, Uint8List? shownBefore) {
  if (shownBefore == null) return indexes;
  final changed = Uint8List.fromList(indexes);
  for (var i = 0; i < changed.length; i++) {
    if (indexes[i] == shownBefore[i]) changed[i] = _clearIndex;
  }
  return changed;
}

void _writeShort(BytesBuilder out, int value) {
  out.addByte(value & 0xFF);
  out.addByte((value >> 8) & 0xFF);
}

/// The header, the color table, and the mark that makes it play forever.
void _writeStart(BytesBuilder out, int width, int height, _Palette palette) {
  out.add('GIF89a'.codeUnits);
  _writeShort(out, width);
  _writeShort(out, height);
  // 0xF7: one table of 256 colors for all frames.
  out.add([0xF7, 0, 0]);
  out.add(palette.table);
  out.add([0x21, 0xFF, 11]);
  out.add('NETSCAPE2.0'.codeUnits);
  out.add([3, 1, 0, 0, 0]);
}

void _writeFrame(
  BytesBuilder out,
  int width,
  int height,
  Uint8List indexes,
  Duration duration,
  bool clearsScreenAfter,
) {
  final afterFrame = clearsScreenAfter ? 2 : 1;
  out.add([0x21, 0xF9, 4, (afterFrame << 2) | 1]);
  _writeShort(out, duration.inMilliseconds ~/ 10);
  out.add([_clearIndex, 0]);
  out.addByte(0x2C);
  _writeShort(out, 0);
  _writeShort(out, 0);
  _writeShort(out, width);
  _writeShort(out, height);
  out.addByte(0);
  _writePixels(out, indexes);
}

/// The pixels, packed with LZW: the only packing a GIF knows.
void _writePixels(BytesBuilder out, Uint8List indexes) {
  const clearCode = 256;
  const endCode = 257;
  const mostCodes = 4096;
  final bits = _BitWriter();
  var codeSize = 9;
  var nextCode = endCode + 1;
  // From a known run of pixels and the pixel after it, to the code of both.
  final codes = <int, int>{};

  bits.write(clearCode, codeSize);
  var run = indexes[0];
  for (var i = 1; i < indexes.length; i++) {
    final pixel = indexes[i];
    final longerRun = (run << 8) | pixel;
    final known = codes[longerRun];
    if (known != null) {
      run = known;
      continue;
    }
    bits.write(run, codeSize);
    run = pixel;
    if (nextCode == mostCodes) {
      bits.write(clearCode, codeSize);
      codes.clear();
      codeSize = 9;
      nextCode = endCode + 1;
      continue;
    }
    // The reader learns each code one step later, so the size grows only
    // when the code just added no longer fits.
    if (nextCode == 1 << codeSize) codeSize++;
    codes[longerRun] = nextCode;
    nextCode++;
  }
  bits.write(run, codeSize);
  // The reader adds one more code for that last run, which can need a bit more.
  if (nextCode == 1 << codeSize && codeSize < 12) codeSize++;
  bits.write(endCode, codeSize);
  _writeBlocks(out, bits.finish());
}

/// A GIF holds its pixels in blocks of at most 255 bytes.
void _writeBlocks(BytesBuilder out, Uint8List bytes) {
  out.addByte(8);
  for (var start = 0; start < bytes.length; start += 255) {
    final end = min(start + 255, bytes.length);
    out.addByte(end - start);
    out.add(Uint8List.sublistView(bytes, start, end));
  }
  out.addByte(0);
}

/// Packs numbers of 9 to 12 bits into bytes, the lowest bit first.
class _BitWriter {
  final _bytes = BytesBuilder();
  var _waiting = 0;
  var _waitingBits = 0;

  void write(int value, int size) {
    _waiting |= value << _waitingBits;
    _waitingBits += size;
    while (_waitingBits >= 8) {
      _bytes.addByte(_waiting & 0xFF);
      _waiting >>= 8;
      _waitingBits -= 8;
    }
  }

  Uint8List finish() {
    if (_waitingBits > 0) _bytes.addByte(_waiting & 0xFF);
    return _bytes.takeBytes();
  }
}

/// The best 255 colors for a whole GIF, found with "median cut": put all
/// colors in one box, and keep splitting the fullest box in two.
class _Palette {
  _Palette(this.table, this._indexOfColor);

  /// 256 colors of 3 bytes.
  final Uint8List table;

  /// The place in [table] for each 15-bit color.
  final Uint8List _indexOfColor;

  static _Palette of(List<GifFrame> frames) {
    final counts = _countColors(frames);
    final boxes = _splitColors(counts);
    final table = Uint8List(256 * 3);
    final indexOfColor = Uint8List(1 << 15);
    for (var index = 0; index < boxes.length; index++) {
      final box = boxes[index];
      table.setAll(index * 3, _averageColor(box, counts));
      for (final color in box) {
        indexOfColor[color] = index;
      }
    }
    return _Palette(table, indexOfColor);
  }

  Uint8List indexesOf(GifFrame frame) {
    final pixels = frame.pixels;
    final indexes = Uint8List(pixels.length ~/ 4);
    for (var i = 0; i < indexes.length; i++) {
      final offset = i * 4;
      indexes[i] = _isClear(pixels, offset)
          ? _clearIndex
          : _indexOfColor[_shortColor(pixels, offset)];
    }
    return indexes;
  }
}

/// The color of a pixel in 15 bits: 5 each for red, green and blue.
int _shortColor(Uint8List pixels, int offset) {
  // Half see-through edges of a sticker are mixed with white.
  final white = 255 - pixels[offset + 3];
  final red = min(255, pixels[offset] + white) >> 3;
  final green = min(255, pixels[offset + 1] + white) >> 3;
  final blue = min(255, pixels[offset + 2] + white) >> 3;
  return (red << 10) | (green << 5) | blue;
}

/// One of the three parts of a 15-bit color. [shift] is 10, 5 or 0.
int _partOf(int color, int shift) => (color >> shift) & 31;

Uint32List _countColors(List<GifFrame> frames) {
  final counts = Uint32List(1 << 15);
  for (final frame in frames) {
    for (var offset = 0; offset < frame.pixels.length; offset += 4) {
      if (_isClear(frame.pixels, offset)) continue;
      counts[_shortColor(frame.pixels, offset)]++;
    }
  }
  return counts;
}

/// The used colors, in at most 255 boxes of colors that are alike.
List<List<int>> _splitColors(Uint32List counts) {
  final used = <int>[];
  for (var color = 0; color < counts.length; color++) {
    if (counts[color] > 0) used.add(color);
  }
  if (used.isEmpty) return [];
  final boxes = [used];
  while (boxes.length < _mostColors) {
    final fullest = _fullestBox(boxes, counts);
    if (fullest == null) break;
    final (first, second) = _splitBox(boxes[fullest], counts);
    boxes[fullest] = first;
    boxes.add(second);
  }
  return boxes;
}

/// The box with the most pixels that can still be split.
int? _fullestBox(List<List<int>> boxes, Uint32List counts) {
  int? fullest;
  var mostPixels = 0;
  for (var index = 0; index < boxes.length; index++) {
    if (boxes[index].length < 2) continue;
    final pixels = _pixelsIn(boxes[index], counts);
    if (pixels > mostPixels) {
      mostPixels = pixels;
      fullest = index;
    }
  }
  return fullest;
}

int _pixelsIn(List<int> box, Uint32List counts) {
  var pixels = 0;
  for (final color in box) {
    pixels += counts[color];
  }
  return pixels;
}

/// Split [box] where half of its pixels are on each side, along the part
/// (red, green or blue) that differs most.
(List<int>, List<int>) _splitBox(List<int> box, Uint32List counts) {
  final shift = _widestPart(box);
  box.sort((a, b) => _partOf(a, shift).compareTo(_partOf(b, shift)));
  final half = _pixelsIn(box, counts) / 2;
  var pixels = 0;
  var splitAt = 0;
  while (splitAt < box.length - 1 && pixels < half) {
    pixels += counts[box[splitAt]];
    splitAt++;
  }
  return (box.sublist(0, splitAt), box.sublist(splitAt));
}

int _widestPart(List<int> box) {
  var widestShift = 0;
  var widestRange = -1;
  for (final shift in const [10, 5, 0]) {
    var lowest = 31;
    var highest = 0;
    for (final color in box) {
      lowest = min(lowest, _partOf(color, shift));
      highest = max(highest, _partOf(color, shift));
    }
    if (highest - lowest > widestRange) {
      widestRange = highest - lowest;
      widestShift = shift;
    }
  }
  return widestShift;
}

/// The average color of [box] as 3 bytes.
List<int> _averageColor(List<int> box, Uint32List counts) {
  final pixels = _pixelsIn(box, counts);
  final average = <int>[];
  for (final shift in const [10, 5, 0]) {
    var sum = 0;
    for (final color in box) {
      sum += _partOf(color, shift) * counts[color];
    }
    // From 0..31 back to 0..255.
    average.add((sum / pixels * 255 / 31).round());
  }
  return average;
}
