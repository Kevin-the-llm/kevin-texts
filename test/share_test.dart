import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart' show ChatKind;
import 'package:kevintexts/look.dart';
import 'package:kevintexts/parts.dart';
import 'package:kevintexts/secure.dart';
import 'package:kevintexts/share.dart';
import 'package:kevintexts/spam.dart';
import 'package:kevintexts/texts.dart';

import 'fake_texts.dart';
import 'secure_test.dart' show FakeSecure;
import 'tooltip_finder.dart';

DateTime now() => DateTime(2026, 11, 28, 17, 30);

Widget app(Widget home) =>
    MaterialApp(theme: kevinTheme(Brightness.light), home: home);

ChatThread thread(int id, String name, {DateTime? date}) => ChatThread(
  id: id,
  date: date ?? DateTime(2026, 11, 28, 9),
  addresses: ['+1555010$id'],
  names: [name],
  snippet: 'Hi',
  unread: 0,
);

SecureChat secureChat(String id, String name) => SecureChat(
  id: id,
  members: ['@$name:example.com'],
  names: [name],
  name: null,
  date: DateTime(2026, 11, 28, 8),
  snippet: 'Hello',
  unread: 0,
  private: false,
);

/// A tiny picture (one grey pixel, PNG), for the screen.
final pixel = Uint8List.fromList(const [
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x00,
  0x00,
  0x00,
  0x00,
  0x3A,
  0x7E,
  0x9B,
  0x55,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x08,
  0xD7,
  0x63,
  0x68,
  0x00,
  0x00,
  0x00,
  0x82,
  0x00,
  0x81,
  0xDD,
  0x43,
  0x6A,
  0xF4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

void main() {
  test('a share from the share menu is read with its pictures', () {
    final share = Launch.fromMap({
      'share': true,
      'thread': 7,
      'body': 'https://a.example',
      'pictures': [
        {'token': 3, 'small': pixel},
        {'token': 'bad', 'small': pixel},
      ],
      'videos': 1,
      'failed': 0,
      'more': 2,
    })!;
    expect(share.share, isTrue);
    expect(share.threadId, 7);
    expect(share.body, 'https://a.example');
    expect([for (final p in share.pictures) p.token], [3]);
    expect(share.videos, 1);
    expect(share.more, 2);
    // A share with nothing usable is still a share, so the app can say so.
    final empty = Launch.fromMap(const {'share': true, 'videos': 2})!;
    expect(empty.share, isTrue);
    expect(shareIsEmpty(empty), isTrue);
  });

  test('the note says what was left out of a share', () {
    expect(shareNote(const Launch(share: true, body: 'hi')), isNull);
    expect(
      shareNote(const Launch(share: true, videos: 1)),
      'A text holds one video. The others were left out.',
    );
    expect(
      shareNote(const Launch(share: true, videos: 2, failed: 3)),
      'A text holds one video. The others were left out. 3 files did not work.',
    );
    expect(
      shareNote(const Launch(share: true, more: 1, failed: 1)),
      'A text holds 5 pictures. The others were left out. One file did not work.',
    );
  });

  test('a share never offers an archived chat', () {
    final rows = shareRows(
      [thread(1, 'Sam'), thread(2, 'Spam Co')],
      [secureChat('!a:example.com', 'Robin')],
      {'t:2': spamArchived},
      '',
    );
    expect(
      [for (final r in rows) r is ChatThread ? r.title : 'secure'],
      ['Sam', 'secure'],
    );
    expect(shareRows([thread(1, 'Sam')], const [], const {}, 'rob'), isEmpty);
  });

  testWidgets('a shared link waits in the chat the person picks', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [thread(7, 'Sam Ortiz'), thread(8, 'Mom')]
      ..launch = const Launch(share: true, body: 'https://a.example');
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('Share to'), findsOneWidget);
    await tester.tap(find.text('Mom'));
    await tester.pumpAndSettle();
    expect(api.openThread, 8);
    expect(find.widgetWithText(TextField, 'https://a.example'), findsOneWidget);
    // Nothing is sent until the person taps Send.
    expect(api.sent, isEmpty);
  });

  testWidgets('a chat face in the share menu opens that chat at once', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [thread(7, 'Sam Ortiz'), thread(8, 'Mom')]
      ..launch = Launch(share: true, threadId: 7, pictures: [Picked(4, pixel)]);
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('Share to'), findsNothing);
    expect(api.openThread, 7);
    await tester.tap(find.bySemanticsLabel('Send'));
    await tester.pumpAndSettle();
    expect(api.sentPictures, [
      [4],
    ]);
  });

  testWidgets('the share list has every chat, not only the newest', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [
        for (var i = 1; i <= 40; i++)
          thread(i, 'Person $i', date: DateTime(2026, 11, 28, 9, 60 - i)),
      ]
      ..fullListWaits = Completer<void>();
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pump();
    await tester.pump();
    // Only the quick list (the newest 30) is on the screen now.
    expect(api.listAsked.first, isNotNull);
    api.launch = const Launch(share: true, body: 'hi');
    api.launchNow();
    await tester.pump();
    api.fullListWaits!.complete();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Person 40');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Person 40').last);
    await tester.pumpAndSettle();
    expect(api.openThread, 40);
  });

  testWidgets('a share of words offers the secure chats too', (tester) async {
    final secure = FakeSecure()..list = [secureChat('!a:example.com', 'Robin')];
    final api = FakeTexts()
      ..threadList = [thread(7, 'Sam Ortiz')]
      ..launch = const Launch(share: true, body: 'hi');
    await tester.pumpWidget(
      app(ChatListScreen(api: api, secure: secure, now: now)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Share to'), findsOneWidget);
    expect(find.text('Robin'), findsOneWidget);
    expect(find.text('Secure chat'), findsOneWidget);
  });

  testWidgets('a face of an archived chat asks which chat', (tester) async {
    final api = FakeTexts()
      ..threadList = [thread(7, 'Spam Co'), thread(8, 'Mom')]
      ..launch = const Launch(share: true, threadId: 7, body: 'hi');
    api.archive['t:7'] = spamArchived;
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('Share to'), findsOneWidget);
    expect(find.text('Spam Co'), findsNothing);
  });

  test('a share into a chat with a draft keeps the draft first', () {
    final a = Picked(1, pixel), b = Picked(2, pixel), c = Picked(3, pixel);
    final kept = mergeDraft(UnsentDraft('mine', [a]), 'shared', [b]);
    expect(kept.words, 'mine\nshared');
    expect([for (final p in kept.pictures) p.token], [1, 2]);
    expect(mergeDraft(null, 'shared', const []).words, 'shared');
    expect(
      mergeDraft(const UnsentDraft(' ', []), 'shared', const []).words,
      'shared',
    );
    expect(
      mergeDraft(const UnsentDraft('mine', []), null, const []).words,
      'mine',
    );
    final full = mergeDraft(UnsentDraft('', [a, b, c]), null, [
      Picked(4, pixel),
      Picked(5, pixel),
      Picked(6, pixel),
    ]);
    expect([for (final p in full.pictures) p.token], [1, 2, 3, 4, 5]);
    expect([for (final p in full.left) p.token], [6]);
  });

  testWidgets('a share into the open chat keeps the words typed there', (
    tester,
  ) async {
    final api = FakeTexts()..threadList = [thread(7, 'Sam Ortiz')];
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam Ortiz'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'MYOWNWORDS');
    api.launch = const Launch(share: true, body: 'https://a.example');
    api.launchNow();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sam Ortiz').last);
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(TextField, 'MYOWNWORDS\nhttps://a.example'),
      findsOneWidget,
    );
    // One screen of the chat, not two.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Share to'), findsNothing);
    expect(find.widgetWithText(TextField, 'MYOWNWORDS'), findsNothing);
  });

  testWidgets('a share into the open secure chat keeps it live and its words', (
    tester,
  ) async {
    final secure = FakeSecure()..list = [secureChat('!a:example.com', 'Robin')];
    final api = FakeTexts()..threadList = [thread(7, 'Sam Ortiz')];
    await tester.pumpWidget(
      app(ChatListScreen(api: api, secure: secure, now: now)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Robin'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'MYOWNWORDS');
    api.launch = const Launch(share: true, body: 'https://a.example');
    api.launchNow();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Robin').last);
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(TextField, 'MYOWNWORDS\nhttps://a.example'),
      findsOneWidget,
    );
    // The old screen closed, but the chat on the screen stays open.
    expect(secure.closed, isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(secure.closed, ['!a:example.com']);
  });

  testWidgets('going back from a share forgets its pictures', (tester) async {
    final api = FakeTexts()
      ..threadList = [thread(7, 'Sam Ortiz')]
      ..launch = Launch(share: true, pictures: [Picked(5, pixel)]);
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(api.dropped, [5]);
    expect(api.sent, isEmpty);
  });

  testWidgets('a share of only a too long video says how long can go', (
    tester,
  ) async {
    final api = FakeTexts()
      ..threadList = [thread(7, 'Sam Ortiz')]
      ..launch = const Launch(share: true, tooLong: 74);
    await tester.pumpWidget(app(ChatListScreen(api: api, now: now)));
    await tester.pumpAndSettle();
    expect(find.text('Share to'), findsNothing);
    expect(find.text(videoTooLongWords(74)), findsOneWidget);
  });

  testWidgets('a secure chat can\'t be picked for pictures', (tester) async {
    Object? picked = 'nothing';
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              picked = await Navigator.of(context).push(
                MaterialPageRoute<Object>(
                  builder: (_) => ShareScreen(
                    share: Launch(share: true, pictures: [Picked(1, pixel)]),
                    texts: const [],
                    secure: [secureChat('!a:example.com', 'Robin')],
                    archive: const {},
                  ),
                ),
              );
            },
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('Pictures can\'t go to secure chats yet'), findsOneWidget);
    await tester.tap(find.text('Robin'));
    await tester.pumpAndSettle();
    // Still on the share screen.
    expect(find.text('Share to'), findsOneWidget);
    expect(picked, 'nothing');
  });

  test('a video goes alone; up to five pictures go together', () {
    final video = Picked(9, pixel, video: true);
    final pictures = [for (var i = 1; i <= 5; i++) Picked(i, pixel)];
    expect(fitsWith(const [], video), isTrue);
    expect(fitsWith(pictures.sublist(0, 1), video), isFalse);
    expect(fitsWith([video], Picked(1, pixel)), isFalse);
    expect(fitsWith(pictures.sublist(0, 4), Picked(6, pixel)), isTrue);
    expect(fitsWith(pictures, Picked(6, pixel)), isFalse);
    // The typed draft comes first: a shared video can't join its pictures.
    final merged = mergeDraft(UnsentDraft('', pictures.sublist(0, 1)), null, [
      video,
    ]);
    expect([for (final p in merged.pictures) p.token], [1]);
    expect([for (final p in merged.left) p.token], [9]);
  });

  test('a too long video says how long a video can be', () {
    expect(
      videoTooLongWords(45),
      'That video is too long for a text. A text can hold about 45 seconds of video.',
    );
    expect(videoTooLongWords(60), contains('about 1 minute of video'));
    expect(videoTooLongWords(74), contains('about 1 min 14 s of video'));
    final share = Launch.fromMap({
      'share': true,
      'pictures': [
        {'token': 3, 'small': pixel, 'video': true},
      ],
      'videos': 1,
      'alone': 2,
    })!;
    expect(share.pictures.single.video, isTrue);
    expect(
      shareNote(share),
      'A text holds one video. The others were left out. '
      'A video goes in a text on its own. The pictures were left out.',
    );
    final long = Launch.fromMap(const {'share': true, 'tooLong': 70})!;
    expect(shareIsEmpty(long), isTrue);
    expect(shareNote(long), videoTooLongWords(70));
  });

  testWidgets('a picked video goes alone, and a too long one is refused', (
    tester,
  ) async {
    final api = FakeTexts()..nextPick = Picked(5, pixel, video: true);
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
    await tester.tap(findTooltip('Add a picture or video'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('A video to send'), findsOneWidget);
    // A video fills the text: no more can be added.
    final add = tester.widget<RoundButton>(
      find.widgetWithIcon(RoundButton, Icons.image_outlined),
    );
    expect(add.onTap, isNull);
    await tester.tap(findTooltip('Take this video out'));
    await tester.pumpAndSettle();
    expect(api.dropped, [5]);

    api
      ..nextPick = null
      ..pickError = const VideoTooLong(74);
    await tester.tap(findTooltip('Add a picture or video'));
    await tester.pumpAndSettle();
    expect(find.text(videoTooLongWords(74)), findsOneWidget);

    // A picture first, then a video: the video is not added.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    api
      ..pickError = null
      ..nextPick = Picked(6, pixel);
    await tester.tap(findTooltip('Add a picture or video'));
    await tester.pumpAndSettle();
    api.nextPick = Picked(7, pixel, video: true);
    await tester.tap(findTooltip('Add a picture or video'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('A video to send'), findsNothing);
    expect(api.dropped, [5, 7]);
    expect(
      find.text('A video goes in a text on its own. Send the pictures first.'),
      findsOneWidget,
    );
  });

  testWidgets('a video in a picture text shows its frame and plays on a tap', (
    tester,
  ) async {
    final api = FakeTexts()
      ..thumb = pixel
      ..texts = {
        7: [
          text(1, '', mms: true, parts: const [TextPart(42, 'video/mp4', 'v')]),
          text(
            2,
            '',
            mine: true,
            mms: true,
            state: TextState.failed,
            parts: const [TextPart(43, 'video/mp4', 'w')],
          ),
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
    expect(find.text('A file that this version can\'t open.'), findsNothing);
    expect(
      find.text('Not sent. Add the video again and send it.'),
      findsOneWidget,
    );
    final videos = find.bySemanticsLabel(RegExp('Tap to play it'));
    expect(videos, findsNWidgets(2));
    // A test frame has no size until it is decoded, so call the tile's tap.
    for (var i = 0; i < 2; i++) {
      final tap = find.descendant(
        of: videos.at(i),
        matching: find.byWidgetPredicate(
          (w) => w is GestureDetector && w.onTap != null,
        ),
        matchRoot: true,
      );
      tester.widget<GestureDetector>(tap.first).onTap!();
      await tester.pumpAndSettle();
    }
    expect(api.videosOpened, unorderedEquals([42, 43]));
  });

  testWidgets('a video tile is the frame\'s size, and plays with no frame', (
    tester,
  ) async {
    final api = FakeTexts()
      ..thumb = pixel
      ..texts = {
        7: [
          text(1, '', mms: true, parts: const [TextPart(42, 'video/mp4', 'v')]),
        ],
      };
    Widget chat() => app(
      ChatScreen(
        api: api,
        kind: ChatKind.plain,
        threadId: 7,
        title: 'Sam',
        addresses: const ['+15550107'],
        now: now,
      ),
    );
    await tester.pumpWidget(chat());
    await tester.pumpAndSettle();
    // A one-dot frame: the tile is small, not a full-width band.
    final tile = find.bySemanticsLabel(RegExp('Tap to play it'));
    expect(tester.getSize(tile).height, lessThan(100));

    // With no frame at all, a tap still plays the video.
    api
      ..thumb = null
      ..texts = {
        7: [
          text(
            2,
            '',
            mms: true,
            parts: const [TextPart(44, 'video/3gpp', 'w')],
          ),
        ],
      };
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(chat());
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(RegExp('Tap to play it')));
    await tester.pumpAndSettle();
    expect(api.videosOpened, [44]);
  });

  test('a video that only failed on size gets its own words', () {
    expect(
      videoTooLongWords(0),
      'That video could not be made small enough for a text. Try a shorter one.',
    );
  });

  testWidgets('closing a chat deletes the video copies for the player', (
    tester,
  ) async {
    final api = FakeTexts();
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
    expect(api.videoCopiesForgotten, 0);
    await tester.pumpWidget(const SizedBox());
    expect(api.videoCopiesForgotten, 1);
  });

  testWidgets('a note in a chat floats above the text box', (tester) async {
    final api = FakeTexts()..pickError = const VideoTooLong(66);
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
    await tester.tap(findTooltip('Add a picture or video'));
    await tester.pumpAndSettle();
    final note = tester.getRect(find.text(videoTooLongWords(66)));
    final box = tester.getRect(find.byType(TextField));
    expect(note.bottom, lessThanOrEqualTo(box.top + 1));
  });

  testWidgets('a video that can\'t play says so above the text box', (
    tester,
  ) async {
    final api = FakeTexts()
      ..thumb = null
      ..openWorks = false
      ..texts = {
        7: [
          text(1, '', mms: true, parts: const [TextPart(45, 'video/mp4', 'v')]),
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
    await tester.tap(find.bySemanticsLabel(RegExp('Tap to play it')));
    await tester.pumpAndSettle();
    final note = tester.getRect(find.text('This video can\'t be played.'));
    final box = tester.getRect(find.byType(TextField));
    expect(note.bottom, lessThanOrEqualTo(box.top + 1));
  });

  testWidgets('a failed secure send says so above the text box', (
    tester,
  ) async {
    final secure = FakeSecure()
      ..list = [secureChat('!a:example.com', 'Robin')]
      ..sendFails = true;
    final api = FakeTexts()..threadList = [thread(7, 'Sam Ortiz')];
    await tester.pumpWidget(
      app(ChatListScreen(api: api, secure: secure, now: now)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Robin'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'hello');
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send secure message'));
    await tester.pumpAndSettle();
    final note = tester.getRect(find.text('That did not work. Try again.'));
    final box = tester.getRect(find.byType(TextField).last);
    expect(note.bottom, lessThanOrEqualTo(box.top + 1));
  });
}
