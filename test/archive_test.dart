import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/look.dart';
import 'package:kevintexts/secure.dart';

import 'fake_texts.dart';
import 'tooltip_finder.dart';

Widget app(Widget home) =>
    MaterialApp(theme: kevinTheme(Brightness.light), home: home);

void main() {
  test('a chat stays archived until a NEW message comes in', () {
    final t = thread(1, 'Ann', 'hi', unread: 2);
    expect(isArchived({}, t), false);
    expect(isArchived({'t:1': 2}, t), true);
    // A new unread message brings it back.
    expect(isArchived({'t:1': 1}, t), false);
    // Read now (fewer unread): still archived.
    expect(isArchived({'t:1': 2}, thread(1, 'Ann', 'hi')), true);
    // A time from the older version counts as "no unread then".
    expect(isArchived({'t:1': 1795371979000}, thread(1, 'Ann', 'hi')), true);
    expect(isArchived({'t:1': 1795371979000}, t), false);
    final s = SecureChat(
      id: '!room',
      members: const [],
      names: const ['Robin'],
      name: null,
      date: DateTime(2026, 11, 20),
      snippet: '',
      unread: 0,
      private: false,
    );
    expect(archiveKey(s), 's:!room');
    expect(isArchived({'s:!room': 0}, s), true);
  });

  test('a chat whose time moved with no new message stays archived', () {
    // The phone moved the chat's time (a stuck text marked failed).
    final moved = thread(1, 'Ann', 'hi', date: DateTime(2026, 11, 22));
    expect(isArchived({'t:1': 0}, moved), true);
  });

  testWidgets('the Undo bar goes away by itself, and when a chat opens', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [
        thread(1, 'Ann', 'hi', date: DateTime(2026, 11, 20)),
        thread(2, 'Bo', 'yo', date: DateTime(2026, 11, 19)),
        thread(3, 'Cy', 'ho', date: DateTime(2026, 11, 18)),
      ];
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.drag(find.text('Ann'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('Chat archived'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Chat archived'), findsNothing);

    await tester.drag(find.text('Bo'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('Chat archived'), findsOneWidget);
    await tester.tap(find.text('Cy'));
    await tester.pumpAndSettle();
    expect(find.text('Chat archived'), findsNothing);
    expect(findTooltip('Record a voice message'), findsOneWidget);
  });

  testWidgets('swipe a chat to archive it, find it in Archived, and bring '
      'it back from the hold menu', (tester) async {
    final api = FakeTexts()
      ..threadList = [
        thread(1, 'Ann', 'hi', date: DateTime(2026, 11, 20)),
        thread(2, 'Bo', 'yo', date: DateTime(2026, 11, 19), pinned: true),
      ];
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pumpAndSettle();

    await tester.drag(find.text('Ann'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('Ann'), findsNothing);
    expect(api.archive.keys, ['t:1']);
    expect(find.text('Archived (1)'), findsOneWidget);
    // Undo puts it back.
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Ann'), findsOneWidget);
    expect(api.archive, isEmpty);

    // The hold menu archives a pinned chat, and unpins it.
    await tester.longPress(find.text('Bo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    expect(api.archive.keys, ['t:2']);
    expect(api.threadList.firstWhere((t) => t.id == 2).pinned, false);

    // Undo brings the pin back too.
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(api.threadList.firstWhere((t) => t.id == 2).pinned, true);
    expect(api.archive, isEmpty);
    await tester.longPress(find.text('Bo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Archived (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Archived'), findsOneWidget);
    expect(find.text('Bo'), findsOneWidget);
    expect(find.text('Ann'), findsNothing);
    await tester.longPress(find.text('Bo'));
    await tester.pumpAndSettle();
    // No Pin in the Archived view.
    expect(find.text('Pin to the top'), findsNothing);
    await tester.tap(find.text('Unarchive'));
    await tester.pumpAndSettle();
    expect(api.archive, isEmpty);
    expect(find.text('No archived chats.'), findsOneWidget);
    await tester.tap(findTooltip('Back to the chats'));
    await tester.pumpAndSettle();
    expect(find.text('Bo'), findsOneWidget);
  });

  testWidgets('an archived chat stays hidden after the app opens again, even '
      'before all chats are read', (tester) async {
    final api = FakeTexts()
      ..threadList = [thread(1, 'Ann', 'hi', date: DateTime(2026, 11, 20))]
      ..archive['t:1'] = 0
      ..fullListWaits = Completer<void>();
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pump();
    await tester.pump();
    // Only the quick list is here yet: Ann is still hidden.
    expect(find.text('Ann'), findsNothing);
    api.fullListWaits!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Ann'), findsNothing);
    expect(find.text('Archived (1)'), findsOneWidget);
  });

  testWidgets('a new message takes a chat out of the archive for good', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [thread(1, 'Ann', 'hi', unread: 1)]
      ..archive['t:1'] = 0;
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Ann'), findsOneWidget);
    expect(api.archive, isEmpty);
    // Read from the notification: it stays in the list.
    api.threadList = [thread(1, 'Ann', 'hi')];
    api.change();
    await tester.pumpAndSettle();
    expect(find.text('Ann'), findsOneWidget);
  });

  testWidgets('a search with no match says so in Archived too', (tester) async {
    final api = FakeTexts()
      ..threadList = [thread(1, 'Ann', 'hi'), thread(2, 'Bob', 'old news')]
      ..archive['t:2'] = 0;
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archived (1)'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'zebra');
    await tester.pumpAndSettle();
    expect(find.text('No chat has those words.'), findsOneWidget);
    expect(find.text('No archived chats.'), findsNothing);
  });

  testWidgets('a main list with only spam says where the chats are', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [thread(1, '+15550101', 'You won')]
      ..archive['t:1'] = 0
      ..settings['spam.1'] = 'blocked';
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('No chat has those words.'), findsNothing);
    expect(
      find.text(
        'No chats here. The others are in Spam & blocked, in Settings.',
      ),
      findsOneWidget,
    );
  });
}
