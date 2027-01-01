import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/message_details.dart';
import 'package:kevintexts/reactions.dart';
import 'package:kevintexts/secure.dart';
import 'package:kevintexts/secure_screens.dart';
import 'package:kevintexts/texts.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show app, now;
import 'secure_test.dart' show FakeSecure, chatOf, message;

const samNumber = '+15550107';
const annNumber = '+15550108';

/// The details of [message] as "label: value" lines.
List<String> linesOf(
  TextMessage message, {
  List<String> people = const [samNumber],
  List<ReactionMark> reactions = const [],
}) {
  final details = textDetails(
    message,
    people: people,
    personOf: (number) =>
        personWithNumber(number == samNumber ? 'Sam' : '', number),
    reactions: reactions,
    now: now(),
  );
  return [for (final detail in details) '${detail.label}: ${detail.value}'];
}

Widget plainChat(FakeTexts api, {bool group = false}) => app(
  ChatScreen(
    api: api,
    kind: ChatKind.plain,
    threadId: 7,
    title: 'Sam',
    addresses: [samNumber, if (group) annNumber],
    names: ['Sam', if (group) 'Ann'],
    now: now,
  ),
);

Widget secureChat(FakeSecure secure, {bool private = false}) => app(
  SecureChatScreen(
    api: secure,
    texts: FakeTexts(),
    chat: chatOf(private: private),
    now: now,
  ),
);

void main() {
  test('a text that came in: who, when it was sent and when it came', () {
    final lines = linesOf(
      text(1, 'Hi', sentDate: DateTime(2026, 11, 20, 23, 58)),
    );
    expect(lines, [
      'Type: Text message (SMS)',
      'From: Sam (+15550107)',
      'Sent: Yesterday, Fri, Nov 20, 2026, 11:58 PM',
      'Received: Today, Sat, Nov 21, 2026, 9:01 AM',
    ]);
  });

  test('a group text of mine: everyone it went to, files, size, reactions', () {
    final lines = linesOf(
      text(
        1,
        'Look',
        mine: true,
        mms: true,
        size: 350 * 1024,
        parts: const [
          TextPart(5, 'image/jpeg', 'a.jpg'),
          TextPart(6, 'image/jpeg', 'b.jpg'),
          TextPart(7, 'text/x-vcard', 'c.vcf'),
        ],
      ),
      people: [samNumber, annNumber],
      reactions: const [
        ReactionMark('👍', samNumber, mine: false),
        ReactionMark('❤️', '', mine: true),
      ],
    );
    expect(lines, [
      'Type: Group text (MMS)',
      'From: You',
      'To: Sam (+15550107)\n+15550108',
      'Sent: Today, Sat, Nov 21, 2026, 9:01 AM',
      'Status: Sent',
      'Attached: 2 pictures, 1 contact card',
      'Size: 350 KB',
      'Reactions: 👍 Sam (+15550107)\n❤️ You',
    ]);
  });

  test('the status says how the sending went', () {
    String statusOf(TextMessage message) =>
        linesOf(message).firstWhere((line) => line.startsWith('Status: '));

    expect(
      statusOf(text(1, 'Hi', mine: true, delivered: true)),
      'Status: Delivered',
    );
    expect(
      statusOf(text(1, 'Hi', mine: true, state: TextState.sending)),
      'Status: Sending',
    );
    expect(
      statusOf(text(1, 'Hi', mine: true, state: TextState.failed, error: 4)),
      'Status: Not sent. There is no cell service. (Code 4)',
    );
    // It may have gone out, so this must not say "Not sent".
    final unsure = text(
      1,
      'Hi',
      mine: true,
      state: TextState.failed,
      error: noAnswer,
    );
    expect(statusOf(unsure), startsWith('Status: It may have been sent'));
  });

  test('a text that did not go out has no "Sent" time', () {
    final lines = linesOf(
      text(1, 'Hi', mine: true, state: TextState.failed),
    );
    expect(lines, contains('Written: Today, Sat, Nov 21, 2026, 9:01 AM'));
    expect(lines.where((line) => line.startsWith('Sent: ')), isEmpty);
  });

  test('the phone\'s sent time and size are read; 0 means not known', () {
    final known = TextMessage.fromMap({'sentDate': 1000, 'size': 2048});
    expect(known.sentDate, DateTime.fromMillisecondsSinceEpoch(1000));
    expect(known.size, 2048);
    expect(TextMessage.fromMap({'sentDate': 0}).sentDate, isNull);
  });

  testWidgets('press and hold a group text, then Details', (tester) async {
    final api = FakeTexts()
      ..texts = {
        7: [text(1, 'See you at six', address: annNumber, mms: true)],
      };
    await tester.pumpWidget(plainChat(api, group: true));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('See you at six'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('Message details'), findsOneWidget);
    expect(find.text('Ann (+15550108)'), findsOneWidget);
    expect(find.text('Today, Sat, Nov 21, 2026, 9:01 AM'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Message details'), findsNothing);
    expect(api.sent, isEmpty);
  });

  testWidgets('a picture with no words has Details, and nothing to copy', (
    tester,
  ) async {
    final api = FakeTexts()
      ..texts = {
        7: [
          text(
            1,
            '',
            mms: true,
            parts: const [TextPart(5, 'image/jpeg', 'a.jpg')],
          ),
        ],
      };
    await tester.pumpWidget(plainChat(api));
    await tester.pumpAndSettle();
    // The picture has no size, and can't be held, until it is decoded.
    await tester.runAsync(
      () => precacheImage(
        MemoryImage(onePixel),
        tester.element(find.byType(PartPicture)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(PartPicture));
    await tester.pumpAndSettle();
    expect(find.text('Copy text'), findsNothing);
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('1 picture'), findsOneWidget);
  });

  testWidgets('the hold menu fits on a phone on its side', (tester) async {
    tester.view.physicalSize = const Size(740, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = FakeTexts()
      ..texts = {
        7: [text(1, '"Hi"')],
      };
    await tester.pumpWidget(plainChat(api));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('"Hi"'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Details'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('Message details'), findsOneWidget);
  });

  testWidgets('secure chat: hold the words, Details is next to Copy', (
    tester,
  ) async {
    final secure = FakeSecure()
      ..all = {
        '!secure': [message('1', 'Meet at the park')],
      };
    await tester.pumpWidget(secureChat(secure));
    await tester.pumpAndSettle();
    await tester.longPress(find.textContaining('Meet at'));
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('Robin (@robin:example.com)'), findsOneWidget);
    expect(find.text('Today, Sat, Nov 21, 2026, 4:00 PM'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsNothing);
  });

  testWidgets('secure chat: hold the edge of the bubble', (tester) async {
    final secure = FakeSecure()
      ..now = SecureState.away
      ..all = {
        '!secure': [
          message(
            '1',
            'Meet at the park',
            mine: true,
            state: SecureSend.sending,
            local: true,
          ),
        ],
      };
    await tester.pumpWidget(secureChat(secure));
    await tester.pumpAndSettle();
    final words = tester.getRect(find.textContaining('Meet at'));
    await tester.longPressAt(words.centerLeft - const Offset(8, 0));
    await tester.pumpAndSettle();
    expect(find.text('Message details'), findsOneWidget);
    expect(find.text('Written'), findsOneWidget);
    // Under the message, and in the details.
    expect(find.text('Not sent yet. It waits for home.'), findsNWidgets(2));
  });

  testWidgets('a private chat that locks takes its details away', (
    tester,
  ) async {
    final secure = FakeSecure()
      ..all = {
        '!private': [message('1', 'Meet at the park')],
      };
    await tester.pumpWidget(secureChat(secure, private: true));
    await tester.pumpAndSettle();
    await tester.longPress(find.textContaining('Meet at'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(
      find.text('Private message, end-to-end encrypted'),
      findsOneWidget,
    );
    // Leave the app and come back: nothing is drawn while it is away.
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(find.text('Message details'), findsNothing);
  });
}
