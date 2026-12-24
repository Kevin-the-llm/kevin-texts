import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/secure.dart';
import 'package:kevintexts/secure_screens.dart';
import 'package:kevintexts/texts.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show app, boxText, now;
import 'secure_test.dart' show FakeSecure, chatOf;
import 'tooltip_finder.dart';

FakeTexts oneChat() => FakeTexts()
  ..threadList = [
    thread(7, 'Sam', 'Hello', addresses: ['+15550107']),
  ];

Future<void> openTheApp(WidgetTester tester, FakeTexts api) async {
  // A new key: a new screen, as after the app was closed.
  await tester.pumpWidget(
    app(ChatListScreen(key: UniqueKey(), api: api, now: now)),
  );
  await tester.pumpAndSettle();
}

Future<void> openSam(WidgetTester tester) async {
  await tester.tap(find.text('Sam'));
  await tester.pumpAndSettle();
}

Future<void> type(WidgetTester tester, String words) async {
  await tester.enterText(find.byType(TextField), words);
  // Longer than the stop in the typing that a save waits for.
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('unsent words are there after going back', (tester) async {
    final api = oneChat();
    await openTheApp(tester, api);
    await openSam(tester);
    await tester.enterText(find.byType(TextField), 'See you at');
    // Back at once, before a stop in the typing.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await openSam(tester);
    expect(boxText(tester), 'See you at');
  });

  testWidgets('unsent words are there after the app was closed', (
    tester,
  ) async {
    final api = oneChat();
    await openTheApp(tester, api);
    await openSam(tester);
    await type(tester, 'See you at');
    await tester.pumpWidget(const SizedBox());
    await openTheApp(tester, api);
    await openSam(tester);
    expect(boxText(tester), 'See you at');
  });

  testWidgets('sent or deleted words do not come back', (tester) async {
    final api = oneChat();
    await openTheApp(tester, api);
    await openSam(tester);
    await type(tester, 'See you at noon');
    expect(api.drafts, {'t:7': 'See you at noon'});
    await tester.tap(findTooltip('Send'));
    await tester.pump();
    expect(api.drafts, isEmpty);
    await tester.pumpAndSettle();
    await type(tester, 'One more thing');
    await type(tester, '');
    expect(api.drafts, isEmpty);
  });

  testWidgets('a share into a chat goes after the unsent words, one time', (
    tester,
  ) async {
    final api = oneChat();
    await openTheApp(tester, api);
    await openSam(tester);
    await type(tester, 'Look:');
    // The chat is still open when the link comes.
    api.launch = const Launch(threadId: 7, to: ['+15550107'], body: 'a map');
    api.launchNow();
    await tester.pumpAndSettle();
    expect(boxText(tester), 'Look:\na map');
  });

  testWidgets('words from a private chat are not kept in a plain chat', (
    tester,
  ) async {
    final api = oneChat()..drafts['t:7'] = 'Older words';
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          kevinOff: true,
          draft: 'It is a surprise',
          now: now,
        ),
      ),
    );
    await type(tester, 'It is a surprise!');
    await tester.pumpWidget(const SizedBox());
    expect(api.drafts, {'t:7': 'Older words'});
  });

  testWidgets('a locked private chat keeps its words until it is open', (
    tester,
  ) async {
    final texts = FakeTexts()
      ..unlockGives = Unlock.no
      ..drafts['s:!private'] = 'It is a surprise';
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: FakeSecure(),
          texts: texts,
          chat: chatOf(private: true),
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('It is a surprise'), findsNothing);
    texts.unlockGives = Unlock.ok;
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(boxText(tester), 'It is a surprise');
  });

  testWidgets('unsent words in a secure chat are there again', (tester) async {
    final texts = FakeTexts();
    Widget screen() => app(
      SecureChatScreen(
        key: UniqueKey(),
        api: FakeSecure()..now = SecureState.home,
        texts: texts,
        chat: chatOf(),
        now: now,
      ),
    );
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    await type(tester, 'On my');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(boxText(tester), 'On my');
  });
}
