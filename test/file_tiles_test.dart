import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/contact_card.dart';
import 'package:kevintexts/file_tiles.dart';
import 'package:kevintexts/kevin.dart' show ChatKind;
import 'package:kevintexts/texts.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show app, now;

const voicePart = TextPart(50, 'audio/amr', 'voice.amr');
const cardPart = TextPart(51, 'text/x-vcard', 'sam.vcf');
const pdfPart = TextPart(52, 'application/pdf', 'Bill.pdf');

/// Opens a chat that has one text with [part].
Future<void> openChatWith(
  WidgetTester tester,
  FakeTexts api,
  TextPart part,
) async {
  api.texts = {
    7: [
      text(1, '', mms: true, parts: [part]),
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
}

List<String> namesOn(String card) => contactCardNames(utf8.encode(card));

void main() {
  testWidgets('an audio message plays, pauses and ends in the chat', (
    tester,
  ) async {
    final api = FakeTexts();
    await openChatWith(tester, api, voicePart);
    expect(find.text('0:08'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.play_circle));
    await tester.pump();
    api.sound = const SoundState(playing: true, position: Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(find.text('0:02'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.descendant(
        of: find.byType(FileTile),
        matching: find.byType(LinearProgressIndicator),
      ),
    );
    expect(bar.value, 0.25);

    await tester.tap(find.byIcon(Icons.pause_circle));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.play_circle), findsOneWidget);
    expect(find.text('0:02'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.play_circle));
    await tester.pump();
    api.loadedSound = null;
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.play_circle), findsOneWidget);
    expect(find.text('0:08'), findsOneWidget);
  });

  testWidgets('closing the chat stops the audio message', (tester) async {
    final api = FakeTexts();
    await openChatWith(tester, api, voicePart);
    await tester.tap(find.byIcon(Icons.play_circle));
    await tester.pump();
    expect(api.loadedSound, voicePart.id);
    await tester.pumpWidget(const SizedBox());
    expect(api.loadedSound, isNull);
  });

  testWidgets('an audio message that can\'t play says so', (tester) async {
    final api = FakeTexts()..soundsWork = false;
    await openChatWith(tester, api, voicePart);
    await tester.tap(find.byIcon(Icons.play_circle));
    await tester.pumpAndSettle();
    expect(find.text('This audio message can\'t be played.'), findsOneWidget);
  });

  testWidgets('a contact card shows who it is and opens', (tester) async {
    final api = FakeTexts();
    api.files[cardPart.id] = utf8.encode(
      'BEGIN:VCARD\r\nFN:Sam Ortiz\r\nEND:VCARD\r\n',
    );
    await openChatWith(tester, api, cardPart);
    await tester.tap(find.text('Sam Ortiz'));
    await tester.pumpAndSettle();
    expect(api.filesOpened, [cardPart.id]);
  });

  testWidgets('a file shows its name, and says why it did not open', (
    tester,
  ) async {
    final api = FakeTexts();
    await openChatWith(tester, api, pdfPart);
    final reasons = {
      FileOpened.noApp: 'No app on this phone can open this file.',
      FileOpened.isApp:
          'This file is an app. Kevin Texts does not open apps from a text.',
      FileOpened.failed: 'This file can\'t be opened.',
    };
    for (final MapEntry(key: answer, value: words) in reasons.entries) {
      api.fileOpens = answer;
      await tester.tap(find.text('Bill.pdf'));
      await tester.pumpAndSettle();
      expect(find.text(words), findsOneWidget);
      ScaffoldMessenger.of(tester.element(find.text('Bill.pdf')))
          .removeCurrentSnackBar();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('press and hold on a file still opens the message menu', (
    tester,
  ) async {
    final api = FakeTexts();
    await openChatWith(tester, api, pdfPart);
    await tester.longPress(find.text('Bill.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('Details'), findsOneWidget);
    expect(api.filesOpened, isEmpty);
  });

  test('a contact card\'s names are read as the person wrote them', () {
    expect(namesOn('BEGIN:VCARD\nitem1.FN:Ann\\, Dr.\nEND:VCARD'), [
      'Ann, Dr.',
    ]);
    expect(namesOn('BEGIN:VCARD\nN:Ortiz;Sam;;;\nEND:VCARD'), ['Sam Ortiz']);
    expect(namesOn('BEGIN:VCARD\nFN:Samantha\n  Ortiz\nEND:VCARD'), [
      'Samantha Ortiz',
    ]);
    const oldAndroid =
        'BEGIN:VCARD\n'
        'FN;CHARSET=UTF-8;ENCODING=QUOTED-PRINTABLE:Ren=C3=A9 =\n'
        'Lef=C3=A8vre\n'
        'END:VCARD';
    expect(namesOn(oldAndroid), ['René Lefèvre']);
    expect(
      namesOn('BEGIN:VCARD\nFN:A\nEND:VCARD\nBEGIN:VCARD\nFN:B\nEND:VCARD'),
      ['A', 'B'],
    );
    expect(namesOn('not a card'), isEmpty);
  });
}
