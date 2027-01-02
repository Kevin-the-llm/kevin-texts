// One chat in a floating bubble (BubbleActivity.kt). Android closes this
// screen when the person taps the bubble again, so there is no chat list.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_list.dart';
import 'chat_screen.dart';
import 'kevin.dart';
import 'look.dart';
import 'texts.dart';

class BubbleApp extends StatelessWidget {
  const BubbleApp({super.key, required this.api, this.kevin});
  final TextsApi api;
  final Kevin? kevin;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: appTheme,
    builder: (_, mode, _) => MaterialApp(
      title: 'Kevin Texts',
      theme: kevinTheme(Brightness.light),
      darkTheme: kevinTheme(Brightness.dark),
      themeMode: mode,
      home: BubbleScreen(api: api, kevin: kevin),
    ),
  );
}

/// What the bubble's chat screen needs, read from the phone.
class _BubbleChat {
  const _BubbleChat(this.thread, this.kevinOn, this.kevinButtons);
  final ChatThread thread;
  final bool kevinOn;
  final Set<String> kevinButtons;
}

class BubbleScreen extends StatefulWidget {
  const BubbleScreen({super.key, required this.api, this.kevin});
  final TextsApi api;
  final Kevin? kevin;

  @override
  State<BubbleScreen> createState() => _BubbleScreenState();
}

class _BubbleScreenState extends State<BubbleScreen> {
  late final Future<_BubbleChat?> _chat = _findChat();

  /// The chat the bubble is for. Null: it is gone, or can't be read now.
  Future<_BubbleChat?> _findChat() async {
    try {
      final id = (await widget.api.takeLaunch())?.threadId;
      if (id == null) return null;
      final thread = await findChat(widget.api, id);
      if (thread == null) return null;
      final isKevinOff = await widget.api.setting(kevinOffSetting) == 'on';
      final buttons = await widget.api.setting(kevinButtonsSetting);
      return _BubbleChat(thread, !isKevinOff, parseKevinButtons(buttons));
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_BubbleChat?>(
    future: _chat,
    builder: (context, found) {
      if (found.connectionState != ConnectionState.done) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      final chat = found.data;
      if (chat == null) return const _NoChat();
      return ChatScreen(
        api: widget.api,
        threadId: chat.thread.id,
        title: chat.thread.title,
        addresses: chat.thread.addresses,
        names: chat.thread.names,
        kevin: chat.kevinOn ? widget.kevin : null,
        kevinButtons: chat.kevinButtons,
        // Only text chats get bubbles (Notifier.kt).
        kind: ChatKind.plain,
      );
    },
  );
}

class _NoChat extends StatelessWidget {
  const _NoChat();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'This chat can\'t be shown here. Open Kevin Texts to see your '
              'chats.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                color: KevinColors.of(context).soft,
              ),
            ),
            const SizedBox(height: 16),
            const TextButton(
              onPressed: SystemNavigator.pop,
              child: Text('Close'),
            ),
          ],
        ),
      ),
    ),
  );
}
