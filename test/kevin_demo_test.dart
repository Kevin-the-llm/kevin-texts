import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/kevin_api.dart';
import 'package:kevintexts/kevin_demo.dart';
import 'package:kevintexts/kevin_screens.dart';
import 'package:material_ui/material_ui.dart';

import 'kevin_screens_test.dart' show FakeKevin;

void main() {
  test('the demo answers in place of the home server', () async {
    final home = FakeKevin()..now = KevinState.signedOut;
    final kevin = KevinWithDemo(home);
    kevin.startDemo();

    expect(await kevin.state(), KevinState.home);
    expect(await kevin.ask('Suggest replies'), demoAskReply);
    final talk = await kevin.say('Hello');
    expect(talk.last.text, demoTalkReply);
    expect(home.asked, isEmpty, reason: 'nothing goes to the home server');
    expect(home.said, isEmpty);
  });

  test('signing out of the demo leaves the home login alone', () async {
    final home = FakeKevin();
    final kevin = KevinWithDemo(home);
    kevin.startDemo();
    await kevin.signOut();

    expect(kevin.inDemo, isFalse);
    expect(home.now, KevinState.home);
  });

  test('a real sign-in ends the demo', () async {
    final home = FakeKevin()..now = KevinState.signedOut;
    final kevin = KevinWithDemo(home);
    kevin.startDemo();
    await kevin.signIn('https://kevin.test', 'sam@example.com', 'right');

    expect(kevin.inDemo, isFalse);
    expect(home.signIns, hasLength(1));
  });

  test('secure chat says it needs a server in the demo', () async {
    final kevin = KevinWithDemo(FakeKevin())..startDemo();
    expect(kevin.secureServer(), throwsA(isA<KevinError>()));
  });

  testWidgets('"Try the demo" on the sign-in screen starts the demo', (
    tester,
  ) async {
    final kevin = KevinWithDemo(FakeKevin()..now = KevinState.signedOut);
    bool? signedIn;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                signedIn = await signInToKevin(context, kevin),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('No server yet? Try the demo'));
    await tester.pumpAndSettle();

    expect(signedIn, isTrue);
    expect(kevin.inDemo, isTrue);
  });

  testWidgets('the sign-in screen has no demo button without a demo', (
    tester,
  ) async {
    await tester.pumpWidget(MaterialApp(home: KevinSignIn(kevin: FakeKevin())));
    await tester.pumpAndSettle();
    expect(find.text('No server yet? Try the demo'), findsNothing);
  });
}
