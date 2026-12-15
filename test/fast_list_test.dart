import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/look.dart';
import 'package:kevintexts/texts.dart';

import 'fake_texts.dart';

Widget app(Widget home) =>
    MaterialApp(theme: kevinTheme(Brightness.light), home: home);

void main() {
  test('newer rows take the place of old ones; older chats stay', () {
    final old = [
      thread(1, 'Ann', 'old words', date: DateTime(2026, 11, 1)),
      thread(2, 'Bo', 'hi', date: DateTime(2026, 10, 1)),
    ];
    final merged = mergeNewest([
      thread(1, 'Ann', 'new words', date: DateTime(2026, 11, 22)),
      thread(3, 'Cy', 'new chat', date: DateTime(2026, 11, 21)),
    ], old);
    expect([for (final t in merged) t.id], [1, 3, 2]);
    expect(merged.first.snippet, 'new words');
    expect(mergeNewest([thread(4, 'D', 'x')], null).single.id, 4);
  });

  test('chats from the same second: the newer chat first', () {
    final second = DateTime(2026, 11, 28, 12, 0, 1);
    final merged = mergeNewest([
      thread(9, 'A', 'hi from 1', date: second),
      thread(10, 'B', 'hi from 2', date: second),
      thread(11, 'C', 'hi from 3', date: second),
    ], const []);
    expect([for (final t in merged) t.id], [11, 10, 9]);
    final rows = chatRows(
      [
        thread(9, 'A', 'x', date: second),
        thread(11, 'C', 'x', date: second),
        thread(10, 'B', 'x', date: second),
      ],
      const [],
      '',
    );
    expect([for (final r in rows) (r as ChatThread).id], [11, 10, 9]);
  });

  test('a deleted or unpinned chat does not stay on the screen', () {
    final had = [
      thread(1, 'Ann', 'a', date: DateTime(2026, 11, 20)),
      thread(2, 'Bo', 'b', date: DateTime(2026, 11, 19)),
      thread(3, 'Cy', 'c', date: DateTime(2026, 1, 1), pinned: true),
      thread(4, 'Di', 'd', date: DateTime(2026, 1, 2)),
    ];
    // Bo was deleted, and Cy was unpinned (now too old for the quick list).
    final merged = mergeNewest([
      thread(1, 'Ann', 'a', date: DateTime(2026, 11, 20)),
      thread(5, 'Ed', 'e', date: DateTime(2026, 6, 1)),
    ], had);
    expect([for (final t in merged) t.id], [1, 5, 4]);
  });

  testWidgets('the newest chats and the pins show before the full list '
      'comes', (tester) async {
    final day = DateTime(2026, 11, 22);
    final api = FakeTexts()
      ..threadList = [
        for (var i = 1; i <= 40; i++)
          thread(
            i,
            'Person $i',
            'Text $i',
            date: day.subtract(Duration(hours: i)),
            pinned: i == 40,
          ),
      ]
      ..fullListWaits = Completer<void>();
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pump();
    await tester.pump();
    // The quick list: asked with a limit, shown at once, with the old pin.
    expect(api.listAsked.first, isNotNull);
    expect(find.text('Person 1'), findsOneWidget);
    expect(find.text('Person 40'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Loading older chats'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Loading older chats'), findsOneWidget);
    expect(find.text('Person 35'), findsNothing);
    // A search for an older chat says the list is still loading, not
    // "no chat has those words".
    await tester.enterText(find.byType(TextField).first, 'Person 35');
    await tester.pump();
    expect(find.text('Loading older chats'), findsOneWidget);
    expect(find.text('No chat has those words.'), findsNothing);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pump();

    // The full list comes: the rest show, and the note goes away.
    api.fullListWaits!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Loading older chats'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Person 35'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Person 35'), findsOneWidget);
  });

  /// 40 chats, newest first by id, and a full list that waits until the
  /// test lets it go (a phone with many texts).
  FakeTexts phoneWithManyChats() {
    final day = DateTime(2026, 11, 28, 12);
    return FakeTexts()
      ..threadList = [
        for (var i = 1; i <= 40; i++)
          thread(
            i,
            'Person $i',
            'Text $i',
            date: day.subtract(Duration(hours: i)),
          ),
      ]
      ..fullListWaits = Completer<void>();
  }

  testWidgets('a shortcut to a new chat opens it without the full list', (
    tester,
  ) async {
    final api = phoneWithManyChats()..launch = const Launch(threadId: 2);
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pumpAndSettle();
    expect(api.openThread, 2);
    api.fullListWaits!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('a slow shortcut does not take the place of a chat the person '
      'opened', (tester) async {
    // Person 35 is older than the quick list, so the shortcut waits.
    final api = phoneWithManyChats()..launch = const Launch(threadId: 35);
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pumpAndSettle();
    expect(api.openThread, isNull);
    await tester.tap(find.text('Person 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    final typingBox = tester.state(find.byType(EditableText));
    api.fullListWaits!.complete();
    await tester.pumpAndSettle();
    expect(api.openThread, 1);
    expect(tester.state(find.byType(EditableText)), same(typingBox));
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.focusNode.hasFocus, isTrue);
  });

  testWidgets('a shortcut to an old chat still opens it, after a wait', (
    tester,
  ) async {
    final api = phoneWithManyChats()..launch = const Launch(threadId: 35);
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pumpAndSettle();
    api.fullListWaits!.complete();
    await tester.pumpAndSettle();
    expect(api.openThread, 35);
  });
}
