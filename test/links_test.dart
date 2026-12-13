import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/kevin_api.dart';
import 'package:kevintexts/links.dart';
import 'package:kevintexts/reactions.dart';
import 'package:kevintexts/secure_screens.dart';
import 'package:kevintexts/texts.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show FakeKevin, app, now;
import 'secure_test.dart' show FakeSecure, chatOf, message;
import 'tooltip_finder.dart';

const short = 'https://maps.app.goo.gl/AbCdEfGhIjKlMnOp7?g_st=ac';

/// A plain chat with Sam. [named]: Sam is a saved contact.
Widget samChat(FakeTexts api, FakeKevin? kevin, {bool named = true}) => app(
  ChatScreen(
    api: api,
    kind: ChatKind.plain,
    threadId: 7,
    title: 'Sam',
    addresses: const ['+15550107'],
    names: [named ? 'Sam' : '+15550107'],
    kevin: kevin,
    now: now,
  ),
);

void main() {
  group('findLinks', () {
    test('finds web links and cuts ending marks', () {
      final links = findLinks('See https://x.com/a. And www.y.org/b, ok?');
      expect(
        [for (final l in links) l.url],
        ['https://x.com/a', 'https://www.y.org/b'],
      );
    });

    test('keeps a ")" that belongs to the link', () {
      final words =
          '(see https://en.wikipedia.org/wiki/Springfield_(Illinois))';
      expect(
        findLinks(words).single.url,
        'https://en.wikipedia.org/wiki/Springfield_(Illinois)',
      );
      expect(findLinks('(at https://x.com/a)').single.url, 'https://x.com/a');
    });

    test('a link stops at a backslash, so the shown host is the real one', () {
      final link = findLinks(r'https://good.com\@evil.com/').single;
      expect(link.url, 'https://good.com');
      expect(Uri.parse(link.url).host, 'good.com');
    });

    test('two links joined by a comma are two links', () {
      final links = findLinks('x https://x.com,https://y.com');
      expect(
        [for (final l in links) l.url],
        ['https://x.com', 'https://y.com'],
      );
      // A link inside a link's query stays part of it.
      const inner = 'https://a.com/go?u=https://b.com';
      expect(findLinks(inner).single.url, inner);
    });

    test('a comma in the host ends the link there', () {
      expect(findLinks('https://a.com,thanks').single.url, 'https://a.com');
      expect(
        [for (final l in findLinks('www.a.com,www.b.com')) l.url],
        ['https://www.a.com', 'https://www.b.com'],
      );
      // In the path a comma stays part of the link.
      const path = 'https://a.com/x,y';
      expect(findLinks(path).single.url, path);
    });

    test('a comma outside the host never cuts the link', () {
      const user = 'https://a,b@c.com/x';
      expect(findLinks(user).single.url, user);
      const query = 'https://a.com/share?sites=x.com,www.b.com';
      expect(findLinks(query).single.url, query);
      const inQuery = 'https://a.com/go?u=x,https://b.com';
      expect(findLinks(inQuery).single.url, inQuery);
      expect(
        findLinks('www.example.com,thanks?next=https://a.com').first.url,
        'https://www.example.com',
      );
    });

    test('a text with very many links stays quick', () {
      // Each took seconds before (some 10 s); a wide limit keeps a slow CI
      // machine from failing it by chance.
      final spaced = List.filled(4500, 'https://a.com').join(' ');
      final joined = List.filled(6000, 'www.a.com').join(',');
      final clock = Stopwatch()..start();
      expect(findLinks(spaced), hasLength(maxLinksInText));
      expect(findLinks(joined), hasLength(maxLinksInText));
      expect(findLinks(List.filled(13000, 'www.').join(',')), isEmpty);
      expect(findLinks(List.filled(6500, 'https://x').join(',')), isEmpty);
      expect(findLinks('https://a.com${')' * 65000}'), hasLength(1));
      expect(clock.elapsedMilliseconds, lessThan(2000));
      expect(findLinks('https://a.com${')' * 9}').single.url, 'https://a.com');
    });

    test('the same text twice is found once', () {
      final words = List.filled(13000, 'www.').join(',');
      findLinks(words);
      final clock = Stopwatch()..start();
      expect(identical(findLinks(words), findLinks(words)), isTrue);
      expect(clock.elapsedMilliseconds, lessThan(20));
    });

    test('underscores and IPv6 hosts are links', () {
      const under = 'https://my_site.example.com/a';
      expect(findLinks(under).single.url, under);
      const six = 'http://[fd00::5]:8123/';
      expect(findLinks('see $six now').single.url, six);
    });

    test('a host with odd marks is not a link', () {
      expect(findLinks('https://x.com,y/').single.url, 'https://x.com');
      expect(findLinks(r'https://x.com|y.com/'), isEmpty);
    });

    test('letters from another alphabet are told apart', () {
      final link = findLinks('see https://\u0430pple.com/x').single;
      expect(hasForeignLetters(Uri.parse(link.url).host), isTrue);
      expect(hasForeignLetters('apple.com'), isFalse);
    });

    test('no link in plain words or a bare scheme', () {
      expect(findLinks('call me at 5pm. ok.'), isEmpty);
      expect(findLinks('https:// nothing'), isEmpty);
      expect(findLinks('javascript:alert(1)'), isEmpty);
    });

    test("a ' inside a link stays, a ' at its end goes", () {
      const place = "https://www.google.com/maps/place/Sam's+Books/@39.8,-89.6";
      expect(findLinks('Here $place now').single.url, place);
      expect(findLinks("'https://x.com/a'").single.url, 'https://x.com/a');
    });

    test('the link place in the words', () {
      const words = 'Here: maps.google.com no, https://a.com';
      final link = findLinks(words).single;
      expect(words.substring(link.start, link.end), 'https://a.com');
    });
  });

  group('readMapLink', () {
    test('a short Google Maps link needs a look-up', () {
      expect(readMapLink(short).$1, MapLinkKind.short);
      expect(readMapLink('https://goo.gl/maps/AbC').$1, MapLinkKind.short);
      expect(readMapLink('https://goo.gl/AbC').$1, MapLinkKind.none);
    });

    test('a full Google Maps link has the place', () {
      final (kind, place) = readMapLink(
        "https://www.google.com/maps/place/Sam's+Books+And+Games,+613+S+Main+St,"
        '+Springfield,+IL+62701/@39.8,-89.6,17z/data=!3d39.81!4d-89.61',
      );
      expect(kind, MapLinkKind.known);
      expect(place!.name, "Sam's Books And Games");
      expect(place.address, '613 S Main St, Springfield, IL 62701');
      expect((place.lat, place.lng), (39.81, -89.61));
    });

    test('a name may start with a number', () {
      final place = readMapLink(
        'https://www.google.com/maps/place/7-Eleven,+123+Main+St,+Springfield/',
      ).$2!;
      expect(place.name, '7-Eleven');
      expect(place.address, '123 Main St, Springfield');
      final street = readMapLink(
        'https://www.google.com/maps/place/613+S+Main+St,+Springfield,+IL/',
      ).$2!;
      expect(street.name, '613 S Main St, Springfield, IL');
      expect(street.address, '');
    });

    test('an Apple Maps link has the place', () {
      final (kind, place) = readMapLink(
        'https://maps.apple.com/?q=Library&address=1+Main+St&ll=39.8,-89.6',
      );
      expect(kind, MapLinkKind.known);
      expect(place!.name, 'Library');
      expect(place.address, '1 Main St');
      expect(
        place.geoLink(),
        'geo:39.8,-89.6?q=39.8,-89.6(Library%2C+1+Main+St)',
      );
    });

    test('other links are not map links', () {
      expect(readMapLink('https://x.com/maps/place/a').$1, MapLinkKind.none);
      expect(readMapLink('http://maps.app.goo.gl/a').$1, MapLinkKind.none);
      expect(
        readMapLink('https://www.google.com/search?q=a').$1,
        MapLinkKind.none,
      );
    });

    test('a place with no spot opens any maps app by its words', () {
      const place = MapPlace(name: "Sam's", address: '613 S Main St');
      expect(place.geoLink(), 'geo:0,0?q=Sam%27s%2C+613+S+Main+St');
    });

    test('the server answer', () {
      expect(MapPlace.fromJson({'found': false}), isNull);
      expect(MapPlace.fromJson('a web page'), isNull);
      final place = MapPlace.fromJson({
        'found': true,
        'name': 'Park',
        'address': '',
        'lat': 41,
        'lng': null,
      });
      expect(place!.name, 'Park');
      expect(place.lat, 41.0);
    });
  });

  test('the link-peek address comes from the chat server\'s list', () {
    expect(
      linksAddress({'version': 1, 'links': 'https://links.example.com/'}),
      'https://links.example.com',
    );
  });

  test('no listed address means no link-peek, never a guess', () {
    expect(linksAddress({'version': 1}), isNull);
    expect(linksAddress('a web page'), isNull);
    expect(linksAddress({'links': 'http://links.example.com'}), isNull);
    expect(
      linksAddress({'links': 'https://a.example.com@b.example.com'}),
      isNull,
    );
    expect(linksAddress({'links': 7}), isNull);
  });

  test('the secure chat address comes from the chat server\'s list', () {
    expect(
      secureAddress({'version': 1, 'secure': 'https://secure.example.com/'}),
      'https://secure.example.com',
    );
    expect(secureAddress({'version': 1}), isNull);
    expect(secureAddress({'secure': 'http://secure.example.com'}), isNull);
  });

  testWidgets('a tap on a link asks first, then opens it', (tester) async {
    final api = FakeTexts()
      ..texts = {
        7: [text(1, 'Look at https://example.com/a now')],
      };
    await tester.pumpWidget(samChat(api, null));
    await tester.pumpAndSettle();
    await tester.tapOnText(find.textRange.ofSubstring('https://example.com/a'));
    await tester.pumpAndSettle();
    expect(find.text('Open this link?'), findsOneWidget);
    expect(find.text('example.com'), findsOneWidget);
    expect(api.opened, isEmpty);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(api.opened, ['https://example.com/a']);
  });

  testWidgets('the sheet warns about letters from another alphabet', (
    tester,
  ) async {
    final api = FakeTexts()
      ..texts = {
        7: [text(1, 'see https://\u0430pple.com/x')],
      };
    await tester.pumpWidget(samChat(api, null));
    await tester.pumpAndSettle();
    await tester.tapOnText(find.textRange.ofSubstring('pple.com/x'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('letters from another alphabet'),
      findsOneWidget,
    );
  });

  testWidgets('in a secure chat, BACK first clears selected words', (
    tester,
  ) async {
    final secure = FakeSecure()
      ..all = {
        '!secure': [message('1', 'Select these words please')],
      };
    final texts = FakeTexts();
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SecureChatScreen(
                  api: secure,
                  texts: texts,
                  chat: chatOf(),
                  now: now,
                ),
              ),
            ),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.longPress(find.textContaining('Select these'));
    await tester.pumpAndSettle();
    expect(find.text('Copy'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    // Still in the chat, and the words are no longer selected.
    expect(find.textContaining('Select these'), findsOneWidget);
    expect(find.text('Copy'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('go'), findsOneWidget);
  });

  testWidgets('a link nothing can open says so', (tester) async {
    final api = FakeTexts()
      ..openGives = false
      ..texts = {
        7: [text(1, 'https://example.com')],
      };
    await tester.pumpWidget(samChat(api, null));
    await tester.pumpAndSettle();
    await tester.tapOnText(find.textRange.ofSubstring('https://example.com'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(
      find.text('No app on this phone can open this link.'),
      findsOneWidget,
    );
    // The note floats above the text box, so Send stays in reach.
    final note = tester.getRect(
      find.text('No app on this phone can open this link.'),
    );
    final box = tester.getRect(find.byType(TextField).last);
    expect(note.bottom, lessThanOrEqualTo(box.top + 1));
  });

  testWidgets('a contact\'s short map link gets a place card', (tester) async {
    final api = FakeTexts()
      ..texts = {
        7: [text(1, 'Meet here $short')],
      };
    final kevin = FakeKevin();
    await tester.pumpWidget(samChat(api, kevin));
    await tester.pumpAndSettle();
    expect(kevin.peeked, [short]);
    expect(kevin.asked, isEmpty);
    expect(find.text('Park'), findsOneWidget);
    expect(find.text('1 Main St'), findsOneWidget);
    await tester.tap(find.text('Directions'));
    await tester.pumpAndSettle();
    expect(api.opened, ['geo:0,0?q=Park%2C+1+Main+St']);
  });

  testWidgets('a map link from an unknown number is never looked up', (
    tester,
  ) async {
    final api = FakeTexts()
      ..texts = {
        7: [text(1, 'Prize here $short')],
      };
    final kevin = FakeKevin();
    await tester.pumpWidget(samChat(api, kevin, named: false));
    await tester.pumpAndSettle();
    expect(kevin.peeked, isEmpty);
    expect(find.text('Google Maps place'), findsOneWidget);
    // The plain card asks before it opens the link.
    await tester.tap(find.text('Google Maps place'));
    await tester.pumpAndSettle();
    expect(find.text('Open this link?'), findsOneWidget);
  });

  testWidgets('with no Kevin (Kevin off in Settings) a map link is never '
      'looked up', (tester) async {
    final api = FakeTexts()
      ..texts = {
        7: [text(1, short)],
      };
    await tester.pumpWidget(samChat(api, null));
    await tester.pumpAndSettle();
    expect(find.text('Google Maps place'), findsOneWidget);
  });

  testWidgets('words that came from a private chat are never looked up', (
    tester,
  ) async {
    final link = '$short&p=1';
    final api = FakeTexts()
      ..settings[privateTextsKey(7)] = addPrivateMark(null, 'Here $link')
      ..texts = {
        7: [text(1, 'Here $link', mine: true)],
      };
    final kevin = FakeKevin();
    await tester.pumpWidget(samChat(api, kevin));
    await tester.pumpAndSettle();
    expect(kevin.peeked, isEmpty);
    expect(find.text('Google Maps place'), findsOneWidget);
  });

  testWidgets('a visit with Kevin off for words from a private chat looks '
      'nothing up', (tester) async {
    final api = FakeTexts()
      ..texts = {
        7: [text(1, '$short&o=1')],
      };
    final kevin = FakeKevin();
    await tester.pumpWidget(
      app(
        ChatScreen(
          api: api,
          kind: ChatKind.plain,
          threadId: 7,
          title: 'Sam',
          addresses: const ['+15550107'],
          names: const ['Sam'],
          kevin: kevin,
          kevinOff: true,
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(kevin.peeked, isEmpty);
  });

  testWidgets('my own older texts are never looked up: their private mark '
      'may be gone', (tester) async {
    final old = '$short&old=1', recent = '$short&new=1';
    final api = FakeTexts()
      ..texts = {
        7: [
          text(1, 'Here $old', mine: true),
          for (var i = 2; i < privateTextsKept + 2; i++)
            text(i, 'ok $i', mine: true),
          text(privateTextsKept + 2, 'And $recent', mine: true),
        ],
      };
    final kevin = FakeKevin();
    await tester.pumpWidget(samChat(api, kevin));
    await tester.pumpAndSettle();
    // The list may not draw the oldest text: scroll to it.
    await tester.dragUntilVisible(
      find.textContaining('&old=1'),
      find.byType(ListView),
      const Offset(0, 300),
    );
    await tester.pumpAndSettle();
    expect(kevin.peeked, [recent]);
  });

  testWidgets('a resent text keeps away from Kevin if it may have come '
      'from a private chat', (tester) async {
    final body = 'Here $short&retry=1';
    final api = FakeTexts()
      ..texts = {
        7: [
          text(1, body, mine: true, state: TextState.failed),
          for (var i = 2; i < privateTextsKept + 2; i++)
            text(i, 'ok $i', mine: true),
        ],
      };
    await tester.pumpWidget(samChat(api, FakeKevin()));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text('Not sent. Tap to send again.'),
      find.byType(ListView),
      const Offset(0, 300),
    );
    await tester.tap(find.text('Not sent. Tap to send again.'));
    await tester.pumpAndSettle();
    expect(api.sent, [('+15550107', body)]);
    final marks = readPrivateMarks(api.settings[privateTextsKey(7)]);
    expect(marks, contains(privateTextMark(body)));
  });

  testWidgets('a resent new text with no private mark gets none', (
    tester,
  ) async {
    final api = FakeTexts()
      ..texts = {
        7: [text(1, 'Did not go', mine: true, state: TextState.failed)],
      };
    await tester.pumpWidget(samChat(api, FakeKevin()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not sent. Tap to send again.'));
    await tester.pumpAndSettle();
    expect(api.sent, [('+15550107', 'Did not go')]);
    expect(api.settings[privateTextsKey(7)], isNull);
  });

  testWidgets('a reaction to words from a private chat is marked too', (
    tester,
  ) async {
    const body = 'Meet at the park';
    final api = FakeTexts()
      ..settings[privateTextsKey(7)] = addPrivateMark(null, body)
      ..texts = {
        7: [text(1, body, mine: true)],
      };
    await tester.pumpWidget(samChat(api, FakeKevin()));
    await tester.pumpAndSettle();
    await tester.longPress(find.text(body));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('React with 👍'));
    await tester.pumpAndSettle();
    final reaction = reactionText('👍', body);
    expect(api.sent, [('+15550107', reaction)]);
    final marks = readPrivateMarks(api.settings[privateTextsKey(7)]);
    expect(marks, contains(privateTextMark(reaction)));
  });

  testWidgets('a reaction to a contact\'s text gets no mark', (tester) async {
    final api = FakeTexts()
      ..texts = {
        7: [text(1, 'See you at six')],
      };
    await tester.pumpWidget(samChat(api, FakeKevin()));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('See you at six'));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('React with 👍'));
    await tester.pumpAndSettle();
    expect(api.sent, hasLength(1));
    expect(api.settings[privateTextsKey(7)], isNull);
  });

  testWidgets('a resent marked text moves its mark to the newest end, so '
      'it is kept longer', (tester) async {
    const body = 'From the private chat';
    // Its mark is the oldest of the 50 kept: one more mark would drop it.
    var saved = addPrivateMark(null, body);
    for (var i = 1; i < privateTextsKept; i++) {
      saved = addPrivateMark(saved, 'other $i');
    }
    final api = FakeTexts()
      ..settings[privateTextsKey(7)] = saved
      ..texts = {
        7: [text(1, body, mine: true, state: TextState.failed)],
      };
    await tester.pumpWidget(samChat(api, FakeKevin()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not sent. Tap to send again.'));
    await tester.pumpAndSettle();
    expect(api.sent, [('+15550107', body)]);
    expect(api.settings[privateTextsKey(7)], endsWith(privateTextMark(body)));
  });

  testWidgets('a reaction when the marks can\'t be read is marked', (
    tester,
  ) async {
    const body = 'Meet at the park';
    final api = FakeTexts()
      ..texts = {
        7: [text(1, body, mine: true)],
      };
    api.failReadsOf[privateTextsKey(7)] = 1;
    await tester.pumpWidget(samChat(api, FakeKevin()));
    await tester.pumpAndSettle();
    await tester.longPress(find.text(body));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('React with 👍'));
    await tester.pumpAndSettle();
    final reaction = reactionText('👍', body);
    expect(api.sent, [('+15550107', reaction)]);
    final marks = readPrivateMarks(api.settings[privateTextsKey(7)]);
    expect(marks, contains(privateTextMark(reaction)));
  });

  testWidgets('a map link in a private chat is never looked up, and its '
      'link still opens', (tester) async {
    final secure = FakeSecure()
      ..all = {
        '!private': [message('1', 'Here $short')],
      };
    final kevin = FakeKevin();
    final texts = FakeTexts();
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: secure,
          texts: texts,
          chat: chatOf(private: true),
          kevin: kevin,
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(kevin.peeked, isEmpty);
    expect(find.text('Google Maps place'), findsOneWidget);
    await tester.tapOnText(find.textRange.ofSubstring(short));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(texts.opened, [short]);
  });

  testWidgets('a secure chat gets the place card', (tester) async {
    final secure = FakeSecure()
      ..all = {
        // Its own link: places are kept for the app run, across tests too.
        '!secure': [message('1', 'Here $short&s=1')],
      };
    final kevin = FakeKevin();
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: secure,
          texts: FakeTexts(),
          chat: chatOf(kevinOn: true),
          kevin: kevin,
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(kevin.peeked, ['$short&s=1']);
    expect(find.text('Park'), findsOneWidget);
  });

  testWidgets('away from home the card stays plain', (tester) async {
    final api = FakeTexts()
      ..texts = {
        7: [text(1, '$short?away=1')],
      };
    final kevin = FakeKevin()..now = KevinState.away;
    await tester.pumpWidget(samChat(api, kevin));
    await tester.pumpAndSettle();
    expect(find.text('Google Maps place'), findsOneWidget);
  });
}
