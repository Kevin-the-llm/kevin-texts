// The builder: the agent that looks after your server. You talk with it in a
// secure chat, and a small light shows how it is doing.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'secure.dart';

/// How often an open screen asks how the builder is doing.
const builderLookEvery = Duration(seconds: 5);

/// What the light says, in words: color alone is not enough for everyone.
String builderStatusWords(BuilderStatus status) => switch (status) {
  BuilderStatus.gpu => 'Ready, on the graphics card',
  BuilderStatus.cpu => 'Slower, on the processor',
  BuilderStatus.off => 'Not running',
};

Color builderStatusColor(BuilderStatus status) => switch (status) {
  BuilderStatus.gpu => const Color(0xFF2E9E4F),
  BuilderStatus.cpu => const Color(0xFFE0A100),
  BuilderStatus.off => const Color(0xFFD03A2F),
};

/// The builder's light and its words. It asks the server again every few
/// seconds while the app is in front.
class BuilderLight extends StatefulWidget {
  const BuilderLight({super.key, required this.api, this.onStatus});
  final SecureApi api;

  /// Called with each answer, for a screen that shows more than the light.
  final ValueChanged<BuilderStatus>? onStatus;

  @override
  State<BuilderLight> createState() => _BuilderLightState();
}

class _BuilderLightState extends State<BuilderLight>
    with WidgetsBindingObserver {
  /// Null until the first answer.
  BuilderStatus? _status;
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
    _timer = Timer.periodic(builderLookEvery, (_) => _look());
  }

  /// A builder that can't be reached is as good as not running.
  Future<void> _look() async {
    BuilderStatus status;
    try {
      final builder = await widget.api.builder();
      status = builder?.status ?? BuilderStatus.off;
    } catch (_) {
      status = BuilderStatus.off;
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
          key: const Key('builder-light'),
          width: 11,
          height: 11,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: status == null ? k.edge : builderStatusColor(status),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            status == null ? 'Looking' : builderStatusWords(status),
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

/// The "Builder chat" switch in Settings. On means this phone has a chat with
/// the builder. It is gray while the server offers no builder.
class BuilderSwitch extends StatefulWidget {
  const BuilderSwitch({super.key, required this.api, required this.secureOn});
  final SecureApi api;
  final bool secureOn;

  @override
  State<BuilderSwitch> createState() => _BuilderSwitchState();
}

class _BuilderSwitchState extends State<BuilderSwitch> {
  ServerBuilder? _builder;
  SecureChat? _chat;
  bool _looked = false;
  bool _reached = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void didUpdateWidget(BuilderSwitch old) {
    super.didUpdateWidget(old);
    if (old.secureOn != widget.secureOn) _look();
  }

  Future<void> _look() async {
    ServerBuilder? builder;
    SecureChat? chat;
    var reached = true;
    if (widget.secureOn) {
      try {
        chat = await _findChat();
        builder = await widget.api.builder();
      } catch (_) {
        reached = false;
      }
    }
    if (!mounted) return;
    setState(() {
      _builder = builder;
      _chat = chat;
      _reached = reached;
      _looked = true;
    });
  }

  Future<SecureChat?> _findChat() async {
    for (final chat in await widget.api.chats()) {
      if (chat.isBuilder) return chat;
    }
    return null;
  }

  Future<void> _change(bool on) async {
    if (!on && !await _sureToTurnOff()) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      if (on) {
        await widget.api.create([_builder!.account]);
        _say('The builder is in your chat list now.');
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
          title: const Text('Turn off builder chat?'),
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
    if (_chat != null) return 'On. The builder is in your chat list.';
    if (!_reached) return 'Your server can\'t be reached now.';
    if (_builder == null) return 'Your server has no builder for you.';
    return 'Chat with the agent that looks after your server.';
  }

  @override
  Widget build(BuildContext context) {
    final canChange = !_busy && (_chat != null || _builder != null);
    return SwitchListTile(
      key: const Key('builder-switch'),
      title: const Text('Builder chat'),
      subtitle: Text(_words()),
      value: _chat != null,
      onChanged: canChange ? _change : null,
    );
  }
}
