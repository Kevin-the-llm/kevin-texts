// Talks to Kevin's chat server (LibreChat), the way the Kevin app does.
// Keep the two in step.
//
//  * A server with its own CA: the build bundles that CA as
//    assets/server_ca.crt, or the person trusts the phone's installed CAs at
//    sign-in (server_ca.dart).
//    Those are then the only CAs Kevin's connection trusts. Without any, the
//    connection trusts the public CAs.
//  * The server refuses clients whose User-Agent is not a browser's.
//  * A reply is not streamed. The app posts the message, asks every two
//    seconds if the reply is finished, then reads the conversation.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'links.dart';

const _userAgent =
    'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/130.0.0.0 Mobile Safari/537.36';
const _noParent = '00000000-0000-0000-0000-000000000000';

/// The name of the server's "Kevin with no tools" entry (the kevin-deploy
/// chart makes it). The Kevin buttons use only this one.
const helperSpec = 'texts-helper';

/// A connection for Kevin's server only. With [caPem] it trusts that CA and
/// NOTHING else; without it, the public CAs. No other connection of the app
/// is changed by this.
HttpClient homeHttpClient(List<int>? caPem) {
  final usesOwnCa = caPem != null;
  final ctx = SecurityContext(withTrustedRoots: !usesOwnCa);
  if (usesOwnCa) ctx.setTrustedCertificatesBytes(caPem);
  return HttpClient(context: ctx);
}

class KevinError implements Exception {
  KevinError(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}

/// Thrown when Kevin's model gave up: the server saved an error in place of
/// his answer.
class KevinFailed extends KevinError {
  KevinFailed() : super(502, 'Kevin could not answer. Try again.');
}

/// Thrown when the saved login no longer works.
class SignedOut extends KevinError {
  SignedOut() : super(401, 'Please sign in again.');
}

/// Thrown when the home server can't be reached (away from home, no VPN).
class NotHome extends KevinError {
  NotHome([String message = 'Kevin is at home. He can\'t hear you from here.'])
    : super(0, message);
}

/// Thrown when the server answers with a certificate the app does not trust,
/// like one signed by the household's own CA before the app trusts it.
class UntrustedServer extends NotHome {
  UntrustedServer()
    : super(
        'Kevin\'s server has a certificate this app does not trust. If your '
        'server uses its own CA, install it on the phone and turn on '
        '"Trust certificates installed on this phone".',
      );
}

/// One message of a talk with Kevin.
class KevinMessage {
  const KevinMessage(this.id, this.fromUser, this.text, {this.failed = false});
  final String id;
  final bool fromUser;
  final String text;

  /// The server saved an error in place of Kevin's answer (his model gave
  /// up). Its words are for the server's log, not for the person.
  final bool failed;

  static KevinMessage fromJson(Map<String, dynamic> m) {
    final text = StringBuffer();
    var failed = false;
    for (final part in (m['content'] as List? ?? const [])) {
      if (part is Map && part['type'] == 'error') failed = true;
      if (part is! Map || part['type'] != 'text') continue;
      final t = part['text'];
      final s = t is String ? t : (t is Map ? '${t['value'] ?? ''}' : '');
      if (s.isEmpty) continue;
      if (text.isNotEmpty) text.write('\n\n');
      text.write(s);
    }
    if (text.isEmpty && m['text'] is String) text.write(m['text']);
    return KevinMessage(
      '${m['messageId'] ?? ''}',
      m['isCreatedByUser'] == true,
      plainKevinText(text.toString()).trim(),
      failed: failed,
    );
  }
}

/// The only flags made of tag characters: England, Scotland and Wales.
/// They stay whole; any other run of tags is hidden text.
final _tagFlag = RegExp(
  r'\u{1F3F4}\u{E0067}\u{E0062}'
  r'(?:\u{E0065}\u{E006E}\u{E0067}|\u{E0073}\u{E0063}\u{E0074}|\u{E0077}\u{E006C}\u{E0073})'
  r'\u{E007F}',
  unicode: true,
);

/// Characters that change the order text shows in, or that can't be seen
/// (every format character, the blank fillers, and the selectors that only
/// hide data). A tricky answer can use them to make a link look like another.
/// The joiners stay: emoji need them.
final _hiddenMarks = RegExp(
  r'(?![\u200C\u200D])\p{Cf}'
  r'|[\u034F\u115F\u1160\u17B4\u17B5\u180B-\u180D\u180F\u3164\uFFA0]'
  r'|[\u{E0100}-\u{E01EF}]',
  unicode: true,
);

/// Variation selectors that emoji do not need. Only one text or emoji
/// selector (U+FE0E, U+FE0F) stays, right after an emoji, or after a digit,
/// "#" or "*" that a keycap mark (U+20E3) follows. A second one follows a
/// selector, so it goes. Any other one can hide bytes in plain words.
final _strayVariation = RegExp(
  // The lint does not know Extended_Pictographic; Dart does (kevin_test).
  // ignore: valid_regexps
  r'[\uFE00-\uFE0D]'
  r'|(?<![\p{Extended_Pictographic}0-9#*])[\uFE0E\uFE0F]'
  r'|(?<=[0-9#*])[\uFE0E\uFE0F](?!\u20E3)',
  unicode: true,
);

// ignore: valid_regexps
final _pictograph = RegExp(r'\p{Extended_Pictographic}', unicode: true);

/// Kevin's words with no hidden direction or zero-width characters.
String plainKevinText(String words) =>
    _dropStrayJoiners(_dropHidden(words).replaceAll(_strayVariation, ''));

/// Every joiner and variation selector: invisible, so each can hide a bit.
final _draftMarks = RegExp('[\u200C\u200D\uFE00-\uFE0F]');

/// Kevin's words as a draft that the person may send: plain, and with no
/// joiner or selector at all, so nothing hidden can go out in a text. An
/// emoji made of several (a family) shows as its parts.
String kevinDraft(String words) =>
    plainKevinText(words).replaceAll(_draftMarks, '');

/// [words] with only the joiners (U+200C, U+200D) that change how the
/// text looks. Any other one could carry hidden bits.
String _dropStrayJoiners(String words) {
  final chars = words.runes.toList();
  final kept = StringBuffer();
  for (var i = 0; i < chars.length; i++) {
    final char = chars[i];
    final isJoiner = char == 0x200C || char == 0x200D;
    final before = i > 0 ? chars[i - 1] : null;
    final after = i + 1 < chars.length ? chars[i + 1] : null;
    if (!isJoiner || _joinerShows(char, before, after)) {
      kept.writeCharCode(char);
    }
  }
  return kept.toString();
}

/// True for a joiner the eye can see: next to an Indic virama (a conjunct,
/// a chillu, or Bengali's ra + joiner + virama), inside an emoji, or between
/// two letters of Arabic script.
bool _joinerShows(int joiner, int? before, int? after) {
  if (before == null) return false;
  if (_isVirama(before)) return true;
  if (after == null) return false;
  if (_isVirama(after)) return true;
  if (joiner == 0x200D && _inEmoji(before) && _isPictograph(after)) {
    return true;
  }
  return _isArabicLetter(before) && _isArabicLetter(after);
}

/// The virama of each Indic script that uses joiners.
bool _isVirama(int char) => const {
  0x094D, 0x09CD, 0x0A4D, 0x0ACD, 0x0B4D, //
  0x0BCD, 0x0C4D, 0x0CCD, 0x0D4D, 0x0DCA,
}.contains(char);

/// An emoji, or the skin tone or emoji selector that ends one.
bool _inEmoji(int char) =>
    _isPictograph(char) ||
    char == 0xFE0F ||
    (char >= 0x1F3FB && char <= 0x1F3FF);

bool _isPictograph(int char) => _pictograph.hasMatch(String.fromCharCode(char));

/// A letter of Arabic script (Persian and Urdu use joiners in words).
bool _isArabicLetter(int char) =>
    (char >= 0x0620 && char <= 0x06FF) || (char >= 0xFB50 && char <= 0xFEFC);

/// [words] with no hidden marks, but the three tag flags kept whole.
String _dropHidden(String words) {
  final kept = StringBuffer();
  var from = 0;
  for (final flag in _tagFlag.allMatches(words)) {
    kept.write(words.substring(from, flag.start).replaceAll(_hiddenMarks, ''));
    kept.write(flag.group(0));
    from = flag.end;
  }
  kept.write(words.substring(from).replaceAll(_hiddenMarks, ''));
  return kept.toString();
}

/// Kevin's address as the person typed it, made plain: an address with no
/// "://" ("kevin.example.com", "kevin.example.com:443") gets "https://", and a doubled
/// "https://https://" loses one. A typo like "https//kevin.example.com" then has
/// a host with no dot, and [goodServerAddress] refuses it.
String kevinAddress(String typed) {
  var address = typed.trim();
  while (address.toLowerCase().startsWith('https://https://')) {
    address = address.substring('https://'.length);
  }
  if (!address.contains('://')) address = 'https://$address';
  return address;
}

/// True if [address] is a safe server address: https only, with a host.
bool goodServerAddress(String address) {
  final u = Uri.tryParse(address.trim());
  if (u == null || u.scheme != 'https') return false;
  // A real server name has a dot inside it ("kevin.example.com"). A typo such as
  // "https://https//kevin.example.com" gives a name like "https" and a "//" path.
  final named = u.host.contains('.') && !u.host.endsWith('.');
  // "kevin.example.com@other.example.com" reads as kevin.example.com, but the password would go
  // to other.example.com: no user part, query or fragment in Kevin's address.
  final plain = u.userInfo.isEmpty && !u.hasQuery && !u.hasFragment;
  return named && plain && !u.path.startsWith('//');
}

/// Where the chat server lists its sibling servers. No login is needed.
const discoveryPath = '/.well-known/kevin';

/// The link-peek service's address from the chat server's own list, or null
/// if the list names none. The app never guesses a host name: a guess could
/// send the login to a server that is someone else's.
String? linksAddress(dynamic discovery) => _listedAddress(discovery, 'links');

/// The secure chat relay's address from the chat server's own list, or null
/// if the list names none.
String? secureAddress(dynamic discovery) =>
    _listedAddress(discovery, 'secure');

/// The address of the server with Kevin's inbox from the chat server's own
/// list, or null if the list names none.
String? errandsAddress(dynamic discovery) =>
    _listedAddress(discovery, 'errands');

/// The https address listed under [name] in the chat server's list, or null.
String? _listedAddress(dynamic discovery, String name) {
  if (discovery is! Map) return null;
  final address = discovery[name];
  if (address is! String || !goodServerAddress(address)) return null;
  return address.trim().replaceAll(RegExp(r'/+$'), '');
}

class KevinApi {
  KevinApi(
    String base, {
    this.refreshCookie,
    this.onRefreshCookie,
    HttpClient? http,
  }) : base = base.trim().replaceAll(RegExp(r'/+$'), ''),
       _http = (http ?? HttpClient())
         ..connectionTimeout = const Duration(seconds: 6);
  final String base;
  String? refreshCookie;

  /// Called with the new renewal key each time the server gives one, and
  /// with null when the login has ended.
  final FutureOr<void> Function(String?)? onRefreshCookie;

  /// Reads the renewal key saved on the phone. Another engine of the app can
  /// have renewed it, and the server takes each key only once.
  Future<String?> Function()? savedCookie;

  /// Runs a renewal while no other engine of the app does.
  Future<void> Function(Future<void> Function() renewal)? runAlone;

  /// Asks another Kevin app for a token, when the login is that app's. It gets
  /// the token that a server refused.
  Future<String> Function(String? refusedToken)? borrowToken;
  final HttpClient _http;
  String? _token;

  /// When [_token] came. It lasts 15 minutes by default.
  DateTime _tokenTime = DateTime.fromMillisecondsSinceEpoch(0);
  List<Map<String, dynamic>>? _list;
  String? _links;

  bool get hasLogin => refreshCookie != null || borrowToken != null;

  Future<(int, dynamic, List<Cookie>)> _raw(
    String method,
    String path, {
    Object? body,
    bool auth = true,
    String? cookie,
    String? at,
  }) async {
    try {
      final req = await _http.openUrl(method, Uri.parse('${at ?? base}$path'));
      req.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (auth && _token != null) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
      }
      if (cookie != null) req.headers.set(HttpHeaders.cookieHeader, cookie);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final res = await req.close().timeout(const Duration(seconds: 60));
      final text = await utf8
          .decodeStream(res)
          .timeout(const Duration(seconds: 60));
      dynamic json;
      try {
        json = jsonDecode(text);
      } on FormatException {
        json = text;
      }
      return (res.statusCode, json, res.cookies);
    } on HandshakeException {
      throw UntrustedServer();
    } on IOException {
      // No route, no name, a closed door.
      throw NotHome();
    } on TimeoutException {
      throw NotHome();
    }
  }

  void _keepToken(String token) {
    _token = token;
    _tokenTime = DateTime.now();
  }

  Future<void> _keepRefresh(List<Cookie> cookies) async {
    for (final c in cookies) {
      if (c.name == 'refreshToken' && c.value.isNotEmpty) {
        refreshCookie = 'refreshToken=${c.value}';
        await onRefreshCookie?.call(refreshCookie);
      }
    }
  }

  /// True when the address answers like the chat server.
  Future<bool> reachable() async {
    try {
      final (status, _, _) = await _raw('GET', '/health', auth: false);
      return status == 200;
    } on KevinError {
      return false;
    }
  }

  /// The password goes to the home server one time and is never stored.
  Future<void> login(String email, String password) async {
    final (status, json, cookies) = await _raw(
      'POST',
      '/api/auth/login',
      auth: false,
      body: {'email': email.trim(), 'password': password},
    );
    if (status == 429) {
      throw KevinError(status, 'Too many tries. Wait five minutes.');
    }
    if (status >= 500) {
      throw KevinError(status, 'Kevin is busy. Try again in a minute.');
    }
    if (status == 200 &&
        json is Map &&
        (json['twoFAPending'] == true || json['tempToken'] != null)) {
      throw KevinError(
        status,
        'This account asks for a second code. This app can\'t do that yet.',
      );
    }
    if (status == 400 || status == 401 || status == 404 || status == 422) {
      throw KevinError(status, 'Wrong email or password.');
    }
    if (status != 200 || json is! Map || json['token'] is! String) {
      throw KevinError(status, 'Sign-in did not work (code $status).');
    }
    _keepToken(json['token'] as String);
    await _keepRefresh(cookies);
  }

  /// A token for another Kevin app. [refusedToken] is one that it got earlier
  /// and that a server refused. This app's token can have expired since then
  /// too, so only a new one is kept.
  Future<String> tokenToLend(String? refusedToken) async {
    if (refusedToken != null) {
      final age = DateTime.now().difference(_tokenTime);
      final isOld = age > const Duration(minutes: 1);
      if (_token == refusedToken || isOld) _token = null;
    }
    if (_token == null) await _refresh();
    return _token!;
  }

  /// A renewal that is on its way. Calls that need a login at the same time
  /// wait for this one: the server replaces the renewal key each time, so a
  /// second renewal with the old key fails.
  Future<void>? _renewing;
  Future<void> _refresh() =>
      _renewing ??= _renew().whenComplete(() => _renewing = null);

  Future<void> _renew() async {
    final borrow = borrowToken;
    if (borrow != null) {
      _keepToken(await borrow(_token));
      return;
    }
    final alone = runAlone;
    if (alone == null) return _renewOwn();
    await alone(_renewOwn);
  }

  Future<void> _renewOwn() async {
    refreshCookie = await savedCookie?.call() ?? refreshCookie;
    if (refreshCookie == null) throw SignedOut();
    final (status, json, cookies) = await _raw(
      'POST',
      '/api/auth/refresh',
      auth: false,
      cookie: refreshCookie,
    );
    if (status == 200 && json is Map && json['token'] is String) {
      _keepToken(json['token'] as String);
      await _keepRefresh(cookies);
      return;
    }
    // Only a clear "no" ends the login. A server that is starting up or busy
    // (502, 503) is not a reason to sign the person out.
    if (status == 200 || status == 401 || status == 403) {
      refreshCookie = null;
      await onRefreshCookie?.call(null);
      throw SignedOut();
    }
    throw KevinError(status, 'Kevin is busy. Try again in a minute.');
  }

  Future<void> logout() async {
    try {
      // The server ends a login only with an access token: a new connection
      // has none yet, so it renews first.
      if (_token == null && refreshCookie != null) await _refresh();
      await _raw('POST', '/api/auth/logout', cookie: refreshCookie);
    } catch (_) {
      // Signing out must work with no network too.
    }
    _token = null;
    refreshCookie = null;
    await onRefreshCookie?.call(null);
  }

  /// A login token that works now. The secure chat relay takes it once, to
  /// learn who this phone is (it asks Kevin's server whose token it is).
  Future<String> freshToken() async {
    await _call('GET', '/api/user');
    return _token ?? (throw SignedOut());
  }

  /// One call with the login kept fresh: a missing or expired token is
  /// renewed once, then the call is repeated. A POST is sent again only
  /// after a 401, which means the server did not act on it.
  Future<dynamic> _call(
    String method,
    String path, {
    Object? body,
    String? at,
  }) async {
    if (_token == null) await _refresh();
    var (status, json, _) = await _raw(method, path, body: body, at: at);
    if (status == 401) {
      await _refresh();
      (status, json, _) = await _raw(method, path, body: body, at: at);
    }
    if (status == 401) throw SignedOut();
    if (status >= 400) {
      // The server's own words are not shown: they can be a web page or a
      // long error, and they are not written for the person.
      throw KevinError(
        status,
        status >= 500
            ? 'Kevin is busy. Try again in a minute.'
            : 'Kevin did not take that (code $status).',
      );
    }
    return json;
  }

  /// Ask the link-peek server where a short Google Maps link goes. The
  /// server asks Google; the phone never does. Null: no place was found.
  Future<MapPlace?> peekLink(String url) async =>
      MapPlace.fromJson(await _askLinkPeek(url));

  /// Ask the link-peek server for the preview of a website. Null: it has
  /// none, or the server is too old to make one (it refuses the link).
  Future<WebPreview?> peekWebsite(String url) async {
    try {
      return WebPreview.fromJson(await _askLinkPeek(url));
    } on KevinError catch (error) {
      if (error.status == 400) return null;
      rethrow;
    }
  }

  /// One call to link-peek. It runs with no tap, so a "no login" from it
  /// never ends the person's Kevin login: only Kevin's own server can say
  /// that.
  Future<dynamic> _askLinkPeek(String url) async {
    final links = await _linksBase();
    if (links == null) throw KevinError(404, 'The link was not found.');
    try {
      return await _call(
        'POST',
        '/api/link/peek',
        body: {'url': url},
        at: links,
      );
    } on SignedOut {
      throw KevinError(401, 'The link was not found.');
    }
  }

  /// The link-peek address the chat server lists, asked once. Null if this
  /// server lists none, and then it is asked again next time.
  Future<String?> _linksBase() async {
    if (_links != null) return _links;
    final (status, json, _) = await _raw('GET', discoveryPath, auth: false);
    if (status != 200) return null;
    return _links = linksAddress(json);
  }

  /// The secure chat address the chat server lists, or null if it lists
  /// none. Asked each time: secure chat is turned on rarely.
  Future<String?> secureBase() async {
    final (status, json, _) = await _raw('GET', discoveryPath, auth: false);
    if (status != 200) return null;
    return secureAddress(json);
  }

  /// Whether Kevin remembers things from texts, or null when the server has
  /// no inbox for them.
  Future<bool?> memorySwitch() async {
    try {
      final json = await _callInbox('GET', '/api/switches');
      return _textSwitch(json);
    } on KevinError catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  /// Turns that on or off for this person. Gives how it is now.
  Future<bool> setMemorySwitch(bool on) async {
    final dynamic json;
    try {
      json = await _callInbox(
        'POST',
        '/api/switches',
        body: {'source': 'text', 'on': on},
      );
    } on KevinError catch (e) {
      if (e.status != 403) rethrow;
      throw KevinError(
        403,
        'Several people use this login, so Kevin keeps nothing for it.',
      );
    }
    return _textSwitch(json) ?? (throw KevinError(500, 'That did not work.'));
  }

  /// Gives Kevin new texts to remember. False when the person's memory
  /// switch is off on the server.
  Future<bool> sendForMemory(Map<String, Object?> item) async {
    try {
      final json = await _callInbox('POST', '/api/items', body: item);
      return json is! Map || json['result'] != 'off';
    } on KevinError catch (e) {
      // It can't take this one: sending it again would end the same way.
      if (e.status == 400 || e.status == 413) return true;
      rethrow;
    }
  }

  /// Gives the home server a debug log. An older server has no place for one
  /// and answers with a 400, 401 or 404.
  Future<void> sendDebugLog(String log) async {
    // Throws SignedOut when the login has ended, so a 401 below can only mean
    // an older server.
    await freshToken();
    try {
      await _callInbox(
        'POST',
        '/api/debug-logs',
        body: {'app': 'Kevin Texts', 'log': log},
      );
    } on KevinError catch (e) {
      if (!const [400, 401, 404].contains(e.status)) rethrow;
      throw KevinError(
        e.status,
        'Kevin\'s server did not take the debug log. It may need an update.',
      );
    }
  }

  bool? _textSwitch(dynamic json) {
    final on = json is Map ? json['text'] : null;
    return on is bool ? on : null;
  }

  /// One call to the errands address, where Kevin's inbox is too. Most run
  /// with no tap, so a "no login" from it
  /// never ends the person's Kevin login, as in [_askLinkPeek].
  Future<dynamic> _callInbox(
    String method,
    String path, {
    Object? body,
  }) async {
    final (status, list, _) = await _raw('GET', discoveryPath, auth: false);
    final errands = status == 200 ? errandsAddress(list) : null;
    if (errands == null) {
      throw KevinError(status == 200 ? 404 : status, 'Kevin has no inbox.');
    }
    try {
      return await _call(method, path, body: body, at: errands);
    } on SignedOut {
      throw KevinError(401, 'Kevin did not take that. Try again.');
    }
  }

  /// The model entries the server offers.
  Future<List<Map<String, dynamic>>> _specs() async {
    if (_list != null) return _list!;
    List models(dynamic cfg) =>
        cfg is Map ? ((cfg['modelSpecs'] as Map?)?['list'] as List? ?? []) : [];
    var list = models(await _call('GET', '/api/config'));
    if (list.isEmpty) {
      await _refresh();
      list = models(await _call('GET', '/api/config'));
    }
    if (list.isEmpty) throw KevinError(500, 'Kevin offers no model.');
    return _list = [
      for (final s in list)
        if (s is Map) Map<String, dynamic>.from(s),
    ];
  }

  /// The entry for the person's own talk: the server's default one.
  Future<Map<String, dynamic>> _defaultSpec() async {
    final list = await _specs();
    return list.firstWhere(
      (s) => s['default'] == true,
      orElse: () => list.first,
    );
  }

  /// The entry with no tools, for the Kevin buttons. The server decides
  /// which tools an entry has, and adds them whatever the app asks for. So
  /// "no tools" can't be asked for; it must be an entry of its own. If the
  /// server has none, the question is NOT sent with another entry.
  Future<Map<String, dynamic>> _helperSpec() async {
    for (final s in await _specs()) {
      final tools = s['mcpServers'];
      if (s['name'] == helperSpec &&
          (tools == null || (tools is List && tools.isEmpty))) {
        return s;
      }
    }
    throw KevinError(501, 'Kevin at home is not set up for texts yet.');
  }

  Future<List<KevinMessage>> messages(String conversationId) async {
    final json = await _call('GET', '/api/messages/$conversationId');
    return [
      for (final m in json is List ? json : const [])
        if (m is Map) KevinMessage.fromJson(Map<String, dynamic>.from(m)),
    ];
  }

  /// Sends [text]. Returns the conversation id (new for a first message).
  ///
  /// [helper]: a Kevin button's question. It holds other people's words, and
  /// those words must never be able to make Kevin do a thing at home. So it
  /// goes to the server's entry with no tools ([helperSpec]), or not at all,
  /// and the server does not keep it in the person's list of chats.
  Future<String> send(
    String text, {
    String? conversationId,
    String? parentMessageId,
    bool helper = false,
  }) async {
    final spec = helper ? await _helperSpec() : await _defaultSpec();
    final preset = Map<String, dynamic>.from(spec['preset'] as Map? ?? {});
    final endpoint = '${preset['endpoint']}';
    final body = <String, dynamic>{
      'text': text,
      'sender': 'User',
      'isCreatedByUser': true,
      'parentMessageId': parentMessageId ?? _noParent,
      'conversationId': conversationId,
      'messageId': _uuid(),
      'error': false,
      'endpoint': endpoint,
      'endpointType': 'custom',
      'model': preset['model'],
      'modelLabel': preset['modelLabel'],
      'spec': spec['name'],
      'maxContextTokens': preset['maxContextTokens'],
      'key': 'never',
      'isTemporary': helper,
      'isRegenerate': false,
      'isContinued': false,
      'ephemeralAgent': {
        'mcp': helper ? const [] : (spec['mcpServers'] ?? const []),
      },
      'timezone': DateTime.now().timeZoneName,
      'clientRequestId': _uuid(),
      'generationProtocolVersion': 2,
    }..removeWhere((_, v) => v == null);
    final json = await _call('POST', '/api/agents/chat/$endpoint', body: body);
    final id = json is Map
        ? (json['conversationId'] ?? json['streamId'])
        : null;
    if (id is! String) throw KevinError(500, 'Kevin did not start a reply.');
    return id;
  }

  Future<bool> replying(String conversationId) async {
    final json = await _call(
      'GET',
      '/api/agents/chat/status/$conversationId?generationProtocolVersion=2',
    );
    return json is Map && json['active'] == true;
  }

  /// Wait until Kevin has finished his reply in [conversationId], then give
  /// the whole talk back.
  ///
  /// The server can say "not busy" a moment before the reply is saved, so
  /// "not busy" is believed only when the reply is there (or after a few
  /// more looks). One look that fails does not end the wait.
  Future<List<KevinMessage>> waitForReply(
    String conversationId, {
    Duration every = const Duration(seconds: 2),
    Duration limit = const Duration(minutes: 3),
  }) async {
    final end = DateTime.now().add(limit);
    var misses = 0, quiet = 0;
    while (true) {
      await Future<void>.delayed(every);
      if (DateTime.now().isAfter(end)) {
        throw KevinError(504, 'Kevin took too long. Try again.');
      }
      bool busy;
      try {
        busy = await replying(conversationId);
        misses = 0;
      } on SignedOut {
        rethrow;
      } on KevinError catch (e) {
        if ((e is! NotHome && e.status < 500) || ++misses >= 3) rethrow;
        continue;
      }
      if (busy) {
        quiet = 0;
        continue;
      }
      final talk = await messages(conversationId);
      if (talk.isNotEmpty && !talk.last.fromUser && talk.last.failed) {
        throw KevinFailed();
      }
      final done =
          talk.isNotEmpty && !talk.last.fromUser && talk.last.text.isNotEmpty;
      if (done || ++quiet >= 5) return talk;
    }
  }
}

final _rng = Random.secure();
String _uuid() {
  final r = List<int>.generate(16, (_) => _rng.nextInt(256));
  r[6] = (r[6] & 0x0f) | 0x40;
  r[8] = (r[8] & 0x3f) | 0x80;
  final h = r.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}
