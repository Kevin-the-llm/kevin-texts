import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/scheduled.dart';
import 'package:kevintexts/texts.dart';
import 'package:kevintexts/when.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show app, boxText, now;
import 'tooltip_finder.dart';

Future<void> openChat(
  WidgetTester tester,
  FakeTexts api, {
  bool kevinOff = false,
  List<Picked> pictures = const [],
}) async {
  await tester.pumpWidget(
    app(
      ChatScreen(
        api: api,
        kind: ChatKind.plain,
        threadId: 7,
        title: 'Sam',
        addresses: const ['+15550107'],
        kevinOff: kevinOff,
        pictures: pictures,
        now: now,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> holdSend(WidgetTester tester, String words) async {
  await tester.enterText(find.byType(TextField), words);
  await tester.pump();
  await tester.longPress(findTooltip('Send'));
  await tester.pumpAndSettle();
}

FakeTexts withOneScheduled({bool mayHaveFailed = false, int pictures = 0}) =>
    FakeTexts()
      ..scheduled[7] = [
        ScheduledText(
          id: 1,
          title: 'Sam',
          body: 'Happy birthday!',
          sendAt: DateTime(2026, 11, 22, 8),
          mayHaveFailed: mayHaveFailed,
          pictures: pictures,
        ),
      ];

void main() {
  test('only times at least an hour away are offered', () {
    List<String> labels(DateTime at) => [
      for (final time in quickSendTimes(at)) time.label,
    ];
    expect(labels(DateTime(2026, 11, 21, 9)), [
      'Later today',
      'Tonight',
      'Tomorrow',
    ]);
    expect(labels(DateTime(2026, 11, 21, 17, 30)), ['Tonight', 'Tomorrow']);
    expect(labels(DateTime(2026, 11, 21, 23)), ['Tomorrow']);
    // The last day of a month.
    final tomorrow = quickSendTimes(DateTime(2026, 11, 30, 23)).single.at;
    expect(tomorrow, DateTime(2026, 12, 1, 8));
  });

  test('a later time has its day in words', () {
    final at = DateTime(2026, 12, 30, 12);
    expect(sendWhen(DateTime(2026, 12, 30, 18), at), 'Today, 6:00 PM');
    expect(sendWhen(DateTime(2026, 12, 31, 8), at), 'Tomorrow, 8:00 AM');
    expect(sendWhen(DateTime(2027, 1, 3, 8), at), 'Sun, Jan 3, 2027, 8:00 AM');
  });

  testWidgets('hold Send and pick a time: the text waits in the chat', (
    tester,
  ) async {
    final api = FakeTexts();
    await openChat(tester, api);
    await holdSend(tester, 'Happy birthday!');
    await tester.tap(find.text('Tomorrow'));
    await tester.pumpAndSettle();
    expect(api.sent, isEmpty);
    expect(api.scheduled[7]!.single.sendAt, DateTime(2026, 11, 22, 8));
    expect(boxText(tester), '');
    expect(find.text('Happy birthday!'), findsOneWidget);
    expect(find.text('Scheduled for Tomorrow, 8:00 AM'), findsOneWidget);
  });

  testWidgets('pick a date and time of your own', (tester) async {
    final api = FakeTexts();
    await openChat(tester, api);
    await holdSend(tester, 'Hi');
    await tester.tap(find.text('Pick a date and time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('25'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    // The clock starts at the next full hour.
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(api.scheduled[7]!.single.sendAt, DateTime(2026, 11, 25, 18));
  });

  testWidgets('a picture goes along, and the chat does not drop it', (
    tester,
  ) async {
    final api = FakeTexts();
    await openChat(tester, api, pictures: [Picked(4, onePixel)]);
    await holdSend(tester, 'Look');
    await tester.tap(find.text('Tomorrow'));
    await tester.pumpAndSettle();
    expect(api.scheduledPictures, [
      [4],
    ]);
    expect(find.text('A picture: Look'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(api.dropped, isEmpty);
  });

  testWidgets('a text that was not scheduled stays in the box', (tester) async {
    final api = FakeTexts()..scheduleWorks = false;
    await openChat(tester, api);
    await holdSend(tester, 'Hi');
    await tester.tap(find.text('Tomorrow'));
    await tester.pumpAndSettle();
    expect(boxText(tester), 'Hi');
    expect(find.textContaining('was not scheduled'), findsOneWidget);
  });

  testWidgets('words from a private chat can not be scheduled', (tester) async {
    final api = FakeTexts();
    await openChat(tester, api, kevinOff: true);
    await holdSend(tester, 'It is a surprise');
    expect(find.text('Send later'), findsNothing);
    expect(find.textContaining('private chat'), findsOneWidget);
  });

  testWidgets(
    'the phone may be late: the sheet says so and offers the switch',
    (tester) async {
      final api = FakeTexts()..onTime = false;
      await openChat(tester, api);
      await holdSend(tester, 'Hi');
      await tester.tap(find.text('Texts may go out up to an hour late'));
      await tester.pumpAndSettle();
      expect(api.onTimeAsked, 1);
      expect(boxText(tester), 'Hi');
    },
  );

  testWidgets('a waiting text can be sent now, moved or deleted', (
    tester,
  ) async {
    final api = withOneScheduled();
    await openChat(tester, api);
    Future<void> choose(String choice) async {
      await tester.tap(find.text('Happy birthday!'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(choice));
      await tester.pumpAndSettle();
    }

    await choose('Change the time');
    await tester.tap(find.text('Tonight'));
    await tester.pumpAndSettle();
    expect(find.text('Scheduled for Today, 9:00 PM'), findsOneWidget);
    await choose('Send now');
    expect(api.sent, [('Sam', 'Happy birthday!')]);
    expect(find.text('Happy birthday!'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    final other = withOneScheduled();
    await openChat(tester, other);
    await choose('Delete');
    expect(other.scheduled[7], isEmpty);
    expect(other.sent, isEmpty);
  });

  testWidgets('"Edit the text" puts the words back in the box', (tester) async {
    final api = withOneScheduled();
    await openChat(tester, api);
    await tester.tap(find.text('Happy birthday!'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit the text'));
    await tester.pumpAndSettle();
    expect(api.scheduled[7], isEmpty);
    expect(boxText(tester), 'Happy birthday!');
  });

  testWidgets('a text with a picture has no "Edit the text"', (tester) async {
    await openChat(tester, withOneScheduled(pictures: 1));
    await tester.tap(find.text('A picture: Happy birthday!'));
    await tester.pumpAndSettle();
    expect(find.text('Delete'), findsOneWidget);
    expect(find.text('Edit the text'), findsNothing);
  });

  testWidgets('a text that failed says so, and can be sent again', (
    tester,
  ) async {
    final api = withOneScheduled(mayHaveFailed: true);
    await openChat(tester, api);
    await tester.tap(find.textContaining('may not have gone out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send now'));
    await tester.pumpAndSettle();
    expect(api.sent, hasLength(1));
  });

  testWidgets('the list of all scheduled texts names the chats', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(ScheduledScreen(api: withOneScheduled(), now: now)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sam: Happy birthday!'), findsOneWidget);
    await tester.pumpWidget(
      app(ScheduledScreen(key: UniqueKey(), api: FakeTexts(), now: now)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('No text waits'), findsOneWidget);
  });
}
