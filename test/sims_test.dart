import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/sims.dart';
import 'package:kevintexts/texts.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show boxText;
import 'scheduled_test.dart' show holdSend, openChat;
import 'tooltip_finder.dart';

const home = Sim(1, 'Home'), work = Sim(2, 'Work');

FakeTexts withTwoSims({int usualSim = 1}) => FakeTexts()
  ..sims = const [home, work]
  ..usualSim = usualSim;

Future<void> typeAndSend(WidgetTester tester, String words) async {
  await tester.enterText(find.byType(TextField), words);
  await tester.pump();
  await tester.tap(findTooltip('Send'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a phone with one SIM shows nothing about SIMs', (tester) async {
    await openChat(tester, FakeTexts());
    expect(find.byType(SimLine), findsNothing);
  });

  testWidgets('the line names the SIM, and a tap changes it', (tester) async {
    final api = withTwoSims();
    await openChat(tester, api);
    await tester.tap(find.text('Send from Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Work'));
    await tester.pumpAndSettle();
    expect(api.chosenSims, {7: 2});
    expect(find.text('Send from Work'), findsOneWidget);
  });

  testWidgets('with no SIM set, Send asks for one and then sends', (
    tester,
  ) async {
    final api = withTwoSims(usualSim: -1);
    await openChat(tester, api);
    expect(find.text('Choose a SIM'), findsOneWidget);
    await typeAndSend(tester, 'Hello');
    expect(api.sent, isEmpty);
    await tester.tap(find.text('Work'));
    await tester.pumpAndSettle();
    expect(api.chosenSims, {7: 2});
    expect(api.sent, [('+15550107', 'Hello')]);
  });

  testWidgets('no SIM chosen: the words stay in the box', (tester) async {
    final api = withTwoSims(usualSim: -1);
    await openChat(tester, api);
    await typeAndSend(tester, 'Hello');
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(api.sent, isEmpty);
    expect(boxText(tester), 'Hello');
  });

  testWidgets('a scheduled text needs a SIM before it waits', (tester) async {
    final api = withTwoSims(usualSim: -1);
    await openChat(tester, api);
    await holdSend(tester, 'Hello');
    await tester.tap(find.text('Tomorrow'));
    await tester.pumpAndSettle();
    expect(api.scheduled, isEmpty);
    await tester.tap(find.text('Work'));
    await tester.pumpAndSettle();
    expect(api.chosenSims, {7: 2});
    expect(api.scheduled[7], hasLength(1));
  });

  testWidgets('a waiting text names the SIM chosen for it', (tester) async {
    final api = withTwoSims()
      ..scheduled[7] = [
        ScheduledText(
          id: 1,
          title: 'Sam',
          body: 'Hi',
          sendAt: DateTime(2026, 11, 22, 8),
          simName: 'Work',
        ),
      ];
    await openChat(tester, api);
    expect(find.textContaining(', from Work'), findsOneWidget);
  });

  testWidgets('a SIM changed in the phone\'s settings shows on return', (
    tester,
  ) async {
    final api = withTwoSims();
    await openChat(tester, api);
    api.usualSim = 2;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Send from Work'), findsOneWidget);
  });

  test('the phone\'s answer is read', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('io.github.kevin_the_llm.kevintexts/texts');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'chatSims');
      expect(call.arguments, {'thread': 7});
      return {
        'sims': [
          {'id': 1, 'name': 'Home'},
          {'id': 2, 'name': 'Work'},
        ],
        'current': 2,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final chatSims = await Texts().chatSims(7);
    expect(chatSims.hasChoice, isTrue);
    expect(chatSims.current?.name, 'Work');
  });
}
