import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/agents.dart';
import 'package:kevintexts/secure.dart';
import 'package:kevintexts/secure_screens.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_texts.dart';
import 'kevin_screens_test.dart' show app, now;
import 'secure_test.dart' show FakeSecure, chatOf;
import 'tooltip_finder.dart';

final builderChat = SecureChat(
  id: '!builder',
  members: [ServerAgent.builder.account],
  names: const ['Builder'],
  name: null,
  date: DateTime(2026, 12, 24, 9),
  snippet: '',
  unread: 0,
  private: false,
);

final securityChat = SecureChat(
  id: '!security',
  members: [ServerAgent.security.account],
  names: const ['Security'],
  name: null,
  date: DateTime(2026, 12, 24, 9),
  snippet: '',
  unread: 0,
  private: false,
);

/// The switches of all agents, as Settings shows them.
Widget settingsRow(FakeSecure api, {bool secureOn = true}) => app(
  Scaffold(
    body: Column(
      children: [
        for (final agent in ServerAgent.values)
          AgentSwitch(agent: agent, api: api, secureOn: secureOn),
      ],
    ),
  ),
);

Color lightColor(WidgetTester tester) {
  final light = tester.widget<Container>(find.byKey(const Key('agent-light')));
  return (light.decoration! as BoxDecoration).color!;
}

final securitySwitch = find.byKey(const Key('security-switch'));

SwitchListTile builderSwitch(WidgetTester tester) =>
    tester.widget(find.byKey(const Key('builder-switch')));

void main() {
  testWidgets('the light follows the builder while the chat is open', (
    tester,
  ) async {
    final api = FakeSecure()
      ..serverAgents = {ServerAgent.builder: AgentStatus.gpu};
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
    expect(
      lightColor(tester),
      agentStatusColor(ServerAgent.builder, AgentStatus.gpu),
    );

    api.serverAgents = {ServerAgent.builder: AgentStatus.cpu};
    await tester.pump(agentLookEvery);
    await tester.pump();
    expect(find.text('Slower, on the processor'), findsOneWidget);
    expect(
      lightColor(tester),
      agentStatusColor(ServerAgent.builder, AgentStatus.cpu),
    );

    api.serverAgents = {ServerAgent.builder: AgentStatus.off};
    await tester.pump(agentLookEvery);
    await tester.pump();
    expect(find.text('Not running'), findsOneWidget);
    expect(
      lightColor(tester),
      agentStatusColor(ServerAgent.builder, AgentStatus.off),
    );
  });

  testWidgets('a builder that stopped is not typing any more', (tester) async {
    final api = FakeSecure()
      ..serverAgents = {ServerAgent.builder: AgentStatus.cpu};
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
    api.typingNotes.add(('!builder', [ServerAgent.builder.account]));
    await tester.pumpAndSettle();
    expect(find.textContaining('is typing'), findsOneWidget);

    api.serverAgents = {ServerAgent.builder: AgentStatus.off};
    await tester.pump(agentLookEvery);
    await tester.pump();
    expect(find.textContaining('is typing'), findsNothing);
  });

  testWidgets('a server out of reach shows the red light', (tester) async {
    final api = FakeSecure()..agentsFail = true;
    await tester.pumpWidget(
      app(
        Scaffold(
          body: AgentLight(agent: ServerAgent.builder, api: api),
        ),
      ),
    );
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
    expect(find.byType(AgentLight), findsNothing);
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
    final api = FakeSecure()
      ..serverAgents = {ServerAgent.builder: AgentStatus.gpu};
    await tester.pumpWidget(settingsRow(api));
    await tester.pumpAndSettle();
    api.list = [builderChat];
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    final (accounts, name, private) = api.made.single;
    expect(accounts, [ServerAgent.builder.account]);
    expect(name, isNull);
    expect(private, isFalse);
    expect(builderSwitch(tester).value, isTrue);
  });

  testWidgets('turning it off asks first, then takes the chat away', (
    tester,
  ) async {
    final api = FakeSecure()
      ..serverAgents = {ServerAgent.builder: AgentStatus.gpu}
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

  testWidgets('a server with one agent shows no security switch', (
    tester,
  ) async {
    final api = FakeSecure()
      ..serverAgents = {ServerAgent.builder: AgentStatus.gpu};
    await tester.pumpWidget(settingsRow(api));
    await tester.pumpAndSettle();
    expect(find.byType(Switch), findsOneWidget);
    expect(securitySwitch, findsNothing);
  });

  testWidgets('each agent has its own switch and chat', (tester) async {
    final api = FakeSecure()
      ..serverAgents = {
        ServerAgent.builder: AgentStatus.gpu,
        ServerAgent.security: AgentStatus.cpu,
      }
      ..list = [builderChat];
    await tester.pumpWidget(settingsRow(api));
    await tester.pumpAndSettle();
    expect(builderSwitch(tester).value, isTrue);
    expect(tester.widget<SwitchListTile>(securitySwitch).value, isFalse);

    api.list = [builderChat, securityChat];
    await tester.tap(securitySwitch);
    await tester.pumpAndSettle();
    final (accounts, _, _) = api.made.single;
    expect(accounts, [ServerAgent.security.account]);
    expect(tester.widget<SwitchListTile>(securitySwitch).value, isTrue);
  });

  testWidgets('the security agent is ready while it uses the processor', (
    tester,
  ) async {
    final api = FakeSecure()
      ..serverAgents = {
        ServerAgent.builder: AgentStatus.off,
        ServerAgent.security: AgentStatus.cpu,
      };
    await tester.pumpWidget(
      app(
        SecureChatScreen(
          api: api,
          texts: FakeTexts(),
          chat: securityChat,
          now: now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Watching the security news'), findsOneWidget);
    expect(
      lightColor(tester),
      agentStatusColor(ServerAgent.builder, AgentStatus.gpu),
    );
  });
}
