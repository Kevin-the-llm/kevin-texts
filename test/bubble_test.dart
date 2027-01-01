import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/bubble.dart';
import 'package:kevintexts/settings.dart';
import 'package:kevintexts/texts.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show app;
import 'tooltip_finder.dart';

ChatThread _dana() => ChatThread(
  id: 7,
  date: DateTime(2026, 12, 1),
  addresses: const ['+15550101'],
  names: const ['Dana'],
  snippet: 'Dinner at six?',
  unread: 1,
);

FakeTexts _phone() => FakeTexts()
  ..threadList = [_dana()]
  ..texts[7] = [
    TextMessage(
      id: 1,
      threadId: 7,
      state: TextState.done,
      body: 'Dinner at six?',
      mine: false,
      date: DateTime(2026, 12, 1),
      address: '+15550101',
    ),
  ];

Widget _settings(FakeTexts api) => app(
  SettingsScreen(
    api: api,
    onOwnNumber: () async {},
    onArchived: () {},
    onSpam: () {},
    onStarred: () {},
  ),
);

Future<void> _tapBubblesRow(WidgetTester tester) async {
  await tester.scrollUntilVisible(find.text('Chat bubbles'), 200);
  await tester.tap(find.text('Chat bubbles'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a bubble opens its chat, reads it, and can answer', (
    tester,
  ) async {
    final api = _phone()..launch = const Launch(threadId: 7);
    await tester.pumpWidget(BubbleApp(api: api));
    await tester.pumpAndSettle();
    expect(find.text('Dana'), findsOneWidget);
    expect(find.text('Dinner at six?', findRichText: true), findsOneWidget);
    expect(api.openThread, 7);
    expect(api.read, contains(7));
    // There is no chat list to go back to.
    expect(find.byType(BackButton), findsNothing);

    await tester.enterText(find.byType(TextField), 'Yes!');
    await tester.pump();
    await tester.tap(findTooltip('Send'));
    await tester.pumpAndSettle();
    expect(api.sent, [('+15550101', 'Yes!')]);
  });

  testWidgets('a bubble of a deleted chat says so and can be closed', (
    tester,
  ) async {
    final platformCalls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        platformCalls.add(call.method);
        return null;
      },
    );
    final api = FakeTexts()..launch = const Launch(threadId: 7);
    await tester.pumpWidget(BubbleApp(api: api));
    await tester.pumpAndSettle();
    expect(find.textContaining('can\'t be shown here'), findsOneWidget);
    await tester.tap(find.text('Close'));
    expect(platformCalls, contains('SystemNavigator.pop'));
  });

  testWidgets('deleting the last text in a bubble leaves no empty screen', (
    tester,
  ) async {
    final api = _phone()..launch = const Launch(threadId: 7);
    await tester.pumpWidget(BubbleApp(api: api));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Dinner at six?', findRichText: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(find.text('No texts in this chat yet.'), findsOneWidget);
  });

  testWidgets('Settings opens the phone\'s page for bubbles', (tester) async {
    final api = FakeTexts();
    await tester.pumpWidget(_settings(api));
    await tester.pumpAndSettle();
    await _tapBubblesRow(tester);
    expect(api.bubbleSettingsOpened, 1);
  });

  testWidgets('Settings says when the phone has no bubbles', (tester) async {
    final api = FakeTexts()..hasBubbles = false;
    await tester.pumpWidget(_settings(api));
    await tester.pumpAndSettle();
    await _tapBubblesRow(tester);
    expect(find.textContaining('They need Android 11'), findsOneWidget);
  });
}
