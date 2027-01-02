import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/look.dart';
import 'package:kevintexts/texts.dart';
import 'package:kevintexts/trash.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'tooltip_finder.dart';

final _now = DateTime(2027, 1, 1, 12);

TrashedChat _trashed(int id, String name, {Duration left = Duration.zero}) =>
    TrashedChat(
      chat: thread(id, name, 'hi'),
      count: id,
      snippet: 'Words of $name',
      goneAt: _now.add(left),
    );

FakeTexts _twoInTrash() => FakeTexts()
  ..trash.addAll([
    _trashed(1, 'Ann', left: const Duration(days: 2)),
    _trashed(2, 'Bo', left: const Duration(days: 29, hours: 23)),
  ]);

Future<void> _show(WidgetTester tester, Widget screen) async {
  await tester.pumpWidget(
    MaterialApp(theme: kevinTheme(Brightness.light), home: screen),
  );
  await tester.pumpAndSettle();
}

Future<void> _showTrash(WidgetTester tester, FakeTexts api) =>
    _show(tester, TrashScreen(api: api, now: () => _now));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the trash shows the newest delete first, and the days left', (
    tester,
  ) async {
    final api = _twoInTrash()
      ..trash.add(_trashed(3, 'Cy', left: const Duration(hours: 5)));
    await _showTrash(tester, api);
    expect(find.text('1 text, 2 days left'), findsOneWidget);
    expect(find.text('2 texts, 30 days left'), findsOneWidget);
    expect(find.text('3 texts, goes away today'), findsOneWidget);
    expect(find.text('Words of Ann'), findsOneWidget);
    final boTop = tester.getTopLeft(find.text('Bo')).dy;
    expect(boTop, lessThan(tester.getTopLeft(find.text('Ann')).dy));
  });

  testWidgets('a deleted chat comes back from Settings, Trash', (tester) async {
    final api = FakeTexts()..threadList = [thread(1, 'Robin', 'On my way')];
    await _show(tester, ChatListScreen(api: api));
    await tester.longPress(find.text('Robin'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Delete chat'));
    expect(find.textContaining('for 30 days'), findsOneWidget);
    await _tap(tester, find.text('Delete'));
    expect(find.text('Robin'), findsNothing);

    await _tap(tester, findTooltip('Settings'));
    await _tap(tester, find.text('Trash'));
    await _tap(tester, findTooltip('Restore Robin'));
    expect(find.text('Robin is back in your chats.'), findsOneWidget);
    expect(find.textContaining('The trash is empty.'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Robin'), findsOneWidget);
    expect(api.goneForGood, isEmpty);
  });

  testWidgets('one chat is deleted for good only after a yes', (tester) async {
    final api = _twoInTrash();
    await _showTrash(tester, api);
    await _tap(tester, findTooltip('Delete Ann for good'));
    await _tap(tester, find.text('Keep it'));
    expect(api.goneForGood, isEmpty);

    await _tap(tester, findTooltip('Delete Ann for good'));
    await _tap(tester, find.text('Delete'));
    expect(api.goneForGood, [1]);
    expect(find.text('Ann'), findsNothing);
    expect(find.text('Bo'), findsOneWidget);
  });

  testWidgets('Empty deletes all of them after a yes', (tester) async {
    final api = _twoInTrash();
    await _showTrash(tester, api);
    await _tap(tester, find.text('Empty'));
    expect(api.goneForGood, isEmpty);
    await _tap(tester, find.text('Delete'));
    expect(api.goneForGood, unorderedEquals([1, 2]));
    expect(find.text('Empty'), findsNothing);
  });

  testWidgets('a chat that could not be deleted stays, with a note', (
    tester,
  ) async {
    final api = _twoInTrash()..deleteForGoodFails = true;
    await _showTrash(tester, api);
    await _tap(tester, find.text('Empty'));
    await _tap(tester, find.text('Delete'));
    expect(find.text('That did not work. Try again.'), findsOneWidget);
    expect(find.text('Ann'), findsOneWidget);
  });

  testWidgets('the rows fit on a small phone', (tester) async {
    tester.view.physicalSize = const Size(320, 560);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _showTrash(tester, _twoInTrash());
    expect(tester.takeException(), isNull);
  });
}
