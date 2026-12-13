import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/kevin_screens.dart';
import 'package:kevintexts/server_ca.dart';
import 'package:material_ui/material_ui.dart';

import 'kevin_screens_test.dart' show FakeKevin;

const _channel = MethodChannel('io.github.kevin_the_llm.kevintexts/server_ca');

/// The Android side in memory. [installed] are the phone's own CAs.
class FakeAndroidCas {
  bool phoneCas = false;
  bool bundled = false;
  List<String> installed = ['CN=Home CA'];

  Future<Object?> answer(MethodCall call) async {
    if (call.method == 'usePhoneCas') {
      phoneCas = (call.arguments as Map)['on'] == true;
    }
    if (bundled) {
      return {
        'pems': ['bundled pem'],
        'names': ['CN=Built in'],
        'bundled': true,
        'phoneCas': phoneCas,
      };
    }
    final names = phoneCas ? installed : <String>[];
    final pems = <String>[];
    for (final name in names) {
      pems.add('pem of $name');
    }
    return {
      'pems': pems,
      'names': names,
      'bundled': false,
      'phoneCas': phoneCas,
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeAndroidCas android;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    android = FakeAndroidCas();
    ServerCaChannel.current = const ServerCas();
    messenger.setMockMethodCallHandler(_channel, android.answer);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
    ServerCaChannel.current = const ServerCas();
  });

  Future<void> openSignIn(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(home: KevinSignIn(kevin: FakeKevin())));
    await tester.pumpAndSettle();
  }

  testWidgets('turned on, Kevin trusts only the phone\'s CAs', (tester) async {
    await openSignIn(tester);
    expect(find.textContaining('usual public'), findsOneWidget);
    expect(ServerCaChannel.currentBytes(), isNull);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(find.text('Kevin trusts only: CN=Home CA'), findsOneWidget);
    expect(ServerCaChannel.currentBytes(), isNotNull);
  });

  testWidgets('turned on with no CA installed, it says to install one', (
    tester,
  ) async {
    android.installed = [];
    await openSignIn(tester);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(find.textContaining('No CA certificate is installed'), findsOne);
    expect(ServerCaChannel.currentBytes(), isNull);
  });

  testWidgets('turned off again, the public CAs are back', (tester) async {
    android.phoneCas = true;
    await openSignIn(tester);
    expect(find.text('Kevin trusts only: CN=Home CA'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(find.textContaining('usual public'), findsOneWidget);
    expect(ServerCaChannel.currentBytes(), isNull);
  });

  testWidgets('a CA bundled in the build has no switch', (tester) async {
    android.bundled = true;
    await openSignIn(tester);

    expect(find.textContaining('This build trusts'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
  });
}
