// "This is a reaction": for a reaction text the app could not read. The
// person picks the text it is for (fixed on this phone), and can copy its
// SHAPE, with no words in it, to send to the person who builds the app.
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'look.dart';
import 'reactions.dart';
import 'texts.dart';

/// Pops with the emoji to show, when the person taps "Pick the text it is
/// for"; with null when they go back.
class ReactionFixScreen extends StatefulWidget {
  const ReactionFixScreen({super.key, required this.text, required this.group});
  final TextMessage text;
  final bool group;

  @override
  State<ReactionFixScreen> createState() => _ReactionFixScreenState();
}

class _ReactionFixScreenState extends State<ReactionFixScreen> {
  late String _emoji = () {
    final g = guessEmoji(widget.text.body);
    return g != null && reactionEmoji.contains(g)
        ? g
        : (g ?? reactionEmoji.first);
  }();

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final shape = reactionShape(widget.text.body);
    final facts = shapeFacts(widget.text, group: widget.group);
    Widget head(String words) => Text(
      words,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w800,
        color: k.coralText,
      ),
    );
    final choices = {...reactionEmoji, _emoji}.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('This is a reaction')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text(
            'Kevin Texts could not read this reaction. Two things can help.',
            style: TextStyle(fontSize: 16, height: 1.45, color: k.ink),
          ),
          const SizedBox(height: 20),
          head('1. FIX IT ON THIS PHONE'),
          const SizedBox(height: 8),
          Text('Which emoji?', style: TextStyle(fontSize: 14, color: k.soft)),
          Row(
            children: [
              for (final e in choices)
                Expanded(
                  child: IconButton(
                    tooltip: 'Use $e',
                    padding: EdgeInsets.zero,
                    isSelected: e == _emoji,
                    style: IconButton.styleFrom(
                      backgroundColor: e == _emoji ? k.peach : null,
                    ),
                    onPressed: () => setState(() => _emoji = e),
                    icon: FittedBox(
                      child: Text(e, style: const TextStyle(fontSize: 24)),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_emoji),
            style: FilledButton.styleFrom(
              backgroundColor: k.coralDeep,
              minimumSize: const Size.fromHeight(56),
              shape: const StadiumBorder(),
            ),
            child: const Text(
              'Pick the text it is for',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Then it shows as an emoji on that text.',
            style: TextStyle(fontSize: 13, color: k.soft),
          ),
          const SizedBox(height: 24),
          head('2. SEND ITS SHAPE (NO WORDS)'),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: k.card,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: k.edge),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  shape,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 15,
                    height: 1.5,
                    color: k.ink,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  facts,
                  style: TextStyle(fontSize: 13, height: 1.5, color: k.soft),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: '$shape\n$facts'));
              if (!context.mounted) return;
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('Shape copied.')));
            },
            style: OutlinedButton.styleFrom(
              foregroundColor: k.ink,
              side: BorderSide(color: k.ink, width: 2),
              minimumSize: const Size.fromHeight(52),
              shape: const StadiumBorder(),
            ),
            child: const Text(
              'Copy the shape',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Every letter is an x and every digit is a 0. Emoji, quote marks '
            'and spaces stay, so the pattern can be read. Paste it to the '
            'person who builds the app.',
            style: TextStyle(fontSize: 13, height: 1.4, color: k.soft),
          ),
        ],
      ),
    );
  }
}
