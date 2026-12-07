import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/look.dart';

import 'fake_texts.dart';

Widget app(Widget home) =>
    MaterialApp(theme: kevinTheme(Brightness.light), home: home);

List<String> namesOnScreen(WidgetTester tester, List<String> names) {
  final found = [
    for (final n in names)
      if (find.text(n).evaluate().isNotEmpty) n,
  ];
  found.sort(
    (a, b) => tester
        .getTopLeft(find.text(a))
        .dy
        .compareTo(tester.getTopLeft(find.text(b)).dy),
  );
  return found;
}

void main() {
  test('pins show in the order the person set, not by time', () {
    final all = [
      thread(1, 'A', '', pinned: true, pinRank: 2),
      thread(2, 'B', ''),
      thread(3, 'C', '', pinned: true, pinRank: 0),
      thread(4, 'D', '', pinned: true, pinRank: 1),
    ];
    expect(pinnedFirst(all).map((t) => t.id), [3, 4, 1, 2]);
    expect(chatRows(all, const [], '').map((o) => (o as dynamic).id), [
      3,
      4,
      1,
      2,
    ]);
  });

  test('moving a pin keeps it among the pins', () {
    expect(movePin([1, 2, 3], 0, 2), [2, 3, 1]);
    expect(movePin([1, 2, 3], 2, 0), [3, 1, 2]);
    // A drop below the pins: the last place.
    expect(movePin([1, 2, 3], 0, 9), [2, 3, 1]);
    expect(movePin([1, 2, 3], 5, 0), [1, 2, 3]);
    final moved = withPinOrder(
      [
        thread(1, 'A', '', pinned: true, pinRank: 0),
        thread(2, 'B', ''),
        thread(3, 'C', '', pinned: true, pinRank: 1),
      ],
      [3, 1],
    );
    expect(moved.map((t) => t.id), [3, 1, 2]);
  });

  testWidgets('drag a pinned chat to a new place; the order is saved', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [
        thread(1, 'Ann', 'hi', pinned: true, pinRank: 0),
        thread(2, 'Bo', 'yo', pinned: true, pinRank: 1),
        thread(3, 'Cy', 'hey', pinned: true, pinRank: 2),
        thread(4, 'Di', 'ok'),
      ];
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pumpAndSettle();
    final names = ['Ann', 'Bo', 'Cy', 'Di'];
    expect(namesOnScreen(tester, names), names);

    // Hold Ann, then drag her below Cy.
    final rowHeight =
        tester.getTopLeft(find.text('Bo')).dy -
        tester.getTopLeft(find.text('Ann')).dy;
    final g = await tester.startGesture(tester.getCenter(find.text('Ann')));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    for (var i = 0; i < 10; i++) {
      await g.moveBy(Offset(0, rowHeight * 0.25));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await g.up();
    await tester.pumpAndSettle();

    expect(api.pinOrder, [2, 3, 1]);
    expect(namesOnScreen(tester, names), ['Bo', 'Cy', 'Ann', 'Di']);
    // No menu after a real drag.
    expect(find.text('Unpin'), findsNothing);
  });

  testWidgets('a pinned chat can not be dragged below the pins', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [
        thread(1, 'Ann', 'hi', pinned: true, pinRank: 0),
        thread(2, 'Bo', 'yo', pinned: true, pinRank: 1),
        thread(3, 'Cy', 'hey', date: DateTime(2026, 11, 21, 16, 13)),
        thread(4, 'Di', 'ok'),
      ];
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pumpAndSettle();
    final g = await tester.startGesture(tester.getCenter(find.text('Ann')));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    for (var i = 0; i < 20; i++) {
      await g.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(api.pinOrder, [2, 1]);
    expect(namesOnScreen(tester, ['Ann', 'Bo', 'Cy', 'Di']), [
      'Bo',
      'Ann',
      'Cy',
      'Di',
    ]);
    expect(api.threadList.firstWhere((t) => t.id == 1).pinned, true);
  });

  testWidgets('hold a pinned chat and let go: the menu opens', (tester) async {
    final api = FakeTexts()
      ..threadList = [
        thread(1, 'Ann', 'hi', pinned: true),
        thread(2, 'Bo', 'yo'),
      ];
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Ann'));
    await tester.pumpAndSettle();
    expect(find.text('Unpin'), findsOneWidget);
    expect(api.pinOrder, isNull);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    // A chat that is not pinned opens the menu the same way.
    await tester.longPress(find.text('Bo'));
    await tester.pumpAndSettle();
    expect(find.text('Pin to the top'), findsOneWidget);
    await tester.tap(find.text('Pin to the top'));
    await tester.pumpAndSettle();
    // A new pin goes below the pins already there.
    expect(namesOnScreen(tester, ['Ann', 'Bo']), ['Ann', 'Bo']);
  });

  testWidgets('drag away and back to the same place: no menu, no change', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [
        thread(1, 'Ann', 'hi', pinned: true, pinRank: 0),
        thread(2, 'Bo', 'yo', pinned: true, pinRank: 1),
      ];
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pumpAndSettle();
    final g = await tester.startGesture(tester.getCenter(find.text('Ann')));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    for (final dy in <double>[30, 30, 30, -30, -30, -30]) {
      await g.moveBy(Offset(0, dy));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(find.text('Unpin'), findsNothing);
    expect(api.pinOrder, isNull);
  });

  testWidgets('archive a pin and Undo: it comes back in its old place', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [
        thread(1, 'Ann', 'hi', pinned: true, pinRank: 0),
        thread(2, 'Bo', 'yo', pinned: true, pinRank: 1),
        thread(3, 'Cy', 'hey', pinned: true, pinRank: 2),
      ];
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.drag(find.text('Bo'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('Bo'), findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(namesOnScreen(tester, ['Ann', 'Bo', 'Cy']), ['Ann', 'Bo', 'Cy']);
    expect(api.threadList.firstWhere((t) => t.id == 2).pinned, true);
  });

  testWidgets('only pinned rows can be moved by a screen reader', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final api = FakeTexts()
      ..threadList = [
        thread(1, 'Ann', 'hi', pinned: true, pinRank: 0),
        thread(2, 'Bo', 'yo', pinned: true, pinRank: 1),
        thread(3, 'Cy', 'hey'),
      ];
    await tester.pumpWidget(app(ChatListScreen(api: api)));
    await tester.pumpAndSettle();
    // The row, or a node around it, offers the move actions.
    bool canMove(String name) {
      SemanticsNode? node = tester.getSemantics(
        find.textContaining(name).first,
      );
      while (node != null) {
        final ids = node.getSemanticsData().customSemanticsActionIds;
        final moves = [
          for (final id in ids ?? const <int>[])
            CustomSemanticsAction.getAction(id)?.label ?? '',
        ].where((l) => l.startsWith('Move'));
        if (moves.isNotEmpty) return true;
        node = node.parent;
      }
      return false;
    }

    expect(canMove('Ann'), true);
    expect(canMove('Cy'), false);
    handle.dispose();
  });
}
