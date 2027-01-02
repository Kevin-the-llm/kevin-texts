import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_colors.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/look.dart';
import 'package:kevintexts/parts.dart';
import 'package:kevintexts/secure_screens.dart';
import 'package:kevintexts/texts.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'secure_test.dart' show FakeSecure, chatOf;
import 'tooltip_finder.dart';

Widget _app(Widget home) =>
    MaterialApp(theme: kevinTheme(Brightness.light), home: home);

ChatScreen _chat(FakeTexts api, {bool isGroup = false}) => ChatScreen(
  api: api,
  kind: ChatKind.plain,
  threadId: 7,
  title: 'Dana',
  // Send shows only with words in the box.
  draft: 'On my way',
  addresses: ['+15550101', if (isGroup) '+15550102'],
  names: ['Dana', if (isGroup) 'Lee'],
);

FakeTexts _phoneWithOneSentText() => FakeTexts()
  ..texts[7] = [
    TextMessage(
      id: 1,
      threadId: 7,
      state: TextState.done,
      body: 'See you at six',
      mine: true,
      date: DateTime(2026, 12, 1),
      address: '',
    ),
  ];

Color? _sentTextFill(WidgetTester tester) {
  final box = tester.widget<Container>(
    find
        .ancestor(
          of: find.text('See you at six', findRichText: true),
          matching: find.byType(Container),
        )
        .first,
  );
  return (box.decoration as BoxDecoration).color;
}

Color? _sendFill(WidgetTester tester) => tester
    .widget<RoundButton>(
      find.byWidgetPredicate((w) => w is RoundButton && w.label == 'Send'),
    )
    .fill;

Future<void> _pick(WidgetTester tester, String label) async {
  await tester.tap(findTooltip('More'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Change color'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

/// How far apart two colors are for the eye (WCAG). 4.5 is easy to read.
double _contrast(Color one, Color other) {
  final light = max(one.computeLuminance(), other.computeLuminance());
  final dark = min(one.computeLuminance(), other.computeLuminance());
  return (light + 0.05) / (dark + 0.05);
}

void main() {
  setUp(() => chatColors.value = const {});

  test('words are easy to read on every color', () {
    for (final color in ChatColor.values) {
      expect(_contrast(Colors.white, color.deep), greaterThan(4.5));
      for (final words in [KevinColors.light.ink, KevinColors.light.chipInk]) {
        expect(_contrast(words, color.softLight), greaterThan(4.5));
      }
      for (final words in [KevinColors.dark.ink, KevinColors.dark.chipInk]) {
        expect(_contrast(words, color.softDark), greaterThan(4.5));
      }
    }
  });

  testWidgets('pick a color: my texts and Send take it, and it is saved', (
    tester,
  ) async {
    final api = _phoneWithOneSentText();
    await tester.pumpWidget(_app(_chat(api)));
    await tester.pumpAndSettle();
    expect(_sentTextFill(tester), KevinColors.light.peach);

    await _pick(tester, 'Blue');
    expect(api.savedColors, {'t:7': 'blue'});
    expect(_sentTextFill(tester), ChatColor.blue.softLight);
    expect(_sendFill(tester), ChatColor.blue.deep);

    await _pick(tester, 'Default');
    expect(api.savedColors, isEmpty);
    expect(_sentTextFill(tester), KevinColors.light.peach);
    expect(_sendFill(tester), isNull);
  });

  testWidgets('a group can have a color too', (tester) async {
    final api = _phoneWithOneSentText();
    await tester.pumpWidget(_app(_chat(api, isGroup: true)));
    await tester.pumpAndSettle();
    await _pick(tester, 'Green');
    expect(api.savedColors, {'t:7': 'green'});
  });

  testWidgets('a color that is not saved does not show', (tester) async {
    final api = _phoneWithOneSentText()..colorFails = true;
    await tester.pumpWidget(_app(_chat(api)));
    await tester.pumpAndSettle();
    await _pick(tester, 'Blue');
    expect(find.text('The color was not saved. Try again.'), findsOneWidget);
    expect(_sentTextFill(tester), KevinColors.light.peach);
  });

  testWidgets('the chat list shows each chat in its color', (tester) async {
    final api = FakeTexts()
      ..savedColors.addAll({'t:7': 'purple', 't:8': 'no such color'})
      ..threadList = [
        for (final id in [7, 8])
          ChatThread(
            id: id,
            date: DateTime(2026, 12, 1),
            addresses: ['+1555010$id'],
            names: ['Person $id'],
            snippet: 'Hi',
            unread: 0,
          ),
      ];
    await tester.pumpWidget(_app(ChatListScreen(api: api)));
    await tester.pumpAndSettle();
    expect(chatColors.value, {'t:7': ChatColor.purple});
    final faces = find.descendant(
      of: find.byWidgetPredicate((w) => w is Avatar && w.name == 'Person 7'),
      matching: find.byType(Container),
    );
    final face = tester.widget<Container>(faces).decoration as BoxDecoration;
    expect(face.color, ChatColor.purple.deep);
  });

  testWidgets('a secure chat can have a color, a private chat can not', (
    tester,
  ) async {
    for (final isPrivate in [false, true]) {
      final texts = FakeTexts();
      final chat = chatOf(private: isPrivate);
      await tester.pumpWidget(
        _app(
          SecureChatScreen(
            key: UniqueKey(),
            api: FakeSecure(),
            texts: texts,
            chat: chat,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(findTooltip('Chat settings'));
      await tester.pumpAndSettle();
      if (isPrivate) {
        expect(find.text('Change color'), findsNothing);
        continue;
      }
      await tester.tap(find.text('Change color'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Teal'));
      await tester.pumpAndSettle();
      expect(texts.savedColors, {'s:!secure': 'teal'});
    }
  });
}
