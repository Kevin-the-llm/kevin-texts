// The files of a picture text that are no picture or video: a voice message
// plays right in the chat, and a contact card or any other file opens in the
// phone's own app for it.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'contact_card.dart';
import 'look.dart';
import 'texts.dart';

/// The tile for one attached file.
class FileTile extends StatelessWidget {
  const FileTile({
    super.key,
    required this.api,
    required this.part,
    required this.width,
  });
  final TextsApi api;
  final TextPart part;
  final double width;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return Container(
      width: width,
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      color: k.chip,
      child: part.isAudio
          ? AudioMessage(api: api, id: part.id)
          : _OpenableFile(api: api, part: part),
    );
  }
}

/// "0:07" or "12:05".
String lengthWords(Duration length) {
  final seconds = (length.inSeconds % 60).toString().padLeft(2, '0');
  return '${length.inMinutes}:$seconds';
}

void _say(BuildContext context, String words) =>
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(words),
        behavior: SnackBarBehavior.floating,
        margin: chatNoteMargin,
      ),
    );

/// A sound with a play button, its progress and its time.
class AudioMessage extends StatefulWidget {
  /// A sound of a picture text, by its part id.
  const AudioMessage({super.key, required this.api, required this.id})
    : unsentLength = null;

  /// A voice message that is not sent yet, by its token.
  const AudioMessage.unsent({
    super.key,
    required this.api,
    required this.id,
    required Duration length,
  }) : unsentLength = length;

  final TextsApi api;
  final int id;

  /// How long an unsent voice message is. Null for a sound of a picture text.
  final Duration? unsentLength;
  bool get _isUnsent => unsentLength != null;

  @override
  State<AudioMessage> createState() => _AudioMessageState();
}

class _AudioMessageState extends State<AudioMessage> {
  /// Null: not known, or the phone can't read it.
  late Duration? _length = widget.unsentLength;
  SoundState? _sound;
  Timer? _whilePlaying;

  bool get _playing => _sound?.playing ?? false;

  @override
  void initState() {
    super.initState();
    if (!widget._isUnsent) _readLength();
    // It may already play: a scroll away and back makes a new tile.
    _readSound();
  }

  @override
  void dispose() {
    _whilePlaying?.cancel();
    super.dispose();
  }

  Future<void> _readLength() async {
    final length = await widget.api
        .soundLength(widget.id)
        .catchError((_) => null);
    if (mounted) setState(() => _length = length);
  }

  /// Ask where the sound is, and keep asking only while it plays.
  Future<void> _readSound() async {
    final sound = await widget.api
        .soundState(widget.id, unsent: widget._isUnsent)
        .catchError((_) => null);
    if (!mounted) return;
    setState(() => _sound = sound);
    if (!_playing) {
      _whilePlaying?.cancel();
      _whilePlaying = null;
      return;
    }
    _whilePlaying ??= Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _readSound(),
    );
  }

  Future<void> _toggle() async {
    final works = await widget.api
        .toggleSound(widget.id, unsent: widget._isUnsent)
        .catchError((_) => false);
    if (!mounted) return;
    if (!works) _say(context, 'This audio message can\'t be played.');
    await _readSound();
  }

  double _progress() {
    final length = _length;
    final sound = _sound;
    if (length == null || sound == null || length == Duration.zero) return 0;
    final done = sound.position.inMilliseconds / length.inMilliseconds;
    return done.clamp(0, 1);
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final shownTime = _sound?.position ?? _length;
    return Semantics(
      button: true,
      label: _playing
          ? 'An audio message. Tap to pause it.'
          : 'An audio message. Tap to play it.',
      excludeSemantics: true,
      onTap: _toggle,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggle,
        child: Row(
          children: [
            Icon(
              _playing ? Icons.pause_circle : Icons.play_circle,
              size: 44,
              color: k.chipInk,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: LinearProgressIndicator(
                value: _progress(),
                color: k.chipInk,
                backgroundColor: k.edge,
              ),
            ),
            if (shownTime != null) ...[
              const SizedBox(width: 10),
              Text(
                lengthWords(shownTime),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: k.chipInk,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _OpenableFile extends StatefulWidget {
  const _OpenableFile({required this.api, required this.part});
  final TextsApi api;
  final TextPart part;

  @override
  State<_OpenableFile> createState() => _OpenableFileState();
}

class _OpenableFileState extends State<_OpenableFile> {
  /// Who is on a contact card, once it is read.
  List<String> _names = const [];

  @override
  void initState() {
    super.initState();
    if (widget.part.isContactCard) _readNames();
  }

  Future<void> _readNames() async {
    final card = await widget.api
        .smallFile(widget.part.id)
        .catchError((_) => null);
    if (card == null || !mounted) return;
    setState(() => _names = contactCardNames(card));
  }

  Future<void> _open() async {
    final opened = await widget.api
        .openFile(widget.part.id)
        .catchError((_) => FileOpened.failed);
    if (!mounted) return;
    switch (opened) {
      case FileOpened.opened:
        break;
      case FileOpened.noApp:
        _say(context, 'No app on this phone can open this file.');
      case FileOpened.isApp:
        _say(
          context,
          'This file is an app. Kevin Texts does not open apps from a text.',
        );
      case FileOpened.failed:
        _say(context, 'This file can\'t be opened.');
    }
  }

  String _title() {
    if (_names.length == 1) return _names.first;
    if (_names.length > 1) {
      return '${_names.first} and ${_names.length - 1} more';
    }
    if (widget.part.isContactCard) return 'Contact card';
    return widget.part.name.isEmpty ? 'File' : widget.part.name;
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final isCard = widget.part.isContactCard;
    final title = _title();
    final hint = isCard && _names.isNotEmpty
        ? 'Contact card. Tap to open it.'
        : 'Tap to open it.';
    return Semantics(
      button: true,
      label: '$title. $hint',
      excludeSemantics: true,
      onTap: _open,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _open,
        child: Row(
          children: [
            Icon(
              isCard ? Icons.person : Icons.insert_drive_file_outlined,
              size: 32,
              color: k.chipInk,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: k.ink,
                    ),
                  ),
                  Text(hint, style: TextStyle(fontSize: 13, color: k.chipInk)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
