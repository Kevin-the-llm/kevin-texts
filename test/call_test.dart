import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/look.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'tooltip_finder.dart';

/// Shows a chat with the people at [addresses].
Future<void> openChat(
  WidgetTester tester,
  FakeTexts api,
  List<String> addresses, {
  ChatKind kind = ChatKind.plain,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: kevinTheme(Brightness.light),
      home: ChatScreen(
        api: api,
        kind: kind,
        threadId: 7,
        title: 'Dana',
        addresses: addresses,
        names: addresses,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('a phone number can be called; other senders can not', () {
    expect(canBeCalled('+15550101234'), isTrue);
    expect(canBeCalled('(555) 010-1234'), isTrue);
    expect(canBeCalled('555.010.1234'), isTrue);
    expect(canBeCalled('72645'), isFalse);
    expect(canBeCalled('MYBANK'), isFalse);
    expect(canBeCalled('dana5550101@example.com'), isFalse);
    expect(canBeCalled(''), isFalse);
  });

  testWidgets('Call gives the number to the call app', (tester) async {
    final api = FakeTexts();
    await openChat(tester, api, ['+15550101234']);
    await tester.tap(findTooltip('Call'));
    await tester.pumpAndSettle();
    expect(api.called, ['+15550101234']);
    expect(find.text('No app on this phone can make a call.'), findsNothing);
  });

  testWidgets('a phone with no call app says so', (tester) async {
    final api = FakeTexts()..callAppOpens = false;
    await openChat(tester, api, ['+15550101234']);
    await tester.tap(findTooltip('Call'));
    await tester.pumpAndSettle();
    expect(find.text('No app on this phone can make a call.'), findsOneWidget);
  });

  testWidgets('no Call in a group, a private chat or a short code chat', (
    tester,
  ) async {
    final api = FakeTexts();
    await openChat(tester, api, ['+15550101234', '+15550105678']);
    expect(findTooltip('Call'), findsNothing);
    await openChat(tester, api, ['+15550101234'], kind: ChatKind.private);
    expect(findTooltip('Call'), findsNothing);
    await openChat(tester, api, ['72645']);
    expect(findTooltip('Call'), findsNothing);
    await openChat(tester, api, []);
    expect(findTooltip('Call'), findsNothing);
  });

  testWidgets('the top bar fits with large letters on a small phone', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await openChat(tester, FakeTexts(), ['+15550101234']);
    expect(tester.takeException(), isNull);
    expect(findTooltip('Call').hitTestable(), findsOneWidget);
  });
}
