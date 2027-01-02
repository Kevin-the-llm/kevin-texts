// The search in the chat list opens a chat at the text with the words.
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/chat_search.dart';
import 'package:kevintexts/look.dart';
import 'package:kevintexts/texts.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'secure_test.dart' show FakeSecure, chatOf, message;
import 'tooltip_finder.dart';

DateTime now() => DateTime(2026, 11, 21, 17, 30);

Widget app(Widget home) =>
    MaterialApp(theme: kevinTheme(Brightness.light), home: home);

/// A chat of [count] texts, with other words at some of their places.
FakeTexts phoneWith(int count, Map<int, String> special, {String? title}) {
  final texts = [
    for (var i = 0; i < count; i++)
      text(
        i + 1,
        special[i] ?? 'Plain line $i',
        date: DateTime(2026, 11, 1).add(Duration(minutes: i)),
      ),
  ];
  return FakeTexts()
    ..threadList = [thread(7, title ?? 'Sam Ortiz', texts.last.body)]
    ..texts = {7: texts};
}

Future<void> searchAndOpen(
  WidgetTester tester,
  FakeTexts api,
  String words, {
  String title = 'Sam Ortiz',
}) async {
  await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), words);
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
  await tester.tap(find.text(title));
  await tester.pumpAndSettle();
}

/// [words] are on the screen, between the search bar and the text box.
void expectInView(WidgetTester tester, String words) {
  final middle = tester.getCenter(find.text(words)).dy;
  expect(middle, greaterThan(tester.getBottomLeft(find.byType(AppBar)).dy));
  expect(middle, lessThan(tester.getTopLeft(find.byType(TextField)).dy));
}

void main() {
  group('a link from Kevin', () {
    // Text 5 of 400, far above the newest ones.
    final textTime = DateTime(2026, 11, 1, 0, 4).millisecondsSinceEpoch;

    Future<void> openLink(WidgetTester tester, int time) async {
      final api = phoneWith(400, {4: 'Camping Saturday at 4'})
        ..launch = Launch(threadId: 7, textKey: 's5', textTime: time);
      await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
      await tester.pumpAndSettle();
      expect(api.openThread, 7);
    }

    testWidgets('opens the chat at the one text', (tester) async {
      await openLink(tester, textTime);
      expect(find.text('Camping Saturday at 4').hitTestable(), findsOneWidget);
    });

    testWidgets('opens the newest text when its text is gone', (tester) async {
      // Another text has the key now.
      await openLink(tester, textTime + 1);
      expect(find.text('Plain line 399').hitTestable(), findsOneWidget);
    });

    test('has the text and its time', () {
      final launch = Launch.fromMap({
        'thread': 7,
        'to': const <String>[],
        'text': 's5',
        'textTime': textTime,
      });
      expect(launch?.textKey, 's5');
      expect(launch?.textTime, textTime);
    });
  });

  testWidgets('a chat opens at an old match, also past the first 200 texts', (
    tester,
  ) async {
    final api = phoneWith(1000, {100: 'The kitchen TAP drips'});
    await searchAndOpen(tester, api, 'tap');
    expectInView(tester, 'The kitchen TAP drips');
    expect(find.text('1 of 1 with “tap”'), findsOneWidget);
    // The texts around it are there too.
    expectInView(tester, 'Plain line 99');
    expectInView(tester, 'Plain line 101');
    expect(find.text('Plain line 999'), findsNothing);
  });

  testWidgets('the arrows step through the matches, and close goes back to '
      'the newest text', (tester) async {
    final api = phoneWith(600, {
      10: 'Tickets, the first time',
      300: 'Tickets, again',
      590: 'Tickets, the last time',
    });
    await searchAndOpen(tester, api, 'tickets');
    expectInView(tester, 'Tickets, the last time');
    expect(find.text('1 of 3 with “tickets”'), findsOneWidget);

    await tester.tap(findTooltip('Older match'));
    await tester.pumpAndSettle();
    expectInView(tester, 'Tickets, again');
    await tester.tap(findTooltip('Older match'));
    await tester.pumpAndSettle();
    expectInView(tester, 'Tickets, the first time');
    expect(find.text('3 of 3 with “tickets”'), findsOneWidget);

    await tester.tap(findTooltip('Newer match'));
    await tester.pumpAndSettle();
    expectInView(tester, 'Tickets, again');

    await tester.tap(findTooltip('Close search'));
    await tester.pumpAndSettle();
    expectInView(tester, 'Plain line 599');
    expect(findTooltip('Older match'), findsNothing);
  });

  testWidgets('a match near the newest text leaves no empty room under it', (
    tester,
  ) async {
    final api = phoneWith(50, {48: 'The tap drips'});
    await searchAndOpen(tester, api, 'tap');
    expectInView(tester, 'The tap drips');
    final newest = tester.getBottomLeft(find.text('Plain line 49')).dy;
    final box = tester.getTopLeft(find.byType(TextField)).dy;
    expect(box - newest, lessThan(60));
  });

  testWidgets('a chat found by its name opens at its newest text', (
    tester,
  ) async {
    final api = phoneWith(300, {5: 'Did Sam call?'});
    await searchAndOpen(tester, api, 'sam');
    expectInView(tester, 'Plain line 299');
    expect(find.text('1 text with “sam”'), findsOneWidget);
    await tester.tap(findTooltip('Older match'));
    await tester.pumpAndSettle();
    expectInView(tester, 'Did Sam call?');
  });

  testWidgets('a reaction that quotes the words is not a match', (
    tester,
  ) async {
    final api = phoneWith(300, {
      20: 'The tap drips',
      280: 'Liked “The tap drips”',
    });
    await searchAndOpen(tester, api, 'tap');
    expect(find.text('1 of 1 with “tap”'), findsOneWidget);
    expectInView(tester, 'The tap drips');
  });

  testWidgets('a new text does not move the screen away from the match', (
    tester,
  ) async {
    final api = phoneWith(400, {100: 'The tap drips'});
    await searchAndOpen(tester, api, 'tap');
    final before = tester.getCenter(find.text('The tap drips'));
    api.texts[7]!.add(text(9000, 'Just now', date: now()));
    api.change();
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('The tap drips')), before);
  });

  testWidgets('sending a text goes back to the newest texts', (tester) async {
    final api = phoneWith(400, {100: 'The tap drips'});
    await searchAndOpen(tester, api, 'tap');
    await tester.enterText(find.byType(TextField), 'I will fix it');
    await tester.pump();
    await tester.tap(findTooltip('Send'));
    await tester.pumpAndSettle();
    expect(api.sent.single.$2, 'I will fix it');
    expectInView(tester, 'Plain line 399');
  });

  testWidgets('with no search a chat opens at its newest text, with no bar', (
    tester,
  ) async {
    final api = phoneWith(300, {5: 'The tap drips'});
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam Ortiz'));
    await tester.pumpAndSettle();
    expectInView(tester, 'Plain line 299');
    expect(findTooltip('Close search'), findsNothing);
  });

  testWidgets('a secure chat opens at the match too', (tester) async {
    final chat = chatOf();
    final api = FakeSecure()
      ..list = [chat]
      ..all = {
        chat.id: [
          for (var i = 0; i < 200; i++)
            message('$i', i == 20 ? 'Lunch at noon' : 'Plain line $i'),
        ],
      };
    await tester.pumpWidget(
      app(ChatListScreen(api: FakeTexts(), secure: api, now: now)),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'noon');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('s:${chat.id} false')));
    await tester.pumpAndSettle();
    expect(find.text('1 of 1 with “noon”'), findsOneWidget);
    expect(find.text('Lunch at noon').hitTestable(), findsOneWidget);
    expect(find.text('Plain line 199'), findsNothing);
  });

  test('the arrows stop at the oldest and the newest match', () {
    const found = FoundTexts('tap', ['s3', 's2'], position: 0);
    expect(found.newer, isNull);
    expect(found.older!.currentKey, 's2');
    expect(found.older!.older, isNull);
    expect(const FoundTexts('tap', ['s3']).older!.currentKey, 's3');
  });
}
