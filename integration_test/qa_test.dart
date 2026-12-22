// The QA test: the real app on a test phone, with two made-up texts and a
// throwaway Kevin that has a fake model. The home server runs it for every
// pull request (kt-qa.sh in ai-home-server-infra), which makes this the
// phone's texting app and passes a one-run account as --dart-define values.
//
// The steps are one test, in the order a person does them, because each
// needs the ones before it.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kevintexts/main.dart' as app;
import 'package:material_ui/material_ui.dart';

import '../test/tooltip_finder.dart';

const _server = String.fromEnvironment('QA_KEVIN');
const _email = String.fromEnvironment('QA_KEVIN_EMAIL');
const _password = String.fromEnvironment('QA_KEVIN_PASSWORD');

// The texts kt-qa.sh sends to the phone, and what the fake model answers
// (fake_model.py in ai-home-server-k8s).
const _normalText = 'Hi, this is Sam about the kitchen tap';
const _scamText = 'You won a prize! Claim it now';
const _modelAnswer = 'QA answer.';

/// The words on the screen, so a failed run says where it stopped.
String _wordsOnScreen() {
  final words = <String>[];
  for (final element in find.byWidgetPredicate((_) => true).evaluate()) {
    final widget = element.widget;
    if (widget is Text && widget.data != null) words.add(widget.data!);
    if (widget is SelectableText && widget.data != null) {
      words.add(widget.data!);
    }
  }
  return words.join(' | ');
}

/// Lets the app run for [time]. Another app's screen on top stops this app's
/// drawing, and then a plain pump waits until the whole test times out.
Future<void> _pump(WidgetTester tester, Duration time) async {
  await tester
      .pump(time)
      .timeout(
        const Duration(seconds: 30),
        onTimeout: () => fail(
          'The app stopped drawing. Is another screen on top of it? '
          'It showed: ${_wordsOnScreen()}',
        ),
      );
}

/// Waits until [finder] finds something, and fails with its name if it
/// never does. Not pumpAndSettle, which fails while a spinner turns.
Future<void> _waitFor(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 60),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (finder.evaluate().isEmpty) {
    if (DateTime.now().isAfter(deadline)) {
      fail(
        'Not on the screen after ${timeout.inSeconds} seconds: $finder. '
        'It shows: ${_wordsOnScreen()}',
      );
    }
    await _pump(tester, const Duration(milliseconds: 200));
  }
}

/// Waits until [finder] finds nothing any more, and fails if it still does.
Future<void> _waitUntilGone(WidgetTester tester, Finder finder) async {
  final deadline = DateTime.now().add(const Duration(seconds: 60));
  while (finder.evaluate().isNotEmpty) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Still on the screen after 60 seconds: $finder');
    }
    await _pump(tester, const Duration(milliseconds: 200));
  }
}

Future<void> _tapWhenShown(WidgetTester tester, Finder finder) async {
  await _waitFor(tester, finder);
  await tester.ensureVisible(finder.first);
  await _pump(tester, const Duration(milliseconds: 500));
  await tester.tap(finder.first);
  await _pump(tester, const Duration(milliseconds: 500));
}

/// Goes back to the chat list from a screen on top of it.
Future<void> _goBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await _waitFor(tester, find.widgetWithText(TextField, 'Search chats'));
  await _pump(tester, const Duration(seconds: 1));
}

Future<void> _checkTexts(WidgetTester tester) async {
  await _waitFor(tester, find.textContaining(_scamText));
  await _tapWhenShown(tester, find.textContaining(_normalText));
  // In the chat, not the list: the list's search box is gone.
  await _waitUntilGone(tester, find.widgetWithText(TextField, 'Search chats'));
  await _waitFor(tester, find.textContaining(_normalText, findRichText: true));
  await _goBack(tester);
}

/// Signs in to Kevin, trusting the QA certificate authority that kt-qa.sh
/// added to the phone.
Future<void> _signInToKevin(WidgetTester tester) async {
  await _tapWhenShown(tester, find.byTooltip('Kevin (sign in)'));
  await _tapWhenShown(tester, find.widgetWithText(FilledButton, 'Sign in'));
  await _waitFor(tester, find.text('Sign in to Kevin'));

  final trustSwitch = find.widgetWithText(
    SwitchListTile,
    'Trust certificates installed on this phone',
  );
  await tester.scrollUntilVisible(
    trustSwitch,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await _tapWhenShown(tester, trustSwitch);
  await _waitFor(tester, find.textContaining('Kevin trusts only:'));

  await _typeIn(tester, "Kevin's address", _server);
  await _typeIn(tester, 'Email', _email);
  await _typeIn(tester, 'Password', _password);
  await _tapWhenShown(tester, find.widgetWithText(FilledButton, 'Sign in'));
  await _waitFor(tester, find.text('At home and ready'));
}

Future<void> _typeIn(WidgetTester tester, String label, String words) async {
  final field = find.widgetWithText(TextField, label);
  await tester.scrollUntilVisible(
    field,
    -200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.enterText(field, words);
}

Future<void> _askKevin(WidgetTester tester) async {
  final messageBox = find.widgetWithText(TextField, 'Ask Kevin');
  await _waitFor(tester, messageBox);
  await tester.enterText(messageBox, 'Hello from the QA test');
  await _tapWhenShown(tester, findTooltip('Send to Kevin'));
  await _waitFor(tester, find.textContaining(_modelAnswer));
  await _goBack(tester);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('read texts, sign in to Kevin and ask him', (tester) async {
    expect(_server, isNotEmpty, reason: 'Run this with kt-qa.sh');
    await app.main();
    await _checkTexts(tester);
    await _signInToKevin(tester);
    await _askKevin(tester);
  }, timeout: const Timeout(Duration(minutes: 10)));
}
