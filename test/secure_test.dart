import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/secure.dart';
import 'package:kevintexts/secure_screens.dart';
import 'package:kevintexts/texts.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show FakeKevin, app, now;
import 'tooltip_finder.dart';

/// Secure chat in memory. It records what the screens ask for.
class FakeSecure implements SecureApi {
  SecureState now = SecureState.home;
  List<SecureChat> list = [];
  Map<String, List<SecureMessage>> all = {};
  List<Person> family = const [Person('@robin:example.com', 'Robin')];
  final sent = <(String, String)>[];
  final cancelled = <(String, String)>[];
  final made = <(List<String>, String?, bool)>[];
  final fronts = <String?>[];

  /// Each chat whose messages a screen asked for.
  final asked = <String>[];
  final read = <String>[];
  final _changes = StreamController<String>.broadcast();

  @override
  Stream<String> get changes => _changes.stream;
  @override
  Stream<(String, List<String>)> get typing => typingNotes.stream;
  final typingNotes = StreamController<(String, List<String>)>.broadcast();
  @override
  Future<SecureState> state() async => now;
  @override
  Future<String?> server() async =>
      now == SecureState.signedOut ? null : 'https://secure.example.com';
  final signIns = <(String, String)>[];
  @override
  Future<void> signIn(String server, String kevinToken) async =>
      signIns.add((server, kevinToken));
  final kevinSwitches = <(String, bool)>[];
  @override
  Future<void> setKevin(String chatId, bool on) async =>
      kevinSwitches.add((chatId, on));

  /// Each rename asked for. [renameFails]: saving a name throws.
  final renames = <(String, String?)>[];
  bool renameFails = false;
  @override
  Future<String?> setName(String chatId, String? name) async {
    if (renameFails) {
      throw SecureProblem('Someone else changed this chat. Try again.');
    }
    renames.add((chatId, name));
    return name;
  }

  bool due = false;
  final renewals = <String>[];
  @override
  Future<bool> renewDue() async => due;
  @override
  Future<void> renew(String kevinToken) async {
    renewals.add(kevinToken);
    due = false;
  }

  @override
  Future<void> signOut() async => now = SecureState.signedOut;
  @override
  Future<List<SecureChat>> chats() async => list;

  /// Every chat with the words, also a private one: the screen must not
  /// show that one even if the phone gave it.
  @override
  Future<Set<String>> chatsWithWords(String words) async => {
    for (final chat in all.entries)
      if (chat.value.any((message) => message.body.contains(words))) chat.key,
  };
  @override
  Future<List<SecureMessage>> messages(String chatId) async {
    asked.add(chatId);
    return all[chatId] ?? const [];
  }

  @override
  Future<void> send(
    String chatId,
    String body, {
    List<int> pictures = const [],
  }) async {
    if (sendFails) throw Exception('send failed');
    final problem = sendProblem;
    if (problem != null) throw SecureProblem(problem);
    sent.add((chatId, body));
    sentPictures.add(pictures);
  }

  /// The tokens of each send, in step with [sent].
  final sentPictures = <List<int>>[];

  /// Set: a send fails with these words for the person.
  String? sendProblem;

  /// The pictures on this phone, by message id.
  final pictures = <String, Uint8List>{};
  @override
  Future<Uint8List?> picture(String chatId, String messageId) async =>
      pictures[messageId];

  void tellChanged(String what) => _changes.add(what);

  bool sendFails = false;
  @override
  Future<void> cancel(String chatId, String messageId) async =>
      cancelled.add((chatId, messageId));
  @override
  Future<void> markRead(String chatId) async => read.add(chatId);
  final markedUnread = <String>[];
  @override
  Future<void> markUnread(String chatId) async => markedUnread.add(chatId);
  @override
  Future<void> setFront(String? chatId) async => fronts.add(chatId);
  @override
  Future<void> setTyping(String chatId, bool on) async {}
  final closed = <String>[];
  @override
  Future<void> close(String chatId) async => closed.add(chatId);
  @override
  Future<String> create(
    List<String> users, {
    String? name,
    bool private = false,
  }) async {
    made.add((users, name, private));
    return '!new';
  }

  /// The server's agents. [agentsFail]: the server can't be reached.
  Map<ServerAgent, AgentStatus> serverAgents = {};
  bool agentsFail = false;
  @override
  Future<Map<ServerAgent, AgentStatus>> agents() async {
    if (agentsFail) throw SecureProblem('The home server is not in reach.');
    return serverAgents;
  }

  final forgotten = <String>[];
  @override
  Future<void> forget(String chatId) async {
    forgotten.add(chatId);
    list = [
      for (final chat in list)
        if (chat.id != chatId) chat,
    ];
  }

  String digits = '11111222223333344444555556666677777888889999900000aaaaabbbbb'
      .replaceAll(RegExp('[a-z]'), '0');
  String? scanned;
  final trusted = <(String, String, String)>[];
  @override
  Future<SafetyNumber> safetyNumber(String chatId, String account) async =>
      SafetyNumber(digits, const ['010', '101', '010']);
  @override
  Future<void> trustKey(String chatId, String account, String digits) async =>
      trusted.add((chatId, account, digits));
  @override
  Future<String?> scanCode() async => scanned;

  @override
  Future<List<Person>> people(String term) async => term.isEmpty
      ? const []
      : [
          for (final p in family)
            if (p.name.toLowerCase().contains(term.toLowerCase())) p,
        ];
}

SecureChat chatOf({
  bool private = false,
  bool kevinOn = false,
  String? name,
  String snippet = '',
  List<String> changedKeys = const [],
}) => SecureChat(
  id: private ? '!private' : '!secure',
  members: const ['@robin:example.com'],
  names: const ['Robin'],
  name: name,
  date: DateTime(2026, 11, 21, 16),
  snippet: snippet,
  unread: 0,
  private: private,
  kevinOn: kevinOn,
  changedKeys: changedKeys,
);

SecureMessage message(
  String id,
  String body, {
  bool mine = false,
  SecureSend state = SecureSend.done,
  bool local = false,
  SecurePicture? picture,
}) => SecureMessage(
  id: id,
  sender: mine ? '@me:example.com' : '@robin:example.com',
  senderName: mine ? 'Me' : 'Robin',
  body: body,
  date: DateTime(2026, 11, 21, 16),
  mine: mine,
  state: state,
  local: local,
  picture: picture,
);

void main() {
  test('a chat is private unless the phone clearly says it is not', () {
    expect(SecureChat.fromMap({'id': '!a', 'private': false}).private, false);
    expect(SecureChat.fromMap({'id': '!a', 'private': true}).private, true);
    // No word, or a wrong kind of word: Kevin stays off.
    expect(SecureChat.fromMap({'id': '!a'}).private, true);
    expect(SecureChat.fromMap({'id': '!a', 'private': 'no'}).private, true);
    expect(SecureChat.fromMap({'id': '!a'}).kind, ChatKind.private);
  });

  test('no message of a private chat becomes a line for Kevin', () {
    final messages = [message('1', 'It is a surprise.'), message('2', 'OK')];
    expect(secureLinesForKevin(ChatKind.private, messages, 10), isEmpty);
    expect(secureLinesForKevin(ChatKind.secure, messages, 10), hasLength(2));
    // The last ones only, and never one the phone could not read.
    expect(
      secureLinesForKevin(ChatKind.secure, messages, 1).single.words,
      'OK',
    );
    // Kevin gets the time of each, so he knows which are from today.
    expect(
      secureLinesForKevin(ChatKind.secure, messages, 10).map((l) => l.when),
      [
        for (final m in messages)
          if (!m.unreadable && m.body.trim().isNotEmpty) m.date,
      ],
    );
  });

  test('the chat list mixes text chats and secure chats, newest first', () {
    final rows = chatRows(const [], [
      chatOf(name: 'Trip plans'),
      chatOf(private: true),
    ], 'trip');
    expect(rows, hasLength(1));
    expect((rows.single as SecureChat).title, 'Robin · Trip plans');
  });

  testWidgets('a secure chat has no Kevin until someone turns it on', (
    tester,
  ) async {
    final api = FakeSecure()
      ..all = {
        '!secure': [message('1', 'On my way home now.')],
      };
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: api,
          texts: FakeTexts(),
          chat: chatOf(),
          kevin: FakeKevin(),
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Replies'), findsNothing);
    expect(findTooltip('Ask Kevin about this chat'), findsNothing);
    await tester.tap(findTooltip('Chat settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kevin can help'));
    await tester.pumpAndSettle();
    expect(api.kevinSwitches, [('!secure', true)]);
    expect(find.text('Replies'), findsOneWidget);
  });

  testWidgets('rename a secure chat from its menu, for everyone in it', (
    tester,
  ) async {
    final api = FakeSecure();
    final chat = chatOf(name: 'Trip plans');
    await tester.pumpWidget(
      app(SecureChatScreen(api: api, texts: FakeTexts(), chat: chat, now: now)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Robin · Trip plans'), findsOneWidget);
    await tester.tap(findTooltip('Chat settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename chat'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Everyone in this chat sees it.'),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField).last, '  Beach week ');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.renames, [('!secure', 'Beach week')]);
    expect(find.text('Robin · Beach week'), findsOneWidget);
  });

  testWidgets('tapping a secure chat\'s name renames it; empty takes the '
      'name away', (tester) async {
    final api = FakeSecure();
    final chat = chatOf(name: 'Trip plans');
    await tester.pumpWidget(
      app(SecureChatScreen(api: api, texts: FakeTexts(), chat: chat, now: now)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Robin · Trip plans'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '   ');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.renames, [('!secure', null)]);
    expect(find.text('Robin'), findsWidgets);
    expect(find.text('Robin · Trip plans'), findsNothing);
  });

  testWidgets('a refused rename keeps the name and says why', (tester) async {
    final api = FakeSecure()..renameFails = true;
    final chat = chatOf(name: 'Trip plans');
    await tester.pumpWidget(
      app(SecureChatScreen(api: api, texts: FakeTexts(), chat: chat, now: now)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Robin · Trip plans'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Beach week');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('Someone else changed this chat. Try again.'),
      findsOneWidget,
    );
    expect(find.text('Robin · Trip plans'), findsOneWidget);
  });

  testWidgets('a rename by someone else shows when the chat list changes', (
    tester,
  ) async {
    final api = FakeSecure();
    final chat = chatOf(name: 'Trip plans');
    api.list = [chat];
    await tester.pumpWidget(
      app(SecureChatScreen(api: api, texts: FakeTexts(), chat: chat, now: now)),
    );
    await tester.pumpAndSettle();
    api.list = [chatOf(name: 'Beach week')];
    api._changes.add('rooms');
    await tester.pumpAndSettle();
    expect(find.text('Robin · Beach week'), findsOneWidget);
  });

  /// A secure chat with Robin on the screen. Robin's key changed if [changed].
  Future<void> pumpChatWithRobin(
    WidgetTester tester,
    FakeSecure api, {
    bool changed = false,
  }) async {
    final chat = chatOf(
      changedKeys: changed ? const ['@robin:example.com'] : const [],
    );
    api.list = [chat];
    await tester.pumpWidget(
      app(SecureChatScreen(api: api, texts: FakeTexts(), chat: chat, now: now)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the chat menu shows the safety number, in groups of five', (
    tester,
  ) async {
    final api = FakeSecure();
    await pumpChatWithRobin(tester, api);
    expect(find.textContaining('new security key'), findsNothing);
    await tester.tap(findTooltip('Chat settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Safety number'));
    await tester.pumpAndSettle();
    expect(find.textContaining('11111  22222  33333'), findsOneWidget);
    expect(find.bySemanticsLabel('Safety number code'), findsOneWidget);
    expect(find.text('The numbers are the same'), findsNothing);
  });

  testWidgets('a changed key warns in the chat until the person says the '
      'numbers are the same', (tester) async {
    final api = FakeSecure();
    await pumpChatWithRobin(tester, api, changed: true);
    await tester.tap(find.textContaining('Robin has a new security key'));
    await tester.pumpAndSettle();
    expect(api.trusted, isEmpty);
    api.list = [chatOf()];
    await tester.ensureVisible(find.text('The numbers are the same'));
    await tester.tap(find.text('The numbers are the same'));
    await tester.pumpAndSettle();
    expect(api.trusted, [('!secure', '@robin:example.com', api.digits)]);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.textContaining('new security key'), findsNothing);
  });

  testWidgets('a scanned code that matches trusts the new key', (tester) async {
    final api = FakeSecure();
    api.scanned = api.digits;
    await pumpChatWithRobin(tester, api, changed: true);
    await tester.tap(find.textContaining('Robin has a new security key'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Scan their code'));
    await tester.tap(find.text('Scan their code'));
    await tester.pumpAndSettle();
    expect(find.textContaining('The codes match'), findsOneWidget);
    expect(api.trusted, [('!secure', '@robin:example.com', api.digits)]);
  });

  testWidgets('a scanned code that differs warns and trusts nothing', (
    tester,
  ) async {
    final api = FakeSecure();
    api.scanned = '0' * 60;
    await pumpChatWithRobin(tester, api, changed: true);
    await tester.tap(find.textContaining('Robin has a new security key'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Scan their code'));
    await tester.tap(find.text('Scan their code'));
    await tester.pumpAndSettle();
    expect(find.textContaining('The codes do not match'), findsOneWidget);
    expect(api.trusted, isEmpty);
  });

  testWidgets('a private chat has no Kevin switch', (tester) async {
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: FakeSecure(),
          texts: FakeTexts(),
          chat: chatOf(private: true),
          kevin: FakeKevin(),
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Chat settings'));
    await tester.pumpAndSettle();
    expect(find.text('Kevin can help'), findsNothing);
    expect(find.text('Safety number'), findsOneWidget);
  });

  testWidgets('a secure chat has the Kevin buttons, and they send nothing '
      'until a tap', (tester) async {
    final api = FakeSecure()
      ..all = {
        '!secure': [message('1', 'On my way home now.')],
      };
    final kevin = FakeKevin();
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: api,
          texts: FakeTexts(),
          chat: chatOf(kevinOn: true),
          kevin: kevin,
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('On my way home now.'), findsOneWidget);
    expect(find.text('Replies'), findsOneWidget);
    // Kevin's mark opens "Ask Kevin". Opening it sends nothing.
    await tester.tap(findTooltip('Ask Kevin about this chat'));
    await tester.pumpAndSettle();
    expect(find.text('Ask Kevin'), findsOneWidget);
    expect(kevin.asked, isEmpty);
    expect(kevin.said, isEmpty);
  });

  testWidgets('a private chat has no Kevin button, hides from screen '
      'recorders, and gives Kevin nothing', (tester) async {
    final api = FakeSecure()
      ..all = {
        '!private': [message('1', 'Do not tell her. It is a surprise.')],
      };
    final kevin = FakeKevin();
    final texts = FakeTexts();
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: api,
          texts: texts,
          chat: chatOf(private: true),
          kevin: kevin,
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Do not tell her. It is a surprise.'), findsOneWidget);
    expect(find.text('Replies'), findsNothing);
    expect(find.text('Help me write'), findsNothing);
    expect(find.text('Sum up'), findsNothing);
    // No Kevin mark in a private chat: no "Ask Kevin".
    expect(findTooltip('Ask Kevin about this chat'), findsNothing);
    expect(texts.secure, [true]);
    expect(kevin.asked, isEmpty);
    expect(kevin.said, isEmpty);
    // The screen closes: the phone may show the app in recordings again.
    await tester.pumpWidget(app(const SizedBox()));
    await tester.pumpAndSettle();
    expect(texts.secure, [true, false]);
  });

  testWidgets('a private chat is locked until the fingerprint or PIN says yes, '
      'and it locks again when the app leaves the screen', (tester) async {
    final api = FakeSecure()
      ..all = {
        '!private': [message('1', 'It is a surprise.')],
      };
    final texts = FakeTexts()..unlockGives = Unlock.no;
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: api,
          texts: texts,
          chat: chatOf(private: true),
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    // It asked one time by itself. The answer was no: nothing is shown,
    // nothing was fetched, and the phone was not told the chat is in front.
    expect(texts.unlockAsked, 1);
    expect(find.text('This private chat is locked.'), findsOneWidget);
    expect(find.text('It is a surprise.'), findsNothing);
    expect(api.asked, isEmpty);
    expect(api.fronts, isEmpty);
    expect(api.read, isEmpty);
    // A new message comes: still nothing.
    api._changes.add('!private');
    await tester.pumpAndSettle();
    expect(api.asked, isEmpty);

    texts.unlockGives = Unlock.ok;
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('It is a surprise.'), findsOneWidget);
    expect(api.fronts, ['!private']);

    // The person presses Home: locked again, and the words are gone.
    texts.unlockGives = Unlock.no;
    for (final s in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    // (No frame is drawn while the app is not shown, so the screen is
    // checked after the return.)
    expect(api.fronts.last, isNull);
    // Back in the app: it asks again.
    for (final s in const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    expect(texts.unlockAsked, 3);
    expect(find.text('This private chat is locked.'), findsOneWidget);
    expect(find.text('It is a surprise.'), findsNothing);
  });

  testWidgets('Home while the phone asks: the return asks again; the end of '
      'the phone\'s own question does not', (tester) async {
    var time = DateTime(2026, 11, 21, 17, 30);
    void leave() {
      for (final s in const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    }

    void comeBack() {
      for (final s in const [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    }

    final texts = FakeTexts()..unlockWaits = Completer<Unlock>();
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: FakeSecure(),
          texts: texts,
          chat: chatOf(private: true),
          now: () => time,
        ),
      ),
    );
    await tester.pump();
    expect(texts.unlockAsked, 1);
    // The person presses Home. The phone closes its question: "no".
    leave();
    texts.unlockWaits!.complete(Unlock.no);
    await tester.pump();
    // A minute later they come back: the app asks again by itself.
    time = time.add(const Duration(minutes: 1));
    texts.unlockWaits = Completer<Unlock>();
    comeBack();
    await tester.pump();
    expect(texts.unlockAsked, 2);

    // An old phone: its PIN screen covers the app, the person closes it,
    // and the app is in front again at once. That is not a new visit.
    leave();
    texts.unlockWaits!.complete(Unlock.no);
    await tester.pump();
    comeBack();
    await tester.pump();
    expect(texts.unlockAsked, 2);
    expect(find.text('This private chat is locked.'), findsOneWidget);
  });

  testWidgets('a locked private chat does not send its words as a plain '
      'text', (tester) async {
    final api = FakeSecure()
      ..now = SecureState.away
      ..all = {
        '!private': [
          message(
            't1',
            'It is a surprise.',
            mine: true,
            state: SecureSend.failed,
            local: true,
          ),
        ],
      };
    final texts = FakeTexts();
    final plain = <String>[];
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: api,
          texts: texts,
          chat: chatOf(private: true),
          onPlainText: (words) async =>
              () => plain.add(words),
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send as plain text'));
    await tester.pumpAndSettle();
    expect(find.text('Send as a plain text?'), findsOneWidget);
    // The app leaves the screen with the question open, and comes back
    // locked.
    texts.unlockGives = Unlock.no;
    for (final s in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    expect(find.text('This private chat is locked.'), findsOneWidget);
    expect(find.text('Send as a plain text?'), findsNothing);
    expect(api.cancelled, isEmpty);
    expect(plain, isEmpty);
  });

  testWidgets('a phone with no screen lock can\'t open a private chat', (
    tester,
  ) async {
    final api = FakeSecure()
      ..all = {
        '!private': [message('1', 'It is a surprise.')],
      };
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: api,
          texts: FakeTexts()..unlockGives = Unlock.noLock,
          chat: chatOf(private: true),
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('has no screen lock'), findsOneWidget);
    expect(find.text('It is a surprise.'), findsNothing);
    expect(api.asked, isEmpty);
  });

  testWidgets('a secure chat that is not private never asks for a '
      'fingerprint', (tester) async {
    final texts = FakeTexts();
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: FakeSecure(),
          texts: texts,
          chat: chatOf(),
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(texts.unlockAsked, 0);
  });

  testWidgets('no away warning while the app has not heard from home yet', (
    tester,
  ) async {
    final api = FakeSecure()..now = SecureState.starting;
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: api,
          texts: FakeTexts(),
          chat: chatOf(),
          onPlainText: (words) async => null,
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(secureAwayWords), findsNothing);

    api.now = SecureState.away;
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          key: UniqueKey(),
          api: api,
          texts: FakeTexts(),
          chat: chatOf(),
          onPlainText: (words) async => null,
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(secureAwayWords), findsOneWidget);
  });

  testWidgets('away from home: the app asks before it sends a plain text', (
    tester,
  ) async {
    final api = FakeSecure()
      ..now = SecureState.away
      ..all = {
        '!secure': [
          message(
            't1',
            'Are you there',
            mine: true,
            state: SecureSend.failed,
            local: true,
          ),
        ],
      };
    final plain = <String>[];
    // What the "pick a phone number" step gives: null is "picked no one".
    var picks = true;
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: api,
          texts: FakeTexts(),
          chat: chatOf(),
          onPlainText: (words) async => picks ? () => plain.add(words) : null,
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Not sent'), findsOneWidget);
    // Nothing went out as a plain text by itself.
    expect(plain, isEmpty);

    await tester.tap(find.text('Send as plain text'));
    await tester.pumpAndSettle();
    expect(find.text('Send as a plain text?'), findsOneWidget);
    await tester.tap(find.text('Wait for home'));
    await tester.pumpAndSettle();
    expect(plain, isEmpty);
    expect(api.cancelled, isEmpty);

    // Yes, but then no phone number is picked: the secure message is NOT
    // taken back. The words are never in no place.
    picks = false;
    await tester.tap(find.text('Send as plain text'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Send as plain text'));
    await tester.pumpAndSettle();
    expect(api.cancelled, isEmpty);
    expect(plain, isEmpty);

    picks = true;
    await tester.tap(find.text('Send as plain text'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Send as plain text'));
    await tester.pumpAndSettle();
    // The secure one is taken back, so it can't also go out later.
    expect(api.cancelled, [('!secure', 't1')]);
    expect(plain, ['Are you there']);
  });

  testWidgets('words from a private chat, sent as a plain text, get no Kevin '
      'button in the plain chat', (tester) async {
    final kevin = FakeKevin();
    Widget plainChat({required bool kevinOff}) => app(
      ChatScreen(
        key: ValueKey(kevinOff),
        api: FakeTexts(),
        kevin: kevin,
        kind: ChatKind.plain,
        kevinOff: kevinOff,
        threadId: 7,
        title: 'Robin',
        addresses: const ['+15550107'],
        draft: 'Do not tell her. It is a surprise.',
        now: now,
      ),
    );
    await tester.pumpWidget(plainChat(kevinOff: true));
    await tester.pumpAndSettle();
    expect(find.text('Help me write'), findsNothing);
    expect(find.text('Replies'), findsNothing);
    expect(find.text('Sum up'), findsNothing);
    // The same chat, opened the normal way, has them.
    await tester.pumpWidget(plainChat(kevinOff: false));
    await tester.pumpAndSettle();
    expect(find.text('Help me write'), findsOneWidget);
    expect(kevin.asked, isEmpty);
  });

  testWidgets('a text sent from a private chat as a plain text never goes '
      'to Kevin, also on a later visit', (tester) async {
    const secret = 'Do not tell her. It is a surprise.';
    final api = FakeTexts();
    final kevin = FakeKevin()..answer = '- Friday is on.';
    Widget plainChat({required bool kevinOff, String? draft}) => app(
      ChatScreen(
        key: ValueKey(kevinOff),
        api: api,
        kevin: kevin,
        kind: ChatKind.plain,
        kevinOff: kevinOff,
        threadId: 7,
        title: 'Robin',
        addresses: const ['+15550107'],
        draft: draft,
        now: now,
      ),
    );
    await tester.pumpWidget(plainChat(kevinOff: true, draft: secret));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send'));
    await tester.pumpAndSettle();
    expect(api.sent.single.$2, secret);

    // Later the chat is opened the normal way. The phone has the text as
    // an ordinary sent one.
    api.texts = {
      7: [text(1, 'See you Friday'), text(2, secret, mine: true)],
    };
    await tester.pumpWidget(plainChat(kevinOff: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sum up'));
    await tester.pumpAndSettle();
    expect(kevin.asked.single, contains('See you Friday'));
    expect(kevin.asked.single, isNot(contains('surprise')));
  });

  testWidgets('more private texts than marks kept: the oldest one is still '
      'outside what Kevin reads', (tester) async {
    final api = FakeTexts();
    final kevin = FakeKevin()..answer = '- Fine.';
    String? saved;
    final chat = <TextMessage>[];
    for (var i = 0; i <= privateTextsKept; i++) {
      saved = addPrivateMark(saved, 'Secret number $i');
      chat.add(text(i, 'Secret number $i', mine: true));
    }
    chat.add(text(100, 'See you Friday'));
    api
      ..settings[privateTextsKey(7)] = saved!
      ..texts = {7: chat};
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kevin: kevin,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Robin',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sum up'));
    await tester.pumpAndSettle();
    expect(kevin.asked.single, contains('See you Friday'));
    expect(kevin.asked.single, isNot(contains('Secret number')));
  });

  testWidgets('a text from a private chat is not sent when its mark can not '
      'be saved', (tester) async {
    final api = FakeTexts()..settingsFail = true;
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kevin: FakeKevin(),
          kind: ChatKind.plain,
          kevinOff: true,
          threadId: 7,
          title: 'Robin',
          addresses: const ['+15550107'],
          draft: 'Do not tell her. It is a surprise.',
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send'));
    await tester.pumpAndSettle();
    expect(api.sent, isEmpty);
    expect(find.text('The text was not sent. Try again.'), findsOneWidget);
    // The words wait in the box for the next try.
    expect(find.text('Do not tell her. It is a surprise.'), findsOneWidget);
  });

  testWidgets('a secure chat that is not in front does not mark a new '
      'message as read', (tester) async {
    final api = FakeSecure()
      ..all = {
        '!secure': [message('1', 'Hi')],
      };
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: api,
          texts: FakeTexts(),
          chat: chatOf(),
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(api.fronts, ['!secure']);
    expect(api.read, ['!secure']);

    // The person presses Home. A new message comes.
    for (final s in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    expect(api.fronts.last, isNull);
    api.all['!secure'] = [message('1', 'Hi'), message('2', 'Are you there?')];
    api._changes.add('!secure');
    await tester.pumpAndSettle();
    expect(api.read, ['!secure']);

    // Back in the app: now it is read.
    for (final s in const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    expect(api.fronts.last, '!secure');
    expect(api.read, ['!secure', '!secure']);
  });

  testWidgets('the Undo bar goes away when a secure chat, the talk with Kevin '
      'or a new chat opens', (tester) async {
    for (final open in ['Robin', 'Kevin', 'New', 'Private']) {
      final api = FakeSecure()..list = [chatOf()];
      final texts = FakeTexts()..threadList = [thread(1, 'Ann', 'hi')];
      await tester.pumpWidget(
        app(
          ChatListScreen(
            key: ValueKey(open),
            api: texts,
            secure: api,
            kevin: FakeKevin(),
            now: now,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.text('Ann'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('Chat archived'), findsOneWidget);
      switch (open) {
        case 'Robin':
          await tester.tap(find.text('Robin'));
        case 'Kevin':
          await tester.tap(findTooltip('Kevin'));
        case 'New':
          await tester.tap(find.text('New text'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Text message'));
        case 'Private':
          await tester.tap(find.text('New text'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Private chat'));
      }
      await tester.pumpAndSettle();
      expect(find.text('Chat archived'), findsNothing, reason: open);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the chat list renews a secure login that ends soon', (
    tester,
  ) async {
    final api = FakeSecure()..due = true;
    await tester.pumpWidget(
      app(
        ChatListScreen(
          api: FakeTexts(),
          secure: api,
          kevin: FakeKevin(),
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(api.renewals, ['kevin-token']);
  });

  testWidgets('a secure login is not renewed before it is due', (tester) async {
    final api = FakeSecure();
    await tester.pumpWidget(
      app(
        ChatListScreen(
          api: FakeTexts(),
          secure: api,
          kevin: FakeKevin(),
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(api.renewals, isEmpty);
  });

  testWidgets('secure chat can be turned off, after a clear yes', (
    tester,
  ) async {
    final api = FakeSecure();
    await tester.pumpWidget(
      app(ChatListScreen(api: FakeTexts(), secure: api, now: now)),
    );
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Settings'));
    await tester.pumpAndSettle();
    final secureSwitch = find.byKey(const Key('secure-switch'));
    await tester.scrollUntilVisible(
      secureSwitch,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(secureSwitch);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.now, SecureState.home);

    await tester.ensureVisible(secureSwitch);
    await tester.pumpAndSettle();
    await tester.tap(secureSwitch);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Turn off'));
    await tester.pumpAndSettle();
    expect(api.now, SecureState.signedOut);
  });

  testWidgets('signed in to Kevin, the secure chat switch turns it on at '
      'once, at the address Kevin\'s server lists', (tester) async {
    final api = FakeSecure()..now = SecureState.signedOut;
    await tester.pumpWidget(
      app(
        ChatListScreen(
          api: FakeTexts(),
          secure: api,
          kevin: FakeKevin(),
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Settings'));
    await tester.pumpAndSettle();
    final secureSwitch = find.byKey(const Key('secure-switch'));
    await tester.scrollUntilVisible(
      secureSwitch,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(secureSwitch);
    await tester.pumpAndSettle();
    expect(find.text('Turn on secure chat'), findsNothing);
    expect(api.signIns, [('https://secure.kevin.test', 'kevin-token')]);
  });

  testWidgets('signed out of Kevin, turning on secure chat opens Kevin\'s '
      'sign-in, then turns it on', (tester) async {
    final api = FakeSecure()..now = SecureState.signedOut;
    final kevin = FakeKevin()..now = KevinState.signedOut;
    await tester.pumpWidget(
      app(
        ChatListScreen(api: FakeTexts(), secure: api, kevin: kevin, now: now),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Turn on'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in to Kevin'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Email'), 'a@b.c');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'right');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(kevin.signIns, [('https://kevin.test', 'a@b.c')]);
    expect(api.signIns, [('https://secure.kevin.test', 'kevin-token')]);
  });

  testWidgets('a Kevin server that lists no secure chat address asks for it', (
    tester,
  ) async {
    final api = FakeSecure()..now = SecureState.signedOut;
    final kevin = FakeKevin()..secureAddress = null;
    await tester.pumpWidget(
      app(
        ChatListScreen(api: FakeTexts(), secure: api, kevin: kevin, now: now),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Turn on'));
    await tester.pumpAndSettle();
    expect(find.text('Turn on secure chat'), findsOneWidget);
    expect(api.signIns, isEmpty);
  });

  testWidgets('new chat: a private chat is made as private, with its name', (
    tester,
  ) async {
    final api = FakeSecure();
    await tester.pumpWidget(app(SecureNewChat(api: api, private: true)));
    await tester.pumpAndSettle();
    expect(
      find.text('Type a name to find a person on your Kevin server.'),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField).first, 'rob');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Robin'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Birthday plans');
    await tester.tap(find.text('Start private chat'));
    await tester.pumpAndSettle();
    expect(api.made, hasLength(1));
    expect(api.made.single.$1, ['@robin:example.com']);
    expect(api.made.single.$2, 'Birthday plans');
    expect(api.made.single.$3, true);
  });

  testWidgets('the search finds an older secure message, but never a private '
      'chat', (tester) async {
    final secret = chatOf(private: true);
    final open = chatOf();
    final api = FakeSecure()
      ..list = [secret, open]
      ..all = {
        secret.id: [message('1', 'The surprise is at noon')],
        open.id: [message('2', 'Lunch at noon'), message('3', 'OK')],
      };
    await tester.pumpWidget(
      app(ChatListScreen(api: FakeTexts(), secure: api, now: now)),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'noon');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('s:${open.id} false')), findsOneWidget);
    expect(find.byKey(ValueKey('s:${secret.id} false')), findsNothing);
  });

  Future<void> openChat(
    WidgetTester tester,
    FakeSecure api,
    FakeTexts texts, {
    SecureChat? chat,
    Future<VoidCallback?> Function(String words)? onPlainText,
  }) async {
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: api,
          texts: texts,
          chat: chat ?? chatOf(),
          onPlainText: onPlainText,
          now: now,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('a picked picture goes out with the words under it', (
    tester,
  ) async {
    final api = FakeSecure();
    final texts = FakeTexts()..nextPick = Picked(5, onePixel);
    await openChat(tester, api, texts);
    await tester.tap(findTooltip('Add a picture'));
    await tester.pumpAndSettle();
    expect(texts.picksForSecure, [true]);
    await tester.enterText(find.byType(TextField), 'Our new cat');
    await tester.pump();
    await tester.tap(findTooltip('Send secure message'));
    await tester.pumpAndSettle();
    expect(api.sent, [('!secure', 'Our new cat')]);
    expect(api.sentPictures, [
      [5],
    ]);
    // The phone does not have to keep it any more, and the box is empty.
    expect(texts.dropped, [5]);
    expect(findTooltip('Take this picture out'), findsNothing);
  });

  testWidgets('a picture goes out with no words, and comes back if the server '
      'is too old for it', (tester) async {
    final api = FakeSecure()..sendProblem = 'Your home server needs an update.';
    final texts = FakeTexts()..nextPick = Picked(6, onePixel);
    await openChat(tester, api, texts);
    await tester.tap(findTooltip('Add a picture'));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send secure message'));
    await tester.pumpAndSettle();
    expect(find.text('Your home server needs an update.'), findsOneWidget);
    expect(findTooltip('Take this picture out'), findsOneWidget);
    expect(texts.dropped, isEmpty);
    api.sendProblem = null;
    await tester.tap(findTooltip('Send secure message'));
    await tester.pumpAndSettle();
    expect(api.sent, [('!secure', '')]);
    expect(api.sentPictures, [
      [6],
    ]);
  });

  testWidgets('a picture shows once the phone has it, and opens large', (
    tester,
  ) async {
    final api = FakeSecure()
      ..all = {
        '!secure': [message('1', '', picture: SecurePicture.waiting)],
      };
    await openChat(tester, api, FakeTexts());
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    api
      ..pictures['1'] = onePixel
      ..all = {
        '!secure': [message('1', '', picture: SecurePicture.here)],
      }
      ..tellChanged('!secure');
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel(RegExp('Tap to see it large')),
      findsOneWidget,
    );
    // A picture has no size, so nothing to tap, until it is decoded.
    final shown = find.byType(Image);
    await tester.runAsync(
      () => precacheImage(
        tester.widget<Image>(shown).image,
        tester.element(shown),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(shown);
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsOneWidget);
  });

  testWidgets('a picture that can\'t come says why', (tester) async {
    final api = FakeSecure()
      ..now = SecureState.away
      ..all = {
        '!secure': [
          message('1', 'The garden', picture: SecurePicture.waiting),
          message('2', '', picture: SecurePicture.gone),
        ],
      };
    await openChat(tester, api, FakeTexts());
    expect(find.text('The picture comes when you are home.'), findsOneWidget);
    expect(
      find.text('This picture can\'t be fetched any more.'),
      findsOneWidget,
    );
    expect(find.textContaining('The garden'), findsOneWidget);
  });

  testWidgets('a picture that waits for home can be removed, not sent as a '
      'plain text', (tester) async {
    final api = FakeSecure()
      ..now = SecureState.away
      ..pictures['1'] = onePixel
      ..all = {
        '!secure': [
          message(
            '1',
            'The garden',
            mine: true,
            local: true,
            state: SecureSend.sending,
            picture: SecurePicture.here,
          ),
        ],
      };
    await openChat(
      tester,
      api,
      FakeTexts(),
      onPlainText: (_) async => () {},
    );
    await tester.pumpAndSettle();
    expect(find.text('Send as plain text'), findsNothing);
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(api.cancelled, [('!secure', '1')]);
  });

  testWidgets('a picture in a private chat is not read while it is locked', (
    tester,
  ) async {
    final api = FakeSecure()
      ..pictures['1'] = onePixel
      ..all = {
        '!private': [message('1', '', picture: SecurePicture.here)],
      };
    final texts = FakeTexts()..unlockGives = Unlock.no;
    await openChat(tester, api, texts, chat: chatOf(private: true));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('picture')), findsNothing);
    expect(api.asked, isEmpty);
  });

  testWidgets('a chat with an agent takes words only', (tester) async {
    final chat = SecureChat(
      id: '!builder',
      members: [ServerAgent.builder.account],
      names: const ['Builder'],
      name: null,
      date: DateTime(2026, 11, 21, 16),
      snippet: '',
      unread: 0,
      private: false,
    );
    await openChat(tester, FakeSecure(), FakeTexts(), chat: chat);
    expect(findTooltip('Add a picture'), findsNothing);
  });

  test('Kevin gets the words under a picture, never an empty line', () {
    final messages = [
      message('1', '', picture: SecurePicture.here),
      message('2', 'The garden', picture: SecurePicture.here),
    ];
    final lines = secureLinesForKevin(ChatKind.secure, messages, 10);
    expect(lines.map((line) => line.words), ['The garden']);
  });
}
