import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/builder.dart';
import 'package:kevintexts/secure.dart';
import 'package:kevintexts/secure_screens.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show app, now;
import 'secure_test.dart' show FakeSecure, chatOf;
import 'tooltip_finder.dart';

final builderChat = SecureChat(
  id: '!builder',
  members: const [builderAccount],
  names: const ['Builder'],
  name: null,
  date: DateTime(2026, 12, 24, 9),
  snippet: '',
  unread: 0,
  private: false,
);

ServerBuilder builderThatIs(BuilderStatus status) =>
    ServerBuilder(builderAccount, status);

Widget settingsRow(FakeSecure api, {bool secureOn = true}) => app(
  Scaffold(
    body: BuilderSwitch(api: api, secureOn: secureOn),
  ),
);

Color lightColor(WidgetTester tester) {
  final light = tester.widget<Container>(
    find.byKey(const Key('builder-light')),
  );
  return (light.decoration! as BoxDecoration).color!;
}

SwitchListTile builderSwitch(WidgetTester tester) =>
    tester.widget(find.byKey(const Key('builder-switch')));

void main() {
  testWidgets('the light follows the builder while the chat is open', (
    tester,
  ) async {
    final api = FakeSecure()..serverBuilder = builderThatIs(BuilderStatus.gpu);
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: api,
          texts: FakeTexts(),
          chat: builderChat,
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ready, on the graphics card'), findsOneWidget);
    expect(lightColor(tester), builderStatusColor(BuilderStatus.gpu));

    api.serverBuilder = builderThatIs(BuilderStatus.cpu);
    await tester.pump(builderLookEvery);
    await tester.pump();
    expect(find.text('Slower, on the processor'), findsOneWidget);
    expect(lightColor(tester), builderStatusColor(BuilderStatus.cpu));

    api.serverBuilder = builderThatIs(BuilderStatus.off);
    await tester.pump(builderLookEvery);
    await tester.pump();
    expect(find.text('Not running'), findsOneWidget);
    expect(lightColor(tester), builderStatusColor(BuilderStatus.off));
  });

  testWidgets('a builder that stopped is not typing any more', (tester) async {
    final api = FakeSecure()..serverBuilder = builderThatIs(BuilderStatus.cpu);
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: api,
          texts: FakeTexts(),
          chat: builderChat,
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    api.typingNotes.add(('!builder', [builderAccount]));
    await tester.pumpAndSettle();
    expect(find.textContaining('is typing'), findsOneWidget);

    api.serverBuilder = builderThatIs(BuilderStatus.off);
    await tester.pump(builderLookEvery);
    await tester.pump();
    expect(find.textContaining('is typing'), findsNothing);
  });

  testWidgets('a server out of reach shows the red light', (tester) async {
    final api = FakeSecure()..builderFails = true;
    await tester.pumpWidget(app(Scaffold(body: BuilderLight(api: api))));
    await tester.pump();
    expect(find.text('Not running'), findsOneWidget);
  });

  testWidgets('other chats have no light', (tester) async {
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: FakeSecure(),
          texts: FakeTexts(),
          chat: chatOf(),
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BuilderLight), findsNothing);
    expect(find.text('Secure chat'), findsOneWidget);
  });

  testWidgets('Kevin can not be let into the builder chat', (tester) async {
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: FakeSecure(),
          texts: FakeTexts(),
          chat: builderChat,
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(findTooltip('Chat settings'));
    await tester.pumpAndSettle();
    expect(find.text('Safety number'), findsOneWidget);
    expect(find.text('Kevin can help'), findsNothing);
  });

  testWidgets('the switch is gray when the server has no builder', (
    tester,
  ) async {
    await tester.pumpWidget(settingsRow(FakeSecure()));
    await tester.pumpAndSettle();
    expect(find.text('Your server has no builder for you.'), findsOneWidget);
    expect(builderSwitch(tester).onChanged, isNull);
  });

  testWidgets('the switch is gray while secure chat is off', (tester) async {
    await tester.pumpWidget(settingsRow(FakeSecure(), secureOn: false));
    await tester.pumpAndSettle();
    expect(find.text('Turn on secure chat first.'), findsOneWidget);
    expect(builderSwitch(tester).onChanged, isNull);
  });

  testWidgets('turning it on starts a chat with the builder', (tester) async {
    final api = FakeSecure()..serverBuilder = builderThatIs(BuilderStatus.gpu);
    await tester.pumpWidget(settingsRow(api));
    await tester.pumpAndSettle();
    api.list = [builderChat];
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    final (accounts, name, private) = api.made.single;
    expect(accounts, [builderAccount]);
    expect(name, isNull);
    expect(private, isFalse);
    expect(builderSwitch(tester).value, isTrue);
  });

  testWidgets('turning it off asks first, then takes the chat away', (
    tester,
  ) async {
    final api = FakeSecure()
      ..serverBuilder = builderThatIs(BuilderStatus.gpu)
      ..list = [builderChat];
    await tester.pumpWidget(settingsRow(api));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.forgotten, isEmpty);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn off'));
    await tester.pumpAndSettle();
    expect(api.forgotten, ['!builder']);
    expect(builderSwitch(tester).value, isFalse);
  });
}
