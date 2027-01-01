import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/look.dart';
import 'package:kevintexts/main.dart';
import 'package:kevintexts/new_chat.dart';
import 'package:kevintexts/parts.dart';
import 'package:kevintexts/texts.dart';

import 'fake_texts.dart';
import 'tooltip_finder.dart';

DateTime now() => DateTime(2026, 11, 21, 17, 30);

Widget app(Widget home) =>
    MaterialApp(theme: kevinTheme(Brightness.light), home: home);

void main() {
  test('initials come from names, and a number gets #', () {
    expect(initials('Sam Ortiz'), 'SO');
    expect(initials('mom'), 'M');
    expect(initials('Dr. Lee Dental'), 'DL');
    expect(initials('+1 555 0100'), '#');
    expect(initials(''), '#');
    expect(initials('Dana, +15550102'), 'D');
  });

  test('the search finds a name, words in the last text, or a number', () {
    final all = [
      thread(1, 'Sam Ortiz', 'Did you get the tickets?'),
      thread(
        2,
        'Mom',
        'Call me when you can.',
        addresses: ['+1 (555) 010-9999'],
      ),
    ];
    expect(filterThreads(all, ''), all);
    expect(filterThreads(all, 'sam').single.id, 1);
    expect(filterThreads(all, 'CALL ME').single.id, 2);
    expect(filterThreads(all, '010-9999').single.id, 2);
    expect(filterThreads(all, 'zebra'), isEmpty);
    // Two digits are too few to search numbers with.
    expect(filterThreads(all, '55'), isEmpty);
  });

  test('a typed "to" is a number only if it looks like one', () {
    expect(looksLikeNumber('+1 (555) 010-0100'), isTrue);
    expect(looksLikeNumber('262966'), isTrue);
    expect(looksLikeNumber('12'), isFalse);
    expect(looksLikeNumber('Sam'), isFalse);
    expect(looksLikeNumber('555-CALL'), isFalse);
    final c = [
      const Contact('Mom', '555 0100'),
      const Contact('Sam', '555 0199'),
    ];
    expect(filterContacts(c, 'mo').single.name, 'Mom');
    expect(filterContacts(c, '0199').single.name, 'Sam');
  });

  testWidgets('a new phone sees the set-up screen, then the chats', (
    tester,
  ) async {
    final api = FakeTexts(ready: false);
    await tester.pumpWidget(KevinTextsApp(api: api));
    await tester.pumpAndSettle();
    expect(find.text('Make this your texting app.'), findsOneWidget);
    expect(find.text('Texts'), findsNothing);

    await tester.tap(find.text('Make it my texting app'));
    await tester.pumpAndSettle();
    expect(api.asked, ['default', 'permissions']);
    expect(find.text('Texts'), findsOneWidget);
    expect(find.text('No texts yet.'), findsOneWidget);
  });

  testWidgets('a "no" from the phone keeps the set-up screen and says so', (
    tester,
  ) async {
    final api = FakeTexts(ready: false)..allowDefault = false;
    await tester.pumpWidget(KevinTextsApp(api: api));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Make it my texting app'));
    await tester.pumpAndSettle();
    expect(api.asked, ['default']);
    expect(
      find.textContaining('did not change its texting app'),
      findsOneWidget,
    );
  });

  testWidgets('the list shows each chat, its time and its unread count', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [
        thread(1, 'Robin', 'On my way home now.', unread: 2),
        thread(
          2,
          'Sam Ortiz',
          'Did you get the tickets?',
          date: DateTime(2026, 11, 20, 18, 20),
        ),
      ];
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('Robin'), findsOneWidget);
    expect(find.text('4:12 PM'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'tickets');
    await tester.pumpAndSettle();
    expect(find.text('Robin'), findsNothing);
    expect(find.text('Sam Ortiz'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'zebra');
    // The older texts are searched after a short stop in the typing.
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('No chat has those words.'), findsOneWidget);
  });

  testWidgets('a new text shows in the list with no tap', (tester) async {
    final api = FakeTexts();
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('No texts yet.'), findsOneWidget);
    api.threadList = [thread(1, 'Mom', 'Call me when you can.', unread: 1)];
    api.change();
    await tester.pumpAndSettle();
    expect(find.text('Mom'), findsOneWidget);
  });

  testWidgets('a tap on a chat opens it and marks it read', (tester) async {
    final api = FakeTexts()
      ..threadList = [
        thread(7, 'Sam Ortiz', 'Did you get the tickets?', unread: 1),
      ]
      ..texts = {
        7: [
          text(1, 'The show is on Friday at 7.'),
          text(2, 'Yes!', mine: true),
        ],
      };
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam Ortiz'));
    await tester.pumpAndSettle();
    expect(find.text('The show is on Friday at 7.'), findsOneWidget);
    expect(find.text('Text message'), findsWidgets);
    expect(find.text('Today, 9:01 AM'), findsOneWidget);
    expect(api.read, contains(7));
    expect(api.openThread, 7);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(api.openThread, isNull);
  });

  testWidgets('no Send with no words, and it sends the trimmed words', (
    tester,
  ) async {
    final api = FakeTexts()
      ..texts = {
        7: [text(1, 'Hi')],
      };
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '   ');
    await tester.pumpAndSettle();
    expect(findTooltip('Send'), findsNothing);

    await tester.enterText(find.byType(TextField), '  See you at 7  ');
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send'));
    await tester.pumpAndSettle();
    expect(api.sent, [('+15550107', 'See you at 7')]);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '',
    );
  });

  testWidgets('a refused send keeps the words and tells the person', (
    tester,
  ) async {
    final api = FakeTexts()..sendWorks = false;
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Hello');
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send'));
    await tester.pumpAndSettle();
    expect(find.text('The phone did not take the text.'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Hello',
    );
  });

  testWidgets('a failed text can be sent again, and the failed one goes', (
    tester,
  ) async {
    final api = FakeTexts()
      ..texts = {
        7: [
          text(1, 'Going out', mine: true, state: TextState.sending),
          text(2, 'Did not go', mine: true, state: TextState.failed, error: 4),
        ],
      };
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sending'), findsOneWidget);
    expect(find.text('There is no cell service. (Code 4)'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.text('There is no cell service. (Code 4)'))
          .textAlign,
      TextAlign.end,
    );
    await tester.tap(find.text('Not sent. Tap to send again.'));
    await tester.pumpAndSettle();
    expect(api.sent, [('+15550107', 'Did not go')]);
    expect(api.deleted, [2]);
  });

  testWidgets('a text with no answer does not say it was not sent', (
    tester,
  ) async {
    final api = FakeTexts()
      ..texts = {
        7: [
          text(
            2,
            'Maybe',
            mine: true,
            state: TextState.failed,
            error: noAnswer,
          ),
        ],
      };
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('It may have been sent'), findsOneWidget);
    expect(find.textContaining('Not sent'), findsNothing);
    await tester.tap(find.text('Tap to send it again.'));
    await tester.pumpAndSettle();
    expect(api.sent, [('+15550107', 'Maybe')]);
  });

  testWidgets('a group text with no answer does not say it was not sent', (
    tester,
  ) async {
    final api = FakeTexts()
      ..texts = {
        7: [
          text(
            2,
            'Maybe',
            mine: true,
            mms: true,
            state: TextState.failed,
            error: noAnswer,
          ),
          text(
            3,
            '',
            mine: true,
            mms: true,
            state: TextState.failed,
            error: noAnswer,
            parts: const [TextPart(1, 'image/jpeg', 'a.jpg')],
          ),
        ],
      };
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107', '+15550108'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('It may have been sent'), findsNWidgets(2));
    expect(find.textContaining('Not sent'), findsNothing);
    expect(
      find.text('To send it again, add the picture again.'),
      findsOneWidget,
    );
  });

  testWidgets('a failed text stays when the phone refuses it again', (
    tester,
  ) async {
    final api = FakeTexts()
      ..sendWorks = false
      ..texts = {
        7: [text(2, 'Did not go', mine: true, state: TextState.failed)],
      };
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not sent. Tap to send again.'));
    await tester.pumpAndSettle();
    expect(api.sent, hasLength(1));
    expect(api.deleted, isEmpty);
    expect(find.text('Did not go'), findsOneWidget);
  });

  testWidgets('two fast taps on "send again" send one text', (tester) async {
    final api = FakeTexts()
      ..texts = {
        7: [text(2, 'Did not go', mine: true, state: TextState.failed)],
      };
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not sent. Tap to send again.'));
    await tester.tap(find.text('Not sent. Tap to send again.'));
    await tester.pumpAndSettle();
    expect(api.sent, hasLength(1));
  });

  testWidgets('a chat opened over another chat keeps its mark', (tester) async {
    final api = FakeTexts()
      ..threadList = [thread(7, 'Sam Ortiz', 'Hi'), thread(8, 'Mom', 'Hi')];
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam Ortiz'));
    await tester.pumpAndSettle();
    expect(api.openThread, 7);
    // A notification for another chat is tapped while this one is open.
    api.launch = const Launch(threadId: 8);
    api.launchNow();
    await tester.pumpAndSettle();
    expect(find.text('Mom'), findsOneWidget);
    expect(api.openThread, 8);
  });

  testWidgets('a link to several numbers opens one group chat with all', (
    tester,
  ) async {
    final api = FakeTexts()
      ..launch = const Launch(to: ['+15550123', '+15550124'], body: 'Hi all');
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(api.threadsAsked, [
      ['+15550123', '+15550124'],
    ]);
    expect(find.text('Group text, 2 people'), findsOneWidget);
    // Nothing is sent until the person taps Send.
    expect(api.sent, isEmpty);
  });

  testWidgets('the app icon\'s New conversation opens the contacts', (
    tester,
  ) async {
    final api = FakeTexts()..launch = const Launch(newChat: true);
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(find.byType(NewChatScreen), findsOneWidget);
  });

  testWidgets('a link to a contact\'s number shows the contact\'s name', (
    tester,
  ) async {
    final api = FakeTexts()
      ..contactList = [const Contact('Mom', '(555) 010-0123')]
      ..launch = const Launch(to: ['+15550100123']);
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('Mom'), findsOneWidget);
  });

  test('two ways to write one phone number are the same number', () {
    expect(sameNumber('+1 555 010 0123', '5550100123'), isTrue);
    expect(sameNumber('(555) 010-0123', '555-010-0123'), isTrue);
    expect(sameNumber('5550100123', '5550100124'), isFalse);
    expect(sameNumber('262966', '966'), isFalse);
    expect(sameNumber('AMAZON', 'AMAZON'), isTrue);
    expect(sameNumber('AMAZON', 'BANK'), isFalse);
  });

  testWidgets('set-up works at a very large font size', (tester) async {
    final api = FakeTexts(ready: false);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(360, 640),
          textScaler: TextScaler.linear(2),
        ),
        child: KevinTextsApp(api: api),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Make it my texting app'));
    await tester.pumpAndSettle();
    expect(api.asked, ['default', 'permissions']);
  });

  testWidgets('a chat\'s top bar has room at a large font size', (
    tester,
  ) async {
    final api = FakeTexts()
      ..texts = {
        7: [text(1, 'Hi')],
      };
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(360, 640),
          textScaler: TextScaler.linear(2),
        ),
        child: app(
          ChatScreen(
            api: api,
            kind: ChatKind.plain,
            threadId: 7,
            title: 'Sam Ortiz',
            addresses: const ['+15550107'],
            now: now,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('set-up closes an open chat when the app loses its job', (
    tester,
  ) async {
    final api = FakeTexts()..threadList = [thread(7, 'Sam Ortiz', 'Hi')];
    await tester.pumpWidget(KevinTextsApp(api: api));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam Ortiz'));
    await tester.pumpAndSettle();
    expect(find.text('Text message'), findsWidgets);
    api.ready = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Make this your texting app.'), findsOneWidget);
    expect(find.byType(ChatScreen), findsNothing);
  });

  testWidgets('a group chat shows who wrote, and a send goes to all', (
    tester,
  ) async {
    final api = FakeTexts()
      ..texts = {
        7: [
          text(1, 'Game on Saturday at 9.', mms: true, address: '+15550101'),
          text(2, 'Who brings snacks?', mms: true, address: '5550102'),
        ],
      };
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Dana, Lee',
          addresses: const ['+15550101', '+15550102'],
          names: const ['Dana', 'Lee'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Group text, 2 people'), findsOneWidget);
    expect(find.text('Dana'), findsOneWidget);
    expect(find.text('Lee'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'I can');
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send'));
    await tester.pumpAndSettle();
    expect(api.sent, [('+15550101,+15550102', 'I can')]);
  });

  testWidgets('a picture can be added, taken out, and sent with no words', (
    tester,
  ) async {
    final api = FakeTexts()..nextPick = Picked(5, onePixel);
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Add a picture or video'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('A picture to send'), findsOneWidget);
    await tester.tap(findTooltip('Take this picture out'));
    await tester.pumpAndSettle();
    expect(api.dropped, [5]);
    expect(find.bySemanticsLabel('A picture to send'), findsNothing);

    api.nextPick = Picked(6, onePixel);
    await tester.tap(findTooltip('Add a picture or video'));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send'));
    await tester.pumpAndSettle();
    expect(api.sent, [('+15550107', '')]);
    expect(api.sentPictures, [
      [6],
    ]);
    expect(find.bySemanticsLabel('A picture to send'), findsNothing);
  });

  testWidgets('a GIF from the keyboard goes out, on its own', (tester) async {
    final api = FakeTexts()
      ..nextInsert = Picked(8, onePixel, gif: true)
      ..nextPick = Picked(9, onePixel);
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final box = tester.state<EditableTextState>(find.byType(EditableText));
    final fromKeyboard = KeyboardInsertedContent(
      mimeType: 'image/gif',
      uri: 'content://keyboard/1',
      data: onePixel,
    );

    // A picture is in the text, so the GIF has to wait.
    await tester.tap(findTooltip('Add a picture or video'));
    await tester.pumpAndSettle();
    box.insertContent(fromKeyboard);
    await tester.pumpAndSettle();
    expect(api.dropped, [8]);
    expect(
      find.text('A GIF goes in a text on its own. Send the pictures first.'),
      findsOneWidget,
    );

    // The note lies over the picture for a few seconds.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Take this picture out'));
    await tester.pumpAndSettle();
    box.insertContent(fromKeyboard);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('A GIF to send'), findsOneWidget);
    expect(api.sent, isEmpty);

    await tester.tap(findTooltip('Send'));
    await tester.pumpAndSettle();
    expect(api.sentPictures, [
      [8],
    ]);
  });

  testWidgets('leaving the app while a video gets ready closes the chat', (
    tester,
  ) async {
    final api = FakeTexts()..pickWaits = Completer<Picked?>();
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Add a picture or video'));
    await tester.pump();

    // The phone's picker is on top: the chat still counts as open.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(api.openThread, 7);

    // The picker gave the video back and it is still getting ready.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(api.openThread, 7);

    // The person goes Home during the encode, and a text comes.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(api.openThread, isNull);
    api.read.clear();
    api.change();
    await tester.pump();
    expect(api.read, isEmpty);

    api.pickWaits!.complete(null);
    await tester.pump();
  });

  testWidgets('a refused picture text keeps the picture and the words', (
    tester,
  ) async {
    final api = FakeTexts()
      ..sendWorks = false
      ..nextPick = Picked(5, onePixel);
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Add a picture or video'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Look');
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('A picture to send'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Look',
    );
    expect(api.dropped, isEmpty);
  });

  testWidgets('a picture text shows its picture, its words, and its states', (
    tester,
  ) async {
    final api = FakeTexts()
      ..texts = {
        7: [
          text(
            1,
            'Look at this',
            mms: true,
            parts: const [TextPart(41, 'image/jpeg', 'a.jpg')],
          ),
          text(2, '', mms: true, waiting: true),
          text(
            3,
            '',
            mms: true,
            parts: const [TextPart(42, 'application/pdf', 'p')],
          ),
          text(
            4,
            '',
            mine: true,
            mms: true,
            state: TextState.failed,
            parts: const [TextPart(43, 'image/jpeg', 'b.jpg')],
          ),
        ],
      };
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(api.partsAsked, containsAll([41, 43]));
    expect(api.partsAsked, isNot(contains(42)));
    expect(find.text('Look at this'), findsOneWidget);
    expect(find.text('A picture text is on its way.'), findsOneWidget);
    expect(find.text('p'), findsOneWidget);
    expect(
      find.text('Not sent. Add the picture again and send it.'),
      findsOneWidget,
    );
    expect(find.text('Not sent. Tap to send again.'), findsNothing);
  });

  test('a plain text and a picture text with one id have two keys', () {
    expect(text(5, 'a').key, isNot(text(5, 'a', mms: true).key));
  });

  testWidgets('New text: pick a contact, and the chat opens', (tester) async {
    final api = FakeTexts()..contactList = [const Contact('Mom', '555 0100')];
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New text'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'mo');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mom'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start chat'));
    await tester.pumpAndSettle();
    expect(find.text('No texts in this chat yet.'), findsOneWidget);
    expect(api.threadsAsked, [
      ['555 0100'],
    ]);
    expect(api.openThread, 99);
  });

  testWidgets('New text: two people make a group chat', (tester) async {
    final api = FakeTexts()
      ..contactList = [
        const Contact('Mom', '555 0100'),
        const Contact('Sam', '555 0199'),
      ];
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New text'));
    await tester.pumpAndSettle();
    expect(find.text('Start chat'), findsOneWidget);
    await tester.tap(find.text('Mom'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start group chat'));
    await tester.pumpAndSettle();
    expect(api.threadsAsked, [
      ['555 0100', '555 0199'],
    ]);
    expect(find.text('Mom, Sam'), findsOneWidget);
    expect(find.text('Group text, 2 people'), findsOneWidget);
  });

  testWidgets('New text: a typed number can be used', (tester) async {
    final api = FakeTexts();
    await tester.pumpWidget(app(NewChatScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Type a phone number.'), findsOneWidget);
    // No person yet: the button is off.
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.enterText(find.byType(TextField), '555 0123');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send to 555 0123'));
    await tester.pumpAndSettle();
    expect(find.byType(InputChip), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
  });

  testWidgets(
    'a "send a text" link opens that chat with the words in the box',
    (tester) async {
      final api = FakeTexts()
        ..launch = const Launch(to: ['+15550123'], body: 'On my way');
      await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
      await tester.pumpAndSettle();
      expect(api.openThread, 99);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'On my way',
      );
      // Nothing is sent until the person taps Send.
      expect(api.sent, isEmpty);
    },
  );

  testWidgets('a picture text that did not arrive can be fetched again', (
    tester,
  ) async {
    final api = FakeTexts()..waiting = 2;
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('2 picture texts did not arrive'),
      findsOneWidget,
    );
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(api.fetches, 1);
    await tester.pumpAndSettle(const Duration(seconds: 4));
    expect(find.textContaining('did not arrive'), findsNothing);
  });

  testWidgets('the app asks for the phone\'s own number when no one told it', (
    tester,
  ) async {
    final api = FakeTexts()..knowsOwnNumber = false;
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('Group texts need your phone number.'), findsOneWidget);
    await tester.tap(find.text('Add my number'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '555 010 0199');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.ownNumber, '555 010 0199');
    expect(find.text('Group texts need your phone number.'), findsNothing);
  });

  testWidgets('words that are not a number are not saved as the own number', (
    tester,
  ) async {
    final api = FakeTexts()..knowsOwnNumber = false;
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add my number'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'my phone');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.ownNumber, isNull);
    expect(find.text('That is not a phone number.'), findsOneWidget);
  });

  test('pinned chats come first, and each group keeps its order', () {
    final all = [
      thread(1, 'A', ''),
      thread(2, 'B', '', pinned: true),
      thread(3, 'C', ''),
      thread(4, 'D', '', pinned: true),
    ];
    expect(pinnedFirst(all).map((t) => t.id), [2, 4, 1, 3]);
  });

  testWidgets('press and hold a chat to pin it to the top, and to unpin it', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [
        thread(1, 'Robin', 'On my way', date: DateTime(2026, 11, 21, 16, 13)),
        thread(2, 'Sam Ortiz', 'Tickets?'),
      ];
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Robin')).dy,
      lessThan(tester.getTopLeft(find.text('Sam Ortiz')).dy),
    );

    await tester.longPress(find.text('Sam Ortiz'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pin to the top'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Sam Ortiz')).dy,
      lessThan(tester.getTopLeft(find.text('Robin')).dy),
    );
    expect(find.byIcon(Icons.push_pin), findsOneWidget);

    await tester.longPress(find.text('Sam Ortiz'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unpin'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.push_pin), findsNothing);
    expect(
      tester.getTopLeft(find.text('Robin')).dy,
      lessThan(tester.getTopLeft(find.text('Sam Ortiz')).dy),
    );
  });

  testWidgets('a chat is deleted only after a clear yes', (tester) async {
    final api = FakeTexts()..threadList = [thread(1, 'Robin', 'On my way')];
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Robin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep it'));
    await tester.pumpAndSettle();
    expect(api.threadsDeleted, isEmpty);
    expect(find.text('Robin'), findsOneWidget);

    await tester.longPress(find.text('Robin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(api.threadsDeleted, [1]);
    expect(find.text('Robin'), findsNothing);
  });

  testWidgets('a widget for a chat that is gone opens the list, not a chat', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [thread(1, 'Robin', 'On my way')]
      ..launch = const Launch(threadId: 55);
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(api.openThread, isNull);
    expect(find.text('Robin'), findsOneWidget);
  });

  testWidgets('a widget whose chat was deleted finds the chat by its numbers', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [thread(1, 'Robin', 'On my way')]
      ..launch = const Launch(threadId: 55, to: ['+15550123']);
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(api.threadsAsked, [
      ['+15550123'],
    ]);
    expect(api.openThread, 99);
  });

  testWidgets('a named chat with one person does not rename that person in '
      'a group', (tester) async {
    final dana = ChatThread(
      id: 1,
      date: DateTime(2026, 11, 21, 16, 12),
      addresses: const ['+15550101'],
      names: const ['Dana'],
      snippet: 'Hi',
      unread: 0,
      groupName: 'Dana (work)',
    );
    final api = FakeTexts()
      ..threadList = [dana]
      ..launch = const Launch(to: ['+15550101', '+15550102']);
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('Dana, +15550102'), findsOneWidget);
    expect(find.textContaining('Dana (work)'), findsNothing);
  });

  testWidgets('a widget whose chat is there opens it by its id', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [thread(7, 'Sam Ortiz', 'Hi')]
      ..launch = const Launch(threadId: 7, to: ['+15550107']);
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(api.threadsAsked, isEmpty);
    expect(api.openThread, 7);
  });

  testWidgets('the search finds words in an older text of a chat', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [
        thread(1, 'Sam Ortiz', 'OK, thanks'),
        thread(2, 'Mom', 'Call me when you can.'),
      ]
      ..texts = {
        1: [text(1, 'About the kitchen TAP'), text(2, 'OK, thanks')],
        2: [text(3, 'Call me when you can.')],
      };
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'tap');
    await tester.pump();
    expect(find.text('Looking'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Sam Ortiz'), findsOneWidget);
    expect(find.text('Mom'), findsNothing);
    // The chats that were found do not stay for other words.
    await tester.enterText(find.byType(TextField), 'zebra');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Sam Ortiz'), findsNothing);
    expect(find.text('No chat has those words.'), findsOneWidget);
  });
}
