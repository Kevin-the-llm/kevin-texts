import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/chat_selection.dart';
import 'package:kevintexts/look.dart';
import 'package:kevintexts/secure.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'secure_test.dart' show FakeSecure, chatOf;
import 'tooltip_finder.dart';

/// Three text chats, newest first: Ann, Bo and Cy.
FakeTexts threeChats({int annUnread = 0, bool pinned = false}) =>
    FakeTexts()
      ..threadList = [
        thread(
          1,
          'Ann',
          'hi',
          date: DateTime(2026, 11, 20),
          unread: annUnread,
          pinned: pinned,
        ),
        thread(
          2,
          'Bo',
          'yo',
          date: DateTime(2026, 11, 19),
          pinned: pinned,
          pinRank: 1,
        ),
        thread(3, 'Cy', 'ho', date: DateTime(2026, 11, 18)),
      ];

Future<void> showList(
  WidgetTester tester,
  FakeTexts api, {
  SecureApi? secure,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: kevinTheme(Brightness.light),
      home: ChatListScreen(api: api, secure: secure),
    ),
  );
  await tester.pumpAndSettle();
}

/// Press and hold the chat [name], then tap [choice] in its menu.
Future<void> pickInMenu(WidgetTester tester, String name, String choice) async {
  await tester.longPress(find.text(name));
  await tester.pumpAndSettle();
  await tester.tap(find.text(choice));
  await tester.pumpAndSettle();
}

/// Select the chats [names], the first one from its menu.
Future<void> selectChats(WidgetTester tester, List<String> names) async {
  await pickInMenu(tester, names.first, 'Select chats');
  for (final name in names.skip(1)) {
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
  }
}

Future<void> tapAction(WidgetTester tester, String tooltip) async {
  await tester.tap(findTooltip(tooltip));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the hold menu marks a read chat as unread, and an unread one '
      'as read', (tester) async {
    final api = threeChats(annUnread: 2);
    await showList(tester, api);
    await pickInMenu(tester, 'Bo', 'Mark as unread');
    expect(api.markedUnread, [2]);
    await pickInMenu(tester, 'Ann', 'Mark as read');
    expect(api.read, [1]);
  });

  testWidgets('a chat with only sent texts says why it can\'t be unread', (
    tester,
  ) async {
    final api = threeChats()..onlySent.add(1);
    await showList(tester, api);
    await pickInMenu(tester, 'Ann', 'Mark as unread');
    expect(find.textContaining('can\'t be unread'), findsOneWidget);
  });

  testWidgets('an archived chat can\'t be marked as unread, which would take '
      'it out of the archive', (tester) async {
    final api = threeChats()..archive['t:1'] = 0;
    await showList(tester, api);
    await tester.tap(find.text('Archived (1)'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Ann'));
    await tester.pumpAndSettle();
    expect(find.text('Mark as unread'), findsNothing);
    expect(find.text('Select chats'), findsOneWidget);
  });

  testWidgets('a tap selects a chat or lets it go, and opens none', (
    tester,
  ) async {
    await showList(tester, threeChats());
    await selectChats(tester, ['Ann', 'Bo']);
    expect(find.byType(SelectedMark), findsNWidgets(2));
    expect(find.bySemanticsLabel('2 selected'), findsOneWidget);
    expect(find.text('New text'), findsNothing);

    await tester.tap(find.text('Ann'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bo'));
    await tester.pumpAndSettle();
    // The last one let go: the list is as before.
    expect(find.byType(SelectionBar), findsNothing);
    expect(find.text('Texts'), findsOneWidget);
  });

  testWidgets('Back stops selecting and stays on the list', (tester) async {
    await showList(tester, threeChats());
    await selectChats(tester, ['Ann']);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(SelectionBar), findsNothing);
    expect(find.text('Ann'), findsOneWidget);
  });

  testWidgets('selected chats are marked as unread, or as read if one is '
      'unread', (tester) async {
    final api = threeChats(annUnread: 1);
    await showList(tester, api);
    await selectChats(tester, ['Bo', 'Cy']);
    await tapAction(tester, 'Mark as unread');
    expect(api.markedUnread, [2, 3]);
    expect(find.byType(SelectionBar), findsNothing);

    await selectChats(tester, ['Ann', 'Bo']);
    await tapAction(tester, 'Mark as read');
    expect(api.read, [1, 2]);
  });

  testWidgets('selected chats are archived together, and one Undo brings '
      'them back with their pins in order', (tester) async {
    final api = threeChats(pinned: true);
    await showList(tester, api);
    await selectChats(tester, ['Ann', 'Bo']);
    await tapAction(tester, 'Archive');
    expect(api.archive.keys, ['t:1', 't:2']);
    expect(await api.pins(), isEmpty);
    expect(find.text('2 chats archived'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(api.archive, isEmpty);
    expect(await api.pins(), ['t:1', 't:2']);
  });

  testWidgets('chats that could not be archived stay, with a note', (
    tester,
  ) async {
    final api = threeChats()..archiveFails = true;
    await showList(tester, api);
    await selectChats(tester, ['Ann', 'Bo']);
    await tapAction(tester, 'Archive');
    expect(find.text('That did not work for 2 of 2 chats.'), findsOneWidget);
    expect(find.text('Ann'), findsOneWidget);
  });

  testWidgets('selected chats are pinned together, then unpinned', (
    tester,
  ) async {
    final api = threeChats();
    await showList(tester, api);
    await selectChats(tester, ['Bo', 'Cy']);
    await tapAction(tester, 'Pin to the top');
    expect(await api.pins(), ['t:2', 't:3']);
    await selectChats(tester, ['Bo', 'Cy']);
    await tapAction(tester, 'Unpin');
    expect(await api.pins(), isEmpty);
  });

  testWidgets('selected chats are deleted only after a yes', (tester) async {
    final api = threeChats();
    await showList(tester, api);
    await selectChats(tester, ['Ann', 'Cy']);
    await tapAction(tester, 'Delete');
    expect(find.text('Delete 2 chats?'), findsOneWidget);
    await tester.tap(find.text('Keep it'));
    await tester.pumpAndSettle();
    expect(api.threadsDeleted, isEmpty);
    expect(find.byType(SelectedMark), findsNWidgets(2));

    await tapAction(tester, 'Delete');
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(api.threadsDeleted, [1, 3]);
    expect(find.text('Bo'), findsOneWidget);
  });

  testWidgets('a secure chat can be marked as unread, but not deleted', (
    tester,
  ) async {
    final api = threeChats();
    final secure = FakeSecure()..list = [chatOf()];
    await showList(tester, api, secure: secure);
    await selectChats(tester, ['Robin', 'Ann']);
    await tapAction(tester, 'Delete');
    expect(
      find.textContaining('Secure chats can\'t be deleted'),
      findsOneWidget,
    );
    expect(api.threadsDeleted, isEmpty);

    await tapAction(tester, 'Mark as unread');
    expect(secure.markedUnread, ['!secure']);
    expect(api.markedUnread, [1]);
  });

  testWidgets('four actions fit on a small phone', (tester) async {
    tester.view.physicalSize = const Size(320, 560);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await showList(tester, threeChats());
    await selectChats(tester, ['Ann']);
    expect(tester.takeException(), isNull);
    expect(findTooltip('Delete'), findsOneWidget);
  });
}
