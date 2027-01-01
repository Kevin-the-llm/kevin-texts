// Recording a voice message, and the one that waits above the text box.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'file_tiles.dart';
import 'look.dart';
import 'parts.dart';
import 'texts.dart';

/// Takes the place of the text box while a voice message is recorded.
class RecordingBar extends StatefulWidget {
  const RecordingBar({
    super.key,
    required this.api,
    required this.longest,
    required this.onEnd,
  });
  final TextsApi api;

  /// The recording stops by itself here: more does not fit in one text.
  final Duration longest;

  /// The recording ended. Null: there is nothing to send.
  final void Function(Picked? voice) onEnd;

  @override
  State<RecordingBar> createState() => _RecordingBarState();
}

class _RecordingBarState extends State<RecordingBar>
    with WidgetsBindingObserver {
  static const _second = Duration(seconds: 1);
  var _length = Duration.zero;
  late final Timer _clock;
  bool _isEnding = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _clock = Timer.periodic(_second, (_) => _tick());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock.cancel();
    // The chat closed in the middle of it.
    if (!_isEnding) widget.api.cancelRecording().catchError((_) {});
    super.dispose();
  }

  /// The microphone is never on while the person is in another app. What was
  /// said so far is kept.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final isHidden =
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;
    if (isHidden) _finish();
  }

  void _tick() {
    setState(() => _length += _second);
    if (_length >= widget.longest) _finish();
  }

  Future<void> _finish() async {
    if (_isEnding) return;
    _isEnding = true;
    _clock.cancel();
    Picked? voice;
    try {
      voice = await widget.api.finishRecording();
    } catch (_) {
      // Said below, as for an empty recording.
    }
    if (!mounted) {
      if (voice != null) widget.api.dropPicture(voice.token).catchError((_) {});
      return;
    }
    if (voice == null) _sayNothingRecorded();
    widget.onEnd(voice);
  }

  void _sayNothingRecorded() => ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text('Nothing was recorded. Try again.'),
      behavior: SnackBarBehavior.floating,
      margin: chatNoteMargin,
    ),
  );

  void _discard() {
    if (_isEnding) return;
    _isEnding = true;
    widget.api.cancelRecording().catchError((_) {});
    widget.onEnd(null);
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Row(
        children: [
          RoundButton(
            icon: Icons.delete_outline,
            label: 'Discard the recording',
            onTap: _discard,
          ),
          const SizedBox(width: 16),
          Icon(Icons.mic, color: k.coralText),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Recording ${lengthWords(_length)}',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: k.ink,
              ),
            ),
          ),
          const SizedBox(width: 8),
          RoundButton(
            icon: Icons.stop,
            label: 'Stop recording',
            filled: true,
            onTap: _finish,
          ),
        ],
      ),
    );
  }
}

/// The recorded voice message above the text box: listen to it, or take it
/// out. Send is in its usual place.
class UnsentVoice extends StatelessWidget {
  const UnsentVoice({
    super.key,
    required this.api,
    required this.voice,
    required this.onDrop,
  });
  final TextsApi api;
  final Picked voice;
  final VoidCallback onDrop;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
      decoration: BoxDecoration(
        color: k.chip,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Expanded(
            child: AudioMessage.unsent(
              api: api,
              id: voice.token,
              length: voice.voiceLength ?? Duration.zero,
            ),
          ),
          IconButton(
            onPressed: onDrop,
            tooltip: 'Take this voice message out',
            icon: Icon(Icons.close, color: k.chipInk),
          ),
        ],
      ),
    );
  }
}
