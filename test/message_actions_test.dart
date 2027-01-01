import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/message_actions.dart';
import 'package:kevintexts/reactions.dart';
import 'package:kevintexts/secure.dart';
import 'package:kevintexts/share.dart';
import 'package:kevintexts/starred.dart';
import 'package:kevintexts/texts.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show app, now;
import 'secure_test.dart' show chatOf;
import 'tooltip_finder.dart';

const picture = TextPart(5, 'image/jpeg', 'a.jpg');
const video = TextPart(6, 'video/mp4', 'b.mp4');

/// What the chat asked to forward, and if Kevin must stay out.
typedef Forwarded = ({Launch share, bool kevinOff});

Widget chat(FakeTexts api, {List<Forwarded>? forwarded}) => app(
  ChatScreen(
    api: api,
    kind: ChatKind.plain,
    threadId: 7,
    title: 'Sam',
    addresses: const ['+15550107'],
    names: const ['Sam'],
    now: now,
    onForward: (share, {required kevinOff}) =>
        forwarded?.add((share: share, kevinOff: kevinOff)),
  ),
);

Future<void> hold(WidgetTester tester, Finder target, String action) async {
  await tester.longPress(target);
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(action));
  await tester.tap(find.text(action));
  await tester.pumpAndSettle();
}

/// A picture has no size, and can't be tapped, until it is decoded.
Future<void> showPictures(WidgetTester tester) async {
  await tester.runAsync(
    () => precacheImage(
      MemoryImage(onePixel),
      tester.element(find.byType(PartPicture).first),
    ),
  );
  await tester.pumpAndSettle();
}

/// The words of the last copy.
Future<String?> copiedWords() async =>
    (await Clipboard.getData('text/plain'))?.text;

void fakeClipboard(WidgetTester tester) {
  String? words;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        words = (call.arguments as Map)['text'] as String;
      }
      if (call.method == 'Clipboard.getData') return {'text': words};
      return null;
    },
  );
}

void main() {
  testWidgets('delete asks first, and takes the reaction with it', (
    tester,
  ) async {
    final api = FakeTexts()
      ..texts[7] = [
        text(1, 'Dinner at six?'),
        text(2, 'Bring bread'),
        text(3, 'Liked “Dinner at six?”', mine: true),
      ];
    await tester.pumpWidget(chat(api));
    await tester.pumpAndSettle();

    await hold(tester, find.text('Dinner at six?'), 'Delete');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.deleted, isEmpty);

    await hold(tester, find.text('Dinner at six?'), 'Delete');
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(api.deleted, [1, 3]);
    expect(find.text('Dinner at six?'), findsNothing);
    expect(find.textContaining('Liked'), findsNothing);
    expect(find.text('Bring bread'), findsOneWidget);
  });

  testWidgets('a delete the phone refuses says so and keeps the text', (
    tester,
  ) async {
    final api = FakeTexts()
      ..deleteFails = true
      ..texts[7] = [text(1, 'Hi')];
    await tester.pumpWidget(chat(api));
    await tester.pumpAndSettle();
    await hold(tester, find.text('Hi'), 'Delete');
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Not everything was deleted. Try again.'), findsOneWidget);
    expect(find.text('Hi'), findsOneWidget);
  });

  testWidgets('deleting the last text closes the chat', (tester) async {
    final api = FakeTexts()
      ..threadList = [thread(7, 'Sam', 'Hi')]
      ..texts[7] = [text(1, 'Hello there')];
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam'));
    await tester.pumpAndSettle();
    await hold(tester, find.text('Hello there'), 'Delete');
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsNothing);
  });

  testWidgets('select more: taps pick texts, and back lets them go', (
    tester,
  ) async {
    fakeClipboard(tester);
    final api = FakeTexts()
      ..texts[7] = [
        text(1, 'One'),
        text(2, 'Two https://example.com', mine: true),
        text(3, 'Three'),
      ];
    await tester.pumpWidget(chat(api));
    await tester.pumpAndSettle();
    await hold(tester, find.text('Three'), 'Select more');
    expect(find.bySemanticsLabel('1 selected'), findsOneWidget);

    // A tap on a link picks the text; the link does not open.
    await tester.tap(find.textContaining('example.com'));
    await tester.pumpAndSettle();
    expect(api.opened, isEmpty);
    expect(find.text('2'), findsOneWidget);

    await tester.tap(find.byTooltip('Copy text'));
    await tester.pumpAndSettle();
    expect(await copiedWords(), 'Two https://example.com\nThree');
    expect(find.byType(PickedTextsBar), findsNothing);

    await hold(tester, find.text('One'), 'Select more');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PickedTextsBar), findsNothing);
    expect(find.byType(ChatScreen), findsOneWidget);
  });

  testWidgets('several picked texts are deleted together', (tester) async {
    final api = FakeTexts()
      ..texts[7] = [text(1, 'One'), text(2, 'Two'), text(3, 'Three')];
    await tester.pumpWidget(chat(api));
    await tester.pumpAndSettle();
    await hold(tester, find.text('One'), 'Select more');
    await tester.tap(find.text('Three'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 2 texts?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(api.deleted, [1, 3]);
    expect(find.byType(PickedTextsBar), findsNothing);
  });

  testWidgets('a star shows on the text and can be taken away', (tester) async {
    final api = FakeTexts()..texts[7] = [text(1, 'Door code 4411')];
    await tester.pumpWidget(chat(api));
    await tester.pumpAndSettle();
    await hold(tester, find.text('Door code 4411'), 'Star');
    expect(api.starred.single.id, 1);
    expect(find.byIcon(Icons.star), findsOneWidget);
    await hold(tester, find.text('Door code 4411'), 'Remove star');
    expect(api.starred, isEmpty);
    expect(find.byIcon(Icons.star), findsNothing);
  });

  testWidgets('a new text with a deleted text\'s id has no star', (
    tester,
  ) async {
    final api = FakeTexts()
      ..starred.add(text(1, 'Old', date: DateTime(2025)))
      ..texts[7] = [text(1, 'New')];
    await tester.pumpWidget(chat(api));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.star), findsNothing);
  });

  testWidgets('Starred in Settings lists the texts and opens the chat', (
    tester,
  ) async {
    final code = text(1, 'Door code 4411');
    final api = FakeTexts()
      ..threadList = [thread(7, 'Sam', 'Hi')]
      ..texts[7] = [
        code,
        for (var id = 2; id < 60; id++)
          text(id, 'Later text $id', date: DateTime(2026, 11, 21, 10, id)),
      ]
      ..starred.add(code);
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Starred'));
    await tester.pumpAndSettle();
    expect(find.byType(StarredScreen), findsOneWidget);
    await tester.tap(find.textContaining('Door code 4411'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
    // The chat opens at that text, not at the newest one.
    expect(find.text('Door code 4411'), findsOneWidget);
    expect(find.text('Later text 59'), findsNothing);
  });

  testWidgets('save: from the menu, and a failed one says so', (tester) async {
    final api = FakeTexts()
      ..texts[7] = [
        text(1, '', mms: true, parts: const [picture, video]),
      ];
    await tester.pumpWidget(chat(api));
    await tester.pumpAndSettle();
    await showPictures(tester);
    await hold(tester, find.byType(PartPicture).first, 'Save 2 files');
    expect(api.savedMedia, [5, 6]);
    expect(find.text('All 2 were saved to your gallery.'), findsOneWidget);

    await tester.pumpAndSettle(const Duration(seconds: 5));
    api.saveWorks = false;
    await hold(tester, find.byType(PartPicture).first, 'Save 2 files');
    expect(find.text('That was not saved. Try again.'), findsOneWidget);
  });

  testWidgets('save: from the large picture', (tester) async {
    final api = FakeTexts()
      ..texts[7] = [
        text(1, '', mms: true, parts: const [picture]),
      ];
    await tester.pumpWidget(chat(api));
    await tester.pumpAndSettle();
    await showPictures(tester);
    await tester.tap(find.byType(PartPicture));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Save to gallery'));
    await tester.pumpAndSettle();
    expect(api.savedMedia, [5]);
    expect(find.text('Saved to your gallery.'), findsOneWidget);
  });

  testWidgets('forward: the words and picture go to the chat that is picked', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [thread(7, 'Sam', 'Hi'), thread(8, 'Ann', 'Hey')]
      ..texts[7] = [
        text(1, 'Look', mms: true, parts: const [picture]),
      ];
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam'));
    await tester.pumpAndSettle();
    await hold(tester, find.text('Look'), 'Forward');
    expect(find.text('Forward to'), findsOneWidget);
    await tester.tap(find.text('Ann'));
    await tester.pumpAndSettle();
    expect(api.sent, isEmpty);
    await tester.tap(findTooltip('Send'));
    await tester.pumpAndSettle();
    expect(api.sent, [('+15550108', 'Look')]);
    expect(api.sentPictures, [
      [5],
    ]);
  });

  testWidgets('forward: a contact card is left out, and that is said', (
    tester,
  ) async {
    final forwarded = <Forwarded>[];
    final api = FakeTexts()
      ..texts[7] = [
        text(1, 'Her card', parts: const [TextPart(9, 'text/x-vcard', 'a.vcf')]),
      ];
    await tester.pumpWidget(chat(api, forwarded: forwarded));
    await tester.pumpAndSettle();
    await hold(tester, find.text('Her card'), 'Forward');
    expect(forwarded.single.share.body, 'Her card');
    expect(shareNote(forwarded.single.share), 'One file did not work.');
    expect(forwarded.single.kevinOff, false);
  });

  testWidgets('forward: words from a private chat stay away from Kevin', (
    tester,
  ) async {
    final forwarded = <Forwarded>[];
    final api = FakeTexts()
      ..settings[privateTextsKey(7)] = addPrivateMark(null, 'A secret')
      ..texts[7] = [text(1, 'A secret', mine: true)];
    await tester.pumpWidget(chat(api, forwarded: forwarded));
    await tester.pumpAndSettle();
    await hold(tester, find.text('A secret'), 'Forward');
    expect(forwarded.single.kevinOff, true);
  });

  testWidgets('forward: going back while a video gets ready drops it', (
    tester,
  ) async {
    final forwarded = <Forwarded>[];
    final api = FakeTexts()
      ..forwardWaits = Completer<void>()
      ..texts[7] = [
        text(1, 'Look', mms: true, parts: const [video]),
      ];
    await tester.pumpWidget(chat(api, forwarded: forwarded));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Look'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forward'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Getting it ready'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    api.forwardWaits!.complete();
    await tester.pumpAndSettle();
    expect(forwarded, isEmpty);
    expect(api.dropped, [6]);
  });

  testWidgets('maybe-private words can\'t go where Kevin can help', (
    tester,
  ) async {
    SecureChat? picked;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              picked = await Navigator.of(context).push(
                MaterialPageRoute<SecureChat>(
                  builder: (_) => ShareScreen(
                    share: const Launch(share: true, body: 'A secret'),
                    texts: const [],
                    secure: [chatOf(kevinOn: true)],
                    archive: const {},
                    kevinOff: true,
                  ),
                ),
              );
            },
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    final why = find.textContaining('Kevin can read this chat.');
    expect(why, findsOneWidget);
    await tester.tap(why);
    await tester.pumpAndSettle();
    expect(picked, isNull);
    expect(find.byType(ShareScreen), findsOneWidget);
  });

  test('the same words twice: only the deleted text\'s reaction goes', () {
    final texts = [
      text(1, 'ok'),
      text(2, 'ok'),
      text(3, 'Liked “ok”', mine: true),
    ];
    final onNewest = reactionsOnTexts(texts, const {}, {'s2'});
    expect([for (final reaction in onNewest) reaction.id], [3]);
    expect(reactionsOnTexts(texts, const {}, {'s1'}), isEmpty);
  });
}
