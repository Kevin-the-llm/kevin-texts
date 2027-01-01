import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/debug_log.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/kevin_api.dart';
import 'package:kevintexts/kevin_demo.dart';
import 'package:kevintexts/settings.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show FakeKevin, app;

const secretWords = 'The door code is 4711';

/// What the phone side gives. The words and number are in fields that must
/// not be there, as if a later change put them in by mistake.
Map<String, Object?> logParts() => {
  'app': '0.7.0',
  'android': 36,
  'phone': 'Google Pixel 9',
  'default': true,
  'state': {
    'airplane': false,
    'granted': true,
    'op': 0,
    'sub': 1,
    'sim': {'error': 'SecurityException'},
    'service': 1,
    'number': '+15551230000',
  },
  'errors': [
    {
      'at': DateTime(2026, 12, 26, 9, 5).millisecondsSinceEpoch,
      'where': 'text store job failed',
      'type': 'SQLiteException',
      'places': ['TextStore.threads:610'],
      'times': 3,
      'message': secretWords,
    },
    {
      'at': DateTime(2026, 12, 26, 10, 5).millisecondsSinceEpoch,
      'where': 'screen error',
      'type': 'StateError',
      'places': <String>[],
      'times': 1,
    },
  ],
  'stops': [
    {'at': DateTime(2026, 12, 26, 8).millisecondsSinceEpoch, 'why': 'crash'},
  ],
  'sends': [
    {
      'at': DateTime(2026, 12, 26, 7).millisecondsSinceEpoch,
      'mms': false,
      'id': 12,
      'code': 4,
      'app': '0.7.0',
      'appUp': 30,
      'phoneUp': 900,
      'state': {'airplane': true},
      'times': 1,
      'body': secretWords,
    },
  ],
  'spam': [
    {
      'at': DateTime(2026, 12, 26, 6).millisecondsSinceEpoch,
      'thread': 5,
      'event': 'asked Kevin, by sweep',
      'times': 1,
    },
  ],
  'texts': [secretWords],
};

void main() {
  final now = DateTime(2026, 12, 26, 11);

  test('the log has the errors, codes, versions and phone state', () {
    final log = debugLogText(logParts(), now);
    expect(log, contains('Kevin Texts debug log, 2026-12-26 11:00:00'));
    expect(log, contains('App: 0.7.0'));
    expect(log, contains('Phone: Google Pixel 9, Android API 36'));
    expect(log, contains('sim SecurityException, service 1'));
    expect(
      log,
      contains(
        '2026-12-26 09:05:00 (3 times) text store job failed: SQLiteException\n'
        '    TextStore.threads:610',
      ),
    );
    expect(log, contains('2026-12-26 08:00:00 crash'));
    expect(log, contains('plain text 12, code 4, app 0.7.0'));
    expect(log, contains('chat 5: asked Kevin, by sweep'));
    expect(
      log.indexOf('screen error'),
      lessThan(log.indexOf('text store job failed')),
      reason: 'the newest error is first',
    );
  });

  test('a field the log does not know is left out', () {
    final log = debugLogText(logParts(), now);
    expect(log, isNot(contains(secretWords)));
    expect(log, isNot(contains('+15551230000')));
  });

  test('a log with nothing in it can still be read', () {
    final log = debugLogText(const {}, now);
    expect(log, contains('Errors\nNone'));
  });

  test('only places in the code are kept from a stack trace', () {
    final stack = StackTrace.fromString(
      '$secretWords\n'
      '#0      main (package:kevintexts/main.dart:24:3)\n'
      '<asynchronous suspension>\n'
      '#1      run (dart:async/zone.dart:9:1)\n',
    );
    expect(codePlaces(stack), [
      '#0      main (package:kevintexts/main.dart:24:3)',
      '#1      run (dart:async/zone.dart:9:1)',
    ]);
    expect(codePlaces(null), isEmpty);
  });

  test('an error is written down by its type, without its message', () {
    final flutterHandler = FlutterError.onError;
    final otherHandler = PlatformDispatcher.instance.onError;
    addTearDown(() {
      FlutterError.onError = flutterHandler;
      PlatformDispatcher.instance.onError = otherHandler;
    });
    final passedOn = <Object>[];
    FlutterError.onError = (details) => passedOn.add(details.exception);
    PlatformDispatcher.instance.onError = null;
    final api = FakeTexts();
    recordErrors(api);

    final screenError = StateError(secretWords);
    FlutterError.onError!(FlutterErrorDetails(exception: screenError));
    final isHandled = PlatformDispatcher.instance.onError!(
      const FormatException(secretWords),
      StackTrace.empty,
    );

    expect(api.errorLog, [
      'screen error: StateError',
      'error nobody caught: FormatException',
    ]);
    expect(passedOn, [screenError]);
    expect(isHandled, isFalse, reason: 'the error is still printed');
  });

  /// Opens the debug log from Settings and waits until it shows.
  Future<void> openLog(WidgetTester tester, FakeTexts api, Kevin? kevin) async {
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
    await tester.scrollUntilVisible(find.byKey(const Key('debug-log')), 200);
    await tester.ensureVisible(find.byKey(const Key('debug-log')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('debug-log')));
    await tester.pumpAndSettle();
  }

  String shownLog(WidgetTester tester) =>
      tester.widget<SelectableText>(find.byType(SelectableText)).data!;

  testWidgets('the log is shown first, then sent to Kevin as shown', (
    tester,
  ) async {
    final api = FakeTexts()..debugLogParts = logParts();
    final kevin = FakeKevin();
    await openLog(tester, api, kevin);
    expect(find.textContaining('SQLiteException'), findsOneWidget);
    expect(kevin.debugLogs, isEmpty);

    await tester.tap(find.text('Send to your Kevin server'));
    await tester.pumpAndSettle();
    expect(kevin.debugLogs, [shownLog(tester)]);
    expect(api.sharedTexts, isEmpty);
    expect(find.text('Sent to your Kevin server.'), findsOneWidget);
  });

  testWidgets('a log that Kevin did not take can still be shared', (
    tester,
  ) async {
    final api = FakeTexts()..debugLogParts = logParts();
    final kevin = FakeKevin()..failDebugLog = NotHome();
    await openLog(tester, api, kevin);
    await tester.tap(find.text('Send to your Kevin server'));
    await tester.pumpAndSettle();
    expect(find.text(NotHome().message), findsOneWidget);

    await tester.tap(find.text('Share another way'));
    await tester.pumpAndSettle();
    expect(api.sharedTexts, [shownLog(tester)]);
  });

  testWidgets('with no Kevin server in use, the log is only shared', (
    tester,
  ) async {
    final signedOut = FakeKevin()..now = KevinState.signedOut;
    final demo = KevinWithDemo(FakeKevin())..startDemo();
    final turnedOff = FakeTexts()..settings[kevinOffSetting] = 'on';
    final cases = [
      (FakeTexts(), null),
      (FakeTexts(), signedOut),
      (FakeTexts(), demo),
      (turnedOff, FakeKevin()),
    ];
    for (final (api, kevin) in cases) {
      await tester.pumpWidget(const SizedBox());
      await openLog(tester, api, kevin);
      expect(find.text('Send to your Kevin server'), findsNothing);
      await tester.tap(find.text('Share'));
      await tester.pumpAndSettle();
      expect(api.sharedTexts, [shownLog(tester)]);
    }
  });

  testWidgets('no app to send with: the person is told', (tester) async {
    final api = FakeTexts()..noAppToShare = true;
    await tester.pumpWidget(app(DebugLogScreen(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(find.text('No app could send the debug log.'), findsOneWidget);
  });

  testWidgets('a log that can\'t be read says so, and can\'t be sent', (
    tester,
  ) async {
    final api = FakeTexts()..debugLogParts = null;
    await tester.pumpWidget(app(DebugLogScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('The debug log could not be read.'), findsOneWidget);
    final share = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(share.onPressed, isNull);
  });
}
