// "Ask Kevin": a sheet over an open chat. The person asks Kevin questions
// about this one chat. The chat's texts go to Kevin only when the person
// sends a question, never when the sheet opens. The talk is not kept.
import 'package:material_ui/material_ui.dart';

import 'kevin.dart';
import 'kevin_api.dart';
import 'kevin_report.dart';
import 'kevin_screens.dart';
import 'look.dart';
import 'parts.dart';
import 'spam.dart';

/// Opens the sheet. [lines] gives the chat's last texts for Kevin (nothing
/// for a chat he may not read). [spam] is what spam protection found, if it
/// covers the chat; [onFine] and [onSpam] are the person's answer to a
/// spam warning. [onUse] puts a text that Kevin wrote in the text box.
Future<void> showKevinAsk(
  BuildContext context, {
  required Kevin kevin,
  required String about,
  required List<ChatLine> Function(int count) lines,
  required void Function(String words) onUse,
  SpamResult? spam,
  VoidCallback? onFine,
  VoidCallback? onSpam,
}) {
  final k = KevinColors.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    // The sheet draws its own handle: with little room it is a row with
    // Close in it, so no room goes to a handle alone.
    showDragHandle: false,
    // A tall sheet stays below the status bar, so a tap on Close is not
    // taken by the bar.
    useSafeArea: true,
    backgroundColor: k.bg,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (context) => Padding(
      // The sheet stays above the keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: KevinAskSheet(
        kevin: kevin,
        about: about,
        lines: lines,
        onUse: onUse,
        spam: spam,
        onFine: onFine,
        onSpam: onSpam,
      ),
    ),
  );
}

class KevinAskSheet extends StatefulWidget {
  const KevinAskSheet({
    super.key,
    required this.kevin,
    required this.about,
    required this.lines,
    required this.onUse,
    this.spam,
    this.onFine,
    this.onSpam,
  });
  final Kevin kevin;
  final String about;
  final List<ChatLine> Function(int count) lines;
  final void Function(String words) onUse;
  final SpamResult? spam;
  final VoidCallback? onFine;
  final VoidCallback? onSpam;

  @override
  State<KevinAskSheet> createState() => _KevinAskSheetState();
}

class _KevinAskSheetState extends State<KevinAskSheet> {
  final _box = TextEditingController();
  final _scroll = ScrollController();
  final _turns = <AskTurn>[];

  /// The question Kevin thinks about now.
  String? _pending;
  String? _note;

  @override
  void dispose() {
    _box.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _spamWarning => widget.spam?.saved == 'spam';

  Future<void> _ask(String words) async {
    final question = words.trim();
    if (question.isEmpty || _pending != null) return;
    final lines = widget.lines(kevinAskReads);
    if (lines.isEmpty) {
      setState(() => _note = 'This chat has no texts for Kevin yet.');
      _toEnd();
      return;
    }
    setState(() {
      _pending = question;
      _note = null;
      _box.clear();
    });
    _toEnd();
    final answer = await _send(askPrompt(lines, _turns, question));
    if (!mounted) return;
    setState(() {
      _pending = null;
      if (answer == null) {
        // The question goes back in the box, to try again.
        if (_box.text.isEmpty) _box.text = question;
        return;
      }
      final parsed = parseAsk(answer);
      if (parsed.words.isEmpty) {
        _note = 'Kevin gave no answer. Try again.';
        return;
      }
      _turns.add(AskTurn(question, parsed.words, draft: parsed.draft));
    });
    _toEnd();
  }

  /// Ask Kevin, with every way it can fail turned into words. A person who
  /// is not signed in gets the sign-in screen, then the same question.
  Future<String?> _send(String prompt) async {
    for (var tries = 0; tries < 2; tries++) {
      try {
        return await widget.kevin.ask(prompt);
      } on SignedOut {
        if (!mounted || tries > 0) return null;
        if (!await signInToKevin(context, widget.kevin)) {
          _note = 'Sign in to Kevin to use this.';
          return null;
        }
      } on NotHome {
        _note = kevinAwayWords;
        return null;
      } on KevinError catch (e) {
        _note = e.message;
        return null;
      } catch (_) {
        _note = 'That did not work. Try again.';
        return null;
      }
    }
    return null;
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
  });

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final busy = _pending != null;
    final quick = _spamWarning
        ? const ['Why is this spam?', 'Sum up']
        : const ['Sum up', 'What do they want?', 'Is this safe?'];
    final header = Row(
      children: [
        const KevinMark(size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Ask Kevin',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: k.ink,
                ),
              ),
              Text(
                'About this chat with ${widget.about}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: k.soft),
              ),
            ],
          ),
        ),
        _close(k),
      ],
    );
    final whatGoes = Text(
      _turns.isEmpty
          ? 'When you ask, the last $kevinAskReads texts of this '
                'chat go to Kevin. Pictures never go.'
          : 'Kevin does not keep this talk. It goes away when you '
                'close it.',
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 13, color: k.soft),
    );
    // With little room (on its side with the keyboard up, or big text) the
    // header and what goes to Kevin scroll at the top of the talk. The keys
    // keep the same box when this changes, so it keeps the keyboard.
    final little = littleRoom(context);
    final note = _note == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              _note!,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: k.ink,
              ),
            ),
          );
    final chips = _turns.isEmpty && !busy
        ? Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final q in quick)
                  ActionChip(
                    label: Text(q),
                    onPressed: () => _ask(q),
                    backgroundColor: k.chip,
                    side: BorderSide(color: k.peachEdge),
                    shape: const StadiumBorder(),
                    labelStyle: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: k.chipInk,
                    ),
                  ),
              ],
            ),
          )
        : null;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!little) ...[_handle(k), header, const SizedBox(height: 8)],
              if (little) const SizedBox(height: 4),
              Flexible(
                key: const ValueKey('talk'),
                child: ListView(
                  controller: _scroll,
                  shrinkWrap: true,
                  children: [
                    // The list opens at its top, so what goes to Kevin is the
                    // first thing seen.
                    if (little) ...[whatGoes, const SizedBox(height: 8)],
                    // The card and the note scroll with the talk, so a long
                    // one never pushes the box off the sheet.
                    ?_spamCard(k),
                    for (final t in _turns) ...[
                      _bubble(k, t.question, mine: true),
                      _bubble(k, t.answer, mine: false, draft: t.draft),
                    ],
                    if (busy) ...[
                      _bubble(k, _pending!, mine: true),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: Color(0xFFB5401F),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Kevin is thinking',
                              style: TextStyle(fontSize: 14, color: k.soft),
                            ),
                          ],
                        ),
                      ),
                    ],
                    ?chips,
                    // The list goes to its end when a note shows, so it is seen.
                    ?note,
                  ],
                ),
              ),
              Row(
                key: const ValueKey('box'),
                children: [
                  // With little room, Close sits by the box: no row is
                  // spent on it. The key keeps the box when it comes.
                  if (little) _close(k, compact: true),
                  Expanded(
                    key: const ValueKey('field'),
                    child: TextField(
                      controller: _box,
                      minLines: 1,
                      maxLines: little ? 1 : 3,
                      maxLength: 400,
                      textInputAction: TextInputAction.send,
                      onSubmitted: _ask,
                      decoration: InputDecoration(
                        hintText: 'Ask about this chat',
                        counterText: '',
                        filled: true,
                        fillColor: k.card,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide(color: k.peachEdge),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide(color: k.peachEdge),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'Ask Kevin',
                    onPressed: busy ? null : () => _ask(_box.text),
                    style: IconButton.styleFrom(
                      backgroundColor: k.coralDeep,
                      foregroundColor: Colors.white,
                      fixedSize: const Size(48, 48),
                    ),
                    icon: const Icon(Icons.arrow_upward),
                  ),
                ],
              ),
              if (!little) ...[const SizedBox(height: 10), whatGoes],
            ],
          ),
        ),
      ),
    );
  }

  /// The bar at the top that shows the sheet can be dragged down.
  Widget _handle(KevinColors k) => Center(
    child: Container(
      width: 32,
      height: 4,
      margin: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: k.edge,
        borderRadius: BorderRadius.circular(2),
      ),
    ),
  );

  /// The Close button of the sheet.
  Widget _close(KevinColors k, {bool compact = false}) => IconButton(
    tooltip: 'Close',
    visualDensity: compact ? VisualDensity.compact : null,
    onPressed: () => Navigator.of(context).pop(),
    icon: Icon(Icons.close, color: k.ink),
  );

  /// What spam protection found, if it covers this chat.
  Widget? _spamCard(KevinColors k) {
    final saved = widget.spam?.saved;
    final mark = widget.spam?.mark ?? SpamMark.none;
    if (mark != SpamMark.ok && mark != SpamMark.spam) return null;
    final ok = mark == SpamMark.ok;
    final color = ok ? const Color(0xFF2E7D32) : spamOrange;
    final (bold, rest) = switch (saved) {
      'ok' => (
        'Spam check: OK.',
        'Kevin read the first texts from this number. Kevin can be wrong.',
      ),
      'fine' => ('Spam check: OK.', 'You said these texts are fine.'),
      'blocked' => (
        'This number is blocked.',
        'You can unblock it in Settings.',
      ),
      'confirmed' => (
        'Marked as spam.',
        'The chat is in Spam & blocked. The number is not blocked.',
      ),
      _ => (
        'Spam check: this may be spam.',
        'Kevin thinks these texts may be spam or a scam. Kevin can be '
            'wrong. Do not tap a link in them if you are not sure.',
      ),
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: k.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ok ? k.edge : color, width: ok ? 1 : 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 20,
                height: 20,
                margin: const EdgeInsets.only(top: 1),
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                child: Icon(
                  ok ? Icons.check : Icons.priority_high,
                  size: 14,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '$bold ',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      TextSpan(text: rest),
                    ],
                  ),
                  style: TextStyle(fontSize: 15, height: 1.35, color: k.ink),
                ),
              ),
            ],
          ),
          if (_spamWarning) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onFine?.call();
                    },
                    child: const Text('Not spam'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onSpam?.call();
                    },
                    child: const Text('Spam'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _bubble(
    KevinColors k,
    String words, {
    required bool mine,
    bool draft = false,
  }) => Align(
    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      constraints: const BoxConstraints(maxWidth: 310),
      decoration: BoxDecoration(
        color: mine ? k.peach : k.card,
        borderRadius: BorderRadius.circular(16),
        border: mine ? null : Border.all(color: k.edge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Kevin's words are plain words: a link in them can't be tapped.
          Text(
            words,
            style: TextStyle(fontSize: 16, height: 1.35, color: k.ink),
          ),
          if (draft) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () {
                Navigator.of(context).pop();
                widget.onUse(kevinDraft(words));
              },
              child: const Text('Put in the text box'),
            ),
          ],
          if (!mine)
            Align(
              alignment: Alignment.centerRight,
              child: ReportKevinButton(feature: 'Answer', kevinWords: words),
            ),
        ],
      ),
    ),
  );
}
