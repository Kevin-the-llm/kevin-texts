import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/kevin_api.dart';
import 'package:kevintexts/kevin_report.dart';
import 'package:kevintexts/kevin_screens.dart';
import 'package:material_ui/material_ui.dart';

import 'kevin_screens_test.dart' show FakeKevin, app, askSheet;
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

  test('a report names the feature and the versions', () {
    final address = reportAddress('Sum up', {'app': '0.8.0', 'android': 36});
    expect(address.toString(), startsWith('$reportIssuesAddress?'));
    expect(address.queryParameters['title'], 'Report: Kevin\'s sum up');
    final body = address.queryParameters['body']!;
    expect(body, contains('Feature: Sum up\nApp: 0.8.0\nAndroid API: 36'));
  });

  test('versions that can\'t be read do not stop a report', () {
    final body = reportAddress('Chat', const {}).queryParameters['body'];
    expect(body, contains('App: not known\nAndroid API: not known'));
  });

  testWidgets('the talk with Kevin: a flag asks, then opens a report without '
      'his words', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('io.github.kevin_the_llm.kevintexts/texts'),
      (call) async => call.method == 'versions'
          ? {'app': '0.8.0', 'android': 36}
          : null,
    );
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
    final body = opened.single.queryParameters['body'];
    expect(body, contains('App: 0.8.0'));
    expect(body, isNot(contains('Yes, Saturday at noon.')));
    expect(body, isNot(contains('Is the game on?')));
  });

  testWidgets('no browser: the person is told, even inside Ask Kevin', (
    tester,
  ) async {
    openReport = (address) async => false;
    await tester.pumpWidget(askSheet(FakeKevin()));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'When is it?');
    await tester.tap(findTooltip('Ask Kevin'));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Report this answer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open GitHub'));
    await tester.pumpAndSettle();
    expect(find.text('No browser could open the report.'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('No browser could open the report.'), findsNothing);
    // The sheet is still open behind it.
    expect(findTooltip('Report this answer'), findsOneWidget);
  });
}
