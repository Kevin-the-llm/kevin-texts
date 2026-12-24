// The Kevin buttons in a chat: Replies, Help me write, Sum up.
//
// Nothing here runs by itself. Texts go to Kevin only after the person taps
// one of these buttons, and only the last few texts of the open chat.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'kevin.dart';
import 'kevin_api.dart';
import 'kevin_report.dart';
import 'kevin_screens.dart';
import 'look.dart';
import 'parts.dart';

enum _Panel { replies, sumUp }

class KevinBar extends StatefulWidget {
  const KevinBar({
    super.key,
    required this.kevin,
    required this.lines,
    required this.draft,
    required this.onUse,
    this.show = const {'replies', 'write', 'sumup'},
  });
  final Kevin kevin;

  /// Which buttons show (Settings): "replies", "write", "sumup".
  final Set<String> show;

  /// The last [count] texts of the open chat, read at the moment of the tap.
  final List<ChatLine> Function(int count) lines;

  /// What is in the box now.
  final String Function() draft;

  /// Put Kevin's words in the box. The person still taps Send. [replace]:
  /// take the place of what is in the box; if not, go after it.
  final void Function(String words, {required bool replace}) onUse;

  @override
  State<KevinBar> createState() => _KevinBarState();
}

class _KevinBarState extends State<KevinBar> {
  _Panel? _panel;
  bool _busy = false;
  String? _note;
  List<String> _found = const [];
  int _read = 0;

  /// Ask Kevin, with every way it can fail turned into words (the answer, or
  /// null and why). A person who is not signed in gets the sign-in screen,
  /// then the same question. Not when question [mine] was closed: then
  /// nothing more opens and nothing more is sent.
  Future<(String?, String?)> _ask(int mine, String prompt) async {
    for (var tries = 0; tries < 2; tries++) {
      try {
        return (await askWithLimit(widget.kevin, prompt), null);
      } on SignedOut {
        if (!mounted || mine != _asking || tries > 0) return (null, null);
        if (!await signInToKevin(context, widget.kevin)) {
          return (null, 'Sign in to Kevin to use this.');
        }
        if (!mounted || mine != _asking) return (null, null);
        // The time to sign in is not time that Kevin was slow.
        setState(() => _waits++);
      } on NotHome {
        return (null, kevinAwayWords);
      } on KevinError catch (e) {
        return (null, e.message);
      } catch (_) {
        return (null, 'That did not work. Try again.');
      }
    }
    return (null, null);
  }

  /// Counts the questions. An answer to a question that the person closed,
  /// or asked again, is thrown away.
  int _asking = 0;

  /// A new number starts the count to "Kevin is slow" again.
  int _waits = 0;

  Future<void> _open(_Panel panel) async {
    if (_busy) return;
    final lines = widget.lines(
      panel == _Panel.replies ? kevinReads : kevinSumUpReads,
    );
    final mine = ++_asking;
    setState(() {
      _panel = panel;
      _found = const [];
      _read = 0;
      _note = lines.isEmpty ? 'There are no texts to read yet.' : null;
      _busy = lines.isNotEmpty;
    });
    if (lines.isEmpty) return;
    final (answer, note) = await _ask(
      mine,
      panel == _Panel.replies ? repliesPrompt(lines) : sumUpPrompt(lines),
    );
    if (!mounted || mine != _asking) return;
    setState(() {
      _busy = false;
      _note = note;
      if (answer == null) return;
      // Only now did Kevin read them. "Away" and "not signed in" sent nothing.
      _read = lines.length;
      _found = panel == _Panel.replies
          ? parseReplies(answer)
          : parsePoints(answer);
      if (_found.isEmpty) _note = 'Kevin had no answer. Try again.';
    });
  }

  String _cardTitle(_Panel panel) {
    // Only a note shows: there is nothing to tap.
    if (_found.isEmpty) return 'Kevin';
    if (panel == _Panel.replies) return 'Kevin\'s ideas. Tap one to use it.';
    return 'Kevin\'s sum-up';
  }

  /// Close the card. The buttons work again at once, also while Kevin is
  /// still reading.
  void _close() => setState(() {
    _asking++;
    _panel = null;
    _busy = false;
    _note = null;
  });

  Future<void> _write() async {
    final words = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: KevinColors.of(context).card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => _WriteSheet(
        kevin: widget.kevin,
        lines: widget.lines(kevinReads),
        draft: widget.draft(),
      ),
    );
    if (words != null && words.isNotEmpty) {
      widget.onUse(kevinDraft(words), replace: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final panel = _panel;
    Widget pill(String label, bool on, VoidCallback onTap) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Semantics(
        button: true,
        selected: on,
        enabled: !_busy,
        child: Material(
          color: on ? k.coralDeep : k.card,
          shape: StadiumBorder(
            side: on ? BorderSide.none : BorderSide(color: k.peachEdge),
          ),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: _busy ? null : onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: on ? Colors.white : k.chipInk,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (panel != null)
          Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 12),
            // A long answer scrolls inside the card. It never pushes the
            // box to write in off the screen.
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.4,
            ),
            decoration: BoxDecoration(
              color: k.chip,
              border: Border.all(color: k.peachEdge),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Semantics(
              liveRegion: true,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const KevinFace(size: 24),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DefaultTextStyle.merge(
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: k.chipInk,
                            ),
                            child: _busy
                                ? _WaitWords(
                                    key: ValueKey(_waits),
                                    'Kevin is reading',
                                    slow: 'Kevin is slow. He is still trying.',
                                  )
                                : Text(_cardTitle(panel)),
                          ),
                        ),
                        if (!_busy && _found.isNotEmpty)
                          ReportKevinButton(
                            feature: panel == _Panel.replies
                                ? 'Replies'
                                : 'Sum up',
                            kevinWords: _found.join('\n'),
                          ),
                        IconButton(
                          onPressed: _close,
                          tooltip: 'Close',
                          constraints: const BoxConstraints(
                            minWidth: 44,
                            minHeight: 44,
                          ),
                          icon: Icon(Icons.close, size: 18, color: k.chipInk),
                        ),
                      ],
                    ),
                    if (_busy)
                      const Padding(
                        padding: EdgeInsets.fromLTRB(0, 4, 8, 8),
                        child: LinearProgressIndicator(),
                      ),
                    if (_note != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 8, bottom: 4),
                        child: Text(
                          _note!,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: k.ink,
                          ),
                        ),
                      ),
                    if (panel == _Panel.replies && _found.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final r in _found)
                              Semantics(
                                button: true,
                                hint: 'Puts this in the box',
                                child: Material(
                                  color: k.card,
                                  shape: StadiumBorder(
                                    side: BorderSide(color: k.peachEdge),
                                  ),
                                  child: InkWell(
                                    customBorder: const StadiumBorder(),
                                    onTap: () => widget.onUse(
                                      kevinDraft(r),
                                      replace: false,
                                    ),
                                    child: Container(
                                      constraints: const BoxConstraints(
                                        minHeight: 44,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 10,
                                      ),
                                      child: Text(
                                        r,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                          color: k.ink,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    if (panel == _Panel.sumUp)
                      for (final p in _found)
                        Padding(
                          padding: const EdgeInsets.only(right: 8, bottom: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: 8,
                                  right: 10,
                                ),
                                child: Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: k.coralText,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  p,
                                  style: TextStyle(
                                    fontSize: 16,
                                    height: 1.35,
                                    color: k.ink,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    if (_read > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, right: 8),
                        child: Text(
                          _read == 1
                              ? 'Kevin read the last text in this chat. Nothing more.'
                              : 'Kevin read the last $_read texts in this chat. Nothing more.',
                          style: TextStyle(fontSize: 12, color: k.soft),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 0, 4, 8),
          child: Row(
            children: [
              if (widget.show.contains('replies'))
                pill(
                  'Replies',
                  panel == _Panel.replies,
                  () => _open(_Panel.replies),
                ),
              if (widget.show.contains('write'))
                pill('Help me write', false, _write),
              if (widget.show.contains('sumup'))
                pill(
                  'Sum up',
                  panel == _Panel.sumUp,
                  () => _open(_Panel.sumUp),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Screen 5: "Help me write". Pops with the text to put in the box.
class _WriteSheet extends StatefulWidget {
  const _WriteSheet({
    required this.kevin,
    required this.lines,
    required this.draft,
  });
  final Kevin kevin;
  final List<ChatLine> lines;
  final String draft;

  @override
  State<_WriteSheet> createState() => _WriteSheetState();
}

class _WriteSheetState extends State<_WriteSheet> {
  late final _draft = TextEditingController(text: widget.draft);
  String _tone = tones.first;
  String? _text, _note;
  bool _busy = false;

  @override
  void dispose() {
    _draft.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    final draft = _draft.text.trim();
    if (draft.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _note = null;
    });
    String? text, note;
    try {
      text = parseText(
        await askWithLimit(
          widget.kevin,
          writePrompt(draft, _tone, widget.lines),
        ),
      );
      if (text.isEmpty) {
        note = 'Kevin had no answer. Try again.';
      } else if (hasLink(text) && !hasLink(draft)) {
        // The person wrote no link. One in Kevin's text came from somewhere
        // else, maybe from a text that tried to trick him.
        text = null;
        note =
            'Kevin\'s text had a web link that you did not write. It is not shown. Try again.';
      }
    } on SignedOut {
      note =
          'Sign in to Kevin first. Tap Kevin at the top right of the chat list.';
    } on NotHome {
      note = kevinAwayWords;
    } on KevinError catch (e) {
      note = e.message;
    } catch (_) {
      note = 'That did not work. Try again.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _note = note;
      if (text != null && text.isNotEmpty) _text = text;
    });
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final text = _text;
    Widget label(String words) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        words,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          color: k.soft,
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const KevinFace(size: 32),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Help me write',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: k.ink,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: 'Close',
                    icon: Icon(Icons.close, color: k.ink),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              label('What you want to say'),
              TextField(
                controller: _draft,
                minLines: 1,
                maxLines: 3,
                onChanged: (_) => setState(() {}),
                style: TextStyle(fontSize: 16, color: k.ink),
                decoration: InputDecoration(
                  hintText: 'A few words are enough',
                  hintStyle: TextStyle(color: k.soft),
                  filled: true,
                  fillColor: k.bg,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide(color: k.edge),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide(color: k.coralText, width: 2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              label('How it sounds'),
              Wrap(
                spacing: 8,
                children: [
                  for (final t in tones)
                    ChoiceChip(
                      label: Text(t),
                      selected: _tone == t,
                      onSelected: (_) => setState(() => _tone = t),
                      showCheckmark: false,
                      selectedColor: k.coralDeep,
                      backgroundColor: k.card,
                      side: BorderSide(
                        color: _tone == t ? k.coralDeep : k.peachEdge,
                      ),
                      labelStyle: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: _tone == t ? Colors.white : k.chipInk,
                      ),
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                    ),
                ],
              ),
              if (text != null) ...[
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(child: label('Kevin\'s text')),
                    ReportKevinButton(feature: 'Writing', kevinWords: text),
                  ],
                ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: k.chip,
                    border: Border.all(color: k.peachEdge),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    text,
                    style: TextStyle(fontSize: 16, height: 1.4, color: k.ink),
                  ),
                ),
              ],
              if (_note != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _note!,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: k.chipInk,
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy || _draft.text.trim().isEmpty
                          ? null
                          : _go,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: k.chipInk,
                        side: BorderSide(color: k.peachEdge),
                        minimumSize: const Size(0, 52),
                      ),
                      child: _busy
                          ? const _WaitWords(
                              'Kevin is writing',
                              slow: 'Kevin is slow',
                            )
                          : Text(text == null ? 'Ask Kevin' : 'Try again'),
                    ),
                  ),
                  if (text != null) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        onPressed: () => Navigator.of(context).pop(text),
                        style: FilledButton.styleFrom(
                          backgroundColor: k.coralDeep,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 52),
                        ),
                        child: const Text('Use this text'),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Center(
                child: Text(
                  'Kevin does not send it. You read it first, then you tap Send.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: k.soft),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Words for a wait: [words], then [slow] after [kevinSlowAfter].
class _WaitWords extends StatefulWidget {
  const _WaitWords(this.words, {super.key, required this.slow});
  final String words, slow;

  @override
  State<_WaitWords> createState() => _WaitWordsState();
}

class _WaitWordsState extends State<_WaitWords> {
  late final Timer _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(kevinSlowAfter, () => setState(() => _slow = true));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Text(_slow ? widget.slow : widget.words);
}
