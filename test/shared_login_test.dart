import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kevin_shared_login/kevin_shared_login.dart';
import 'package:kevintexts/kevin.dart';
import 'package:kevintexts/kevin_api.dart';
import 'package:kevintexts/kevin_demo.dart';
import 'package:kevintexts/kevin_screens.dart';
import 'package:kevintexts/look.dart';
import 'package:material_ui/material_ui.dart';

import 'kevin_screens_test.dart' show FakeKevin;
import 'kevin_test.dart' show FakeServer, MapMemory;
import 'other_apps.dart';

const kevinAddress = 'https://kevin.example.com';

BorrowAnswer lentLogin({
  String token = 'token-1',
  String loginId = 'sam',
  String address = kevinAddress,
  bool trustsPhoneCas = false,
}) => BorrowAnswer.lent(
  LentLogin(
    accessToken: token,
    kevinAddress: address,
    trustsPhoneCas: trustsPhoneCas,
    loginId: loginId,
  ),
);

void main() {
  late FakeServer server;
  late MapMemory memory;
  late FakeOtherApps otherApps;
  late HomeKevin kevin;
  late String serverAddress;
  var phoneCasTrusted = false;

  /// One engine of the app. Each has its own HomeKevin over the same memory.
  HomeKevin newEngine() => HomeKevin(
    memory,
    otherApps: otherApps,
    trustPhoneCas: () async => phoneCasTrusted = true,
    // The saved address must be https, so every address leads to the test server.
    connect: (_, cookie, keep) =>
        KevinApi(serverAddress, refreshCookie: cookie, onRefreshCookie: keep),
  );

  void saveOwnLogin() {
    memory.map
      ..['kevin-server'] = server.address
      ..['kevin-login'] = 'own-login'
      ..['kevin-refresh'] = 'refreshToken=key-1';
  }

  setUp(() async {
    HttpOverrides.global = null;
    server = FakeServer();
    await server.start();
    serverAddress = server.address;
    memory = MapMemory();
    otherApps = FakeOtherApps();
    phoneCasTrusted = false;
    kevin = newEngine();
  });
  tearDown(() => server.stop());

  group('borrowing', () {
    test('uses the login of another Kevin app, and never renews it', () async {
      otherApps.answer = lentLogin();
      expect(await kevin.borrowLogin(), BorrowResult.borrowed);
      expect(await kevin.state(), KevinState.home);
      expect(await kevin.server(), kevinAddress);
      expect(await kevin.loginToken(), 'token-1');
      expect(server.refreshKeys, isEmpty);
      expect(memory.map.values, isNot(contains('token-1')));
    });

    test('works in an engine with no screen too', () async {
      otherApps.answer = lentLogin();
      await kevin.borrowLogin();
      expect(await newEngine().loginToken(), 'token-1');
    });

    test('asks for a new token when the server refuses one', () async {
      otherApps.answer = lentLogin(token: 'expired');
      await kevin.borrowLogin();
      otherApps.beforeAnswer = (refusedToken) {
        if (refusedToken == 'expired') otherApps.answer = lentLogin();
      };
      expect(await kevin.loginToken(), 'token-1');
      expect(otherApps.refusedTokens.last, 'expired');
    });

    test('nothing to borrow leaves the app signed out', () async {
      expect(await kevin.borrowLogin(), BorrowResult.nothing);
      expect(await kevin.state(), KevinState.signedOut);
    });

    test('says when Kevin can\'t be reached', () async {
      otherApps.answer = const BorrowAnswer.notHome();
      expect(await kevin.borrowLogin(), BorrowResult.notHome);
      expect(memory.map, isEmpty);
    });

    test('refuses an address that is not https', () async {
      otherApps.answer = lentLogin(address: 'http://kevin.example.com');
      expect(await kevin.borrowLogin(), BorrowResult.nothing);
      expect(memory.map, isEmpty);
    });

    test('keeps the app\'s own login', () async {
      saveOwnLogin();
      otherApps.answer = lentLogin();
      expect(await kevin.borrowLogin(), BorrowResult.nothing);
      expect(otherApps.refusedTokens, isEmpty);
      expect(memory.map['kevin-login'], 'own-login');
    });

    test(
      'trusts the phone\'s certificates only when the lender does',
      () async {
        otherApps.answer = lentLogin();
        await kevin.borrowLogin();
        expect(phoneCasTrusted, isFalse);
        await kevin.signOutHere();
        otherApps.answer = lentLogin(trustsPhoneCas: true);
        await kevin.borrowLogin();
        expect(phoneCasTrusted, isTrue);
      },
    );

    test('a new sign-in in the other app ends the borrowed login', () async {
      otherApps.answer = lentLogin();
      await kevin.borrowLogin();
      memory.map['kevin-talk'] = 'talk-of-sam';
      otherApps.answer = lentLogin(loginId: 'someone-else');
      await expectLater(kevin.loginToken(), throwsA(isA<SignedOut>()));
      expect(await kevin.state(), KevinState.signedOut);
      expect(memory.map.containsKey('kevin-talk'), isFalse);
    });

    test('a lender out of reach does not end the borrowed login', () async {
      otherApps.answer = lentLogin();
      await kevin.borrowLogin();
      otherApps.answer = const BorrowAnswer.tryAgain();
      await expectLater(kevin.loginToken(), throwsA(isA<NotHome>()));
      expect(await kevin.state(), KevinState.home);
    });

    test('the demo does not turn into somebody\'s real Kevin', () async {
      otherApps.answer = lentLogin();
      final withDemo = KevinWithDemo(kevin)..startDemo();
      expect(await withDemo.borrowLogin(), BorrowResult.nothing);
      expect(memory.map, isEmpty);
    });
  });

  group('lending', () {
    test('lends the app\'s own login, with a token that works', () async {
      saveOwnLogin();
      final answer = await kevin.lend(null, trustsPhoneCas: true);
      expect(answer.login!.accessToken, server.token);
      expect(answer.login!.kevinAddress, server.address);
      expect(answer.login!.loginId, 'own-login');
      expect(answer.login!.trustsPhoneCas, isTrue);
      expect(answer.login!.pictureKey, 'key-1+');
      expect(memory.map['kevin-refresh'], 'refreshToken=key-1+');
    });

    test('a login from an older version has the same id each time', () async {
      saveOwnLogin();
      memory.map.remove('kevin-login');
      final first = await kevin.lend(null, trustsPhoneCas: false);
      final second = await newEngine().lend(null, trustsPhoneCas: false);
      expect(first.login!.loginId, second.login!.loginId);
    });

    test('renews only for a token that was refused', () async {
      saveOwnLogin();
      final first = await kevin.lend(null, trustsPhoneCas: false);
      await kevin.lend(null, trustsPhoneCas: false);
      expect(server.refreshKeys, hasLength(1));
      final refusedToken = first.login!.accessToken;
      final next = await kevin.lend(refusedToken, trustsPhoneCas: false);
      expect(server.refreshKeys, hasLength(2));
      expect(next.login!.accessToken, isNot(refusedToken));
    });

    test('does not lend on a borrowed login', () async {
      otherApps.answer = lentLogin();
      await kevin.borrowLogin();
      final answer = await kevin.lend(null, trustsPhoneCas: false);
      expect(answer.status, BorrowStatus.signedOut);
    });

    test('signed out, or away from home, lends nothing', () async {
      final signedOut = await kevin.lend(null, trustsPhoneCas: false);
      expect(signedOut.status, BorrowStatus.signedOut);
      saveOwnLogin();
      await server.stop();
      final away = await kevin.lend(null, trustsPhoneCas: false);
      expect(away.status, BorrowStatus.notHome);
    });

    test('two engines that renew together both stay signed in', () async {
      saveOwnLogin();
      final answers = await Future.wait([
        kevin.lend(null, trustsPhoneCas: false),
        newEngine().lend(null, trustsPhoneCas: false),
      ]);
      expect(answers.map((a) => a.status), everyElement(BorrowStatus.lent));
      // Each key was used once.
      expect(server.refreshKeys, ['refreshToken=key-1', 'refreshToken=key-1+']);
      expect(memory.map['kevin-refresh'], 'refreshToken=key-1++');
    });
  });

  group('signing out', () {
    test('signs out the other apps too', () async {
      saveOwnLogin();
      expect(await kevin.signOut(), isTrue);
      expect(otherApps.areSignedOut, isTrue);
      expect(server.logoutKeys, hasLength(1));
    });

    test('a borrowed login is ended by its own app, not here', () async {
      otherApps.answer = lentLogin();
      await kevin.borrowLogin();
      await kevin.signOut();
      expect(await kevin.state(), KevinState.signedOut);
      expect(server.paths, isNot(contains('POST /api/auth/logout')));
      expect(otherApps.areSignedOut, isTrue);
    });

    test('an app that did not answer does not undo the sign-out', () async {
      saveOwnLogin();
      otherApps
        ..answer = lentLogin()
        ..stillSignedIn = const ['io.github.kevin_the_llm.kevin'];
      expect(await kevin.signOut(), isFalse);
      expect(await newEngine().borrowLogin(), BorrowResult.nothing);
      expect(await kevin.state(), KevinState.signedOut);
      // The sign-in screen may still use that login.
      expect(await kevin.borrowLogin(personAsked: true), BorrowResult.borrowed);
      expect(memory.map.containsKey('kevin-left-behind'), isFalse);
    });

    test('does not borrow again while the others sign out', () async {
      saveOwnLogin();
      otherApps.answer = lentLogin();
      BorrowResult? result;
      otherApps.beforeSignOut = () async => result = await kevin.borrowLogin();
      await kevin.signOut();
      expect(result, BorrowResult.nothing);
      expect(await kevin.state(), KevinState.signedOut);
    });
  });

  group('the screens', () {
    Widget app(Widget home) =>
        MaterialApp(theme: kevinTheme(Brightness.light), home: home);

    Widget signInButton(FakeKevin kevin) => app(
      Builder(
        builder: (context) => TextButton(
          onPressed: () => signInToKevin(context, kevin),
          child: const Text('Open'),
        ),
      ),
    );

    testWidgets('sign-in closes when another app is signed in', (tester) async {
      final kevin = FakeKevin()
        ..now = KevinState.signedOut
        ..borrowResult = BorrowResult.borrowed;
      await tester.pumpWidget(signInButton(kevin));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Sign in to Kevin'), findsNothing);
      expect(kevin.now, KevinState.home);
    });

    testWidgets('sign-in says when the other app can\'t reach Kevin', (
      tester,
    ) async {
      final kevin = FakeKevin()
        ..now = KevinState.signedOut
        ..borrowResult = BorrowResult.notHome;
      await tester.pumpWidget(signInButton(kevin));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('signed in to another Kevin app'),
        findsOneWidget,
      );
    });

    Future<void> tapSignOut(WidgetTester tester) async {
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out of Kevin'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
    }

    testWidgets('sign-out asks before changes in other apps are lost', (
      tester,
    ) async {
      final kevin = FakeKevin()..waitingChanges = 2;
      await tester.pumpWidget(app(KevinChatScreen(kevin: kevin)));
      await tester.pumpAndSettle();
      await tapSignOut(tester);
      expect(find.textContaining('2 changes'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(kevin.now, KevinState.home);
    });

    testWidgets('sign-out says when another app did not answer', (
      tester,
    ) async {
      final kevin = FakeKevin()..allAppsAnswer = false;
      await tester.pumpWidget(app(KevinChatScreen(kevin: kevin)));
      await tester.pumpAndSettle();
      await tapSignOut(tester);
      expect(kevin.now, KevinState.signedOut);
      expect(find.textContaining('did not answer'), findsOneWidget);
    });

    testWidgets('a sign-out in another app shows here on return', (
      tester,
    ) async {
      final kevin = FakeKevin();
      await tester.pumpWidget(app(KevinChatScreen(kevin: kevin)));
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      kevin.now = KevinState.signedOut;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('Sign in to talk to Kevin.'), findsOneWidget);
    });
  });
}
