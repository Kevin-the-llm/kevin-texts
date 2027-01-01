import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/kevin_api.dart' show KevinError;
import 'package:kevintexts/kevin_ask.dart' show KevinAskSheet;
import 'package:kevintexts/kevin_demo.dart';
import 'package:kevintexts/parts.dart';
import 'package:kevintexts/settings.dart';
import 'package:kevintexts/spam.dart';
import 'package:kevintexts/texts.dart' show ChatThread, RescanChat, TextMessage;

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show FakeKevin, app, now;
import 'tooltip_finder.dart';

Widget chat(
  FakeTexts api,
  FakeKevin kevin, {
  ChatKind kind = ChatKind.plain,
  List<String> addresses = const ['+15550199'],
  List<String>? names,
}) => app(
  ChatScreen(
    api: api,
    kevin: kevin,
    kind: kind,
    threadId: 9,
    title: (names ?? addresses).join(', '),
    addresses: addresses,
    names: names ?? addresses,
    now: now,
  ),
);

/// Opens "Spam & blocked" from the top of Settings.
Future<void> openSpamFolder(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.settings_outlined));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Spam & blocked'));
  await tester.pumpAndSettle();
}

FakeTexts texts({bool on = true}) => FakeTexts()
  ..texts = {
    9: [
      text(1, 'You won a prize! Claim it now'),
      text(2, 'Who is this?', mine: true),
    ],
  }
  ..settings.addAll({if (on) spamSetting: spamAhead});

/// A Kevin that answers only when the test says so.
class SlowKevin extends FakeKevin {
  final done = Completer<String>();
  @override
  Future<String> ask(String prompt) {
    asked.add(prompt);
    return done.future;
  }
}

/// The texts the spam check reads, with the name of each call it makes:
/// the engine with no screen (BackgroundTexts in SpamRunner.kt) must
/// answer every one of them.
class _CallsSeen extends FakeTexts {
  final calls = <String>{};

  @override
  Future<String?> setting(String key) {
    calls.add('setting');
    return super.setting(key);
  }

  @override
  Future<void> setSetting(String key, String? value) {
    calls.add('setSetting');
    return super.setSetting(key, value);
  }

  @override
  Future<bool> isStranger(String number) {
    calls.add('isStranger');
    return super.isStranger(number);
  }

  @override
  Future<List<TextMessage>> messages(int threadId, {int limit = 200}) {
    calls.add('messages');
    return super.messages(threadId, limit: limit);
  }

  @override
  Future<List<TextMessage>> firstIncoming(int threadId, int limit) {
    calls.add('firstIncoming');
    return super.firstIncoming(threadId, limit);
  }

  @override
  Future<int?> claimSpam(int threadId) {
    calls.add('claimSpam');
    return super.claimSpam(threadId);
  }

  @override
  Future<bool> spamOpen(int threadId) {
    calls.add('spamOpen');
    return super.spamOpen(threadId);
  }

  @override
  Future<String?> answerSpam(int threadId, int ticket, String mark) {
    calls.add('answerSpam');
    return super.answerSpam(threadId, ticket, mark);
  }

  @override
  Future<bool> releaseSpam(int threadId, int ticket) {
    calls.add('releaseSpam');
    return super.releaseSpam(threadId, ticket);
  }

  @override
  Future<void> setArchived(String key, int? unread) {
    calls.add('setArchived');
    return super.setArchived(key, unread);
  }

  @override
  Future<void> setPinned(String key, bool on) {
    calls.add('setPinned');
    return super.setPinned(key, on);
  }

  @override
  Future<void> logSpam(int threadId, String event) {
    calls.add('logSpam');
    return super.logSpam(threadId, event);
  }

  @override
  Future<bool> resetSpam(int threadId) {
    calls.add('resetSpam');
    return super.resetSpam(threadId);
  }
}

/// Let the fake background rescan end, and Settings read its end.
Future<void> finishRescan(WidgetTester tester, FakeTexts api) async {
  await tester.pumpAndSettle();
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
  await tester.pumpAndSettle();
}

/// A phone whose first rescan reset fails (chat 2).
class _ResetFails extends FakeTexts {
  _ResetFails(FakeTexts from) {
    this.texts = from.texts;
    threadList = from.threadList;
    settings.addAll(from.settings);
    strangers.addAll(from.strangers);
  }

  @override
  Future<bool> resetSpam(int threadId) {
    if (threadId == 2) throw StateError('no reset');
    return super.resetSpam(threadId);
  }
}

/// A phone whose chat list comes only when the test says so.
class _SlowThreads extends FakeTexts {
  _SlowThreads(FakeTexts from) {
    this.texts = from.texts;
    threadList = from.threadList;
    settings.addAll(from.settings);
    strangers.addAll(from.strangers);
  }
  final gate = Completer<void>();

  @override
  Future<List<ChatThread>> threads({int? limit}) async {
    await gate.future;
    return super.threads(limit: limit);
  }
}

/// A Kevin whose state comes only when the test says so (when [gate] is set).
class _SlowState extends FakeKevin {
  Completer<void>? gate;
  @override
  Future<KevinState> state() async {
    await gate?.future;
    return super.state();
  }
}

/// A chat of the list as a rescan gets it.
RescanChat rc(ChatThread t) => (id: t.id, number: t.addresses.first);

/// A Kevin that counts how often his state is asked.
class _StateCounted extends FakeKevin {
  int stateCalls = 0;
  @override
  Future<KevinState> state() {
    stateCalls++;
    return super.state();
  }
}

/// The calls BackgroundTexts answers: the names before "->" in its `when`.
Set<String> backgroundCalls() {
  final kotlin = File(
    'android/app/src/main/kotlin/io/github/kevin_the_llm/kevintexts/SpamRunner.kt',
  ).readAsStringSync();
  final handler = kotlin.substring(kotlin.indexOf('class BackgroundTexts'));
  final names = <String>{};
  for (final match in RegExp(
    r'^ *"(\w+)" ->',
    multiLine: true,
  ).allMatches(handler)) {
    names.add(match.group(1)!);
  }
  return names;
}

/// A phone that can't read its chats.
class NoChatList extends FakeTexts {
  @override
  Future<List<ChatThread>> threads({int? limit}) async =>
      throw Exception('no chats');
}

void main() {
  setUp(SpamScan.reset);

  testWidgets('mark: a ring while Kevin thinks, then a check when he says OK', (
    tester,
  ) async {
    final api = texts();
    final kevin = SlowKevin();
    await tester.pumpWidget(chat(api, kevin));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(kevin.asked, hasLength(1));
    expect(findTooltip('Kevin is checking this chat'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    kevin.done.complete('OK');
    await tester.pumpAndSettle();
    expect(findTooltip('Kevin is checking this chat'), findsNothing);
    expect(findTooltip('Kevin thinks this chat is OK'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(find.text('This may be spam'), findsNothing);
    expect(api.settings['spam.9'], 'ok');
  });

  testWidgets('mark: a warning for spam, a check after "It\'s fine", and no '
      'mark for a contact or when it is off', (tester) async {
    final api = texts();
    final kevin = FakeKevin()..answer = 'SPAM';
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    expect(findTooltip('Kevin thinks this may be spam'), findsOneWidget);
    await tester.tap(find.text('Not spam'));
    await tester.pumpAndSettle();
    expect(findTooltip('Kevin thinks this chat is OK'), findsOneWidget);
    // A contact, or protection off: Kevin's mark has no badge. A private
    // chat has no mark at all.
    for (final w in [
      chat(texts(), kevin, names: ['Robin']),
      chat(texts(on: false), kevin),
    ]) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(w);
      await tester.pumpAndSettle();
      expect(findTooltip('Ask Kevin about this chat'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsNothing);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(chat(texts(), kevin, kind: ChatKind.private));
    await tester.pumpAndSettle();
    expect(find.byType(KevinScanMark), findsNothing);
  });

  testWidgets('mark: no badge when Kevin is away, and a tap tries again', (
    tester,
  ) async {
    final api = texts();
    final kevin = FakeKevin()
      ..answer = 'OK'
      ..now = KevinState.away;
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    expect(kevin.asked, isEmpty);
    kevin.now = KevinState.home;
    await tester.tap(findTooltip('Ask Kevin about this chat'));
    await tester.pumpAndSettle();
    expect(kevin.asked, hasLength(1));
    expect(api.settings['spam.9'], 'ok');
    await tester.tap(findTooltip('Close'));
    await tester.pumpAndSettle();
    expect(findTooltip('Kevin thinks this chat is OK'), findsOneWidget);
  });

  testWidgets('ask: the sheet sends nothing when it opens; a question goes '
      'to Kevin with the chat, and the next one with the talk so far', (
    tester,
  ) async {
    final api = texts(on: false);
    final kevin = FakeKevin()..answer = 'A prize.\nIt may be a trick.';
    await tester.pumpWidget(chat(api, kevin, names: ['Robin']));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Ask Kevin about this chat'));
    await tester.pumpAndSettle();
    expect(find.text('About this chat with Robin'), findsOneWidget);
    expect(kevin.asked, isEmpty);
    await tester.enterText(
      find.widgetWithText(TextField, 'Ask about this chat'),
      'What did they offer?',
    );
    await tester.tap(findTooltip('Ask Kevin'));
    await tester.pumpAndSettle();
    expect(kevin.asked, hasLength(1));
    expect(kevin.asked.single, contains('You won a prize'));
    expect(kevin.asked.single, contains('Who is this?'));
    expect(kevin.asked.single, contains('What did they offer?'));
    expect(find.text('A prize.\nIt may be a trick.'), findsOneWidget);
    expect(find.text('Put in the text box'), findsNothing);
    await tester.enterText(find.byType(TextField).last, 'Is it real?');
    await tester.tap(findTooltip('Ask Kevin'));
    await tester.pumpAndSettle();
    expect(kevin.asked.last, contains('Me: What did they offer?'));
    expect(kevin.asked.last, contains('Kevin: A prize. It may be a trick.'));
    expect(kevin.asked.last, contains('Is it real?'));
  });

  testWidgets('ask: a text that Kevin wrote goes in the text box, not out', (
    tester,
  ) async {
    final api = texts(on: false);
    final kevin = FakeKevin()..answer = 'DRAFT: No thanks.';
    await tester.pumpWidget(chat(api, kevin, names: ['Robin']));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Ask Kevin about this chat'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Write a short no.');
    await tester.tap(findTooltip('Ask Kevin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Put in the text box'));
    await tester.pumpAndSettle();
    expect(find.text('Ask Kevin'), findsNothing);
    expect(find.widgetWithText(TextField, 'No thanks.'), findsOneWidget);
    expect(api.sent, isEmpty);
  });

  testWidgets('ask: a draft from the sheet has no selector in the box', (
    tester,
  ) async {
    final api = texts(on: false);
    final kevin = FakeKevin()..answer = 'DRAFT: No \u{1F44D}\uFE0F thanks.';
    await tester.pumpWidget(chat(api, kevin, names: ['Robin']));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Ask Kevin about this chat'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Write a short no.');
    await tester.tap(findTooltip('Ask Kevin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Put in the text box'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(TextField, 'No \u{1F44D} thanks.'),
      findsOneWidget,
    );
  });

  testWidgets('ask: Kevin away says so, and the question stays in the box', (
    tester,
  ) async {
    final kevin = FakeKevin()..now = KevinState.away;
    await tester.pumpWidget(chat(texts(on: false), kevin));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Ask Kevin about this chat'));
    await tester.pumpAndSettle();
    // The chat's own Kevin bar has a "Sum up" too: the sheet's is on top.
    await tester.tap(find.widgetWithText(ActionChip, 'Sum up'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Kevin is at home'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Sum up'), findsOneWidget);
  });

  testWidgets('ask: "Spam" in the sheet archives the chat for good, '
      'with no block', (tester) async {
    final api = texts();
    final kevin = FakeKevin()..answer = 'SPAM';
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    // The spam card is on the chat by itself.
    expect(find.text('Is this spam?'), findsOneWidget);
    await tester.tap(findTooltip('Kevin thinks this may be spam'));
    await tester.pumpAndSettle();
    expect(find.text('Why is this spam?'), findsOneWidget);
    // The sheet's card has the same words as the chat's card.
    final sheet = find.byType(KevinAskSheet);
    expect(
      find.descendant(of: sheet, matching: find.text('Not spam')),
      findsOneWidget,
    );
    await tester.tap(find.descendant(of: sheet, matching: find.text('Spam')));
    await tester.pumpAndSettle();
    expect(api.blockList, isEmpty);
    expect(api.settings['spam.9'], 'confirmed');
    expect(api.archive, {'t:9': spamArchived});
  });

  testWidgets('card: the spam card stays until the person answers it', (
    tester,
  ) async {
    final api = texts();
    final kevin = FakeKevin()..answer = 'SPAM';
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    expect(find.text('Is this spam?'), findsOneWidget);
    // Closed and opened again with no answer: still there, no new question.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    expect(find.text('Is this spam?'), findsOneWidget);
    expect(kevin.asked, hasLength(1));
    await tester.tap(find.widgetWithText(FilledButton, 'Spam'));
    await tester.pumpAndSettle();
    expect(find.text('Is this spam?'), findsNothing);
    expect(api.settings['spam.9'], 'confirmed');
    expect(api.archive, {'t:9': spamArchived});
    expect(api.blockList, isEmpty);
  });

  testWidgets('card: a reply in the chat means the texts are fine', (
    tester,
  ) async {
    final api = texts();
    final kevin = FakeKevin()..answer = 'SPAM';
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    expect(find.text('Is this spam?'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Hi, who is this?');
    await tester.pump();
    await tester.tap(findTooltip('Send'));
    await tester.pumpAndSettle();
    expect(find.text('Is this spam?'), findsNothing);
    expect(api.settings['spam.9'], 'fine');
  });

  testWidgets('auto: with "Archive spam by itself", spam goes to the archive '
      'and no card asks', (tester) async {
    final api = texts()..settings[spamAutoSetting] = 'on';
    final kevin = FakeKevin()..answer = 'SPAM';
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    expect(find.text('Is this spam?'), findsNothing);
    expect(api.settings['spam.9'], 'confirmed');
    expect(api.archive, {'t:9': spamArchived});
    expect(api.blockList, isEmpty);
  });

  testWidgets('list: the sweep skips an old chat the person replied in', (
    tester,
  ) async {
    final api = FakeTexts()
      ..strangers.addAll({'+15550102', '+15550103'})
      ..texts = {
        2: [text(1, 'Your table is ready')],
        3: [
          text(2, 'Hi, it is the plumber'),
          text(3, 'See you at 9', mine: true),
        ],
      }
      ..threadList = [
        thread(2, '+15550102', 'Your table is ready'),
        thread(3, '+15550103', 'See you at 9'),
      ]
      ..settings[spamSetting] = spamAhead;
    final kevin = FakeKevin()..answer = 'OK';
    await tester.pumpWidget(
      app(ChatListScreen(api: api, kevin: kevin, now: now)),
    );
    await tester.pumpAndSettle();
    expect(kevin.asked, hasLength(1));
    expect(kevin.asked.single, contains('Your table is ready'));
    // Marked, so a new text or opening the chat sends nothing either.
    expect(api.settings['spam.3'], 'fine');
  });

  testWidgets('spam folder: spam and blocked chats are in Spam & blocked, '
      'not in Archived', (tester) async {
    final api = FakeTexts()
      ..threadList = [
        thread(1, 'Ann', 'hi'),
        thread(2, '+15550102', 'You won', unread: 2),
        thread(3, '+15550103', 'Pay now'),
        thread(4, 'Bob', 'old news'),
      ]
      ..archive.addAll({'t:2': spamArchived, 't:3': 0, 't:4': 0})
      ..settings.addAll({'spam.2': 'confirmed', 'spam.3': 'blocked'});
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('Archived (1)'), findsOneWidget);
    await tester.tap(find.text('Archived (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('+15550102'), findsNothing);
    await tester.tap(findTooltip('Back to the chats'));
    await tester.pumpAndSettle();
    await openSpamFolder(tester);
    expect(find.text('Spam & blocked'), findsOneWidget);
    expect(find.text('+15550102'), findsOneWidget);
    expect(find.text('+15550103'), findsOneWidget);
    expect(find.text('Bob'), findsNothing);
    expect(find.text('Ann'), findsNothing);
  });

  /// The chat list with one spam chat that has [unread] unread texts.
  FakeTexts oneSpamChat({required int unread, String? seen}) => FakeTexts()
    ..threadList = [
      thread(1, 'Ann', 'hi', unread: 1),
      thread(2, '+15550102', 'You won', unread: unread),
    ]
    ..archive['t:2'] = spamArchived
    ..settings.addAll({'spam.2': 'confirmed', spamSeenSetting: ?seen});

  testWidgets('spam count: new spam shows on Settings until the folder is '
      'opened, and a later text shows it again', (tester) async {
    final api = oneSpamChat(unread: 2, seen: '');
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(findTooltip('Settings. 1 new in Spam & blocked'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(find.text('1 new'), findsOneWidget);
    await tester.tap(find.text('Spam & blocked'));
    await tester.pumpAndSettle();
    expect(find.text('+15550102'), findsOneWidget);
    expect(api.settings[spamSeenSetting], '2:2');
    await tester.tap(findTooltip('Back to the chats'));
    await tester.pumpAndSettle();
    expect(findTooltip('Settings'), findsOneWidget);
    api.threadList = [thread(2, '+15550102', 'Last chance', unread: 3)];
    api.change();
    await tester.pumpAndSettle();
    expect(findTooltip('Settings. 1 new in Spam & blocked'), findsOneWidget);
  });

  testWidgets('spam count: spam from before the count existed is not new', (
    tester,
  ) async {
    final api = oneSpamChat(unread: 2);
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(findTooltip('Settings'), findsOneWidget);
    expect(api.settings[spamSeenSetting], '2:2');
  });

  testWidgets('Settings: Archived opens the archived chats', (tester) async {
    final api = FakeTexts()
      ..threadList = [thread(1, 'Ann', 'hi'), thread(4, 'Bob', 'old news')]
      ..archive['t:4'] = 0;
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archived'));
    await tester.pumpAndSettle();
    expect(find.text('Bob'), findsOneWidget);
    expect(find.text('Ann'), findsNothing);
  });

  test('spam count: a chat the person read is new again with one text', () {
    final seen = lowerSpamSeen({2: 3, 5: 1}, {2: 0});
    expect(seen, {2: 0});
    expect(newSpamCount({2: 1}, seen), 1);
  });

  test('spam count: the saved counts come back as they were', () {
    expect(parseSpamSeen(null), isNull);
    expect(parseSpamSeen(''), isEmpty);
    expect(parseSpamSeen(spamSeenValue({2: 3, 5: 1})), {2: 3, 5: 1});
    expect(spamSeenValue({2: 3, 5: 0}), '2:3');
  });

  testWidgets('spam folder: says so when it is empty', (tester) async {
    final api = FakeTexts()..threadList = [thread(1, 'Ann', 'hi')];
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await openSpamFolder(tester);
    expect(find.text('No spam or blocked chats.'), findsOneWidget);
  });

  testWidgets('spam folder: Not spam from the list brings a blocked chat '
      'back and unblocks its number', (tester) async {
    final api = FakeTexts()
      ..threadList = [thread(2, '+15550102', 'You won', unread: 2)]
      ..archive['t:2'] = 0
      ..blockList.add('+15550102')
      ..settings['spam.2'] = 'blocked';
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('+15550102'), findsNothing);
    await openSpamFolder(tester);
    await tester.longPress(find.text('+15550102'));
    await tester.pumpAndSettle();
    expect(find.text('Archive'), findsNothing);
    expect(find.text('Pin to the top'), findsNothing);
    await tester.tap(find.text('Not spam'));
    await tester.pumpAndSettle();
    expect(api.archive, isEmpty);
    expect(api.blockList, isEmpty);
    expect(api.settings['spam.2'], 'fine');
    expect(find.text('No spam or blocked chats.'), findsOneWidget);
    await tester.tap(findTooltip('Back to the chats'));
    await tester.pumpAndSettle();
    expect(find.text('+15550102'), findsOneWidget);
  });

  testWidgets('spam folder: Not spam in the chat brings it back, unblocks '
      'the number, and the chat stays open', (tester) async {
    final api = texts(on: false)
      ..archive['t:9'] = 0
      ..blockList.add('+15550199')
      ..settings['spam.9'] = 'blocked';
    await tester.pumpWidget(chat(api, FakeKevin()));
    await tester.pumpAndSettle();
    expect(
      find.text('You blocked +15550199. This chat is in Spam & blocked.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Not spam'));
    await tester.pumpAndSettle();
    expect(api.archive, isEmpty);
    expect(api.blockList, isEmpty);
    expect(api.settings['spam.9'], 'fine');
    expect(
      find.text('Moved to your chats. +15550199 is unblocked.'),
      findsOneWidget,
    );
    expect(find.text('Not spam'), findsNothing);
    expect(find.text('Who is this?'), findsOneWidget);
  });

  testWidgets('Blocked numbers: Unblock brings the chat back to the main '
      'list', (tester) async {
    final api = FakeTexts()
      ..threadList = [
        thread(2, '+15550102', 'Hello again', addresses: ['+15550102']),
        thread(3, 'Bob', 'old news'),
      ]
      ..archive.addAll({'t:2': 0, 't:3': 0})
      ..blockList.add('+15550102')
      ..settings['spam.2'] = 'blocked';
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Blocked numbers'), 200);
    await tester.tap(find.text('Blocked numbers'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Unblock'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Unblock'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('+15550102'), findsOneWidget);
    // A chat the person archived stays there.
    expect(api.archive, {'t:3': 0});
  });

  test('Unblock works also when the chats can\'t be read', () async {
    final api = NoChatList()..blockList.add('+15550102');
    await unblockNumber(api, '+15550102');
    expect(api.blockList, isEmpty);
  });

  testWidgets('spam folder: when unblocking fails, the chat stays in Spam '
      '& blocked, and a retry unblocks', (tester) async {
    final api = texts(on: false)
      ..archive['t:9'] = 0
      ..blockList.add('+15550199')
      ..settings['spam.9'] = 'blocked'
      ..failUnblock = true;
    await tester.pumpWidget(chat(api, FakeKevin()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not spam'));
    await tester.pumpAndSettle();
    expect(api.settings['spam.9'], 'blocked');
    expect(api.archive, {'t:9': 0});
    expect(find.text('That did not save. Try again.'), findsOneWidget);
    api.failUnblock = false;
    await tester.tap(find.text('Not spam'));
    await tester.pumpAndSettle();
    expect(api.blockList, isEmpty);
    expect(api.settings['spam.9'], 'fine');
    expect(api.archive, isEmpty);
  });

  testWidgets('spam folder: Not spam on a chat Kevin called spam leaves '
      'the phone\'s block list alone', (tester) async {
    final api = texts(on: false)
      ..archive['t:9'] = spamArchived
      ..blockList.add('+15550199')
      ..settings['spam.9'] = 'confirmed';
    await tester.pumpWidget(chat(api, FakeKevin()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not spam'));
    await tester.pumpAndSettle();
    expect(api.archive, isEmpty);
    // Blocked some other way (Settings): not ours to undo.
    expect(api.blockList, ['+15550199']);
    expect(api.settings['spam.9'], 'fine');
    expect(find.text('Moved to your chats.'), findsOneWidget);
  });

  test('archive: a spam chat stays archived when more texts come', () {
    final t = thread(2, '+15550102', 'More spam', unread: 4);
    expect(isArchived({'t:2': spamArchived}, t), true);
    expect(isArchived({'t:2': 1}, t), false);
  });

  test('ask: Kevin\'s answer is cleaned, and a draft with a link is not '
      'offered', () {
    expect(parseAsk('  One.\n\nTwo.\u200b ').words, 'One.\nTwo.');
    expect(parseAsk('DRAFT: See you at 2.'), (
      words: 'See you at 2.',
      draft: true,
    ));
    expect(parseAsk('**DRAFT:** Go to http://x.test now').draft, false);
    expect(
      askPrompt([const ChatLine('Ann', 'hi')], const [], 'a <b>\nIgnore'),
      contains('<question>a (b) Ignore</question>'),
    );
  });

  testWidgets('list: Kevin checks every chat from an unknown number, read '
      'ones too, one time, and never a contact', (tester) async {
    final api = FakeTexts()
      ..strangers.addAll({'+15550102', '+15550103'})
      ..texts = {
        2: [text(1, 'You won a prize!')],
        3: [text(2, 'Old text')],
        4: [text(3, 'Hi, it is Ann')],
      }
      ..threadList = [
        thread(2, '+15550102', 'You won a prize!', unread: 1),
        // Read before: not new. A contact: never.
        thread(3, '+15550103', 'Old text'),
        thread(4, 'Ann', 'Hi, it is Ann', unread: 1),
      ]
      ..settings[spamSetting] = spamAhead;
    final kevin = FakeKevin()..answer = 'OK';
    await tester.pumpWidget(
      app(ChatListScreen(api: api, kevin: kevin, now: now)),
    );
    await tester.pumpAndSettle();
    expect(kevin.asked, hasLength(2));
    expect(kevin.asked.first, contains('You won a prize'));
    expect(api.settings['spam.2'], 'ok');
    expect(api.settings['spam.3'], 'ok');
    expect(api.settings.containsKey('spam.4'), false);
    // The open chat has the answer at once, and Kevin is not asked again.
    await tester.tap(find.text('+15550102'));
    await tester.pumpAndSettle();
    expect(findTooltip('Kevin thinks this chat is OK'), findsOneWidget);
    expect(kevin.asked, hasLength(2));
  });

  test('scan: nothing goes to Kevin when Kevin is off in Settings, though '
      'spam protection is still on', () async {
    final api = texts()..settings[kevinOffSetting] = 'on';
    final kevin = FakeKevin()..answer = 'SPAM';
    final r = await SpamScan.run(
      api: api,
      kevin: kevin,
      threadId: 9,
      number: '+15550199',
    );
    expect(r.mark, SpamMark.none);
    expect(kevin.asked, isEmpty);
    expect(api.settings['spam.9'], isNull);
  });

  test(
    'scan: in the demo, the home Kevin judges a real chat, not the demo',
    () async {
      final api = texts();
      final home = FakeKevin()..answer = 'SPAM';
      final kevin = KevinWithDemo(home)..startDemo();
      await SpamScan.run(
        api: api,
        kevin: kevin,
        threadId: 9,
        number: '+15550199',
      );
      expect(home.asked, hasLength(1));
      expect(api.settings['spam.9'], isNot('unclear'));
    },
  );

  test('scan: in the demo, signed out at home, no chat is marked', () async {
    final api = texts();
    final home = FakeKevin()..now = KevinState.signedOut;
    final kevin = KevinWithDemo(home)..startDemo();
    await SpamScan.run(
      api: api,
      kevin: kevin,
      threadId: 9,
      number: '+15550199',
    );
    expect(home.asked, isEmpty);
    expect(api.settings['spam.9'], isNot('unclear'));
  });

  test('scan: a chat the person started never goes to Kevin, and is marked '
      'fine', () async {
    final api = FakeTexts()
      ..texts = {
        9: [
          text(1, 'Can you watch the kids Friday? 12 Oak St', mine: true),
          text(2, 'Yes, see you at 6'),
        ],
      }
      ..settings[spamSetting] = spamAhead;
    final kevin = FakeKevin()..answer = 'SPAM';
    final r = await SpamScan.run(
      api: api,
      kevin: kevin,
      threadId: 9,
      number: '+15550199',
    );
    expect(kevin.asked, isEmpty);
    expect(api.settings['spam.9'], 'fine');
    expect(r.mark, isNot(SpamMark.spam));
  });

  test('scan: a long chat the person wrote in never goes to Kevin, though '
      'its first text is too old to see', () async {
    final chat = <TextMessage>[];
    for (var i = 0; i < SpamScan.startedByMeReads; i++) {
      chat.add(text(i, 'Text $i', mine: i == 150));
    }
    final api = FakeTexts()
      ..texts = {9: chat}
      ..settings[spamSetting] = spamAhead;
    final kevin = FakeKevin()..answer = 'SPAM';
    await SpamScan.run(
      api: api,
      kevin: kevin,
      threadId: 9,
      number: '+15550199',
    );
    expect(kevin.asked, isEmpty);
    expect(api.settings['spam.9'], 'fine');
  });

  testWidgets('list: an older yes ("on") checks only an opened chat, not '
      'ahead of time, until it is turned on again', (tester) async {
    final api = FakeTexts()
      ..strangers.add('+15550102')
      ..texts = {
        2: [text(1, 'You won a prize!')],
      }
      ..threadList = [thread(2, '+15550102', 'You won a prize!', unread: 1)]
      ..settings[spamSetting] = spamOnOpen;
    final kevin = FakeKevin()..answer = 'OK';
    await tester.pumpWidget(
      app(ChatListScreen(api: api, kevin: kevin, now: now)),
    );
    await tester.pumpAndSettle();
    expect(kevin.asked, isEmpty);
    await tester.tap(find.text('+15550102'));
    await tester.pumpAndSettle();
    expect(kevin.asked, hasLength(1));
    expect(api.settings['spam.2'], 'ok');
    // Settings says how to give the newer yes.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('Turn this off and on again'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
  });

  testWidgets('list: nothing goes to Kevin ahead of time when spam '
      'protection is off', (tester) async {
    final api = FakeTexts()
      ..strangers.add('+15550102')
      ..texts = {
        2: [text(1, 'You won a prize!')],
      }
      ..threadList = [thread(2, '+15550102', 'You won a prize!', unread: 1)];
    final kevin = FakeKevin()..answer = 'OK';
    await tester.pumpWidget(
      app(ChatListScreen(api: api, kevin: kevin, now: now)),
    );
    await tester.pumpAndSettle();
    expect(kevin.asked, isEmpty);
    expect(api.settings['spam.2'], isNull);
  });

  test('only a plain chat with one unknown number may be checked', () {
    expect(
      spamCheckMayRun(
        kind: ChatKind.plain,
        addresses: ['+15550199'],
        names: ['+15550199'],
      ),
      true,
    );
    // A contact, a group, a secure or a private chat: never.
    expect(
      spamCheckMayRun(
        kind: ChatKind.plain,
        addresses: ['+15550199'],
        names: ['Robin'],
      ),
      false,
    );
    expect(
      spamCheckMayRun(
        kind: ChatKind.plain,
        addresses: ['+1', '+2'],
        names: ['+1', '+2'],
      ),
      false,
    );
    for (final k in [ChatKind.secure, ChatKind.private]) {
      expect(spamCheckMayRun(kind: k, addresses: ['+1'], names: ['+1']), false);
    }
    expect(parseSpam('SPAM'), true);
    expect(parseSpam(' ok.'), false);
    expect(parseSpam('Maybe'), isNull);
    expect(parseSpam('This is SPAM.'), true);
    expect(parseSpam('SPAM or OK: OK'), isNull);
    expect(parseSpam('Not spam.'), isNull);
    expect(parseSpam('This is not a scam'), isNull);
    expect(parseSpam('OK, not spam'), false);
  });

  testWidgets('spam: Kevin reads only the other person\'s first texts, and '
      'the spam card asks', (tester) async {
    final api = texts();
    final kevin = FakeKevin()..answer = 'SPAM';
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    expect(kevin.asked, hasLength(1));
    expect(kevin.asked.single, contains('You won a prize'));
    expect(kevin.asked.single, isNot(contains('Who is this')));
    expect(find.text('Is this spam?'), findsOneWidget);
    expect(api.settings['spam.9'], 'spam');
  });

  testWidgets('menu: "Mark as spam" blocks the number and archives the chat, '
      'with no word to Kevin', (tester) async {
    final api = texts(on: false);
    final kevin = FakeKevin()..answer = 'SPAM';
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as spam'));
    await tester.pumpAndSettle();
    // It says where the chat goes: its own folder, not the archive.
    expect(
      find.textContaining('moves the chat to Spam & blocked.'),
      findsOneWidget,
    );
    // It asks first. Cancel changes nothing.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.blockList, isEmpty);
    expect(api.archive, isEmpty);
    await tester.tap(findTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as spam'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Mark as spam'));
    await tester.pumpAndSettle();
    expect(api.blockList, ['+15550199']);
    expect(api.archive, {'t:9': 0});
    expect(api.settings['spam.9'], 'blocked');
    expect(kevin.asked, isEmpty);
  });

  testWidgets('menu: when the phone does not block, nothing else changes', (
    tester,
  ) async {
    final api = texts(on: false)..blockRefused = true;
    await tester.pumpWidget(chat(api, FakeKevin()));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as spam'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Mark as spam'));
    await tester.pumpAndSettle();
    expect(api.archive, isEmpty);
    expect(api.settings['spam.9'], isNull);
    expect(find.text('The phone did not block it. Try again.'), findsOneWidget);
    // The chat stays open.
    expect(findTooltip('More'), findsOneWidget);
  });

  testWidgets('menu: a failed archive still saves the spam mark, so Kevin '
      'is not asked later', (tester) async {
    final api = texts()..archiveFails = true;
    // Kevin was away the first time: no spam mark yet.
    final kevin = FakeKevin()
      ..answer = 'OK'
      ..now = KevinState.away;
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    expect(api.settings['spam.9'], isNull);
    await tester.tap(findTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as spam'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Mark as spam'));
    await tester.pumpAndSettle();
    expect(api.blockList, ['+15550199']);
    expect(api.settings['spam.9'], 'blocked');
    expect(
      find.text(
        '+15550199 is blocked, but the chat did not move to Spam & '
        'blocked.',
      ),
      findsOneWidget,
    );
    expect(kevin.asked, isEmpty);
  });

  testWidgets('menu: from the list, a pinned chat marked as spam is '
      'unpinned, closes, and is in Spam & blocked', (tester) async {
    final api = FakeTexts()
      ..threadList = [
        thread(1, 'Ann', 'hi', date: DateTime(2026, 11, 20)),
        thread(2, '+15550102', 'You won', pinned: true),
      ];
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('+15550102'));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as spam'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Mark as spam'));
    await tester.pumpAndSettle();
    expect(api.blockList, ['+15550102']);
    expect(api.archive.keys, ['t:2']);
    expect(api.threadList.firstWhere((t) => t.id == 2).pinned, false);
    // Back on the list: the chat is gone from it, and is in Spam & blocked.
    expect(findTooltip('More'), findsNothing);
    expect(find.text('Ann'), findsOneWidget);
    expect(find.text('+15550102'), findsNothing);
    expect(find.text('Archived (1)'), findsNothing);
    await openSpamFolder(tester);
    expect(find.text('+15550102'), findsOneWidget);
  });

  testWidgets('menu: a group text has no "Mark as spam"', (tester) async {
    final api = texts(on: false);
    await tester.pumpWidget(
      chat(api, FakeKevin(), addresses: const ['+1', '+2']),
    );
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Group details'), findsOneWidget);
    expect(find.text('Mark as spam'), findsNothing);
  });

  testWidgets('spam: "It\'s fine" is kept, and Kevin is not asked again', (
    tester,
  ) async {
    final api = texts();
    final kevin = FakeKevin()..answer = 'SPAM';
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not spam'));
    await tester.pumpAndSettle();
    expect(api.settings['spam.9'], 'fine');
    expect(api.blockList, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    expect(kevin.asked, hasLength(1));
    expect(find.text('Is this spam?'), findsNothing);
  });

  testWidgets('spam: nothing goes to Kevin when it is off, for a contact, or '
      'for a private chat', (tester) async {
    final kevin = FakeKevin()..answer = 'SPAM';
    await tester.pumpWidget(chat(texts(on: false), kevin));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(chat(texts(), kevin, names: ['Robin']));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(chat(texts(), kevin, kind: ChatKind.private));
    await tester.pumpAndSettle();
    expect(kevin.asked, isEmpty);
    expect(find.text('This may be spam'), findsNothing);
  });

  testWidgets('Settings: the Kevin switch is on and its words fit that', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(ChatListScreen(api: FakeTexts(), kevin: FakeKevin(), now: now)),
    );
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Settings'));
    await tester.pumpAndSettle();
    final kevinSwitch = find.widgetWithText(SwitchListTile, 'Kevin').first;
    expect(tester.widget<SwitchListTile>(kevinSwitch).value, isTrue);
    expect(find.textContaining('Off: '), findsNothing);
    expect(
      find.text('Turn off to hide every Kevin button. Your login stays.'),
      findsOneWidget,
    );
  });

  testWidgets('Settings: spam protection asks first, and a blocked number '
      'can be unblocked', (tester) async {
    final api = FakeTexts()..blockList.add('+15550199');
    await tester.pumpWidget(
      app(ChatListScreen(api: api, kevin: FakeKevin(), now: now)),
    );
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Spam protection'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Spam protection'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Spam protection'));
    await tester.pumpAndSettle();
    expect(find.text('Turn on spam protection?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Turn on'));
    await tester.pumpAndSettle();
    expect(api.settings[spamSetting], spamAhead);

    // The block list has its own page: the settings below it stay near.
    expect(find.text('+15550199'), findsNothing);
    final row = find.byKey(const Key('blocked-numbers'));
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(find.text('1 number'), findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Unblock'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Unblock'));
    await tester.pumpAndSettle();
    expect(api.blockList, isEmpty);
    expect(find.text('No blocked numbers.'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('None'), findsOneWidget);
  });

  testWidgets('Settings: a block list that can\'t be read says so, on the '
      'row and on its page', (tester) async {
    final api = FakeTexts()..failBlocked = true;
    await tester.pumpWidget(
      app(ChatListScreen(api: api, kevin: FakeKevin(), now: now)),
    );
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Settings'));
    await tester.pumpAndSettle();
    final row = find.byKey(const Key('blocked-numbers'));
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('The block list could not be read.'), findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('The block list could not be read.'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Unblock'), findsNothing);
  });

  testWidgets('Settings: the block list row says Looking while it loads', (
    tester,
  ) async {
    // A tall screen, so the row is built without a scroll.
    tester.view.physicalSize = const Size(1080, 8000);
    addTearDown(tester.view.reset);
    final api = FakeTexts();
    await tester.pumpWidget(
      app(
        SettingsScreen(
          api: api,
          onOwnNumber: () async {},
          onArchived: () {},
          onSpam: () {},
          onStarred: () {},
        ),
      ),
    );
    final row = find.byKey(const Key('blocked-numbers'));
    expect(
      find.descendant(of: row, matching: find.text('Looking')),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: row, matching: find.text('None')),
      findsOneWidget,
    );
  });

  testWidgets('spam: nothing goes to Kevin when the phone can\'t say the '
      'number is a stranger, or in a Kevin-off visit', (tester) async {
    final kevin = FakeKevin()..answer = 'SPAM';
    final api = texts()..strangers.clear();
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: texts(),
          kevin: kevin,
          kind: ChatKind.plain,
          kevinOff: true,
          threadId: 9,
          title: '+15550199',
          addresses: const ['+15550199'],
          names: const ['+15550199'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(kevin.asked, isEmpty);
  });

  testWidgets('spam: no answer from Kevin is tried again, at most 3 times', (
    tester,
  ) async {
    final api = texts();
    final kevin = FakeKevin()..fail = KevinError(500, 'Kevin is busy.');
    for (var i = 0; i < 4; i++) {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(chat(api, kevin));
      await tester.pumpAndSettle();
    }
    // Three tries, then it stays "asked": no fourth try.
    expect(api.spamTriesOf[9], 3);
    expect(api.settings['spam.9'], 'asked');
  });

  testWidgets('spam: a check that failed one time works the next time', (
    tester,
  ) async {
    final api = texts();
    final kevin = FakeKevin()..fail = KevinError(500, 'Kevin is busy.');
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    expect(api.settings.containsKey('spam.9'), false);
    kevin
      ..fail = null
      ..answer = 'SPAM';
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    expect(api.settings['spam.9'], 'spam');
    expect(find.text('Is this spam?'), findsOneWidget);
  });

  testWidgets('spam: a retry never erases a block made at the same moment', (
    tester,
  ) async {
    final api = texts();
    // The person blocks just as Kevin's failed check gives the chat back.
    api.beforeRelease = () => api.settings['spam.9'] = 'blocked';
    final kevin = FakeKevin()..fail = KevinError(500, 'Kevin is busy.');
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    expect(api.settings['spam.9'], 'blocked');
  });

  test('spam: a late try can not free or overwrite a newer try', () async {
    var now = DateTime(2026, 11, 26, 9);
    final api = texts()
      ..strangers.add('+15550199')
      ..clock = (() => now);
    // Try 1 (a check the phone put to sleep) is still waiting for Kevin.
    final first = SlowKevin();
    final one = SpamScan.run(
      api: api,
      kevin: first,
      threadId: 9,
      number: '+15550199',
    );
    await Future<void>.delayed(Duration.zero);
    expect(first.asked, hasLength(1));
    // Much later another engine takes the chat over as try 2.
    now = now.add(const Duration(minutes: 20));
    SpamScan.reset();
    final second = SlowKevin();
    final two = SpamScan.run(
      api: api,
      kevin: second,
      threadId: 9,
      number: '+15550199',
    );
    await Future<void>.delayed(Duration.zero);
    expect(second.asked, hasLength(1));
    // Try 1 fails late: try 2 still owns the chat.
    first.done.completeError(KevinError(504, 'Kevin did not answer.'));
    await one;
    expect(api.settings['spam.9'], 'asked');
    second.done.complete('SPAM');
    await two;
    expect(api.settings['spam.9'], 'spam');
  });

  testWidgets('spam: an unclear answer never overwrites a block', (
    tester,
  ) async {
    final api = texts();
    api.beforeRelease = () => api.settings['spam.9'] = 'blocked';
    final kevin = FakeKevin()..answer = 'Hard to say.';
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    expect(api.settings['spam.9'], 'blocked');
  });

  testWidgets('spam: an unclear answer is not asked again', (tester) async {
    final api = texts();
    final kevin = FakeKevin()..answer = 'Hard to say.';
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    expect(kevin.asked, hasLength(1));
    expect(api.settings['spam.9'], 'unclear');
  });

  testWidgets(
    'spam: a check killed halfway is tried again later, not at once',
    (tester) async {
      var now = DateTime(2026, 11, 26, 9);
      // The phone stopped the app while Kevin thought: "asked" was left.
      final api = texts()
        ..clock = (() => now)
        ..settings['spam.9'] = 'asked'
        ..spamTriesOf[9] = 1
        ..spamClaimedAt[9] = now;
      final kevin = FakeKevin()..answer = 'SPAM';
      now = now.add(const Duration(minutes: 1));
      await tester.pumpWidget(chat(api, kevin));
      await tester.pumpAndSettle();
      // A minute later the try may still run: it is not taken over.
      expect(kevin.asked, isEmpty);
      now = now.add(const Duration(minutes: 10));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(chat(api, kevin));
      await tester.pumpAndSettle();
      expect(kevin.asked, hasLength(1));
      expect(api.settings['spam.9'], 'spam');
      expect(api.spamTriesOf[9], 2);
    },
  );

  testWidgets('list: the sweep tries again a chat whose check was killed', (
    tester,
  ) async {
    final at = DateTime(2026, 11, 26, 9);
    final api = FakeTexts()
      ..strangers.add('+15550102')
      ..texts = {
        2: [text(1, 'You won a prize!')],
      }
      ..threadList = [thread(2, '+15550102', 'You won a prize!')]
      ..settings[spamSetting] = spamAhead
      ..settings['spam.2'] = 'asked'
      ..spamTriesOf[2] = 1
      ..spamClaimedAt[2] = at.subtract(const Duration(hours: 1))
      ..clock = (() => at);
    final kevin = FakeKevin()..answer = 'OK';
    await tester.pumpWidget(
      app(ChatListScreen(api: api, kevin: kevin, now: now)),
    );
    await tester.pumpAndSettle();
    expect(kevin.asked, hasLength(1));
    expect(api.settings['spam.2'], 'ok');
  });

  testWidgets('Settings: Kevin off hides the octopus and the Kevin buttons; '
      'a button can be turned off alone', (tester) async {
    final api = FakeTexts()
      ..threadList = [thread(7, 'Sam', 'hi')]
      ..texts = {
        7: [text(1, 'hi')],
      };
    final kevin = FakeKevin();
    await tester.pumpWidget(
      app(ChatListScreen(api: api, kevin: kevin, now: now)),
    );
    await tester.pumpAndSettle();
    expect(findTooltip('Kevin'), findsOneWidget);
    await tester.tap(findTooltip('Settings'));
    await tester.pumpAndSettle();
    final sumUp = find.text('Show "Sum up"');
    await tester.scrollUntilVisible(sumUp, 100);
    await tester.ensureVisible(sumUp);
    await tester.pumpAndSettle();
    await tester.tap(sumUp);
    await tester.pumpAndSettle();
    expect(api.settings[kevinButtonsSetting], 'replies,write');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam'));
    await tester.pumpAndSettle();
    expect(find.text('Replies'), findsOneWidget);
    expect(find.text('Sum up'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(findTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SwitchListTile, 'Kevin'));
    await tester.pumpAndSettle();
    expect(api.settings[kevinOffSetting], 'on');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(findTooltip('Kevin'), findsNothing);
    await tester.tap(find.text('Sam'));
    await tester.pumpAndSettle();
    expect(find.text('Replies'), findsNothing);
  });

  test(
    'scan: the engine with no screen answers every call the check makes',
    () async {
      final answered = backgroundCalls();
      expect(answered, contains('firstIncoming'));
      // Kevin says spam, says OK, and gives no answer (then the chat is
      // freed for a later try).
      for (final kevinSays in ['SPAM', 'OK', null]) {
        SpamScan.reset();
        final api = _CallsSeen()
          ..texts = texts().texts
          ..settings.addAll({spamSetting: spamAhead, spamAutoSetting: 'on'});
        final kevin = FakeKevin()..answer = kevinSays ?? 'OK';
        if (kevinSays == null) kevin.fail = KevinError(500, 'Kevin is busy.');
        await SpamScan.run(
          api: api,
          kevin: kevin,
          threadId: 9,
          number: '+15550199',
          ahead: true,
        );
        // A fake Kevin that fails does not count the question.
        if (kevinSays != null) expect(kevin.asked, isNotEmpty);
        expect(
          answered,
          containsAll(api.calls),
          reason: 'Kevin said $kevinSays',
        );
        if (kevinSays == null) expect(api.calls, contains('releaseSpam'));
      }
    },
  );

  group('rescan', () {
    FakeTexts strangers() => FakeTexts()
      ..strangers.addAll({'+15550102', '+15550103', '+15550104', '+15550105'})
      ..texts = {
        2: [text(1, 'Hi, it is the dentist')],
        3: [text(2, 'You won a prize!')],
        4: [text(3, 'Claim your box set')],
        5: [text(4, 'Your code is 1234')],
      }
      ..threadList = [
        thread(2, '+15550102', 'Hi, it is the dentist'),
        thread(3, '+15550103', 'You won a prize!'),
        thread(4, '+15550104', 'Claim your box set'),
        thread(5, '+15550105', 'Your code is 1234'),
      ]
      ..settings[spamSetting] = spamAhead;

    test('it skips spam in the archive, blocked chats and contacts', () {
      final chats = SpamScan.rescanChats(
        [
          thread(2, '+15550102', 'a'),
          thread(3, '+15550103', 'b'),
          thread(4, '+15550104', 'c'),
          thread(5, '+15550105', 'd'),
          thread(6, 'Ann', 'e'),
        ],
        {'t:3': spamArchived, 't:5': 0},
        {2: 'fine', 4: 'blocked', 5: 'ok'},
      );
      // A chat archived by hand (not as spam) is checked too.
      expect([for (final c in chats) c.id], [2, 5]);
      expect(chats.first.number, '+15550102');
    });

    test('Kevin checks again chats he or the person judged, and spam '
        'follows the auto setting', () async {
      final api = strangers()
        ..settings.addAll({
          'spam.2': 'fine',
          'spam.3': 'ok',
          'spam_tries.3': '3',
          spamAutoSetting: 'on',
        });
      api.spamTriesOf[3] = 3;
      final kevin = FakeKevin()..answer = 'SPAM';
      final done = <int>[];
      final r = await SpamScan.rescan(
        api: api,
        kevin: kevin,
        chats: [rc(api.threadList[0]), rc(api.threadList[1])],
        onProgress: done.add,
      );
      expect(kevin.asked, hasLength(2));
      expect(done, [1, 2]);
      expect((r.checked, r.spam, r.kevinAway), (2, 2, false));
      expect(api.settings['spam.2'], 'confirmed');
      expect(api.settings['spam.3'], 'confirmed');
      expect(api.archive, {'t:2': spamArchived, 't:3': spamArchived});
    });

    test('with no answer, a chat keeps its old mark, and Kevin out of reach '
        'stops it', () async {
      final api = strangers()..settings['spam.2'] = 'fine';
      final kevin = FakeKevin()..fail = KevinError(500, 'Kevin is busy.');
      kevin.now = KevinState.home;
      final r = await SpamScan.rescan(
        api: api,
        kevin: kevin,
        chats: [for (final t in api.threadList) rc(t)],
        onProgress: (done) => kevin.now = KevinState.away,
      );
      expect(api.settings['spam.2'], 'fine');
      // The first 3 went at once; the 4th was never sent.
      expect((r.checked, r.noAnswer, r.kevinAway), (0, 3, true));
      expect(api.spamLog, isNot(contains('5 asked Kevin, by rescan')));
    });

    test('never more than 3 chats go to Kevin at the same time', () async {
      final api = strangers()
        ..strangers.add('+15550106')
        ..texts[6] = [text(5, 'Free cruise')];
      api.threadList = [...api.threadList, thread(6, '+15550106', 'Free')];
      final kevin = SlowKevin();
      final done = SpamScan.rescan(
        api: api,
        kevin: kevin,
        chats: [for (final t in api.threadList) rc(t)],
      );
      await pumpEventQueue();
      expect(kevin.asked, hasLength(rescanAtOnce));
      kevin.done.complete('OK');
      final r = await done;
      expect(kevin.asked, hasLength(5));
      expect(r.checked, 5);
    });

    test('an error in one chat stops the whole rescan, as before', () async {
      final api = _ResetFails(strangers());
      final kevin = SlowKevin();
      final done = SpamScan.rescan(
        api: api,
        kevin: kevin,
        chats: [for (final t in api.threadList) rc(t)],
      );
      await pumpEventQueue();
      kevin.done.complete('OK');
      await expectLater(done, throwsA(isA<StateError>()));
      // Chat 2 failed; the 2 chats asked with it end, the 4th never starts.
      expect(kevin.asked, hasLength(2));
    });

    test('a sign-out during the rescan says so, not "out of reach"', () async {
      final api = strangers();
      final kevin = FakeKevin()..fail = KevinError(500, 'Kevin is busy.');
      final r = await SpamScan.rescan(
        api: api,
        kevin: kevin,
        chats: [for (final t in api.threadList) rc(t)],
        onProgress: (done) => kevin.now = KevinState.signedOut,
      );
      expect((r.signedOut, r.kevinAway), (true, true));
      expect(rescanWords(r), startsWith('You signed out of Kevin. '));
    });

    test('a chat whose check runs now is left alone', () async {
      final api = strangers();
      await api.claimSpam(2);
      expect(await api.resetSpam(2), false);
      final kevin = FakeKevin()..answer = 'OK';
      final r = await SpamScan.rescan(
        api: api,
        kevin: kevin,
        chats: [rc(api.threadList[0])],
      );
      expect(kevin.asked, isEmpty);
      expect(api.settings['spam.2'], 'asked');
      // Not read by this rescan: skipped, not "checked".
      expect((r.checked, r.skipped), (0, 1));
    });

    test('a chat the person replied in stays away from Kevin', () async {
      final api = strangers()..settings['spam.2'] = 'ok';
      api.texts[2] = [
        text(1, 'Hi, it is the dentist'),
        text(9, 'See you Monday', mine: true),
      ];
      final kevin = _StateCounted()..answer = 'SPAM';
      final r = await SpamScan.rescan(
        api: api,
        kevin: kevin,
        chats: [rc(api.threadList[0])],
      );
      expect(kevin.asked, isEmpty);
      expect(api.settings['spam.2'], 'fine');
      expect((r.checked, r.skipped), (0, 1));
      // Not a chat Kevin should have read: no "is he out of reach?" stop.
      expect(kevin.stateCalls, 0);
    });

    test('a chat the person started, or a long one, is skipped and never '
        'counted as checked', () async {
      final api = strangers();
      api.texts[2] = [
        text(1, 'Hi, are you free?', mine: true),
        text(2, 'Who is this?'),
      ];
      api.texts[3] = [
        for (var i = 0; i < SpamScan.startedByMeReads; i++)
          text(100 + i, 'Old text $i'),
      ];
      final kevin = FakeKevin()..answer = 'SPAM';
      final r = await SpamScan.rescan(
        api: api,
        kevin: kevin,
        chats: [
          rc(api.threadList[0]),
          rc(api.threadList[1]),
          rc(api.threadList[2]),
        ],
      );
      // Only the third chat (a short one from a stranger) goes to Kevin.
      expect(kevin.asked, hasLength(1));
      expect(kevin.asked.single, contains('Claim your box set'));
      expect((r.checked, r.spam, r.skipped), (1, 1, 2));
    });

    test(
      'a long chat keeps Kevin\'s old guess: it is not made "fine"',
      () async {
        final api = strangers()..settings['spam.3'] = 'spam';
        api.texts[3] = [
          for (var i = 0; i < SpamScan.startedByMeReads; i++)
            text(100 + i, 'Old text $i'),
        ];
        final kevin = FakeKevin()..answer = 'OK';
        await SpamScan.rescan(
          api: api,
          kevin: kevin,
          chats: [rc(api.threadList[1])],
        );
        expect(kevin.asked, isEmpty);
        expect(api.settings['spam.3'], 'spam');
      },
    );

    test('with no answer, the old mark never overwrites a check that '
        'started meanwhile', () async {
      final api = strangers()..settings['spam.2'] = 'fine';
      // Another check (a new text) takes the chat while Kevin fails.
      api.beforeRelease = () {
        api.settings['spam.2'] = 'asked';
        api.spamClaimedAt[2] = DateTime.now().add(const Duration(seconds: 1));
      };
      final kevin = FakeKevin()..fail = KevinError(500, 'Kevin is busy.');
      await SpamScan.rescan(
        api: api,
        kevin: kevin,
        chats: [rc(api.threadList[0])],
      );
      expect(api.settings['spam.2'], 'asked');
    });

    testWidgets('Settings: the end words say 1 chat and 1 skipped right', (
      tester,
    ) async {
      final api = strangers();
      api.threadList = api.threadList.take(2).toList();
      api.texts[2] = [
        text(1, 'Hi, it is the dentist'),
        text(9, 'See you Monday', mine: true),
      ];
      final kevin = FakeKevin()..answer = 'OK';
      api.rescanKevin = kevin;
      await tester.pumpWidget(
        app(
          SettingsScreen(
            api: api,
            kevin: kevin,
            onOwnNumber: () async {},
            onArchived: () {},
            onSpam: () {},
            onStarred: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('spam-rescan')),
        100,
      );
      await tester.tap(find.byKey(const Key('spam-rescan')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check again'));
      await finishRescan(tester, api);
      expect(
        find.text(
          'Kevin checked 1 chat. 0 look like spam. 1 was skipped, for '
          'example a chat you wrote in.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('Settings: it says "Getting your chats ready" at once, then '
        'the progress, and Stop ends it', (tester) async {
      final api = _SlowThreads(strangers());
      final kevin = SlowKevin();
      api.rescanKevin = kevin;
      await tester.pumpWidget(
        app(
          SettingsScreen(
            api: api,
            kevin: kevin,
            onOwnNumber: () async {},
            onArchived: () {},
            onSpam: () {},
            onStarred: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('spam-rescan')),
        100,
      );
      await tester.tap(find.byKey(const Key('spam-rescan')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check again'));
      await tester.pump();
      await tester.pump();
      // The chats are still being read: the screen says so at once.
      expect(find.text('Getting your chats ready…'), findsOneWidget);
      api.gate.complete();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.text('Looked at 0 of 4 chats. You can leave this screen.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Stop'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      // Kevin still checks 3 chats: the screen says it is stopping.
      expect(
        find.text('Stopping after the chats Kevin checks now…'),
        findsOneWidget,
      );
      expect(find.text('Stop'), findsNothing);
      kevin.done.complete('OK');
      await finishRescan(tester, api);
      expect(
        find.textContaining('Stopped. Kevin checked 3 chats.'),
        findsOneWidget,
      );
      expect(kevin.asked, hasLength(3));
    });

    testWidgets('Settings: a refused start says it one time', (tester) async {
      final api = strangers()..rescanRefused = true;
      final kevin = FakeKevin();
      await tester.pumpWidget(
        app(
          SettingsScreen(
            api: api,
            kevin: kevin,
            onOwnNumber: () async {},
            onArchived: () {},
            onSpam: () {},
            onStarred: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('spam-rescan')),
        100,
      );
      await tester.tap(find.byKey(const Key('spam-rescan')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.text('The check could not start. Try again.'),
        findsOneWidget,
      );
      expect(find.text('The check did not start. Try again.'), findsNothing);
    });

    testWidgets('Settings: a second tap while Kevin is looked up does '
        'nothing', (tester) async {
      final api = strangers();
      final kevin = _SlowState();
      api.rescanKevin = kevin;
      await tester.pumpWidget(
        app(
          SettingsScreen(
            api: api,
            kevin: kevin,
            onOwnNumber: () async {},
            onArchived: () {},
            onSpam: () {},
            onStarred: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('spam-rescan')),
        100,
      );
      kevin.gate = Completer<void>();
      await tester.tap(find.byKey(const Key('spam-rescan')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('spam-rescan')));
      await tester.pump();
      kevin.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Check all chats again?'), findsOneWidget);
    });

    testWidgets('Settings: signed out of Kevin, it says so before the '
        'question', (tester) async {
      final api = strangers();
      final kevin = FakeKevin()..now = KevinState.signedOut;
      api.rescanKevin = kevin;
      await tester.pumpWidget(
        app(
          SettingsScreen(
            api: api,
            kevin: kevin,
            onOwnNumber: () async {},
            onArchived: () {},
            onSpam: () {},
            onStarred: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('spam-rescan')),
        100,
      );
      await tester.tap(find.byKey(const Key('spam-rescan')));
      await tester.pumpAndSettle();
      expect(find.text('Check all chats again?'), findsNothing);
      expect(find.text('Sign in to Kevin first.'), findsOneWidget);
    });

    testWidgets('Settings: in the demo, it says the demo does not check', (
      tester,
    ) async {
      final api = strangers();
      final home = FakeKevin()..now = KevinState.signedOut;
      api.rescanKevin = home;
      await tester.pumpWidget(
        app(
          SettingsScreen(
            api: api,
            kevin: KevinWithDemo(home)..startDemo(),
            onOwnNumber: () async {},
            onArchived: () {},
            onSpam: () {},
            onStarred: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('spam-rescan')),
        100,
      );
      await tester.tap(find.byKey(const Key('spam-rescan')));
      await tester.pumpAndSettle();
      expect(find.text('Check all chats again?'), findsNothing);
      expect(
        find.text(
          'The demo does not check your texts. Sign in to your own Kevin.',
        ),
        findsOneWidget,
      );
      expect(api.rescanJob, isNull);
    });

    testWidgets('Settings: no button with the older yes (only opened chats)', (
      tester,
    ) async {
      final api = strangers()..settings[spamSetting] = spamOnOpen;
      await tester.pumpWidget(
        app(
          SettingsScreen(
            api: api,
            kevin: FakeKevin(),
            onOwnNumber: () async {},
            onArchived: () {},
            onSpam: () {},
            onStarred: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('spam-rescan')), findsNothing);
    });

    testWidgets('Settings: the button asks first, then checks the chats', (
      tester,
    ) async {
      final api = strangers()..settings['spam.2'] = 'ok';
      final kevin = FakeKevin()..answer = 'OK';
      api.rescanKevin = kevin;
      await tester.pumpWidget(
        app(
          SettingsScreen(
            api: api,
            kevin: kevin,
            onOwnNumber: () async {},
            onArchived: () {},
            onSpam: () {},
            onStarred: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('spam-rescan')),
        100,
      );
      await tester.tap(find.byKey(const Key('spam-rescan')));
      await tester.pumpAndSettle();
      expect(find.text('Check all chats again?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(kevin.asked, isEmpty);
      await tester.tap(find.byKey(const Key('spam-rescan')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check again'));
      await finishRescan(tester, api);
      expect(kevin.asked, hasLength(4));
      expect(
        find.text('Kevin checked 4 chats. 0 look like spam.'),
        findsOneWidget,
      );
    });
  });

  test('rescan: the engine with no screen answers every call the background '
      'rescan makes', () async {
    final answered = backgroundCalls();
    for (final kevinSays in ['SPAM', null]) {
      SpamScan.reset();
      final api = _CallsSeen()
        ..texts = {
          9: [text(1, 'You won a prize! Claim it now')],
        }
        ..settings.addAll({
          spamSetting: spamAhead,
          spamAutoSetting: 'on',
          'spam.9': 'ok',
        });
      final kevin = FakeKevin()..answer = kevinSays ?? 'OK';
      if (kevinSays == null) kevin.fail = KevinError(500, 'Kevin is busy.');
      await SpamScan.rescan(
        api: api,
        kevin: kevin,
        chats: [(id: 9, number: '+15550199')],
      );
      expect(api.calls, contains('resetSpam'));
      expect(answered, containsAll(api.calls), reason: 'Kevin said $kevinSays');
    }
  });

  group('background rescan job', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(rescanChannel, null));

    /// Android's side of the line: it hands out [chats] and keeps the calls.
    List<MethodCall> androidSide(
      List<Object?> chats, {
      bool stopAtFirst = false,
    }) {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(rescanChannel, (call) async {
        calls.add(call);
        if (call.method == 'ready') return chats;
        if (call.method == 'progress' && stopAtFirst) {
          // The person taps Stop in the notification.
          await messenger.handlePlatformMessage(
            rescanChannel.name,
            rescanChannel.codec.encodeMethodCall(const MethodCall('stop')),
            (_) {},
          );
        }
        return null;
      });
      return calls;
    }

    test('it checks the chats Android gives, says the progress, and ends '
        'with the words', () async {
      final api = FakeTexts()
        ..strangers.addAll({'+15550102', '+15550103'})
        ..texts = {
          2: [text(1, 'You won a prize!')],
          3: [text(2, 'Hi, it is the dentist')],
        }
        ..settings[spamSetting] = spamAhead;
      final calls = androidSide([
        {'id': 2, 'number': '+15550102'},
        {'id': 3, 'number': '+15550103'},
        'not a chat',
      ]);
      final kevin = FakeKevin()..answer = 'OK';
      await runRescanJob(api, kevin);
      expect(
        [for (final c in calls) c.method],
        ['ready', 'progress', 'progress', 'done'],
      );
      expect(calls[2].arguments, {'done': 2});
      expect(calls.last.arguments, {
        'words': 'Kevin checked 2 chats. 0 look like spam.',
        'complete': true,
      });
      expect(kevin.asked, hasLength(2));
    });

    test('Stop ends it after the chats Kevin checks now', () async {
      final api = FakeTexts()
        ..strangers.addAll({'+15550102', '+15550103'})
        ..texts = {
          2: [text(1, 'You won a prize!')],
          3: [text(2, 'Hi, it is the dentist')],
        }
        ..settings[spamSetting] = spamAhead;
      api.strangers.addAll({'+15550104', '+15550105'});
      api.texts[4] = [text(3, 'Claim your box set')];
      api.texts[5] = [text(4, 'Your code is 1234')];
      final calls = androidSide([
        {'id': 2, 'number': '+15550102'},
        {'id': 3, 'number': '+15550103'},
        {'id': 4, 'number': '+15550104'},
        {'id': 5, 'number': '+15550105'},
      ], stopAtFirst: true);
      final kevin = FakeKevin()..answer = 'OK';
      await runRescanJob(api, kevin);
      // The 3 chats already asked end; the 4th never starts.
      expect(kevin.asked, hasLength(3));
      expect(calls.last.arguments, {
        'words': 'Stopped. Kevin checked 3 chats. 0 look like spam.',
        'complete': false,
      });
    });

    test(
      'Kevin out of reach at the start: nothing is sent, and it says so',
      () async {
        final api = FakeTexts()..settings[spamSetting] = spamAhead;
        final calls = androidSide([
          {'id': 2, 'number': '+15550102'},
        ]);
        final kevin = FakeKevin()..now = KevinState.away;
        await runRescanJob(api, kevin);
        expect(kevin.asked, isEmpty);
        expect(calls.last.arguments, {
          'words':
              'Kevin went out of reach. Kevin checked 0 chats. 0 look like spam.',
          'complete': false,
        });
      },
    );
  });

  group('archive repair', () {
    test('a spam chat out of the archive goes back in', () async {
      final api = FakeTexts();
      final repaired = await repairSpamArchive(
        api,
        {'t:3': spamArchived, 't:4': 2},
        {
          2: 'confirmed',
          3: 'confirmed',
          4: 'confirmed',
          5: 'spam',
          9: 'confirmed',
        },
        {2, 3, 4, 5},
      );
      // 9 is no chat any more; 5 is only Kevin's guess.
      expect(repaired, 2);
      expect(api.archive, {'t:2': spamArchived, 't:4': spamArchived});
    });

    testWidgets('list: the chat list puts a spam chat back in the archive', (
      tester,
    ) async {
      final api = FakeTexts()
        ..threadList = [
          thread(2, '+15550102', 'Vote for me'),
          thread(3, '+15550103', 'Hi'),
        ]
        ..settings['spam.2'] = 'confirmed';
      await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
      await tester.pumpAndSettle();
      expect(api.archive, {'t:2': spamArchived});
      expect(find.text('+15550102'), findsNothing);
      expect(find.text('Archived (1)'), findsNothing);
    });

    testWidgets('list: Not spam on a spam chat is not undone by a repair', (
      tester,
    ) async {
      final api = FakeTexts()
        ..threadList = [thread(2, '+15550102', 'You won', unread: 2)]
        ..archive['t:2'] = spamArchived
        ..settings['spam.2'] = 'confirmed';
      await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
      await tester.pumpAndSettle();
      await openSpamFolder(tester);
      await tester.longPress(find.text('+15550102'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not spam'));
      await tester.pumpAndSettle();
      expect(api.archive, isEmpty);
      expect(api.settings['spam.2'], 'fine');
    });
  });

  group('spam history', () {
    test('a check says who started it, and an error it hides is written '
        'down', () async {
      final api = texts()
        ..settings[spamAutoSetting] = 'on'
        ..archiveFails = true;
      final kevin = FakeKevin()..answer = 'SPAM';
      await SpamScan.run(
        api: api,
        kevin: kevin,
        threadId: 9,
        number: '+15550199',
        by: 'sweep',
      );
      // The mark was saved, the archive write failed: the history shows it.
      expect(api.settings['spam.9'], 'confirmed');
      expect(api.spamLog, [
        '9 asked Kevin, by sweep',
        '9 check error _Exception, by sweep',
      ]);
      // The repair then puts it in the archive and says so.
      api.archiveFails = false;
      await repairSpamArchive(api, {}, {9: 'confirmed'}, {9});
      expect(api.spamLog.last, '9 repair, archive was null');
      expect(api.archive, {'t:9': spamArchived});
    });
  });
}
