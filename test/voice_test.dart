// Recording a voice message and sending it.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart' show ChatKind;
import 'package:kevintexts/texts.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show app, now;
import 'tooltip_finder.dart';

const recordLabel = 'Record a voice message';
const removeLabel = 'Take this voice message out';

Future<void> openChat(WidgetTester tester, FakeTexts api) async {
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

Future<void> tapButton(WidgetTester tester, String label) async {
  await tester.tap(findTooltip(label));
  await tester.pump();
  await tester.pump();
}

FakeTexts phoneThatRecords() => FakeTexts()
  ..nextRecording = Picked.voice(5, const Duration(seconds: 3));

void leaveApp(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void comeBack(WidgetTester tester) {
  for (final state in [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

void main() {
  testWidgets('record, listen, and send with words', (tester) async {
    final api = phoneThatRecords();
    await openChat(tester, api);
    await tapButton(tester, recordLabel);
    expect(api.isRecording, isTrue);
    expect(find.byType(TextField), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Recording 0:03'), findsOneWidget);

    await tapButton(tester, 'Stop recording');
    expect(api.isRecording, isFalse);
    expect(api.sent, isEmpty);
    expect(find.text('0:03'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.play_circle));
    await tester.pump();
    expect(api.loadedSound, 5);

    await tester.enterText(find.byType(TextField), 'Listen');
    await tester.pump();
    await tapButton(tester, 'Send');
    await tester.pumpAndSettle();
    expect(api.sent, [('+15550107', 'Listen')]);
    expect(api.sentPictures, [
      [5],
    ]);
    expect(api.loadedSound, isNull);
    expect(findTooltip(removeLabel), findsNothing);
  });

  testWidgets('a discarded recording leaves nothing', (tester) async {
    final api = phoneThatRecords();
    await openChat(tester, api);
    await tapButton(tester, recordLabel);
    await tapButton(tester, 'Discard the recording');
    expect(api.isRecording, isFalse);
    expect(findTooltip(removeLabel), findsNothing);
    expect(findTooltip(recordLabel), findsOneWidget);
  });

  testWidgets('a voice message can be taken out, and goes on its own', (
    tester,
  ) async {
    final api = phoneThatRecords()..nextPick = Picked(6, onePixel);
    await openChat(tester, api);
    await tapButton(tester, recordLabel);
    await tapButton(tester, 'Stop recording');
    await tapButton(tester, 'Add a picture or video');
    expect(find.bySemanticsLabel('A picture to send'), findsNothing);

    await tapButton(tester, removeLabel);
    expect(api.dropped, [5]);
    expect(findTooltip(recordLabel), findsOneWidget);
  });

  testWidgets('the recording stops by itself when the text is full', (
    tester,
  ) async {
    final api = phoneThatRecords()
      ..longestRecording = const Duration(seconds: 3);
    await openChat(tester, api);
    await tapButton(tester, recordLabel);
    for (var second = 0; second < 3; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pump();
    expect(api.isRecording, isFalse);
    expect(findTooltip(removeLabel), findsOneWidget);
  });

  testWidgets('leaving the app stops the recording and keeps it', (
    tester,
  ) async {
    final api = phoneThatRecords();
    await openChat(tester, api);
    await tapButton(tester, recordLabel);
    leaveApp(tester);
    await tester.pump();
    expect(api.isRecording, isFalse);
    comeBack(tester);
    await tester.pumpAndSettle();
    expect(findTooltip(removeLabel), findsOneWidget);
  });

  testWidgets('closing the chat stops the recording', (tester) async {
    final api = phoneThatRecords();
    await openChat(tester, api);
    await tapButton(tester, recordLabel);
    await tester.pumpWidget(const SizedBox());
    expect(api.isRecording, isFalse);
  });

  testWidgets('a chat closed during the microphone question never records', (
    tester,
  ) async {
    final api = phoneThatRecords()..recordingWaits = Completer<void>();
    await openChat(tester, api);
    await tapButton(tester, recordLabel);
    await tester.pumpWidget(const SizedBox());
    api.recordingWaits!.complete();
    await tester.pump();
    expect(api.isRecording, isFalse);
  });

  testWidgets('no microphone: the app says what to do', (tester) async {
    final api = phoneThatRecords()..isMicrophoneAllowed = false;
    await openChat(tester, api);
    await tapButton(tester, recordLabel);
    expect(find.textContaining('use the microphone'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('a phone that is busy or records nothing says so', (
    tester,
  ) async {
    final api = FakeTexts()..longestRecording = null;
    await openChat(tester, api);
    await tapButton(tester, recordLabel);
    expect(find.textContaining('can\'t record now'), findsOneWidget);

    api.longestRecording = const Duration(minutes: 9);
    await tapButton(tester, recordLabel);
    await tapButton(tester, 'Stop recording');
    await tester.pumpAndSettle(const Duration(seconds: 5));
    expect(findTooltip(removeLabel), findsNothing);
    expect(findTooltip(recordLabel), findsOneWidget);
  });

  testWidgets('a refused send keeps the voice message', (tester) async {
    final api = phoneThatRecords()..sendWorks = false;
    await openChat(tester, api);
    await tapButton(tester, recordLabel);
    await tapButton(tester, 'Stop recording');
    await tapButton(tester, 'Send');
    await tester.pumpAndSettle();
    expect(findTooltip(removeLabel), findsOneWidget);
    expect(api.dropped, isEmpty);
  });

  testWidgets('a voice message that failed says to record it again', (
    tester,
  ) async {
    final failed = text(
      1,
      '',
      mine: true,
      mms: true,
      state: TextState.failed,
      parts: const [TextPart(50, 'audio/amr', 'voice_1.amr')],
    );
    final api = FakeTexts()
      ..texts = {
        7: [failed],
      };
    await openChat(tester, api);
    expect(find.text('Not sent. Record it again and send it.'), findsOneWidget);
  });

  test('a scheduled voice message says what it is', () {
    final scheduled = ScheduledText.fromMap({'id': 1, 'voiceMessages': 1});
    expect(scheduled.preview, 'A voice message');
    expect(scheduled.hasAttachments, isTrue);
  });
}
