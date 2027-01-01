import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/emoji_picker.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/reactions.dart';
import 'package:kevintexts/texts.dart';
import 'package:material_ui/material_ui.dart' show TextField;

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show app, now;
import 'tooltip_finder.dart';

void main() {
  test('the chat list shows a reaction as "Reaction" and its emoji', () {
    expect(listSnippet('Loved “Third test”'), 'Reaction ❤️');
    expect(listSnippet('See you\nsoon'), 'See you soon');
  });

  test('the text we send is the iPhone pattern', () {
    expect(reactionText('👍', 'See you at six'), 'Liked “See you at six”');
    expect(reactionText('❤️', 'Hi'), 'Loved “Hi”');
    expect(reactionText('😮', 'Wow'), 'Reacted 😮 to “Wow”');
    final long = reactionText('👍', 'a' * 300);
    expect(long.length, lessThan(140));
    expect(long, endsWith('…”'));
  });

  test('every pattern we know is read, and a normal text is not', () {
    expect(parseReaction('Liked “See you at six”')!.emoji, '👍');
    expect(parseReaction('Laughed at "ha"')!.emoji, '😂');
    expect(parseReaction('Reacted 😮 to “Wow”')!.emoji, '😮');
    expect(parseReaction('👍 to “See you”')!.quote, 'See you');
    expect(parseReaction('🔥 “See you”')!.emoji, '🔥');
    final gone = parseReaction('Removed a heart from “Hi”')!;
    expect(gone.removed, true);
    expect(gone.emoji, '❤️');
    expect(parseReaction('I liked “the movie”'), isNull);
    expect(parseReaction('Liked it'), isNull);
    expect(parseReaction('OK “fine”'), isNull);
  });

  test('a reaction goes on its text, and an unknown one stays a text', () {
    final (shown, marks) = applyReactions([
      text(1, 'See you at six'),
      text(2, 'Liked “See you at six”', mine: true),
      text(3, 'Loved “Nothing like this was said”'),
      text(4, 'Reacted 😮 to “See you at six”'),
      text(5, 'Removed a like from “See you at six”', mine: true),
    ]);
    expect([for (final t in shown) t.id], [1, 3]);
    final on1 = marks[shown.first.key]!;
    expect([for (final m in on1) m.emoji], ['😮']);
    expect(on1.single.mine, false);
  });

  test('a reaction that did not go out stays a normal text', () {
    final (shown, marks) = applyReactions([
      text(1, 'Dinner?'),
      text(2, 'Liked “Dinner?”', mine: true, state: TextState.failed),
      text(3, 'Loved “Dinner?”', mine: true, state: TextState.sending),
    ]);
    expect(shown, hasLength(3));
    expect(marks, isEmpty);
  });

  test('a new reaction from the same person takes the old one\'s place', () {
    final (_, marks) = applyReactions([
      text(1, 'Dinner?'),
      text(2, 'Liked “Dinner?”'),
      text(3, 'Loved “Dinner?”'),
    ]);
    expect([for (final m in marks.values.single) m.emoji], ['❤️']);
  });

  test('a cut quote finds the long text', () {
    final long = 'This is a long text about the trip to the lake ' * 4;
    final (shown, marks) = applyReactions([
      text(1, long),
      text(2, reactionText('👍', long)),
    ]);
    expect(shown, hasLength(1));
    expect(marks.values.single.single.emoji, '👍');
  });

  testWidgets('press and hold a text, tap an emoji: a reaction text goes '
      'out, and it shows as an emoji, not as a new text', (tester) async {
    final api = FakeTexts()
      ..texts = {
        7: [text(1, 'See you at six')],
      };
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.text('See you at six'));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('React with 👍'));
    await tester.pumpAndSettle();
    expect(api.sent.single.$2, 'Liked “See you at six”');
    // The phone stores it as a normal text; the screen shows an emoji.
    api.texts[7]!.add(text(2, 'Liked “See you at six”', mine: true));
    api.change();
    await tester.pumpAndSettle();
    expect(find.text('Liked “See you at six”'), findsNothing);
    expect(find.text('👍'), findsOneWidget);
  });

  test('small differences still match: quote marks, emoji marks, a cut '
      'with no "…"', () {
    expect(quoteFits('I\'ll eat my sandwich', 'I’ll eat my sandwich'), true);
    expect(parseReaction('Loved "Dinner?"')!.quote, 'Dinner?');
    expect(parseReaction('👍\uFE0F to “Hi”')!.emoji, '👍\uFE0F');
    final long = 'This is a long text about the trip to the lake and more';
    expect(quoteFits(long.substring(0, 30), long), false);
    expect(quoteStarts(long.substring(0, 30), long), true);
    expect(quoteStarts('short', 'short and more'), false);
  });

  test('"Liked an image" goes on the newest picture', () {
    final (shown, marks) = applyReactions([
      text(1, '', parts: const [TextPart(5, 'image/jpeg', 'a.jpg')]),
      text(2, 'Nice'),
      text(3, 'Loved an image'),
    ]);
    expect([for (final t in shown) t.id], [1, 2]);
    expect(marks[shown.first.key]!.single.emoji, '❤️');
  });

  test('a saved link wins: my reaction and a fixed one go on their text', () {
    final target = text(1, 'See you at six');
    final mine = text(2, 'Liked “See you at 6”', mine: true);
    final theirs = text(3, 'Odd 👍 “something”');
    final (shown, marks) = applyReactions(
      [target, mine, theirs],
      {
        sentLinkKey(mine.body, 1): ReactionLink(target.key, '👍', 1),
        fixedLinkKey(theirs): ReactionLink(target.key, '❤️'),
      },
    );
    expect([for (final t in shown) t.id], [1]);
    expect([for (final m in marks[target.key]!) m.emoji], ['👍', '❤️']);
  });

  test('the shape has no letters or digits, and keeps the pattern', () {
    expect(
      reactionShape('👍 to “Yes! I have 2 cats.”'),
      '👍 xx “Xxx! X xxxx 0 xxxx.”',
    );
    expect(looksLikeReaction('👍 to “Hi”'), true);
    expect(looksLikeReaction('See you at six'), false);
  });

  testWidgets('my reaction is saved with the text it is for', (tester) async {
    final api = FakeTexts()
      ..texts = {
        7: [text(1, 'See you at six')],
      };
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.text('See you at six'));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('React with ❤️'));
    await tester.pumpAndSettle();
    // The link points at that very text.
    final saved = api.links[7]!.values.single;
    expect(saved, startsWith('${api.texts[7]!.first.key}|❤️|'));
  });

  testWidgets('"This is a reaction": pick its text, and Undo', (tester) async {
    final api = FakeTexts()
      ..texts = {
        7: [
          text(1, 'I\'ll eat my sandwich', mine: true),
          text(2, '👍 reacted to “sandwich text”'),
        ],
      };
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.text('👍 reacted to “sandwich text”'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('This is a reaction'));
    await tester.pumpAndSettle();
    // The shape has no words in it.
    expect(find.text('👍 xxxxxxx xx “xxxxxxxx xxxx”'), findsOneWidget);
    await tester.tap(find.text('Pick the text it is for'));
    await tester.pumpAndSettle();
    expect(find.text('Tap the text this 👍 is for'), findsOneWidget);
    await tester.tap(find.text('I\'ll eat my sandwich'));
    await tester.pumpAndSettle();
    expect(find.text('👍 reacted to “sandwich text”'), findsNothing);
    expect(find.text('👍'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('👍 reacted to “sandwich text”'), findsOneWidget);
  });

  testWidgets('the "Fixed" bar goes away by itself, and its Undo works after '
      'the chat is closed', (tester) async {
    final api = FakeTexts()
      ..threadList = [thread(7, 'Sam', 'hi')]
      ..texts = {
        7: [
          text(1, 'I\'ll eat my sandwich', mine: true),
          text(2, '👍 reacted to “sandwich text”'),
        ],
      };
    Future<void> fix() async {
      await tester.longPress(find.text('👍 reacted to “sandwich text”'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('This is a reaction'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pick the text it is for'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('I\'ll eat my sandwich'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Fixed.'), findsOneWidget);
    }

    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam'));
    await tester.pumpAndSettle();
    await fix();
    expect(api.links[7], hasLength(1));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(api.links[7], isEmpty);

    await tester.tap(find.text('Sam'));
    await tester.pumpAndSettle();
    await fix();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.textContaining('Fixed.'), findsNothing);
  });

  test('two of my reactions with the same words go on their own texts', () {
    final a = text(1, 'OK');
    final b = text(2, 'OK');
    final (shown, marks) = applyReactions(
      [
        a,
        b,
        text(3, 'Liked “OK”', mine: true),
        text(4, 'Liked “OK”', mine: true),
      ],
      {
        sentLinkKey('Liked “OK”', 10): ReactionLink(a.key, '👍', 10),
        sentLinkKey('Liked “OK”', 20): ReactionLink(b.key, '👍', 20),
      },
    );
    expect([for (final t in shown) t.id], [1, 2]);
    expect(marks[a.key], hasLength(1));
    expect(marks[b.key], hasLength(1));
  });

  test('an exact match wins over a newer, longer text', () {
    const quote = 'Can you pick up the kids at three';
    final exact = text(1, quote);
    final longer = text(2, '$quote and then go to the store?');
    final (_, marks) = applyReactions([
      exact,
      longer,
      text(3, 'Liked “$quote”'),
    ]);
    expect(marks.keys, [exact.key]);
  });

  test('"Loved a video" goes on the video, not on a newer picture', () {
    final video = text(1, '', parts: const [TextPart(5, 'video/mp4', 'v')]);
    final picture = text(2, '', parts: const [TextPart(6, 'image/jpeg', 'p')]);
    final (_, marks) = applyReactions([
      video,
      picture,
      text(3, 'Loved a video'),
    ]);
    expect(marks.keys, [video.key]);
  });

  test('a link to a text that is itself a hidden reaction is not used', () {
    final target = text(1, 'Dinner?');
    final r1 = text(2, 'Liked “Dinner?”');
    final r2 = text(3, 'odd ✨ “thing”');
    final (shown, _) = applyReactions(
      [target, r1, r2],
      {fixedLinkKey(r2): ReactionLink(r1.key, '✨')},
    );
    // r2 stays a text, so it is not lost.
    expect([for (final t in shown) t.id], [1, 3]);
  });

  final emojiList = parseEmojiList(
    File('assets/emoji/emoji.tsv').readAsStringSync(),
  );

  test('every emoji we can send is read back as that reaction', () {
    for (final choice in emojiList) {
      for (final emoji in [choice.emoji, ...choice.skinTones]) {
        final sent = parseReaction(reactionText(emoji, 'See you at six'));
        expect(sent?.emoji, emoji);
        expect(sent?.quote, 'See you at six');
        // Google Messages' own pattern.
        expect(parseReaction('$emoji to “Hi”')?.emoji, emoji);
      }
    }
  });

  test('the picker has a button for every group in the list', () {
    final listed = {for (final choice in emojiList) choice.group};
    expect({for (final group in emojiGroups) group.number}, listed);
  });

  test('emoji are found by the start of their words, or by themselves', () {
    List<String> found(String typed) => [
      for (final choice in searchEmoji(emojiList, typed)) choice.emoji,
    ];
    expect(found('Pizza'), contains('🍕'));
    expect(found('red hea'), contains('❤️'));
    expect(found('🍕'), ['🍕']);
    expect(found('👍🏽'), ['👍']);
    // "cat" is inside "education", but starts no word there.
    expect(found('cat'), isNot(contains('🎓')));
    expect(found('zzzz'), isEmpty);
  });

  Future<FakeTexts> openMoreEmoji(WidgetTester tester) async {
    final api = FakeTexts()
      ..missingEmoji.add('😀')
      ..texts = {
        7: [text(1, 'See you at six')],
      };
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.text('See you at six'));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('More emoji'));
    await tester.pumpAndSettle();
    return api;
  }

  testWidgets('More emoji: search, tap one, and it goes out as a reaction', (
    tester,
  ) async {
    final api = await openMoreEmoji(tester);
    expect(find.text('😃'), findsOneWidget);
    // This phone has no picture for it.
    expect(find.text('😀'), findsNothing);
    final searchBox = find.descendant(
      of: find.byType(EmojiPicker),
      matching: find.byType(TextField),
    );
    await tester.enterText(searchBox, 'pizza');
    await tester.pumpAndSettle();
    await tester.tap(find.text('🍕'));
    await tester.pumpAndSettle();
    expect(api.sent.single.$2, 'Reacted 🍕 to “See you at six”');
    expect(api.links[7]!.values.single, contains('|🍕|'));
  });

  testWidgets('More emoji: a group, and a skin tone by press and hold', (
    tester,
  ) async {
    final api = await openMoreEmoji(tester);
    await tester.tap(findTooltip('People'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('👋'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('👋🏽'));
    await tester.pumpAndSettle();
    expect(api.sent.single.$2, 'Reacted 👋🏽 to “See you at six”');
  });

  testWidgets('More emoji: going back sends nothing', (tester) async {
    final api = await openMoreEmoji(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(EmojiPicker), findsNothing);
    expect(api.sent, isEmpty);
  });
}
