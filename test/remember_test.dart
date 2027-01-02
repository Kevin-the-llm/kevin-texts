// Kevin's memory of texts: what goes to the inbox at home, and what never may.
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/kevin_demo.dart';
import 'package:kevintexts/memory_choice.dart';
import 'package:kevintexts/remember.dart';
import 'package:kevintexts/settings.dart';
import 'package:kevintexts/spam.dart' show spamKey;
import 'package:kevintexts/texts.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show FakeKevin, app;

final start = DateTime(2026, 7, 4, 10);

DateTime minutesAfterStart(int minutes) =>
    start.add(Duration(minutes: minutes));

/// A phone with chat 9 switched on at [start].
FakeTexts phone(List<TextMessage> texts) => FakeTexts()
  ..texts = {9: texts}
  ..settings.addAll({
    memorySinceSetting: '${start.millisecondsSinceEpoch}',
    memoryChatKey(9): MemoryMark.startingAt(start).saved,
  });

FakeKevin kevinWithInbox() => FakeKevin()..remembers = true;

/// The words of every item that went to the inbox.
String wordsSent(FakeKevin kevin) =>
    [for (final item in kevin.sentForMemory) item['text']].join('\n');

void main() {
  group('what goes to Kevin', () {
    test('only texts from after the chat was switched on, one time', () async {
      final api = phone([
        text(1, 'an old secret', date: minutesAfterStart(-5)),
        text(2, 'Camping Saturday at 4', date: minutesAfterStart(1)),
        text(3, 'I bring the tent', mine: true, date: minutesAfterStart(2)),
      ]);
      final kevin = kevinWithInbox();
      expect(await Remembering.run(api, kevin), isTrue);
      expect(await Remembering.run(api, kevin), isTrue);
      final item = kevin.sentForMemory.single;
      expect(item['source'], 'text');
      expect(item['written_by'], 'others');
      expect(item['change'], 'new');
      expect(
        item['source_id'],
        '9.s3.${minutesAfterStart(2).millisecondsSinceEpoch}',
      );
      expect(item['sent_at'], endsWith('Z'));
      expect(
        item['text'],
        'Text messages with Dana. "Me" is the person themselves.\n'
        'Dana: Camping Saturday at 4\n'
        'Me: I bring the tent',
      );
      expect(item['text_ids'], [
        's2.${minutesAfterStart(1).millisecondsSinceEpoch}',
        's3.${minutesAfterStart(2).millisecondsSinceEpoch}',
      ]);
    });

    test('a picture text in the second it was switched on still goes', () async {
      final api = phone([
        text(5, 'Dinner at 6', mms: true, date: start),
      ]);
      final since = start.add(const Duration(milliseconds: 700));
      api.settings[memoryChatKey(9)] = MemoryMark.startingAt(since).saved;
      final kevin = kevinWithInbox();
      await Remembering.run(api, kevin);
      expect(kevin.sentForMemory, hasLength(1));
    });

    test('a chat that is not switched on never goes', () async {
      final api = phone([text(1, 'hi', date: minutesAfterStart(1))]);
      api.settings.remove(memoryChatKey(9));
      final kevin = kevinWithInbox();
      expect(await Remembering.run(api, kevin), isTrue);
      expect(kevin.sentForMemory, isEmpty);
    });

    test('nothing goes while Kevin or his memory is off', () async {
      final kevin = kevinWithInbox();
      final texts = [text(1, 'hi', date: minutesAfterStart(1))];
      final kevinOff = phone(texts)..settings[kevinOffSetting] = 'on';
      final memoryOff = phone(texts)..settings.remove(memorySinceSetting);
      expect(await Remembering.run(kevinOff, kevin), isTrue);
      expect(await Remembering.run(memoryOff, kevin), isTrue);
      expect(kevin.sentForMemory, isEmpty);
    });

    test('a chat in spam never goes', () async {
      for (final mark in ['spam', 'confirmed', 'blocked']) {
        final api = phone([text(1, 'You won', date: minutesAfterStart(1))])
          ..settings[spamKey(9)] = mark;
        final kevin = kevinWithInbox();
        await Remembering.run(api, kevin);
        expect(kevin.sentForMemory, isEmpty, reason: mark);
      }
    });

    test('a text sent here from a private chat never goes', () async {
      final api = phone([
        text(1, 'my secret', mine: true, date: minutesAfterStart(1)),
        text(2, 'ok', date: minutesAfterStart(2)),
      ]);
      api.settings[privateTextsKey(9)] = addPrivateMark(null, 'my secret');
      final kevin = kevinWithInbox();
      await Remembering.run(api, kevin);
      expect(wordsSent(kevin), contains('ok'));
      expect(wordsSent(kevin), isNot(contains('secret')));
    });

    test('own texts too old to have a private mark never go', () async {
      final api = phone([
        for (var id = 1; id <= privateTextsKept + 1; id++)
          text(id, 'note $id.', mine: true, date: minutesAfterStart(id)),
      ]);
      final kevin = kevinWithInbox();
      await Remembering.run(api, kevin);
      expect(wordsSent(kevin), isNot(contains('note 1.')));
      expect(wordsSent(kevin), contains('note 2.'));
    });

    test('the demo never gets real texts', () async {
      final api = phone([text(1, 'hi', date: minutesAfterStart(1))]);
      final home = kevinWithInbox();
      await Remembering.run(api, KevinWithDemo(home));
      expect(home.sentForMemory, hasLength(1));
    });

    test('what was said just before goes along, from that day only', () async {
      final texts = [
        text(1, 'from yesterday', date: minutesAfterStart(1)),
        for (var id = 2; id <= memoryTextsBefore + 2; id++)
          text(id, 'line $id.', date: minutesAfterStart(24 * 60 + id)),
      ];
      final api = phone(texts);
      await Remembering.run(api, kevinWithInbox());
      texts.add(text(50, 'Sure, 7', date: minutesAfterStart(24 * 60 + 50)));
      final kevin = kevinWithInbox();
      await Remembering.run(api, kevin);
      final words = wordsSent(kevin);
      expect(words, endsWith('line 12.\nDana: Sure, 7'));
      expect(words, contains('line 3.'));
      expect(words, isNot(contains('line 2.')));
      expect(words, isNot(contains('yesterday')));
    });

    test('long texts from before never go without a new one', () async {
      final texts = [
        for (var id = 1; id <= memoryTextsBefore; id++)
          text(id, 'line $id. ${'x' * 600}', date: minutesAfterStart(id)),
      ];
      final api = phone(texts);
      await Remembering.run(api, kevinWithInbox());
      texts.add(text(50, 'Sure, 7', date: minutesAfterStart(50)));
      final kevin = kevinWithInbox();
      await Remembering.run(api, kevin);
      expect(kevin.sentForMemory, hasLength(1));
      expect(wordsSent(kevin), endsWith('Dana: Sure, 7'));
      expect(wordsSent(kevin), contains('line 10.'));
    });

    test('a new picture without words sends no old texts again', () async {
      final texts = [text(1, 'Bowling?', date: minutesAfterStart(1))];
      final api = phone(texts);
      await Remembering.run(api, kevinWithInbox());
      texts.add(text(2, '', date: minutesAfterStart(2)));
      final kevin = kevinWithInbox();
      await Remembering.run(api, kevin);
      expect(kevin.sentForMemory, isEmpty);
    });

    test('in a group each line has its writer', () async {
      final api = phone([
        text(1, 'Bring snacks', address: '5550101', date: start),
        text(2, 'I will', address: '+15550102', date: start),
      ])..memoryPeople = {'+15550101': 'Dana', '+15550102': 'Alex'};
      final kevin = kevinWithInbox();
      await Remembering.run(api, kevin);
      expect(wordsSent(kevin), contains('with Dana, Alex.'));
      expect(wordsSent(kevin), contains('Dana: Bring snacks'));
      expect(wordsSent(kevin), contains('Alex: I will'));
    });
  });

  group('the choice of chats', () {
    const dana = {'+15550101': 'Dana'};
    const stranger = {'+15550103': '+15550103'};

    /// A phone with one chat that nobody picked, and a choice made at [start].
    FakeTexts choosing(
      MemoryChoice choice,
      List<TextMessage> texts,
      Map<String, String> people,
    ) => phone(texts)
      ..memoryPeople = people
      ..settings.remove(memoryChatKey(9))
      ..settings[memoryRuleSetting] = MemoryRule.startingAt(
        choice,
        start,
      ).saved;

    Future<String> wordsAfterRun(FakeTexts api) async {
      final kevin = kevinWithInbox();
      expect(await Remembering.run(api, kevin), isTrue);
      return wordsSent(kevin);
    }

    test('decides which chats count without being picked', () async {
      final peopleOfChats = [
        dana,
        stranger,
        {...dana, ...stranger},
      ];
      const counts = {
        MemoryChoice.picked: [false, false, false],
        MemoryChoice.contacts: [true, false, true],
        MemoryChoice.groups: [false, false, true],
        MemoryChoice.all: [true, true, true],
      };
      for (final MapEntry(key: choice, value: expected) in counts.entries) {
        for (var place = 0; place < peopleOfChats.length; place++) {
          final people = peopleOfChats[place];
          final dinner = text(
            1,
            'Dinner at 7',
            address: people.keys.first,
            date: start,
          );
          final words = await wordsAfterRun(choosing(choice, [dinner], people));
          expect(
            words.contains('Dinner at 7'),
            expected[place],
            reason: '$choice, chat $place',
          );
        }
      }
    });

    test('only contacts: a group goes without what a stranger says', () async {
      final api = choosing(
        MemoryChoice.contacts,
        [
          text(1, 'Bowling tonight?', address: '5550101', date: start),
          text(2, 'My code is 42', address: '5550103', date: start),
          text(3, 'Liked “My code is 42”', address: '5550101', date: start),
          text(4, 'I am in', mine: true, date: start),
        ],
        {...dana, ...stranger},
      );
      final words = await wordsAfterRun(api);
      expect(words, contains('Dana: Bowling tonight?'));
      expect(words, contains('Me: I am in'));
      expect(words, isNot(contains('42')));
      expect(await wordsAfterRun(api), isEmpty);
    });

    test('only contacts: a chat picked before gets no exception', () async {
      final api = phone([text(1, 'hi', address: '5550103', date: start)])
        ..memoryPeople = stranger;
      api.settings[memoryRuleSetting] = 'contacts.0';
      expect(await wordsAfterRun(api), isEmpty);
    });

    test('nothing from before the choice goes', () async {
      final api = choosing(MemoryChoice.all, [
        text(1, 'old', date: minutesAfterStart(1)),
        text(2, 'new', date: minutesAfterStart(3)),
      ], dana);
      api.settings[memoryRuleSetting] = MemoryRule.startingAt(
        MemoryChoice.all,
        minutesAfterStart(2),
      ).saved;
      final words = await wordsAfterRun(api);
      expect(words, contains('new'));
      expect(words, isNot(contains('old')));
    });

    test('a chat that was taken out stays out', () async {
      final api = choosing(MemoryChoice.all, [text(1, 'hi', date: start)], dana);
      await changeChatMemory(api, 9, false);
      expect(await wordsAfterRun(api), isEmpty);
    });

    test('back to picked chats: one that only counted before is out', () async {
      final texts = [text(1, 'hi', date: start)];
      final api = choosing(MemoryChoice.all, texts, dana);
      expect(await wordsAfterRun(api), contains('hi'));
      api.settings.remove(memoryRuleSetting);
      texts.add(text(2, 'later', date: minutesAfterStart(1)));
      expect(await wordsAfterRun(api), isEmpty);
    });

    test('a choice that can not be read is the narrowest one', () {
      for (final saved in [null, '', 'all', 'all.x', 'some.5']) {
        expect(MemoryRule.parse(saved).choice, MemoryChoice.picked);
      }
    });
  });

  group('when it does not work', () {
    test('Kevin away: it runs again later, and nothing is lost', () async {
      final api = phone([text(1, 'hi', date: minutesAfterStart(1))]);
      final kevin = kevinWithInbox()..now = KevinState.away;
      expect(await Remembering.run(api, kevin), isFalse);
      kevin.now = KevinState.home;
      expect(await Remembering.run(api, kevin), isTrue);
      expect(kevin.sentForMemory, hasLength(1));
    });

    test('signed out: the next login has to turn it on again', () async {
      final api = phone([text(1, 'hi', date: minutesAfterStart(1))]);
      final kevin = kevinWithInbox()..now = KevinState.signedOut;
      expect(await Remembering.run(api, kevin), isTrue);
      expect(api.settings[memorySinceSetting], isNull);
    });

    test('turned off at home: this phone turns it off too', () async {
      final api = phone([text(1, 'hi', date: minutesAfterStart(1))]);
      final kevin = FakeKevin()..remembers = false;
      expect(await Remembering.run(api, kevin), isTrue);
      expect(api.settings[memorySinceSetting], isNull);
    });
  });

  test('texts are split by day and by length', () {
    final long = 'x' * 600;
    final sameDay = [
      for (var id = 1; id <= 10; id++)
        text(id, long, date: minutesAfterStart(id)),
    ];
    final nextDay = text(11, 'hi', date: start.add(const Duration(days: 1)));
    final pieces = inPieces([...sameDay, nextDay]);
    expect([for (final piece in pieces) piece.length], [7, 3, 1]);
  });

  test('a mark that can\'t be read is no mark', () {
    expect(MemoryMark.parse(null), isNull);
    expect(MemoryMark.parse('on'), isNull);
    expect(MemoryMark.parse('1.2'), isNull);
    expect(MemoryMark.parse('1.2.3')?.saved, '1.2.3');
  });

  group('the switches', () {
    Future<void> openSettings(
      WidgetTester tester,
      FakeTexts api,
      FakeKevin kevin,
    ) async {
      await tester.pumpWidget(
        app(
          SettingsScreen(
            api: api,
            kevin: kevin,
            onOwnNumber: () async {},
            onArchived: () {},
            onSpam: () {},
            onStarred: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> openMenu(
      WidgetTester tester,
      FakeTexts api, {
      ChatKind kind = ChatKind.plain,
    }) async {
      await tester.pumpWidget(
        app(
          ChatScreen(
            api: api,
            kevin: FakeKevin(),
            kind: kind,
            threadId: 9,
            title: 'Dana',
            addresses: const ['+15550199'],
            names: const ['Dana'],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
    }

    final memorySwitch = find.byKey(const Key('memory-switch'));

    testWidgets('Settings: off at first, and turning it on asks', (
      tester,
    ) async {
      final api = FakeTexts();
      final kevin = FakeKevin()..remembers = false;
      await openSettings(tester, api, kevin);
      await tester.scrollUntilVisible(memorySwitch, 100);
      await tester.ensureVisible(memorySwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(memorySwitch).value, isFalse);
      await tester.tap(memorySwitch);
      await tester.pumpAndSettle();
      expect(kevin.remembers, isFalse);
      await tester.tap(find.text('Turn on'));
      await tester.pumpAndSettle();
      expect(kevin.remembers, isTrue);
      expect(api.settings[memorySinceSetting], isNotNull);
      expect(tester.widget<SwitchListTile>(memorySwitch).value, isTrue);
      await tester.tap(memorySwitch);
      await tester.pumpAndSettle();
      expect(kevin.remembers, isFalse);
      expect(api.settings[memorySinceSetting], isNull);
    });

    testWidgets('Settings: the choice of chats shows while it is on', (
      tester,
    ) async {
      final api = phone([]);
      await openSettings(tester, api, kevinWithInbox());
      final choice = find.byKey(const Key('memory-chats'));
      await tester.scrollUntilVisible(choice, 100);
      expect(find.textContaining('Only chats I pick'), findsOneWidget);
      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Only people in my contacts'));
      await tester.pumpAndSettle();
      final rule = MemoryRule.parse(api.settings[memoryRuleSetting]);
      expect(rule.choice, MemoryChoice.contacts);
      expect(rule.since, greaterThan(0));
      expect(find.textContaining('Only people in my contacts'), findsOneWidget);
    });

    testWidgets('a chat: the menu takes it out of a wider choice', (
      tester,
    ) async {
      final api = phone([])..settings.remove(memoryChatKey(9));
      api.settings[memoryRuleSetting] = 'contacts.5';
      await openMenu(tester, api);
      expect(find.byIcon(Icons.check), findsOneWidget);
      await tester.tap(find.text('Kevin remembers this chat'));
      await tester.pumpAndSettle();
      expect(api.settings[memoryChatKey(9)], memoryChatOff);
    });

    testWidgets('a chat: no line in the menu when the choice leaves it out', (
      tester,
    ) async {
      final api = phone([])..settings[memoryRuleSetting] = 'groups.5';
      await openMenu(tester, api);
      expect(find.text('Kevin remembers this chat'), findsNothing);
    });

    testWidgets('Settings: off holds on this phone when Kevin is away', (
      tester,
    ) async {
      final api = phone([]);
      final kevin = kevinWithInbox()..now = KevinState.away;
      await openSettings(tester, api, kevin);
      await tester.scrollUntilVisible(memorySwitch, 100);
      await tester.ensureVisible(memorySwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(memorySwitch).value, isTrue);
      await tester.tap(memorySwitch);
      await tester.pumpAndSettle();
      expect(api.settings[memorySinceSetting], isNull);
      expect(tester.widget<SwitchListTile>(memorySwitch).value, isFalse);
      expect(find.textContaining('Off on this phone.'), findsOneWidget);
    });

    testWidgets('Settings: only a real sign-out turns the memory off', (
      tester,
    ) async {
      final api = phone([]);
      await openSettings(tester, api, kevinWithInbox());
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.settings[memorySinceSetting], isNotNull);
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
      await tester.pumpAndSettle();
      expect(api.settings[memorySinceSetting], isNull);
    });

    testWidgets('Settings: no switch when the server has no inbox', (
      tester,
    ) async {
      await openSettings(tester, FakeTexts(), FakeKevin());
      expect(memorySwitch, findsNothing);
    });

    testWidgets('a chat: the menu switches it on after a yes, and off', (
      tester,
    ) async {
      final api = phone([])..settings.remove(memoryChatKey(9));
      await openMenu(tester, api);
      await tester.tap(find.text('Kevin remembers this chat'));
      await tester.pumpAndSettle();
      expect(api.settings[memoryChatKey(9)], isNull);
      await tester.tap(find.text('Let him'));
      await tester.pumpAndSettle();
      expect(MemoryMark.parse(api.settings[memoryChatKey(9)]), isNotNull);
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kevin remembers this chat').last);
      await tester.pumpAndSettle();
      expect(api.settings[memoryChatKey(9)], isNull);
    });

    testWidgets('a chat: the menu has no such line while the memory is off', (
      tester,
    ) async {
      await openMenu(tester, FakeTexts());
      expect(find.text('Mark as spam'), findsOneWidget);
      expect(find.text('Kevin remembers this chat'), findsNothing);
    });
  });
}
