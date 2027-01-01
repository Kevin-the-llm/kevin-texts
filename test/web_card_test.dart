import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/links.dart';
import 'package:kevintexts/secure_screens.dart';
import 'package:kevintexts/settings.dart';
import 'package:kevintexts/web_card.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show FakeKevin, app, now;
import 'links_test.dart' show samChat;
import 'secure_test.dart' show FakeSecure, chatOf, message;

const shop = 'https://shop.example/cakes';

// A whole PNG of one pixel.
final onePixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9Q'
  'DwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

FakeTexts textsWith(String words, {bool mine = false}) => FakeTexts()
  ..texts = {
    7: [text(1, words, mine: mine)],
  };

Widget secureChat(FakeKevin kevin, {bool private = false}) => app(
  SecureChatScreen(
    api: FakeSecure()
      ..all = {
        private ? '!private' : '!secure': [message('1', 'See $shop')],
      },
    texts: FakeTexts(),
    chat: private ? chatOf(private: true) : chatOf(kevinOn: true),
    kevin: kevin,
    now: now,
  ),
);

void main() {
  // Previews are kept for the app run, so also across tests.
  setUp(forgetWebsitePreviews);

  test('reads the server\'s answer', () {
    final preview = WebPreview.fromJson({
      'found': true,
      'title': ' Bake sale ',
      'description': 'Cakes',
      'picture': base64Encode(onePixel),
    })!;
    expect(preview.title, 'Bake sale');
    expect(preview.description, 'Cakes');
    expect(preview.picture, onePixel);
  });

  test('an answer it can\'t use gives no preview, or no picture', () {
    expect(WebPreview.fromJson({'found': false}), isNull);
    expect(WebPreview.fromJson({'found': true, 'title': ' '}), isNull);
    expect(WebPreview.fromJson('words'), isNull);
    final preview = WebPreview.fromJson({
      'found': true,
      'title': 'Bake sale',
      'picture': 'not base64!',
    });
    expect(preview!.picture, isNull);
  });

  testWidgets('a contact\'s link gets a preview, and a tap asks first', (
    tester,
  ) async {
    final api = textsWith('See $shop');
    final kevin = FakeKevin()
      ..website = WebPreview(
        title: 'Bake sale',
        description: 'Cakes and pies',
        picture: onePixel,
      );
    await tester.pumpWidget(samChat(api, kevin));
    await tester.pumpAndSettle();
    expect(kevin.peekedWebsites, [shop]);
    expect(find.text('Cakes and pies'), findsOneWidget);
    expect(find.text('shop.example'), findsOneWidget);
    expect(
      find.descendant(of: find.byType(WebCard), matching: find.byType(Image)),
      findsOneWidget,
    );
    await tester.tap(find.text('Bake sale'));
    await tester.pumpAndSettle();
    expect(find.text('Open this link?'), findsOneWidget);
    expect(api.opened, isEmpty);
  });

  testWidgets('a link is asked about once', (tester) async {
    final kevin = FakeKevin();
    for (var visit = 0; visit < 2; visit++) {
      await tester.pumpWidget(samChat(textsWith(shop), kevin));
      await tester.pumpAndSettle();
      expect(find.text('Bake sale'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
    expect(kevin.peekedWebsites, [shop]);
  });

  testWidgets('a link from an unknown number is never looked up', (
    tester,
  ) async {
    final kevin = FakeKevin();
    await tester.pumpWidget(samChat(textsWith(shop), kevin, named: false));
    await tester.pumpAndSettle();
    expect(kevin.peekedWebsites, isEmpty);
    expect(find.byType(WebCard), findsNothing);
  });

  testWidgets('words from a private chat are never looked up', (tester) async {
    final api = textsWith(shop, mine: true)
      ..settings[privateTextsKey(7)] = addPrivateMark(null, shop);
    final kevin = FakeKevin();
    await tester.pumpWidget(samChat(api, kevin));
    await tester.pumpAndSettle();
    expect(kevin.peekedWebsites, isEmpty);
  });

  testWidgets('a map link gets its place card only', (tester) async {
    const place = 'https://www.google.com/maps/place/Park/';
    final kevin = FakeKevin();
    await tester.pumpWidget(samChat(textsWith('$shop $place'), kevin));
    await tester.pumpAndSettle();
    expect(find.text('Park'), findsOneWidget);
    expect(kevin.peekedWebsites, isEmpty);
  });

  testWidgets('previews off in Settings: nothing is looked up', (tester) async {
    final api = textsWith(shop)..settings[websitePreviewsSetting] = 'off';
    final kevin = FakeKevin();
    await tester.pumpWidget(samChat(api, kevin));
    await tester.pumpAndSettle();
    expect(kevin.peekedWebsites, isEmpty);
    expect(find.text('Bake sale'), findsNothing);
  });

  testWidgets('with no preview, or away from home, there is no card', (
    tester,
  ) async {
    final kevin = FakeKevin()..now = KevinState.away;
    await tester.pumpWidget(samChat(textsWith(shop), kevin));
    await tester.pumpAndSettle();
    expect(find.text('shop.example'), findsNothing);

    // Home again: the link is asked about, and this website has no preview.
    await tester.pumpWidget(const SizedBox());
    kevin
      ..now = KevinState.home
      ..website = null;
    await tester.pumpWidget(samChat(textsWith(shop), kevin));
    await tester.pumpAndSettle();
    expect(kevin.peekedWebsites, [shop]);
    expect(find.text('shop.example'), findsNothing);
  });

  testWidgets('a secure chat gets a preview', (tester) async {
    final kevin = FakeKevin();
    await tester.pumpWidget(secureChat(kevin));
    await tester.pumpAndSettle();
    expect(kevin.peekedWebsites, [shop]);
    expect(find.text('Bake sale'), findsOneWidget);
  });

  testWidgets('a private chat never does', (tester) async {
    final kevin = FakeKevin();
    await tester.pumpWidget(secureChat(kevin, private: true));
    await tester.pumpAndSettle();
    expect(kevin.peekedWebsites, isEmpty);
    expect(find.byType(WebCard), findsNothing);
  });

  testWidgets('the switch in Settings turns previews off and drops them', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 8000);
    addTearDown(tester.view.reset);
    final api = textsWith(shop);
    final kevin = FakeKevin();
    await tester.pumpWidget(samChat(api, kevin));
    await tester.pumpAndSettle();
    expect(find.text('Bake sale'), findsOneWidget);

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
    await tester.tap(find.text('Website previews'));
    await tester.pumpAndSettle();
    expect(api.settings[websitePreviewsSetting], 'off');

    await tester.pumpWidget(samChat(api, kevin));
    await tester.pumpAndSettle();
    expect(find.text('Bake sale'), findsNothing);
  });
}
