import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/chat_screen.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/kevin_api.dart';
import 'package:kevintexts/kevin_ask.dart';
import 'package:kevintexts/kevin_screens.dart';
import 'package:kevintexts/links.dart';
import 'package:kevintexts/look.dart';
import 'package:kevintexts/spam.dart';

import 'fake_texts.dart';
import 'tooltip_finder.dart';

/// Kevin in memory. It records every word that goes to him.
class FakeKevin implements Kevin {
  String? serverAddress = 'https://kevin.test';
  @override
  Future<String?> server() async => serverAddress;
  KevinState now = KevinState.home;
  final asked = <String>[];
  final said = <String>[];
  final signIns = <(String, String)>[];
  String answer = '1. Yes, I have them!\n2. Not yet.\n3. Which seats?';
  Object? fail;
  Object? failSay;
  Object? failTalk;
  List<KevinMessage> history = [];

  @override
  Future<KevinState> state() async => now;

  /// Each short link sent to the home server, and its answer.
  final peeked = <String>[];
  MapPlace? place = const MapPlace(name: 'Park', address: '1 Main St');
  /// The memory switch at home. Null: the server has no inbox.
  bool? remembers;

  /// The items that went to the inbox.
  final sentForMemory = <Map<String, Object?>>[];

  @override
  Future<bool?> memorySwitch() async {
    if (now != KevinState.home) throw NotHome();
    return remembers;
  }

  @override
  Future<bool> setMemorySwitch(bool on) async {
    if (now != KevinState.home) throw NotHome();
    return remembers = on;
  }

  @override
  Future<bool> sendForMemory(Map<String, Object?> item) async {
    if (now != KevinState.home) throw NotHome();
    if (remembers != true) return false;
    sentForMemory.add(item);
    return true;
  }

  /// The debug logs that went to the home server.
  final debugLogs = <String>[];

  /// What a debug log fails with, if it does.
  KevinError? failDebugLog;

  @override
  Future<void> sendDebugLog(String log) async {
    final error = failDebugLog;
    if (error != null) throw error;
    debugLogs.add(log);
  }

  @override
  Future<MapPlace?> peekLink(String url) async {
    if (now != KevinState.home) throw NotHome();
    peeked.add(url);
    return place;
  }

  /// Each web link sent to the home server, and its answer.
  final peekedWebsites = <String>[];
  WebPreview? website = const WebPreview(title: 'Bake sale');

  @override
  Future<WebPreview?> peekWebsite(String url) async {
    if (now != KevinState.home) throw NotHome();
    peekedWebsites.add(url);
    return website;
  }

  @override
  Future<void> signIn(String server, String email, String password) async {
    if (password != 'right') throw KevinError(401, 'Wrong email or password.');
    signIns.add((server, email));
    now = KevinState.home;
  }

  /// What the other Kevin apps on the phone say.
  BorrowResult borrowResult = BorrowResult.nothing;
  int waitingChanges = 0;
  bool allAppsAnswer = true;

  @override
  Future<BorrowResult> borrowLogin({bool personAsked = false}) async {
    if (borrowResult == BorrowResult.borrowed) now = KevinState.home;
    return borrowResult;
  }

  @override
  Future<int> countOtherWaitingChanges() async => waitingChanges;

  @override
  Future<bool> signOut() async {
    now = KevinState.signedOut;
    return allAppsAnswer;
  }

  @override
  Future<String> loginToken() async {
    if (now == KevinState.signedOut) throw SignedOut();
    if (now == KevinState.away) throw NotHome();
    return 'kevin-token';
  }

  /// The secure chat address Kevin's server lists. Null: it lists none.
  String? secureAddress = 'https://secure.kevin.test';
  @override
  Future<String?> secureServer() async {
    if (now == KevinState.signedOut) throw SignedOut();
    if (now == KevinState.away) throw NotHome();
    return secureAddress;
  }

  @override
  Future<String> ask(String prompt) async {
    if (now == KevinState.signedOut) throw SignedOut();
    if (now == KevinState.away) throw NotHome();
    if (fail != null) throw fail!;
    asked.add(prompt);
    return answer;
  }

  @override
  Future<List<KevinMessage>> talk() async {
    if (failTalk != null) throw failTalk!;
    return history;
  }

  @override
  Future<List<KevinMessage>> say(String words) async {
    if (now == KevinState.away) throw NotHome();
    if (failSay != null) throw failSay!;
    said.add(words);
    return history = [
      ...history,
      KevinMessage('u${said.length}', true, words),
      KevinMessage('k${said.length}', false, 'Kevin says ${said.length}'),
    ];
  }


}

DateTime now() => DateTime(2026, 11, 21, 17, 30);

Widget app(Widget home) =>
    MaterialApp(theme: kevinTheme(Brightness.light), home: home);

Widget chat(FakeTexts api, FakeKevin kevin, {ChatKind kind = ChatKind.plain}) =>
    app(
      ChatScreen(
        api: api,
        kevin: kevin,
        kind: kind,
        threadId: 7,
        title: 'Sam',
        addresses: const ['+15550107'],
        now: now,
      ),
    );

String boxText(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).controller!.text;

/// A Kevin that takes the question and never answers.
class SilentKevin extends FakeKevin {
  @override
  Future<String> ask(String prompt) async {
    // Not plain "now": that is this file's date.
    if (this.now == KevinState.signedOut) throw SignedOut();
    return Completer<String>().future;
  }
}

/// A Kevin whose model gives up after the server's own tries (~100 s).
class GaveUpKevin extends FakeKevin {
  @override
  Future<String> ask(String prompt) async {
    await Future<void>.delayed(const Duration(seconds: 100));
    throw KevinFailed();
  }
}

/// A phone on its side with the keyboard up: 220 points of room.
void sideways(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(900, 420);
  tester.view.viewInsets = const FakeViewPadding(bottom: 200);
  addTearDown(tester.view.reset);
}

/// A screen with a button that opens the Ask Kevin sheet.
Widget askSheet(
  FakeKevin kevin, {
  List<ChatLine> lines = const [ChatLine('Sam', 'See you at noon.')],
  SpamResult? spam,
}) => app(
  Builder(
    builder: (context) => Scaffold(
      body: TextButton(
        onPressed: () => showKevinAsk(
          context,
          kevin: kevin,
          about: 'Sam',
          lines: (_) => lines,
          onUse: (_) {},
          spam: spam,
        ),
        child: const Text('open'),
      ),
    ),
  ),
);

/// The height the talk's list has on the screen.
double talkHeight(WidgetTester tester) =>
    tester.getSize(find.byType(ListView).last).height;

/// A Kevin whose answers come when the test says so.
class LateKevin extends FakeKevin {
  final answers = <Completer<String>>[];

  @override
  Future<String> ask(String prompt) {
    answers.add(Completer<String>());
    return answers.last.future;
  }
}

void main() {
  FakeTexts texts() => FakeTexts()
    ..texts = {
      7: [
        for (var i = 1; i <= 12; i++) text(i, 'Text number $i', mine: i.isEven),
        text(13, 'Did you get the tickets?'),
      ],
    };

  testWidgets('nothing goes to Kevin until a Kevin button is tapped', (
    tester,
  ) async {
    final kevin = FakeKevin();
    await tester.pumpWidget(chat(texts(), kevin));
    await tester.pumpAndSettle();
    expect(find.text('Replies'), findsOneWidget);
    expect(kevin.asked, isEmpty);
    expect(kevin.said, isEmpty);
  });

  testWidgets(
    'Replies: Kevin gets the last 10 texts, and a tap fills the box',
    (tester) async {
      final api = texts();
      final kevin = FakeKevin();
      await tester.pumpWidget(chat(api, kevin));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Replies'));
      await tester.pumpAndSettle();

      final prompt = kevin.asked.single;
      expect(prompt, contains('Sam: Did you get the tickets?'));
      expect(prompt, contains('Me: Text number 4'));
      expect(prompt, isNot(contains('Text number 3')));
      expect(
        find.text('Kevin read the last 10 texts in this chat. Nothing more.'),
        findsOneWidget,
      );

      expect(find.textContaining('Tap one'), findsOneWidget);
      await tester.tap(find.text('Not yet.'));
      await tester.pumpAndSettle();
      expect(boxText(tester), 'Not yet.');
      // Kevin never sends. The person does.
      expect(api.sent, isEmpty);
    },
  );

  testWidgets('Sum up shows Kevin\'s points', (tester) async {
    final kevin = FakeKevin()
      ..answer = '- The game is on Saturday.\n- Dana asks about snacks.';
    await tester.pumpWidget(chat(texts(), kevin));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sum up'));
    await tester.pumpAndSettle();
    expect(find.text('The game is on Saturday.'), findsOneWidget);
    expect(find.text('Dana asks about snacks.'), findsOneWidget);
    expect(kevin.asked.single, contains('Sum up these texts'));
    expect(findTooltip('Report this answer'), findsOneWidget);
  });

  testWidgets('Kevin\'s drafts reach the box with no joiner or selector', (
    tester,
  ) async {
    // An emoji selector gets past the reply parser, so it is the test.
    const pair = '\u{1F44D}\uFE0F';
    const plainPair = '\u{1F44D}';
    final kevin = FakeKevin()..answer = '1. Hi $pair\n2. Not yet.';
    await tester.pumpWidget(chat(texts(), kevin));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replies'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Hi '));
    await tester.pumpAndSettle();
    expect(boxText(tester), 'Hi $plainPair');

    kevin.answer = '"Bye $pair"';
    await tester.tap(find.text('Help me write'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask Kevin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this text'));
    await tester.pumpAndSettle();
    expect(boxText(tester), 'Bye $plainPair');
  });

  testWidgets('Help me write: Kevin\'s text goes in the box, not out', (
    tester,
  ) async {
    final api = texts();
    final kevin = FakeKevin()..answer = '"Hi Sam. I can\'t come on Sunday."';
    await tester.pumpWidget(chat(api, kevin));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'cant come sunday');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Help me write'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Short'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask Kevin'));
    await tester.pumpAndSettle();
    expect(kevin.asked.single, contains('<draft>cant come sunday</draft>'));
    expect(kevin.asked.single, contains('sound short'));
    expect(find.text('Hi Sam. I can\'t come on Sunday.'), findsOneWidget);
    await tester.tap(find.text('Use this text'));
    await tester.pumpAndSettle();
    expect(boxText(tester), 'Hi Sam. I can\'t come on Sunday.');
    expect(api.sent, isEmpty);
  });

  for (final button in ['Replies', 'Sum up']) {
    testWidgets('$button: a Kevin that never answers is slow, then ends', (
      tester,
    ) async {
      await tester.pumpWidget(chat(texts(), SilentKevin()));
      await tester.pumpAndSettle();
      await tester.tap(find.text(button));
      await tester.pump();
      await tester.pump(const Duration(seconds: 19));
      expect(find.text('Kevin is reading'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Kevin is slow. He is still trying.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 128));
      expect(find.text('Kevin did not answer. Try again.'), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Kevin did not answer. Try again.'), findsOneWidget);
      expect(find.textContaining('Kevin is slow'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      // The count starts again with the next question.
      await tester.tap(find.text(button));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Kevin is reading'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 151));
    });
  }

  testWidgets('Replies: closed and asked again, the count starts again', (
    tester,
  ) async {
    await tester.pumpWidget(chat(texts(), SilentKevin()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replies'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 21));
    await tester.tap(findTooltip('Close'));
    await tester.pump();
    await tester.tap(find.text('Replies'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Kevin is reading'), findsOneWidget);
    // The first question ends now. The second one still waits.
    await tester.pump(const Duration(seconds: 130));
    expect(find.text('Kevin did not answer. Try again.'), findsNothing);
    await tester.pump(const Duration(seconds: 21));
    expect(find.text('Kevin did not answer. Try again.'), findsOneWidget);
  });

  testWidgets('the end of a closed question shows nowhere', (tester) async {
    final kevin = LateKevin();
    await tester.pumpWidget(chat(texts(), kevin));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replies'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 21));
    await tester.tap(findTooltip('Close'));
    await tester.pump();
    await tester.tap(find.text('Replies'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 130));
    kevin.answers.last.complete('1. Yes!\n2. Not yet.');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Not yet.'), findsOneWidget);
    expect(find.text('Kevin did not answer. Try again.'), findsNothing);
  });

  testWidgets('Help me write: a Kevin that never answers is slow, then ends', (
    tester,
  ) async {
    await tester.pumpWidget(chat(texts(), SilentKevin()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'cant come sunday');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Help me write'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask Kevin'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 19));
    expect(find.text('Kevin is writing'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Kevin is slow'), findsOneWidget);
    await tester.pump(const Duration(seconds: 130));
    expect(find.text('Kevin did not answer. Try again.'), findsOneWidget);
    expect(find.text('Ask Kevin'), findsOneWidget);
  });

  testWidgets(
    'away from home, a Kevin button says so and texting still works',
    (tester) async {
      final api = texts();
      final kevin = FakeKevin()..now = KevinState.away;
      await tester.pumpWidget(chat(api, kevin));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Replies'));
      await tester.pumpAndSettle();
      expect(find.text(kevinAwayWords), findsOneWidget);
      expect(find.textContaining('Tap one'), findsNothing);
      await tester.enterText(find.byType(TextField), 'Hello');
      await tester.pumpAndSettle();
      await tester.tap(findTooltip('Send'));
      await tester.pumpAndSettle();
      expect(api.sent, [('+15550107', 'Hello')]);
    },
  );

  testWidgets('a person who is not signed in signs in, then gets the answer', (
    tester,
  ) async {
    final kevin = FakeKevin()..now = KevinState.signedOut;
    await tester.pumpWidget(chat(texts(), kevin));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replies'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in to Kevin'), findsOneWidget);
    expect(kevin.asked, isEmpty);

    await tester.enterText(find.widgetWithText(TextField, 'Email'), 'a@b.c');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'wrong');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Wrong email or password.'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'right');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(kevin.signIns, hasLength(1));
    expect(kevin.asked, hasLength(1));
    expect(find.text('Not yet.'), findsOneWidget);
  });

  testWidgets('signing in again starts with Kevin\'s last address', (
    tester,
  ) async {
    final kevin = FakeKevin()..now = KevinState.signedOut;
    await tester.pumpWidget(chat(texts(), kevin));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replies'));
    await tester.pumpAndSettle();
    final address = find.widgetWithText(TextField, 'Kevin\'s address');
    expect(
      tester.widget<TextField>(address).controller!.text,
      'https://kevin.test',
    );
  });

  testWidgets('a full address typed in the empty box is not doubled', (
    tester,
  ) async {
    final kevin = FakeKevin()
      ..now = KevinState.signedOut
      ..serverAddress = null;
    await tester.pumpWidget(chat(texts(), kevin));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replies'));
    await tester.pumpAndSettle();
    final address = find.widgetWithText(TextField, 'Kevin\'s address');
    expect(tester.widget<TextField>(address).controller!.text, isEmpty);
    await tester.enterText(address, 'https://kevin.test');
    await tester.enterText(find.widgetWithText(TextField, 'Email'), 'a@b.c');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'right');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(kevin.signIns, [('https://kevin.test', 'a@b.c')]);
  });

  testWidgets('the time to sign in does not make Kevin slow', (tester) async {
    final kevin = SilentKevin()..now = KevinState.signedOut;
    await tester.pumpWidget(chat(texts(), kevin));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replies'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 30));
    await tester.enterText(find.widgetWithText(TextField, 'Email'), 'a@b.c');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'right');
    await tester.tap(find.text('Sign in'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(kevin.signIns, hasLength(1));
    expect(find.text('Kevin is reading'), findsOneWidget);
    await tester.pump(const Duration(seconds: 21));
    expect(find.textContaining('Kevin is slow'), findsOneWidget);
    await tester.pump(const Duration(seconds: 130));
    expect(find.text('Kevin did not answer. Try again.'), findsOneWidget);
  });

  testWidgets('a chat with no texts sends nothing to Kevin', (tester) async {
    final kevin = FakeKevin();
    await tester.pumpWidget(chat(FakeTexts(), kevin));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sum up'));
    await tester.pumpAndSettle();
    expect(find.text('There are no texts to read yet.'), findsOneWidget);
    expect(kevin.asked, isEmpty);
  });

  testWidgets('a private chat has no Kevin buttons, and no path to Kevin', (
    tester,
  ) async {
    final kevin = FakeKevin();
    await tester.pumpWidget(chat(texts(), kevin, kind: ChatKind.private));
    await tester.pumpAndSettle();
    expect(find.text('Did you get the tickets?'), findsOneWidget);
    expect(find.text('Replies'), findsNothing);
    expect(find.text('Help me write'), findsNothing);
    expect(find.text('Sum up'), findsNothing);
    expect(kevin.asked, isEmpty);
    expect(kevin.said, isEmpty);
  });

  testWidgets('the chat list has a Kevin button at the top, not a row, and '
      'it opens the talk with Kevin', (tester) async {
    final kevin = FakeKevin()..now = KevinState.away;
    await tester.pumpWidget(
      app(ChatListScreen(api: FakeTexts(), kevin: kevin, now: now)),
    );
    await tester.pumpAndSettle();
    // No Kevin row that looks like a new message.
    expect(find.textContaining('Ask me a thing'), findsNothing);
    expect(find.textContaining('can\'t hear you from here'), findsNothing);
    // The button says where he is.
    expect(findTooltip('Kevin (away from home)'), findsOneWidget);

    kevin.now = KevinState.home;
    await tester.tap(findTooltip('Kevin (away from home)'));
    await tester.pumpAndSettle();
    expect(find.byType(KevinChatScreen), findsOneWidget);
    expect(kevin.said, isEmpty);

    // Back in the list, the button shows that Kevin is home now.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(findTooltip('Kevin'), findsOneWidget);
    expect(findTooltip('Kevin (away from home)'), findsNothing);
  });

  testWidgets('the Kevin button finds him again by itself', (tester) async {
    final kevin = FakeKevin()..now = KevinState.away;
    await tester.pumpWidget(
      app(ChatListScreen(api: FakeTexts(), kevin: kevin, now: now)),
    );
    await tester.pumpAndSettle();
    expect(findTooltip('Kevin (away from home)'), findsOneWidget);
    // The network comes back while the person looks at the list.
    kevin.now = KevinState.home;
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    expect(findTooltip('Kevin'), findsOneWidget);
  });

  testWidgets('the Kevin button is right when the app comes to the front', (
    tester,
  ) async {
    final kevin = FakeKevin();
    await tester.pumpWidget(
      app(ChatListScreen(api: FakeTexts(), kevin: kevin, now: now)),
    );
    await tester.pumpAndSettle();
    for (final state in [KevinState.away, KevinState.home]) {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      kevin.now = state;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      final away = state == KevinState.away;
      expect(
        findTooltip('Kevin (away from home)'),
        away ? findsOneWidget : findsNothing,
      );
    }
  });

  testWidgets('the talk with Kevin sends the person\'s own words', (
    tester,
  ) async {
    final kevin = FakeKevin();
    await tester.pumpWidget(app(KevinChatScreen(kevin: kevin)));
    await tester.pumpAndSettle();
    expect(find.text('At home and ready'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'What is for dinner?');
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send to Kevin'));
    await tester.pumpAndSettle();
    expect(kevin.said, ['What is for dinner?']);
    expect(find.text('Kevin says 1'), findsOneWidget);
    expect(find.text('What is for dinner?'), findsOneWidget);
  });

  testWidgets('the talk with Kevin, away: no box, and "Try again"', (
    tester,
  ) async {
    final kevin = FakeKevin()..now = KevinState.away;
    await tester.pumpWidget(app(KevinChatScreen(kevin: kevin)));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.textContaining('Turn on the home VPN'), findsOneWidget);
    kevin.now = KevinState.home;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('sign out of Kevin', (tester) async {
    final kevin = FakeKevin();
    await tester.pumpWidget(app(KevinChatScreen(kevin: kevin)));
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out of Kevin'));
    await tester.pumpAndSettle();
    expect(find.textContaining('the other Kevin apps'), findsOneWidget);
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(kevin.now, KevinState.signedOut);
    expect(find.text('Sign in to talk to Kevin.'), findsOneWidget);
  });

  testWidgets('a reply idea goes after the words the person already typed', (
    tester,
  ) async {
    final kevin = FakeKevin();
    await tester.pumpWidget(chat(texts(), kevin));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Hi Sam.');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replies'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not yet.'));
    await tester.pumpAndSettle();
    expect(boxText(tester), 'Hi Sam. Not yet.');
  });

  testWidgets('"Kevin read the texts" shows only after Kevin read them', (
    tester,
  ) async {
    final kevin = FakeKevin()..now = KevinState.away;
    await tester.pumpWidget(chat(texts(), kevin));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replies'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Kevin read the last'), findsNothing);
  });

  testWidgets('a reply idea with a web link is not offered', (tester) async {
    final kevin = FakeKevin()
      ..answer = 'Sure!\nSee https://bad.example/x\nGo to www.bad.example';
    await tester.pumpWidget(chat(texts(), kevin));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replies'));
    await tester.pumpAndSettle();
    expect(find.text('Sure!'), findsOneWidget);
    expect(find.textContaining('bad.example'), findsNothing);
  });

  testWidgets('Help me write refuses a link the person did not write', (
    tester,
  ) async {
    final kevin = FakeKevin()..answer = 'Pay here: http://bad.example/pay';
    await tester.pumpWidget(chat(texts(), kevin));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'i will pay you back');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Help me write'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask Kevin'));
    await tester.pumpAndSettle();
    expect(find.textContaining('bad.example'), findsNothing);
    expect(
      find.textContaining('web link that you did not write'),
      findsOneWidget,
    );
    expect(find.text('Use this text'), findsNothing);
  });

  testWidgets('a very long sum-up scrolls and does not break the screen', (
    tester,
  ) async {
    final kevin = FakeKevin()
      ..answer = [for (var i = 0; i < 5; i++) '- ${'long words ' * 80}']
          .join('\n');
    await tester.pumpWidget(chat(texts(), kevin));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sum up'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(findTooltip('Record a voice message'), findsOneWidget);
  });

  testWidgets('the talk with Kevin: words Kevin may have got are not re-sent', (
    tester,
  ) async {
    final kevin = FakeKevin()
      ..failSay = KevinError(504, 'Kevin took too long.');
    await tester.pumpWidget(app(KevinChatScreen(kevin: kevin)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Open the garage');
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send to Kevin'));
    await tester.pumpAndSettle();
    expect(find.textContaining('He may have got your words'), findsOneWidget);
    expect(boxText(tester), '');
  });

  testWidgets('the talk with Kevin: a question asked with no network waits '
      'in the box', (tester) async {
    final kevin = FakeKevin();
    await tester.pumpWidget(app(KevinChatScreen(kevin: kevin)));
    await tester.pumpAndSettle();
    kevin.now = KevinState.away;
    await tester.enterText(find.byType(TextField), 'What is for dinner?');
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send to Kevin'));
    await tester.pumpAndSettle();
    expect(find.text('Try again'), findsOneWidget);
    kevin.now = KevinState.home;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(boxText(tester), 'What is for dinner?');
    // Only the person sends it.
    expect(kevin.said, isEmpty);
  });

  testWidgets('the talk with Kevin: a question he got is not in the box again', (
    tester,
  ) async {
    final kevin = FakeKevin()..failSay = NotHome();
    await tester.pumpWidget(app(KevinChatScreen(kevin: kevin)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Open the garage');
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send to Kevin'));
    await tester.pumpAndSettle();
    // Kevin got the question; only the way back was cut.
    kevin.history = const [KevinMessage('u1', true, 'Open the garage')];
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(boxText(tester), '');
    expect(find.text('Open the garage'), findsOneWidget);
  });

  testWidgets('the talk with Kevin: a question stays out of the box when the '
      'talk does not load', (tester) async {
    final kevin = FakeKevin()..failSay = NotHome();
    await tester.pumpWidget(app(KevinChatScreen(kevin: kevin)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Open the garage');
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send to Kevin'));
    await tester.pumpAndSettle();
    // Kevin may have it, but his server can't show the talk now.
    kevin.failTalk = KevinError(500, 'Kevin has a problem.');
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Kevin has a problem.'), findsOneWidget);
    expect(boxText(tester), '');
  });

  testWidgets('the talk with Kevin: a model that gave up says so', (
    tester,
  ) async {
    final kevin = FakeKevin()..failSay = KevinFailed();
    await tester.pumpWidget(app(KevinChatScreen(kevin: kevin)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Open the garage');
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send to Kevin'));
    await tester.pumpAndSettle();
    expect(find.text('Kevin could not answer. Try again.'), findsOneWidget);
    expect(find.textContaining('He may have got your words'), findsNothing);
    // Still not put back for a second send: he has tools here.
    expect(boxText(tester), '');
  });

  testWidgets('a private chat hides the app from screen recorders while open', (
    tester,
  ) async {
    final api = texts()..threadList = [thread(7, 'Sam', 'Hi')];
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ChatScreen(
                  api: api,
                  kevin: FakeKevin(),
                  kind: ChatKind.private,
                  threadId: 7,
                  title: 'Sam',
                  addresses: const ['+15550107'],
                  now: now,
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(api.secure, [true]);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(api.secure, [true, false]);
  });

  testWidgets('a plain chat does not hide the app from screen recorders', (
    tester,
  ) async {
    final api = texts();
    await tester.pumpWidget(chat(api, FakeKevin()));
    await tester.pumpAndSettle();
    expect(api.secure, isEmpty);
  });

  testWidgets('a Kevin button shows the server\'s "could not answer"', (
    tester,
  ) async {
    await tester.pumpWidget(chat(texts(), GaveUpKevin()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Replies'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 101));
    expect(find.text('Kevin could not answer. Try again.'), findsOneWidget);
    expect(find.text('Kevin did not answer. Try again.'), findsNothing);
  });

  testWidgets('Ask Kevin on its side with the keyboard up shows the talk', (
    tester,
  ) async {
    sideways(tester);
    final kevin = FakeKevin()..answer = 'Saturday at noon.';
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showKevinAsk(
                context,
                kevin: kevin,
                about: 'Sam',
                lines: (_) => const [
                  ChatLine('Sam', 'The game is on Saturday.'),
                ],
                onUse: (_) {},
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // Before the first question, the person sees what goes to Kevin.
    final footer = tester.getRect(find.textContaining('go to Kevin'));
    expect(footer.bottom, lessThanOrEqualTo(220));
    await tester.enterText(find.byType(TextField).last, 'When is it?');
    await tester.tap(findTooltip('Ask Kevin'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(talkHeight(tester), greaterThan(60));
    final answer = tester.getRect(find.textContaining('Saturday at noon.'));
    expect(answer.bottom, lessThanOrEqualTo(220));
    expect(answer.top, greaterThanOrEqualTo(0));
  });

  testWidgets('the talk with Kevin on its side with the keyboard up', (
    tester,
  ) async {
    sideways(tester);
    await tester.pumpWidget(app(KevinChatScreen(kevin: FakeKevin())));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'What is for dinner?');
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Send to Kevin'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(talkHeight(tester), greaterThan(60));
    expect(find.text('Kevin says 1'), findsOneWidget);
  });

  testWidgets('Ask Kevin upright, tall: Close stays below the status bar', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.padding = const FakeViewPadding(top: 48);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.reset);
    final kevin = FakeKevin()..answer = 'Saturday. ${'More words. ' * 80}';
    await tester.pumpWidget(askSheet(kevin));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'When is it?');
    await tester.tap(findTooltip('Ask Kevin'));
    await tester.pumpAndSettle();
    expect(tester.getRect(findTooltip('Close')).top, greaterThanOrEqualTo(48));
  });

  testWidgets('Ask Kevin on its side: Close stays, and the talk has room', (
    tester,
  ) async {
    sideways(tester);
    // Android's status bar, on its side.
    tester.view.padding = const FakeViewPadding(top: 24);
    final kevin = FakeKevin()..answer = 'Saturday. ${'More words. ' * 40}';
    await tester.pumpWidget(askSheet(kevin));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'When is it?');
    await tester.tap(findTooltip('Ask Kevin'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(talkHeight(tester), greaterThan(100));
    // After the answer, Close is still whole on the screen.
    final close = tester.getRect(findTooltip('Close'));
    expect(close.top, greaterThanOrEqualTo(24));
    expect(close.bottom, lessThanOrEqualTo(220));
    await tester.tap(findTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(KevinAskSheet), findsNothing);
  });

  testWidgets('Ask Kevin on its side: a long note fits and the talk stays', (
    tester,
  ) async {
    sideways(tester);
    final kevin = FakeKevin()
      ..fail = KevinError(500, 'Kevin could not answer. ${'Try again. ' * 12}');
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showKevinAsk(
                context,
                kevin: kevin,
                about: 'Sam',
                lines: (_) => const [ChatLine('Sam', 'See you at noon.')],
                onUse: (_) {},
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // Before the first question, the person sees what goes to Kevin.
    final footer = tester.getRect(find.textContaining('go to Kevin'));
    expect(footer.bottom, lessThanOrEqualTo(220));
    await tester.enterText(find.byType(TextField).last, 'When is it?');
    await tester.tap(findTooltip('Ask Kevin'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(talkHeight(tester), greaterThan(60));
    final note = tester.getRect(find.textContaining('Kevin could not answer'));
    expect(note.top, lessThan(220));
  });

  testWidgets('Ask Kevin on its side: the "no texts" note is seen', (
    tester,
  ) async {
    sideways(tester);
    await tester.pumpWidget(askSheet(FakeKevin(), lines: const []));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'When is it?');
    await tester.tap(findTooltip('Ask Kevin'));
    await tester.pumpAndSettle();
    final note = tester.getRect(
      find.text('This chat has no texts for Kevin yet.'),
    );
    expect(note.top, greaterThanOrEqualTo(0));
    expect(note.bottom, lessThanOrEqualTo(220));
  });

  for (final (scale, keyboard) in [
    (1.0, 300.0),
    (1.5, 300.0),
    (2.0, 0.0),
    (2.0, 300.0),
  ]) {
    testWidgets(
      'Ask Kevin upright, keyboard $keyboard, text x$scale: card and note seen',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 800);
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final kevin = FakeKevin()..now = KevinState.away;
        await tester.pumpWidget(
          askSheet(kevin, spam: const SpamResult(true, 'spam')),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final list = tester.getRect(find.byType(ListView).last);
        expect(list.height, greaterThan(100));
        // The card's answer button can be reached in the list.
        await tester.scrollUntilVisible(
          find.text('Spam'),
          100,
          scrollable: find.descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          ),
        );
        await tester.ensureVisible(find.text('Spam'));
        await tester.pumpAndSettle();
        final button = tester.getRect(find.text('Spam'));
        expect(list.contains(button.center), isTrue);

        await tester.enterText(find.byType(TextField).last, 'When is it?');
        await tester.tap(findTooltip('Ask Kevin'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final note = tester.getRect(find.text(kevinAwayWords));
        final shownList = tester.getRect(find.byType(ListView).last);
        expect(note.top, greaterThanOrEqualTo(shownList.top));
        expect(note.bottom, lessThanOrEqualTo(shownList.bottom));
        final box = tester.getRect(find.byType(TextField).last);
        expect(box.bottom, lessThanOrEqualTo(800 - keyboard));
      },
    );
  }

  for (final scale in [1.0, 1.3, 1.5]) {
    testWidgets('Ask Kevin, text x$scale: the keyboard opening keeps the box', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(askSheet(FakeKevin()));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField).last);
      await tester.pump();
      final before = tester.state<EditableTextState>(
        find.byType(EditableText).last,
      );
      expect(before.widget.focusNode.hasFocus, isTrue);
      // The keyboard comes up after the tap, as on a phone.
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      final after = tester.state<EditableTextState>(
        find.byType(EditableText).last,
      );
      expect(identical(before, after), isTrue);
      expect(after.widget.focusNode.hasFocus, isTrue);
    });
  }

  for (final scale in [1.5, 2.0]) {
    testWidgets(
      'Ask Kevin on its side, text x$scale: what goes to Kevin is seen',
      (tester) async {
        sideways(tester);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpWidget(
          askSheet(FakeKevin(), spam: const SpamResult(true, 'spam')),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final list = tester.getRect(find.byType(ListView).last);
        final line = tester.getRect(find.textContaining('go to Kevin'));
        // It is the first thing in the list. At 2x it is taller than the
        // 88 points left, so its start shows and the rest scrolls.
        expect(line.top, greaterThanOrEqualTo(list.top));
        expect(line.top, lessThan(list.top + 20));
        if (scale < 2) expect(line.bottom, lessThanOrEqualTo(list.bottom));
      },
    );
  }

  for (final keyboard in [0.0, 300.0]) {
    testWidgets(
      'Ask Kevin upright, keyboard $keyboard: Close and the line stay',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 800);
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        addTearDown(tester.view.reset);
        final kevin = FakeKevin()..answer = 'Saturday. ${'More words. ' * 60}';
        await tester.pumpWidget(
          askSheet(kevin, spam: const SpamResult(true, 'spam')),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'When is it?');
        await tester.tap(findTooltip('Ask Kevin'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(findTooltip('Close'), findsOneWidget);
        expect(find.textContaining('does not keep'), findsOneWidget);
      },
    );
  }
}
