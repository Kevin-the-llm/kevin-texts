// The server's own agents: the builder that repairs it, and the security agent
// that reads the news for it. You talk with each in a secure chat, and a small
// light shows how it is doing.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'secure.dart';

/// How often an open screen asks how an agent is doing.
const agentLookEvery = Duration(seconds: 5);

/// The words on an agent's switch in Settings.
class AgentWords {
  const AgentWords({
    required this.title,
    required this.offer,
    required this.missing,
    required this.on,
    required this.started,
    required this.turnOff,
  });
  final String title, offer, missing, on, started, turnOff;
}

AgentWords agentWords(ServerAgent agent) => switch (agent) {
  ServerAgent.builder => const AgentWords(
    title: 'Builder chat',
    offer: 'Chat with the agent that looks after your server.',
    missing: 'Your server has no builder for you.',
    on: 'On. The builder is in your chat list.',
    started: 'The builder is in your chat list now.',
    turnOff: 'Turn off builder chat?',
  ),
  ServerAgent.security => const AgentWords(
    title: 'Security chat',
    offer: 'Get a message when security news affects your devices.',
    missing: 'Your server has no security agent for you.',
    on: 'On. The security agent is in your chat list.',
    started: 'The security agent is in your chat list now.',
    turnOff: 'Turn off security chat?',
  ),
};

/// What the light says, in words: color alone is not enough for everyone.
String agentStatusWords(ServerAgent agent, AgentStatus status) {
  if (status == AgentStatus.off) return 'Not running';
  // It always works on the processor, so that is no news.
  if (agent == ServerAgent.security) return 'Watching the security news';
  if (status == AgentStatus.gpu) return 'Ready, on the graphics card';
  return 'Slower, on the processor';
}

Color agentStatusColor(ServerAgent agent, AgentStatus status) {
  if (status == AgentStatus.off) return const Color(0xFFD03A2F);
  if (status == AgentStatus.cpu && agent != ServerAgent.security) {
    return const Color(0xFFE0A100);
  }
  return const Color(0xFF2E9E4F);
}

/// An agent's light and its words. It asks the server again every few
/// seconds while the app is in front.
class AgentLight extends StatefulWidget {
  const AgentLight({
    super.key,
    required this.agent,
    required this.api,
    this.onStatus,
  });
  final ServerAgent agent;
  final SecureApi api;

  /// Called with each answer, for a screen that shows more than the light.
  final ValueChanged<AgentStatus>? onStatus;

  @override
  State<AgentLight> createState() => _AgentLightState();
}

class _AgentLightState extends State<AgentLight> with WidgetsBindingObserver {
  /// Null until the first answer.
  AgentStatus? _status;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _timer?.cancel();
    if (state == AppLifecycleState.resumed) _start();
  }

  void _start() {
    _look();
    _timer = Timer.periodic(agentLookEvery, (_) => _look());
  }

  /// An agent that can't be reached is as good as not running.
  Future<void> _look() async {
    AgentStatus status;
    try {
      final agents = await widget.api.agents();
      status = agents[widget.agent] ?? AgentStatus.off;
    } catch (_) {
      status = AgentStatus.off;
    }
    if (!mounted) return;
    setState(() => _status = status);
    widget.onStatus?.call(status);
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final status = _status;
    return Row(
      children: [
        Container(
          key: const Key('agent-light'),
          width: 11,
          height: 11,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: status == null
                ? k.edge
                : agentStatusColor(widget.agent, status),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            status == null ? 'Looking' : agentStatusWords(widget.agent, status),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: k.ink,
            ),
          ),
        ),
      ],
    );
  }
}

/// The switch for one agent's chat in Settings. On means this phone has a chat
/// with it. It is gray while the server doesn't offer the agent.
class AgentSwitch extends StatefulWidget {
  const AgentSwitch({
    super.key,
    required this.agent,
    required this.api,
    required this.secureOn,
  });
  final ServerAgent agent;
  final SecureApi api;
  final bool secureOn;

  @override
  State<AgentSwitch> createState() => _AgentSwitchState();
}

class _AgentSwitchState extends State<AgentSwitch> {
  bool _offered = false;
  SecureChat? _chat;
  bool _looked = false;
  bool _reached = true;
  bool _busy = false;

  AgentWords get _agentWords => agentWords(widget.agent);

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void didUpdateWidget(AgentSwitch old) {
    super.didUpdateWidget(old);
    if (old.secureOn != widget.secureOn) _look();
  }

  Future<void> _look() async {
    var offered = false;
    SecureChat? chat;
    var reached = true;
    if (widget.secureOn) {
      try {
        chat = await _findChat();
        final agents = await widget.api.agents();
        offered = agents.containsKey(widget.agent);
      } catch (_) {
        reached = false;
      }
    }
    if (!mounted) return;
    setState(() {
      _offered = offered;
      _chat = chat;
      _reached = reached;
      _looked = true;
    });
  }

  Future<SecureChat?> _findChat() async {
    for (final chat in await widget.api.chats()) {
      if (chat.agent == widget.agent) return chat;
    }
    return null;
  }

  Future<void> _change(bool on) async {
    if (!on && !await _sureToTurnOff()) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      if (on) {
        await widget.api.create([widget.agent.account]);
        _say(_agentWords.started);
      } else {
        await widget.api.forget(_chat!.id);
      }
    } on SecureProblem catch (e) {
      _say(e.words);
    } catch (_) {
      _say('That did not work. Try again.');
    }
    await _look();
    if (mounted) setState(() => _busy = false);
  }

  Future<bool> _sureToTurnOff() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(_agentWords.turnOff),
          content: const Text(
            'The chat and its messages leave this phone. You can start a '
            'new one later.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Turn off'),
            ),
          ],
        ),
      ) ==
      true;

  void _say(String words) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(words)));
  }

  String _words() {
    if (!widget.secureOn) return 'Turn on secure chat first.';
    if (!_looked) return 'Looking';
    if (_chat != null) return _agentWords.on;
    if (!_reached) return 'Your server can\'t be reached now.';
    if (!_offered) return _agentWords.missing;
    return _agentWords.offer;
  }

  @override
  Widget build(BuildContext context) {
    // Few servers have it, so its switch takes no room on the others.
    if (widget.agent == ServerAgent.security && !_offered && _chat == null) {
      return const SizedBox.shrink();
    }
    final canChange = !_busy && (_chat != null || _offered);
    return SwitchListTile(
      key: Key('${widget.agent.name}-switch'),
      title: Text(_agentWords.title),
      subtitle: Text(_words()),
      value: _chat != null,
      onChanged: canChange ? _change : null,
    );
  }
}
