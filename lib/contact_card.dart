// Reads the names out of a contact card (a vCard file, .vcf).
import 'dart:convert';

/// The name on each card in the file [bytes]. A card with no name gives none.
List<String> contactCardNames(List<int> bytes) {
  final names = <String>[];
  var fullName = '';
  var nameParts = '';
  for (final line in _wholeLines(utf8.decode(bytes, allowMalformed: true))) {
    final colon = line.indexOf(':');
    if (colon < 0) continue;
    final labels = line.substring(0, colon).toUpperCase().split(';');
    final value = line.substring(colon + 1);
    // An iPhone may put a group in front: "item1.FN".
    final field = labels.first.split('.').last;
    if (field == 'BEGIN') {
      fullName = '';
      nameParts = '';
    } else if (field == 'FN') {
      fullName = _plainWords(value, labels);
    } else if (field == 'N') {
      nameParts = _nameFromParts(value, labels);
    } else if (field == 'END') {
      final name = fullName.isNotEmpty ? fullName : nameParts;
      if (name.isNotEmpty) names.add(name);
    }
  }
  return names;
}

/// The lines of the file, with each line that was cut in pieces made whole.
List<String> _wholeLines(String file) {
  final lines = <String>[];
  for (final piece in const LineSplitter().convert(file)) {
    final previous = lines.isEmpty ? '' : lines.last;
    if (piece.startsWith(' ') || piece.startsWith('\t')) {
      if (lines.isNotEmpty) lines.last = previous + piece.substring(1);
    } else if (previous.endsWith('=') && _isQuotedPrintable(previous)) {
      lines.last = previous.substring(0, previous.length - 1) + piece;
    } else {
      lines.add(piece);
    }
  }
  return lines;
}

bool _isQuotedPrintable(String line) =>
    line.split(':').first.toUpperCase().contains('QUOTED-PRINTABLE');

/// "Ortiz;Sam;;;" is "Sam Ortiz".
String _nameFromParts(String value, List<String> labels) {
  final parts = value.split(';');
  final last = _plainWords(parts.first, labels);
  final first = parts.length > 1 ? _plainWords(parts[1], labels) : '';
  return '$first $last'.trim();
}

/// A value as the person wrote it, without the file's own signs.
String _plainWords(String value, List<String> labels) {
  var words = value;
  if (labels.any((label) => label.contains('QUOTED-PRINTABLE'))) {
    words = _fromQuotedPrintable(words);
  }
  return words
      .replaceAll(RegExp(r'\\[nN]'), ' ')
      .replaceAllMapped(RegExp(r'\\(.)'), (match) => match[1]!)
      .trim();
}

/// Older Android phones write "é" as "=C3=A9".
String _fromQuotedPrintable(String value) {
  final bytes = <int>[];
  var index = 0;
  while (index < value.length) {
    final isCode = value[index] == '=' && index + 2 < value.length;
    final code = isCode
        ? int.tryParse(value.substring(index + 1, index + 3), radix: 16)
        : null;
    if (code != null) {
      bytes.add(code);
      index += 3;
    } else {
      bytes.addAll(utf8.encode(value[index]));
      index++;
    }
  }
  return utf8.decode(bytes, allowMalformed: true);
}
