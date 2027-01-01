import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart' show ChatKind;
import 'package:kevintexts/look.dart';
import 'package:kevintexts/secure.dart';
import 'package:kevintexts/secure_screens.dart';
import 'package:kevintexts/snooze.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'secure_test.dart' show FakeSecure, chatOf;
import 'tooltip_finder.dart';

final noon = DateTime(2026, 11, 20, 12);

int after(Duration length) => noon.add(length).millisecondsSinceEpoch;

FakeTexts oneChat() =>
    FakeTexts()..threadList = [thread(1, 'Ann', 'hi', date: noon)];

Future<void> show(WidgetTester tester, Widget screen) async {
  await tester.pumpWidget(
    MaterialApp(theme: kevinTheme(Brightness.light), home: screen),
  );
  await tester.pumpAndSettle();
}

Future<void> showList(
  WidgetTester tester,
  FakeTexts api, {
  DateTime Function()? now,
  SecureApi? secure,
}) => show(
  tester,
  ChatListScreen(api: api, secure: secure, now: now ?? () => noon),
);

Future<void> tap(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> hold(WidgetTester tester, String name) async {
  await tester.longPress(find.text(name));
  await tester.pumpAndSettle();
}

void main() {
  test('a snooze counts until its end, or always', () {
    expect(isSnoozed(null, noon), isFalse);
    expect(isSnoozed(after(const Duration(minutes: 1)), noon), isTrue);
    expect(isSnoozed(after(Duration.zero), noon), isFalse);
    expect(isSnoozed(snoozedAlways, noon), isTrue);
  });

  test('the words say when a snooze ends', () {
    String words(int hours) => snoozeWords(after(Duration(hours: hours)), noon);
    expect(words(8), 'Snoozed until 8:00 PM');
    expect(words(24), 'Snoozed until tomorrow, 12:00 PM');
    expect(snoozeWords(snoozedAlways, noon), 'Snoozed');
  });

  testWidgets('the hold menu snoozes a chat and ends its snooze', (
    tester,
  ) async {
    final api = oneChat();
    await showList(tester, api);
    await hold(tester, 'Ann');
    await tap(tester, find.text('Snooze chat'));
    await tap(tester, find.text('For 8 hours'));
    expect(api.snoozed, {'t:1': after(const Duration(hours: 8))});
    expect(find.text('Snoozed until 8:00 PM'), findsOneWidget);
    expect(find.byType(SnoozeMark), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Snoozed')), findsWidgets);

    await hold(tester, 'Ann');
    await tap(tester, find.text('Unsnooze chat'));
    expect(api.snoozed, isEmpty);
    expect(find.byType(SnoozeMark), findsNothing);
  });

  testWidgets('closing the sheet with no choice snoozes nothing', (
    tester,
  ) async {
    final api = oneChat();
    await showList(tester, api);
    await hold(tester, 'Ann');
    await tap(tester, find.text('Snooze chat'));
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(api.snoozed, isEmpty);
  });

  testWidgets('a snooze the phone did not save says so', (tester) async {
    final api = oneChat()..snoozeFails = true;
    await showList(tester, api);
    await hold(tester, 'Ann');
    await tap(tester, find.text('Snooze chat'));
    await tap(tester, find.text('Always'));
    expect(find.text('That did not work. Try again.'), findsOneWidget);
    expect(find.byType(SnoozeMark), findsNothing);
  });

  testWidgets('the mark goes away by itself when the snooze ends', (
    tester,
  ) async {
    var now = noon;
    final api = oneChat()..snoozed['t:1'] = after(const Duration(hours: 1));
    await showList(tester, api, now: () => now);
    expect(find.byType(SnoozeMark), findsOneWidget);
    now = noon.add(const Duration(hours: 1));
    await tester.pump(const Duration(hours: 1));
    await tester.pumpAndSettle();
    expect(find.byType(SnoozeMark), findsNothing);
  });

  testWidgets('a secure chat can be snoozed from the list', (tester) async {
    final api = FakeTexts();
    final secure = FakeSecure()..list = [chatOf()];
    await showList(tester, api, secure: secure);
    await hold(tester, chatOf().title);
    await tap(tester, find.text('Snooze chat'));
    await tap(tester, find.text('Always'));
    expect(api.snoozed, {'s:${chatOf().id}': snoozedAlways});
    expect(find.byType(SnoozeMark), findsOneWidget);
  });

  testWidgets('the menu of an open text chat snoozes it', (tester) async {
    final api = oneChat();
    await show(
      tester,
      ChatScreen(
        api: api,
        threadId: 1,
        title: 'Ann',
        kind: ChatKind.plain,
        addresses: const ['5551234'],
        names: const ['Ann'],
        now: () => noon,
      ),
    );
    await tap(tester, findTooltip('More'));
    await tap(tester, find.text('Snooze chat'));
    await tap(tester, find.text('For 1 hour'));
    expect(api.snoozed, {'t:1': after(const Duration(hours: 1))});
    await tap(tester, findTooltip('More'));
    expect(find.text('Unsnooze chat'), findsOneWidget);
  });

  testWidgets('the menu of an open secure chat ends its snooze', (
    tester,
  ) async {
    final api = FakeTexts()..snoozed['s:${chatOf().id}'] = snoozedAlways;
    await show(
      tester,
      SecureChatScreen(
        api: FakeSecure(),
        texts: api,
        chat: chatOf(),
        now: () => noon,
      ),
    );
    await tap(tester, findTooltip('Chat settings'));
    await tap(tester, find.text('Unsnooze chat'));
    expect(api.snoozed, isEmpty);
  });
}
