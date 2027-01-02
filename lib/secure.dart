// Secure chat: MLS with a post-quantum ciphersuite, through your server's
// own relay. The other end of this line is the Android side
// (android/.../SecureBridge.kt and Secure.kt), where the app's MLS engine
// seals every message before it leaves the phone.
import 'dart:async';

import 'package:flutter/services.dart';

import 'kevin.dart';
import 'texts.dart';

/// Where secure chat is.
enum SecureState {
  /// Not signed in on this phone.
  signedOut,

  /// Signed in, and the home server answers.
  home,

  /// Signed in, but the home server is not in reach (away, no VPN).
  away,

  /// Signed in, and the phone has not heard from the home server yet since
  /// the app started. Not "away": that would show the VPN warning at home.
  starting,
}

/// The agents a server can have. The relay lets nobody else have their accounts.
enum ServerAgent {
  /// Repairs the server.
  builder('builder:agent'),

  /// Reads security news for the server.
  security('security:agent');

  const ServerAgent(this.account);
  final String account;
}

/// How an agent is doing.
enum AgentStatus {
  /// It answers on the graphics card.
  gpu,

  /// It answers on the processor, which is slower.
  cpu,

  /// It is not running.
  off,
}

/// How the server says an agent is doing.
AgentStatus agentStatusFrom(Object? status) => switch (status) {
  'gpu' => AgentStatus.gpu,
  'cpu' => AgentStatus.cpu,
  _ => AgentStatus.off,
};

/// One secure chat in the list.
class SecureChat {
  const SecureChat({
    required this.id,
    required this.members,
    required this.names,
    required this.name,
    required this.date,
    required this.snippet,
    required this.unread,
    required this.private,
    this.kevinOn = false,
    this.changedKeys = const [],
    this.pinned = false,
    this.pinRank = 0,
  });
  final String id;

  /// The other people's account ids, and a name for each.
  final List<String> members, names;

  /// The chat's own name, if someone gave it one.
  final String? name;
  final DateTime date;
  final String snippet;
  final int unread;

  /// Kevin is off in this chat, for good, and the chat is locked.
  final bool private;

  /// "Ask Kevin" works here: someone in the chat turned it on. Never in a
  /// private chat.
  final bool kevinOn;

  /// Account ids of the people here whose security key is not the one this
  /// phone knows them by: a new phone, or someone in the middle.
  final List<String> changedKeys;

  /// The person pinned it to the top of the list. The chat list fills in
  /// this and [pinRank], from the same pins as the text chats.
  final bool pinned;

  /// Where it is among the pinned chats: 0 is the top.
  final int pinRank;

  SecureChat copyWith({bool? pinned, int? pinRank}) => SecureChat(
    id: id,
    members: members,
    names: names,
    name: name,
    date: date,
    snippet: snippet,
    unread: unread,
    private: private,
    kevinOn: kevinOn,
    changedKeys: changedKeys,
    pinned: pinned ?? this.pinned,
    pinRank: pinRank ?? this.pinRank,
  );

  /// The name shown for an account id of this chat.
  String nameOf(String account) {
    final at = members.indexOf(account);
    return at >= 0 && at < names.length ? names[at] : account;
  }

  /// The server's agent this chat is with, or null in a chat with people.
  ServerAgent? get agent {
    if (members.length != 1) return null;
    for (final agent in ServerAgent.values) {
      if (agent.account == members.first) return agent;
    }
    return null;
  }

  ChatKind get kind => private ? ChatKind.private : ChatKind.secure;
  String get people => names.isEmpty ? 'Only you' : names.join(', ');
  String get title => secureChatTitle(people, name);

  static SecureChat fromMap(Map<Object?, Object?> m) => SecureChat(
    id: '${m['id'] ?? ''}',
    members: _strings(m['members']),
    names: _strings(m['names']),
    name: m['name'] is String ? m['name'] as String : null,
    date: DateTime.fromMillisecondsSinceEpoch(
      m['date'] is int ? m['date'] as int : 0,
    ),
    snippet: '${m['snippet'] ?? ''}',
    unread: m['unread'] is int ? m['unread'] as int : 0,
    // Anything but a clear "false" is private: when in doubt, Kevin is off.
    private: m['private'] != false,
    kevinOn: m['kevin'] == true && m['private'] == false,
    changedKeys: _strings(m['changedKeys']),
  );
}

/// A secure chat's title: its people, and its name after them if it has one.
String secureChatTitle(String people, String? name) =>
    name == null ? people : '$people · $name';

/// The safety number this phone shares with one person in one chat.
class SafetyNumber {
  const SafetyNumber(this.digits, this.code);

  /// 60 digits. Both phones show the same ones when nobody swapped a key.
  final String digits;

  /// The same digits as a QR code: one string per row, '1' is a dark square.
  final List<String> code;

  /// The digits in groups of five, easy to read out.
  List<String> get groups => [
    for (var start = 0; start + 5 <= digits.length; start += 5)
      digits.substring(start, start + 5),
  ];
}

enum SecureSend { done, sending, failed }

/// Where the picture of a secure message is.
enum SecurePicture {
  /// On this phone.
  here,

  /// Still at the home server; the phone fetches it by itself.
  waiting,

  /// It can't be fetched any more.
  gone,
}

/// Where the phone says a picture is. Null: the message has none.
SecurePicture? securePictureFrom(Object? state) => switch (state) {
  'here' => SecurePicture.here,
  'waiting' => SecurePicture.waiting,
  'gone' => SecurePicture.gone,
  _ => null,
};

/// One message of a secure chat.
class SecureMessage {
  const SecureMessage({
    required this.id,
    required this.sender,
    required this.senderName,
    required this.body,
    required this.date,
    required this.mine,
    required this.state,
    this.unreadable = false,
    this.local = false,
    this.picture,
  });
  final String id, sender, senderName, body;
  final DateTime date;
  final bool mine;
  final SecureSend state;

  /// This phone has no key for it (yet). [body] says so; it is not a message.
  final bool unreadable;

  /// Still on this phone only, so it can be taken back.
  final bool local;

  /// Set when the message is a picture. [body] is then the words under it,
  /// and can be empty.
  final SecurePicture? picture;

  static SecureMessage fromMap(Map<Object?, Object?> m) => SecureMessage(
    id: '${m['id'] ?? ''}',
    sender: '${m['sender'] ?? ''}',
    senderName: '${m['senderName'] ?? ''}',
    body: '${m['body'] ?? ''}',
    date: DateTime.fromMillisecondsSinceEpoch(
      m['date'] is int ? m['date'] as int : 0,
    ),
    mine: m['mine'] == true,
    state: switch (m['state']) {
      'failed' => SecureSend.failed,
      'sending' => SecureSend.sending,
      _ => SecureSend.done,
    },
    unreadable: m['unreadable'] == true,
    local: m['local'] == true,
    picture: securePictureFrom(m['picture']),
  );
}

/// An account on your Kevin server, to start a chat with.
class Person {
  const Person(this.id, this.name);
  final String id, name;
}

List<String> _strings(Object? v) => v is List
    ? [
        for (final x in v)
          if (x is String) x,
      ]
    : const [];

/// Words for the person when a secure chat job can't be done.
class SecureProblem implements Exception {
  SecureProblem(this.words);
  final String words;
  @override
  String toString() => words;
}

/// What the screens need from secure chat. Tests use a fake one.
abstract interface class SecureApi {
  /// Fires with "rooms", or with a chat's id when that chat changed.
  Stream<String> get changes;

  /// Fires with (chat id, who is typing).
  Stream<(String, List<String>)> get typing;
  Future<SecureState> state();

  /// The secure chat server this phone signed in to, or null.
  Future<String?> server();

  /// Turn secure chat on with the person's Kevin login ([kevinToken]).
  /// Throws [SecureProblem] with words for the person.
  Future<void> signIn(String server, String kevinToken);

  /// The phone's secure chat login ends soon (it lasts 30 days), or ended.
  Future<bool> renewDue();

  /// Renew the secure chat login with a fresh Kevin login. Chats stay.
  Future<void> renew(String kevinToken);
  Future<void> signOut();
  Future<List<SecureChat>> chats();

  /// The chats with [words] in any message. Never a private chat.
  Future<Set<String>> chatsWithWords(String words);
  Future<List<SecureMessage>> messages(String chatId);

  /// Send words, pictures, or both. [pictures]: tokens from
  /// [TextsApi.pickPicture] with `secure`. Throws [SecureProblem] with words
  /// for the person when the home server is too old for pictures.
  Future<void> send(
    String chatId,
    String body, {
    List<int> pictures = const [],
  });

  /// The picture of a message, as a JPEG. Null if it is not on this phone.
  Future<Uint8List?> picture(String chatId, String messageId);

  /// Take back a message that did not go out yet.
  Future<void> cancel(String chatId, String messageId);
  Future<void> markRead(String chatId);

  /// Show a chat as unread again, with no notification.
  Future<void> markUnread(String chatId);
  Future<void> setTyping(String chatId, bool on);

  /// The person looks at this chat now ([chatId]), or at none (null). The
  /// phone shows no notification for the chat that is in front.
  Future<void> setFront(String? chatId);

  /// The chat left the screen.
  Future<void> close(String chatId);

  /// A new chat. Kevin starts off. [private]: he stays off for good, and
  /// the chat is locked. Gives its id.
  Future<String> create(List<String> users, {String? name, bool private});

  /// Take a chat and its messages off this phone.
  Future<void> forget(String chatId);

  /// The server's agents that this person may chat with, and how each is
  /// doing. Throws when the server can't be reached.
  Future<Map<ServerAgent, AgentStatus>> agents();

  /// Turn "Ask Kevin" on or off in a chat, for everyone in it.
  Future<void> setKevin(String chatId, bool on);

  /// Give a chat a new name, for everyone in it. Null takes the name away.
  /// Gives the name as saved.
  Future<String?> setName(String chatId, String? name);
  Future<List<Person>> people(String term);

  /// The safety number with [account] in a chat.
  Future<SafetyNumber> safetyNumber(String chatId, String account);

  /// The person compared [digits] with [account]'s phone: accept the key
  /// that gives that number. Refused if the key in the chat changed since.
  Future<void> trustKey(String chatId, String account, String digits);

  /// Open the camera and read one QR code. Null if the person went back.
  Future<String?> scanCode();
}

class SecureChannel implements SecureApi {
  static const _methods = MethodChannel(
    'io.github.kevin_the_llm.kevintexts/secure',
  );
  static const _events = EventChannel(
    'io.github.kevin_the_llm.kevintexts/secure_changes',
  );
  static const _scan = MethodChannel('io.github.kevin_the_llm.kevintexts/scan');

  late final Stream<Map<Object?, Object?>> _all = _events
      .receiveBroadcastStream()
      .where((e) => e is Map)
      .cast<Map<Object?, Object?>>();

  @override
  late final Stream<String> changes = _all
      .where((e) => e['what'] is String && e['what'] != 'typing')
      .map((e) => e['what'] as String);

  @override
  late final Stream<(String, List<String>)> typing = _all
      .where((e) => e['what'] == 'typing' && e['room'] is String)
      .map((e) => (e['room'] as String, _strings(e['users'])));

  Future<T?> _do<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _methods.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      throw SecureProblem(e.message ?? 'That did not work. Try again.');
    }
  }

  @override
  Future<String?> server() async {
    final m = await _methods.invokeMapMethod<Object?, Object?>('state');
    final s = m?['server'];
    return s is String && s.isNotEmpty ? s : null;
  }

  @override
  Future<SecureState> state() async {
    final m = await _methods.invokeMapMethod<Object?, Object?>('state');
    return switch (m?['state']) {
      'home' => SecureState.home,
      'away' => SecureState.away,
      'starting' => SecureState.starting,
      _ => SecureState.signedOut,
    };
  }

  @override
  Future<void> signIn(String server, String kevinToken) =>
      _do('signIn', {'server': server, 'kevinToken': kevinToken});

  @override
  Future<bool> renewDue() async {
    final m = await _methods.invokeMapMethod<Object?, Object?>('state');
    return m?['renewDue'] == true;
  }

  @override
  Future<void> renew(String kevinToken) =>
      _do('renew', {'kevinToken': kevinToken});

  @override
  Future<void> signOut() => _do('signOut');

  @override
  Future<List<SecureChat>> chats() async => [
    for (final m in await _do<List<Object?>>('chats') ?? const [])
      if (m is Map) SecureChat.fromMap(m),
  ];

  @override
  Future<Set<String>> chatsWithWords(String words) async {
    final found = await _do<List<Object?>>('chatsWithWords', {'words': words});
    return {...?found?.whereType<String>()};
  }

  @override
  Future<void> setKevin(String chatId, bool on) =>
      _do('setKevin', {'room': chatId, 'on': on});

  @override
  Future<String?> setName(String chatId, String? name) =>
      _do<String>('setName', {'room': chatId, 'name': name});

  @override
  Future<List<SecureMessage>> messages(String chatId) async => [
    for (final m
        in await _do<List<Object?>>('messages', {'room': chatId}) ?? const [])
      if (m is Map) SecureMessage.fromMap(m),
  ];

  @override
  Future<void> send(
    String chatId,
    String body, {
    List<int> pictures = const [],
  }) => _do('send', {'room': chatId, 'body': body, 'pictures': pictures});

  @override
  Future<Uint8List?> picture(String chatId, String messageId) =>
      _do<Uint8List>('picture', {'room': chatId, 'id': messageId});

  @override
  Future<void> cancel(String chatId, String messageId) =>
      _do('cancel', {'room': chatId, 'id': messageId});

  @override
  Future<void> markRead(String chatId) => _do('markRead', {'room': chatId});

  @override
  Future<void> markUnread(String chatId) =>
      _do('markUnread', {'room': chatId});

  @override
  Future<void> setTyping(String chatId, bool on) =>
      _do('typing', {'room': chatId, 'on': on});

  @override
  Future<void> setFront(String? chatId) => _do('front', {'room': chatId});

  @override
  Future<void> close(String chatId) => _do('close', {'room': chatId});

  @override
  Future<String> create(
    List<String> users, {
    String? name,
    bool private = false,
  }) async =>
      await _do<String>('create', {
        'users': users,
        'name': name,
        'private': private,
      }) ??
      (throw SecureProblem('The chat was not made. Try again.'));

  @override
  Future<void> forget(String chatId) => _do('forget', {'room': chatId});

  @override
  Future<Map<ServerAgent, AgentStatus>> agents() async {
    final offered = await _do<List<Object?>>('agents') ?? const [];
    final agents = <ServerAgent, AgentStatus>{};
    for (final answer in offered.cast<Map<Object?, Object?>>()) {
      // An agent that this version of the app doesn't know is left out.
      for (final agent in ServerAgent.values) {
        if (agent.account == answer['account']) {
          agents[agent] = agentStatusFrom(answer['status']);
        }
      }
    }
    return agents;
  }

  @override
  Future<List<Person>> people(String term) async => [
    for (final m
        in await _do<List<Object?>>('people', {'term': term}) ?? const [])
      if (m is Map && m['id'] is String)
        Person(m['id'] as String, '${m['name'] ?? m['id']}'),
  ];

  @override
  Future<SafetyNumber> safetyNumber(String chatId, String account) async {
    final m = await _do<Map<Object?, Object?>>('safetyNumber', {
      'room': chatId,
      'account': account,
    });
    final digits = m?['digits'];
    if (digits is! String || digits.isEmpty) {
      throw SecureProblem('That did not work. Try again.');
    }
    return SafetyNumber(digits, _strings(m?['code']));
  }

  @override
  Future<void> trustKey(String chatId, String account, String digits) =>
      _do('trustKey', {'room': chatId, 'account': account, 'digits': digits});

  @override
  Future<String?> scanCode() async {
    try {
      return await _scan.invokeMethod<String>('scan');
    } on PlatformException {
      return null;
    }
  }
}
