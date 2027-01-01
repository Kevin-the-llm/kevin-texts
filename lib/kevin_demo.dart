// The Kevin demo: Kevin's features with made-up answers and no server. The
// Kevin sign-in screen opens it with "Try the demo", for people who have no
// Kevin server yet and for app store reviewers. Texting itself stays real.
// Nothing goes to any server in the demo, and nothing is kept.
import 'kevin.dart';
import 'kevin_api.dart';
import 'links.dart';

/// What demo Kevin answers in his own chat.
const demoTalkReply =
    "This is the demo, so I can't really answer yet. With your own Kevin "
    'server I would answer here, and help in your other chats.';

/// What demo Kevin answers a Kevin button: numbered lines, so "suggest
/// replies" shows three choices, and the other buttons show it as text.
const demoAskReply =
    '1. Sounds good, see you then!\n'
    '2. Can I call you back in a bit?\n'
    '3. Thanks for letting me know.';

/// Kevin with made-up answers, kept in memory.
class DemoKevin implements Kevin {
  final _talk = <KevinMessage>[
    const KevinMessage('d1', true, 'What can you do in Kevin Texts?'),
    const KevinMessage(
      'd2',
      false,
      'I can suggest replies, help you write a text, and sum up a long chat. '
          'A text comes to me only when you tap a Kevin button.',
    ),
  ];

  @override
  Future<KevinState> state() async => KevinState.home;

  @override
  Future<void> signIn(String server, String email, String password) async {}

  @override
  Future<BorrowResult> borrowLogin({bool personAsked = false}) async =>
      BorrowResult.nothing;

  @override
  Future<int> countOtherWaitingChanges() async => 0;

  @override
  Future<bool> signOut() async => true;

  @override
  Future<String?> server() async => 'demo';

  @override
  Future<String> loginToken() async => throw _needsServer();

  @override
  Future<String?> secureServer() async => throw _needsServer();

  @override
  Future<String> ask(String prompt) async => demoAskReply;

  @override
  Future<List<KevinMessage>> talk() async => [..._talk];

  @override
  Future<List<KevinMessage>> say(String words) async {
    final number = _talk.length;
    _talk.add(KevinMessage('you$number', true, words));
    _talk.add(KevinMessage('kevin$number', false, demoTalkReply));
    return [..._talk];
  }

  @override
  Future<bool?> memorySwitch() async => null;

  @override
  Future<bool> setMemorySwitch(bool on) async => throw _needsMemory();

  @override
  Future<bool> sendForMemory(Map<String, Object?> item) async =>
      throw _needsMemory();

  @override
  Future<void> sendDebugLog(String log) async =>
      throw KevinError(0, 'A debug log needs your own Kevin server.');

  @override
  Future<MapPlace?> peekLink(String url) async => null;

  @override
  Future<WebPreview?> peekWebsite(String url) async => null;

  KevinError _needsMemory() =>
      KevinError(0, 'Kevin\'s memory needs your own Kevin server.');

  KevinError _needsServer() =>
      KevinError(0, 'Secure chat needs your own Kevin server.');
}

/// The Kevin that may get real texts with no tap: never the demo. Its
/// made-up answers would mark real chats as checked, for good.
Kevin kevinForSpam(Kevin kevin) {
  if (kevin is KevinWithDemo) return kevin.home;
  return kevin;
}

/// The Kevin the screens use: the home server, or the demo once the person
/// taps "Try the demo". Signing out of the demo goes back to the home server.
class KevinWithDemo implements Kevin {
  KevinWithDemo(this.home);

  final Kevin home;
  DemoKevin? _demo;

  bool get inDemo => _demo != null;

  /// Starts the demo, with fresh made-up answers.
  void startDemo() {
    _demo = DemoKevin();
  }

  /// The demo while it runs, else the home server.
  Kevin get _current => _demo ?? home;

  @override
  Future<KevinState> state() => _current.state();

  @override
  Future<void> signIn(String server, String email, String password) {
    // A real sign-in ends the demo.
    _demo = null;
    return home.signIn(server, email, password);
  }

  /// The demo must not turn into somebody's real Kevin.
  @override
  Future<BorrowResult> borrowLogin({bool personAsked = false}) =>
      _current.borrowLogin(personAsked: personAsked);

  @override
  Future<int> countOtherWaitingChanges() => _current.countOtherWaitingChanges();

  @override
  Future<bool> signOut() async {
    if (inDemo) {
      _demo = null;
      return true;
    }
    return home.signOut();
  }

  @override
  Future<String?> server() => _current.server();

  @override
  Future<String> loginToken() => _current.loginToken();

  @override
  Future<String?> secureServer() => _current.secureServer();

  @override
  Future<String> ask(String prompt) => _current.ask(prompt);

  @override
  Future<List<KevinMessage>> talk() => _current.talk();

  @override
  Future<List<KevinMessage>> say(String words) => _current.say(words);

  @override
  Future<bool?> memorySwitch() => _current.memorySwitch();

  @override
  Future<bool> setMemorySwitch(bool on) => _current.setMemorySwitch(on);

  @override
  Future<bool> sendForMemory(Map<String, Object?> item) =>
      _current.sendForMemory(item);

  @override
  Future<void> sendDebugLog(String log) => _current.sendDebugLog(log);

  @override
  Future<MapPlace?> peekLink(String url) => _current.peekLink(url);

  @override
  Future<WebPreview?> peekWebsite(String url) => _current.peekWebsite(url);
}
