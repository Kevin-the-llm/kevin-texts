import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/links.dart';
import 'package:kevintexts/look.dart';
import 'package:kevintexts/phone_numbers.dart';
import 'package:kevintexts/texts.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';

/// The numbers a tap would call in [text].
List<String> numbersIn(String text) => [
  for (final phone in findPhoneNumbers(text, findLinks(text))) phone.number,
];

/// Shows a chat with one text that came in.
Future<void> openChatWith(
  WidgetTester tester,
  FakeTexts api,
  String body, {
  String? code,
}) async {
  api.texts = {
    7: [
      TextMessage(
        id: 1,
        threadId: 7,
        address: '+13125550199',
        body: body,
        date: DateTime(2027),
        mine: false,
        state: TextState.done,
        code: code,
      ),
    ],
  };
  await tester.pumpWidget(
    MaterialApp(
      theme: kevinTheme(Brightness.light),
      home: ChatScreen(
        api: api,
        kind: ChatKind.plain,
        threadId: 7,
        title: 'Dana',
        addresses: const ['+13125550199'],
        names: const ['Dana'],
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('the usual ways to write a phone number', () {
    expect(numbersIn('Call (312) 555-0142.'), ['3125550142']);
    expect(numbersIn('312-555-0142 or 312.555.0143'), [
      '3125550142',
      '3125550143',
    ]);
    expect(numbersIn('(312-555-0142)'), ['3125550142']);
    expect(numbersIn('text 3125550142, ok?'), ['3125550142']);
    expect(numbersIn('+1 312 555 0142'), ['+13125550142']);
    expect(numbersIn('1-800-555-0142'), ['18005550142']);
    expect(numbersIn('London: +44 20 7946 0958 at 5'), ['+442079460958']);
    expect(numbersIn('+44 (0)20 7946 0958'), ['+442079460958']);
  });

  test('other numbers are left alone', () {
    expect(numbersIn('on 2027-01-01 at 10:30'), isEmpty);
    expect(numbersIn(r'it costs $3125550142'), isEmpty);
    expect(numbersIn('card 4111 1111 1111 1111'), isEmpty);
    expect(numbersIn('tracking 92055901755477000271990251'), isEmpty);
    expect(numbersIn('your code is 123456'), isEmpty);
    expect(numbersIn('3125550142@example.com'), isEmpty);
    expect(numbersIn('see https://example.com/312-555-0142'), isEmpty);
    expect(numbersIn('see https://example.com/?a=(312) 555'), isEmpty);
  });

  test('a long text of numbers stays quick', () {
    final watch = Stopwatch()..start();
    numbersIn('+2${'1 ' * 30000}');
    numbersIn('312-555-' * 8000);
    expect(numbersIn('312-555-0142, ' * 500), hasLength(maxPhoneNumbersInText));
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  });

  testWidgets('a tap on a number opens the call app', (tester) async {
    final api = FakeTexts();
    await openChatWith(
      tester,
      api,
      'Call 312-555-0142 or see https://example.com/a',
    );
    await tester.tapOnText(find.textRange.ofSubstring('312-555-0142'));
    await tester.pumpAndSettle();
    expect(api.called, ['3125550142']);
    await tester.tapOnText(find.textRange.ofSubstring('https://example.com/a'));
    await tester.pumpAndSettle();
    expect(find.text('Open this link?'), findsOneWidget);
  });

  testWidgets('a phone with no call app says so', (tester) async {
    final api = FakeTexts()..callAppOpens = false;
    await openChatWith(tester, api, 'Call 312-555-0142');
    await tester.tapOnText(find.textRange.ofSubstring('312-555-0142'));
    await tester.pumpAndSettle();
    expect(find.text('No app on this phone can make a call.'), findsOneWidget);
  });

  testWidgets('one tap copies the code', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await openChatWith(
      tester,
      FakeTexts(),
      'Your code is 123-456',
      code: '123456',
    );
    await tester.tap(find.text('Copy 123456'));
    await tester.pumpAndSettle();
    expect(copied, '123456');
    expect(find.text('Code copied.'), findsOneWidget);
  });

  testWidgets('a text with no code has no copy button', (tester) async {
    await openChatWith(tester, FakeTexts(), 'See you at 1830');
    expect(find.textContaining('Copy'), findsNothing);
  });

  test('the code comes from the phone', () {
    expect(TextMessage.fromMap({'code': '123456'}).code, '123456');
    expect(TextMessage.fromMap({'code': null}).code, isNull);
  });
}
