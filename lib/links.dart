// Links in texts: where they are in the words, and the place in a map link.
// No network here. The look-ups (a short Google Maps link, and a website's
// preview) are in kevin_api.dart (peekLink, peekWebsite) and go to the home
// server, never to Google or the website.
import 'dart:convert';
import 'dart:typed_data';

/// One link in a text: its place in the words and the address it opens.
class FoundLink {
  const FoundLink(this.start, this.end, this.url);

  /// Where the link's words start and end in the text.
  final int start, end;

  /// The address to open. "www.x.com" gets "https://" in front.
  final String url;
}

// A web address: "http(s)://..." or "www....". It stops at a space, a
// double or curly quote, a "<" or a "\\". A plain ' stays: Google Maps
// puts one in "Sam's". Ending marks like "." or ")" are cut off after.
// A "\\" ends it because Android and Dart read the host of
// "good.com\\@evil.com" differently.
final _linkWords = RegExp(
  r'''(?:https?://|www\.)[^\s<>"“”‘’\\]+''',
  caseSensitive: false,
);

final _scheme = RegExp(r'https?://', caseSensitive: false);

// The parts of a host the sheet can show: letters, digits, "-", "_", ".",
// and %XX for a byte of a letter from another alphabet (80 to FF).
final _hostPart = RegExp(r'[a-z0-9._-]|%[89a-f][0-9a-f]', caseSensitive: false);

const _endMarks = ".,!?;:'…";

/// At most this many link-like pieces are tried in one text (kept or not);
/// the rest stays plain words. A text of thousands of comma-joined pieces
/// would otherwise slow the screen down for seconds.
const maxLinksInText = 100;

// The last text and its links: a bubble asks twice (its words and its map
// card), so the second ask is free.
String? _lastText;
List<FoundLink> _lastLinks = const [];

/// The links in [text], in order.
List<FoundLink> findLinks(String text) {
  if (text == _lastText) return _lastLinks;
  final links = _scanLinks(text);
  _lastText = text;
  _lastLinks = List.unmodifiable(links);
  return _lastLinks;
}

/// The links in [text], found from the start (see [findLinks]).
List<FoundLink> _scanLinks(String text) {
  final links = <FoundLink>[];
  var from = 0;
  var tries = 0;
  while (from < text.length && tries < maxLinksInText) {
    final match = _linkWords.allMatches(text, from).firstOrNull;
    if (match == null) break;
    tries++;
    final cut = _hostEnd(text, match.start, match.end);
    final end = _cleanEnd(text, match.start, cut);
    final words = text.substring(match.start, end);
    final url = words.toLowerCase().startsWith('www.')
        ? 'https://$words'
        : words;
    if (_isWebLink(url)) links.add(FoundLink(match.start, end, url));
    // After a cut, look again from the cut: "x.com,https://y.com" has a
    // second link there.
    from = cut > match.start ? cut : match.end;
  }
  return links;
}

/// Where the link must end at the latest: a "," or ";" in its host
/// ("https://a.com,thanks") ends it there, as no host has one. The host is
/// after the scheme and after the last "@", up to the first "/", "?" or
/// "#"; a comma anywhere else stays.
int _hostEnd(String text, int start, int end) {
  final scheme = _scheme.matchAsPrefix(text, start);
  final from = scheme?.end ?? start;
  var hostEnd = from;
  while (hostEnd < end && !'/?#'.contains(text[hostEnd])) {
    hostEnd++;
  }
  // The last "@" in this link's own authority, not one before the link.
  var hostStart = from;
  for (var i = hostEnd - 1; i >= from; i--) {
    if (text[i] == '@') {
      hostStart = i + 1;
      break;
    }
  }
  for (var i = hostStart; i < hostEnd; i++) {
    if (text[i] == ',' || text[i] == ';') return i;
  }
  return end;
}

/// The end of a link with ending marks cut off: "see x.com/a." ends before
/// the ".". A ")" is cut only when the link has no "(" left to match it.
int _cleanEnd(String text, int start, int end) {
  // The brackets are counted once, then kept up to date as marks are cut.
  final words = text.substring(start, end);
  final opens = '('.allMatches(words).length;
  var closes = ')'.allMatches(words).length;
  while (end > start) {
    final last = text[end - 1];
    if (_endMarks.contains(last)) {
      end--;
    } else if (last == ')' && closes > opens) {
      closes--;
      end--;
    } else {
      break;
    }
  }
  return end;
}

/// A link with a real host name ("https://" alone is not one), and no odd
/// marks in it that would make the sheet show a made-up host.
bool _isWebLink(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
    return false;
  }
  final host = uri.host;
  if (_isIPv6(host)) return true;
  if (!_isPlainHost(host)) return false;
  return host.contains('.') && !host.startsWith('.');
}

/// An IPv6 address ("http://[fd00::5]:8123/" has the host "fd00::5").
bool _isIPv6(String host) {
  if (!host.contains(':')) return false;
  try {
    Uri.parseIPv6Address(host);
    return true;
  } on FormatException {
    return false;
  }
}

/// Every part of [host] is a plain one (see [_hostPart]): no "," "|" or
/// other marks, which Dart keeps or writes as %XX below 80.
bool _isPlainHost(String host) {
  var at = 0;
  while (at < host.length) {
    final part = _hostPart.matchAsPrefix(host, at);
    if (part == null) return false;
    at = part.end;
  }
  return host.isNotEmpty;
}

/// The host has letters from another alphabet ("аpple.com" with a Cyrillic
/// "а"): it can look like a site it is not.
bool hasForeignLetters(String host) => host.contains('%');

/// What a website says about itself, for the card under its link.
class WebPreview {
  const WebPreview({required this.title, this.description = '', this.picture});
  final String title;

  /// A few words about the page, or empty.
  final String description;

  /// The page's picture (JPEG, PNG or WebP), if it has one.
  final Uint8List? picture;

  /// Null if the server found no preview.
  static WebPreview? fromJson(Object? json) {
    if (json is! Map || json['found'] != true) return null;
    final title = json['title'];
    final description = json['description'];
    if (title is! String || title.trim().isEmpty) return null;
    return WebPreview(
      title: title.trim(),
      description: description is String ? description.trim() : '',
      picture: _pictureFrom(json['picture']),
    );
  }

  static Uint8List? _pictureFrom(Object? words) {
    if (words is! String || words.isEmpty) return null;
    try {
      return base64Decode(words);
    } on FormatException {
      return null;
    }
  }
}

/// The place a map link points to, as far as it is known.
class MapPlace {
  const MapPlace({this.name = '', this.address = '', this.lat, this.lng});

  /// The place's name ("Sam's Books And Games"), or the whole address when it
  /// has no name.
  final String name;

  /// The street address under the name, or empty.
  final String address;

  /// The map spot, if the link has it.
  final double? lat, lng;

  bool get isEmpty => name.isEmpty && lat == null;

  /// A "geo:" link, so any maps app on the phone can open the place (not
  /// only Google Maps).
  String geoLink() {
    final words = [name, address].where((w) => w.isNotEmpty).join(', ');
    if (lat != null && lng != null) {
      final spot = '$lat,$lng';
      final label = words.isEmpty ? spot : '$spot(${_geoWords(words)})';
      return 'geo:$spot?q=$label';
    }
    return 'geo:0,0?q=${_geoWords(words)}';
  }

  /// The words to copy: the name and the address.
  String copyWords() => [name, address].where((w) => w.isNotEmpty).join(', ');

  static MapPlace? fromJson(Object? json) {
    if (json is! Map || json['found'] != true) return null;
    final name = json['name'];
    final address = json['address'];
    final place = MapPlace(
      name: name is String ? name.trim() : '',
      address: address is String ? address.trim() : '',
      lat: _number(json['lat']),
      lng: _number(json['lng']),
    );
    return place.isEmpty ? null : place;
  }
}

double? _number(Object? value) => value is num ? value.toDouble() : null;

String _geoWords(String words) => Uri.encodeQueryComponent(words);

/// What the app knows about a map link before any look-up.
enum MapLinkKind {
  /// Not a map link.
  none,

  /// A map link with the place in it (a full Google Maps or Apple Maps
  /// link): the card shows at once.
  known,

  /// A short Google Maps link: the place is hidden until the home server
  /// looks it up.
  short,
}

/// Is [url] a map link, and what is in it?
(MapLinkKind, MapPlace?) readMapLink(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https') return (MapLinkKind.none, null);
  final host = uri.host.toLowerCase();
  if (host == 'maps.app.goo.gl' && uri.path.length > 1) {
    return (MapLinkKind.short, null);
  }
  if (host == 'goo.gl' && uri.path.startsWith('/maps/')) {
    return (MapLinkKind.short, null);
  }
  MapPlace? place;
  if (_isGoogleMaps(host, uri.path)) place = _googlePlace(uri);
  if (host == 'maps.apple.com') place = _applePlace(uri);
  if (place == null || place.isEmpty) return (MapLinkKind.none, null);
  return (MapLinkKind.known, place);
}

bool _isGoogleMaps(String host, String path) {
  if (host == 'maps.google.com') return true;
  final google = host == 'www.google.com' || host == 'google.com';
  return google && path.startsWith('/maps');
}

/// `/maps/place/WORDS/@lat,lng`, or `?q=WORDS`, or `?query=WORDS`.
MapPlace? _googlePlace(Uri uri) {
  final segments = uri.pathSegments;
  var words = '';
  final at = segments.indexWhere((s) => s == 'place' || s == 'search');
  if (at >= 0 && at + 1 < segments.length) {
    words = segments[at + 1].replaceAll('+', ' ');
  } else {
    words = uri.queryParameters['q'] ?? uri.queryParameters['query'] ?? '';
  }
  final spot = _googleSpot(uri.path);
  return _split(words.trim(), spot.$1, spot.$2);
}

/// The map spot: `!3dLAT!4dLNG` (the place itself) or `@lat,lng` (the
/// middle of the map).
(double?, double?) _googleSpot(String path) {
  final exact = RegExp(r'!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)');
  final middle = RegExp(r'/@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)');
  final match = exact.firstMatch(path) ?? middle.firstMatch(path);
  if (match == null) return (null, null);
  return _spot(match.group(1)!, match.group(2)!);
}

/// Apple Maps: `?q=NAME&address=WORDS&ll=LAT,LNG`.
MapPlace? _applePlace(Uri uri) {
  final query = uri.queryParameters;
  var name = (query['q'] ?? query['name'] ?? '').trim();
  final address = (query['address'] ?? query['daddr'] ?? '').trim();
  final ll = (query['ll'] ?? query['sll'] ?? '').split(',');
  final spot = ll.length == 2 ? _spot(ll[0], ll[1]) : (null, null);
  if (name.isEmpty) name = address;
  return MapPlace(
    name: name,
    address: name == address ? '' : address,
    lat: spot.$1,
    lng: spot.$2,
  );
}

(double?, double?) _spot(String latWords, String lngWords) {
  final lat = double.tryParse(latWords.trim());
  final lng = double.tryParse(lngWords.trim());
  if (lat == null || lng == null || lat.abs() > 90 || lng.abs() > 180) {
    return (null, null);
  }
  return (lat, lng);
}

/// "Name, 1 Main St, Town" -> name and address. An address with no name
/// ("613 S Main St, Springfield") stays whole, as the name. "7-Eleven, 1
/// Main St" has a name: no space after its number.
MapPlace _split(String words, double? lat, double? lng) {
  var name = words, address = '';
  final comma = words.indexOf(', ');
  if (comma > 0 && !_streetNumber.hasMatch(words)) {
    name = words.substring(0, comma);
    address = words.substring(comma + 2);
  }
  return MapPlace(name: name, address: address, lat: lat, lng: lng);
}

/// A street number at the start: digits (and maybe one letter), a space.
final _streetNumber = RegExp(r'^\d+[A-Za-z]?\s');
