import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/kevin_api.dart';
import 'package:kevintexts/kevin_report.dart';
import 'package:kevintexts/kevin_screens.dart';
import 'package:material_ui/material_ui.dart';

import 'kevin_screens_test.dart' show FakeKevin, app;
import 'tooltip_finder.dart';

/// A Kevin who has already answered once.
FakeKevin kevinWhoAnswered() => FakeKevin()
  ..history = const [
    KevinMessage('u1', true, 'Is the game on?'),
    KevinMessage('k1', false, 'Yes, Saturday at noon.'),
  ];

void main() {
  late List<Uri> opened;

  setUp(() {
    opened = [];
    openReport = (address) async {
      opened.add(address);
      return true;
    };
  });

  test('a report goes to this app and quotes only Kevin\'s words', () {
    final address = reportAddress(
      'Sum up',
      'The game is Saturday.\nBring snacks.',
    );
    expect(address.toString(), startsWith('$reportIssuesAddress?'));
    expect(address.queryParameters['title'], 'Report: Kevin\'s sum up');
    final body = address.queryParameters['body']!;
    expect(body, contains('**What Kevin wrote (Sum up)**'));
    expect(body, contains('> The game is Saturday.\n> Bring snacks.'));
  });

  test('long words are cut so the address stays short', () {
    final address = reportAddress('Chat', 'a' * (reportTextLimit + 500));
    final body = address.queryParameters['body']!;
    expect(body, contains('${'a' * reportTextLimit}…'));
    expect(body, isNot(contains('a' * (reportTextLimit + 1))));
  });

  testWidgets('the talk with Kevin: a flag on his words asks, then opens', (
    tester,
  ) async {
    await tester.pumpWidget(app(KevinChatScreen(kevin: kevinWhoAnswered())));
    await tester.pumpAndSettle();
    expect(findTooltip('Report this answer'), findsOneWidget);
    final flag = findTooltip('Report this answer');
    await tester.tap(flag);
    await tester.pumpAndSettle();
    expect(find.text('Report what Kevin wrote?'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);

    await tester.tap(flag);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open GitHub'));
    await tester.pumpAndSettle();
    expect(opened, hasLength(1));
    expect(opened.single.queryParameters['title'], 'Report: Kevin\'s chat');
  });

  testWidgets('no browser: the person is told', (tester) async {
    openReport = (address) async => false;
    await tester.pumpWidget(app(KevinChatScreen(kevin: kevinWhoAnswered())));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Report this answer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open GitHub'));
    await tester.pumpAndSettle();
    expect(find.text('No browser could open the report.'), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
  });
}
