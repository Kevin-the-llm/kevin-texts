// The sheet with every emoji, to react with one that is not on the short
// reaction bar.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'texts.dart';

/// One emoji of the list in assets/emoji/emoji.tsv.
class EmojiChoice {
  const EmojiChoice({
    required this.group,
    required this.emoji,
    required this.words,
    required this.skinTones,
  });

  /// Which [EmojiGroup] it is in.
  final int group;
  final String emoji;

  /// Its name, then other words to find it by.
  final String words;

  /// The same emoji in other skin tones. Empty for most.
  final List<String> skinTones;
}

/// One button over the grid.
class EmojiGroup {
  const EmojiGroup(this.number, this.name, this.icon);

  /// The number in the list. 2 is not used: it holds parts of emoji.
  final int number;
  final String name;
  final IconData icon;
}

const emojiGroups = [
  EmojiGroup(0, 'Smileys', Icons.emoji_emotions_outlined),
  EmojiGroup(1, 'People', Icons.emoji_people_outlined),
  EmojiGroup(3, 'Animals and nature', Icons.pets_outlined),
  EmojiGroup(4, 'Food and drink', Icons.restaurant_outlined),
  EmojiGroup(5, 'Travel and places', Icons.directions_car_outlined),
  EmojiGroup(6, 'Activities', Icons.sports_soccer_outlined),
  EmojiGroup(7, 'Objects', Icons.lightbulb_outline),
  EmojiGroup(8, 'Symbols', Icons.emoji_symbols_outlined),
  EmojiGroup(9, 'Flags', Icons.flag_outlined),
];

/// Read the list made by tool/make_emoji_list.py.
List<EmojiChoice> parseEmojiList(String file) {
  final choices = <EmojiChoice>[];
  for (final line in const LineSplitter().convert(file)) {
    final columns = line.split('\t');
    final skinTones = columns[3];
    choices.add(
      EmojiChoice(
        group: int.parse(columns[0]),
        emoji: columns[1],
        words: columns[2],
        skinTones: skinTones.isEmpty ? const [] : skinTones.split(' '),
      ),
    );
  }
  return choices;
}

/// The choices that fit what the person typed: every typed word starts a
/// word of the emoji. An emoji from the keyboard finds itself.
List<EmojiChoice> searchEmoji(List<EmojiChoice> choices, String typed) {
  final query = typed.trim().toLowerCase();
  final typedWords = query.split(RegExp(r'\s+'));
  final found = <EmojiChoice>[];
  for (final choice in choices) {
    final isTypedEmoji =
        choice.emoji == query || choice.skinTones.contains(query);
    final fitsWords = typedWords.every(
      (word) => ' ${choice.words}'.contains(' $word'),
    );
    if (isTypedEmoji || fitsWords) found.add(choice);
  }
  return found;
}

/// The choices this phone has pictures for. An older Android has no picture
/// for a newer emoji and would show an empty box.
Future<List<EmojiChoice>> loadEmojiChoices(TextsApi api) async {
  // Not loadString: it starts an isolate for a file of this size.
  final bytes = await rootBundle.load('assets/emoji/emoji.tsv');
  final choices = parseEmojiList(utf8.decode(Uint8List.sublistView(bytes)));
  final everyEmoji = <String>[];
  for (final choice in choices) {
    everyEmoji.add(choice.emoji);
    everyEmoji.addAll(choice.skinTones);
  }
  final Set<String> drawable;
  try {
    drawable = await api.drawableEmoji(everyEmoji);
  } catch (_) {
    // An empty box or two is better than no list.
    return choices;
  }
  final shown = <EmojiChoice>[];
  for (final choice in choices) {
    if (!drawable.contains(choice.emoji)) continue;
    shown.add(
      EmojiChoice(
        group: choice.group,
        emoji: choice.emoji,
        words: choice.words,
        skinTones: choice.skinTones.where(drawable.contains).toList(),
      ),
    );
  }
  return shown;
}

/// Show every emoji. Gives the picked one, or null.
Future<String?> pickEmoji(BuildContext context, TextsApi api) =>
    showModalBottomSheet<String>(
      context: context,
      backgroundColor: KevinColors.of(context).card,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => EmojiPicker(api: api),
    );

/// The search box, the groups and the grid. Pops with the picked emoji.
class EmojiPicker extends StatefulWidget {
  const EmojiPicker({super.key, required this.api});
  final TextsApi api;

  @override
  State<EmojiPicker> createState() => _EmojiPickerState();
}

class _EmojiPickerState extends State<EmojiPicker> {
  /// Null while the list is being read.
  List<EmojiChoice>? _choices;
  bool _failed = false;
  int _group = emojiGroups.first.number;
  String _typed = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final choices = await loadEmojiChoices(widget.api);
      if (mounted) setState(() => _choices = choices);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _pick(String emoji) => Navigator.of(context).pop(emoji);

  /// Press and hold: the same emoji in every skin tone.
  Future<void> _pickSkinTone(EmojiChoice choice) async {
    final emoji = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Skin tone'),
        contentPadding: const EdgeInsets.all(16),
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              for (final tone in [choice.emoji, ...choice.skinTones])
                SizedBox.square(
                  dimension: 56,
                  child: _EmojiButton(
                    emoji: tone,
                    onTap: () => Navigator.of(context).pop(tone),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
    if (emoji != null && mounted) _pick(emoji);
  }

  @override
  Widget build(BuildContext context) {
    final keyboardHeight = MediaQuery.viewInsetsOf(context).bottom;
    final isSearching = _typed.trim().isNotEmpty;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.85,
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboardHeight),
        child: Column(
          children: [
            _searchBox(),
            // The keyboard leaves little room on a phone on its side.
            if (!isSearching && keyboardHeight == 0) _groupButtons(),
            Expanded(child: _results(isSearching)),
          ],
        ),
      ),
    );
  }

  Widget _searchBox() {
    final k = KevinColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: TextField(
        onChanged: (typed) => setState(() => _typed = typed),
        textInputAction: TextInputAction.search,
        style: TextStyle(fontSize: 16, color: k.ink),
        decoration: InputDecoration(
          hintText: 'Search emoji',
          hintStyle: TextStyle(color: k.soft),
          prefixIcon: Icon(Icons.search, color: k.soft),
          filled: true,
          fillColor: k.bg,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(99),
            borderSide: BorderSide(color: k.edge),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(99),
            borderSide: BorderSide(color: k.coralText, width: 2),
          ),
        ),
      ),
    );
  }

  Widget _groupButtons() {
    final k = KevinColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          for (final group in emojiGroups)
            Expanded(
              child: IconButton(
                tooltip: group.name,
                padding: EdgeInsets.zero,
                isSelected: group.number == _group,
                style: IconButton.styleFrom(
                  backgroundColor: group.number == _group ? k.peach : null,
                ),
                onPressed: () => setState(() => _group = group.number),
                icon: Icon(group.icon, color: k.ink),
              ),
            ),
        ],
      ),
    );
  }

  Widget _results(bool isSearching) {
    final choices = _choices;
    if (_failed) return _note('The emoji did not load. Go back and try again.');
    if (choices == null) return const Center(child: CircularProgressIndicator());

    final shown = isSearching
        ? searchEmoji(choices, _typed)
        : choices.where((choice) => choice.group == _group).toList();
    if (shown.isEmpty) return _note('No emoji found.');

    final hasSkinTones = shown.any((choice) => choice.skinTones.isNotEmpty);
    return Column(
      children: [
        if (hasSkinTones) _skinToneHint(),
        Expanded(
          child: GridView.builder(
            // A new group or search starts at its top.
            key: ValueKey(isSearching ? _typed : _group),
            padding: EdgeInsets.fromLTRB(
              8,
              4,
              8,
              16 + MediaQuery.paddingOf(context).bottom,
            ),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 52,
            ),
            itemCount: shown.length,
            itemBuilder: (_, index) => _gridButton(shown[index]),
          ),
        ),
      ],
    );
  }

  Widget _gridButton(EmojiChoice choice) => _EmojiButton(
    emoji: choice.emoji,
    onTap: () => _pick(choice.emoji),
    onHold: choice.skinTones.isEmpty ? null : () => _pickSkinTone(choice),
  );

  Widget _skinToneHint() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    child: Text(
      'Press and hold a hand or a person for other skin tones.',
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 12, color: KevinColors.of(context).soft),
    ),
  );

  Widget _note(String words) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        words,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 16, color: KevinColors.of(context).soft),
      ),
    ),
  );
}

/// One emoji to tap. Screen readers say the emoji's own name.
class _EmojiButton extends StatelessWidget {
  const _EmojiButton({required this.emoji, required this.onTap, this.onHold});
  final String emoji;
  final VoidCallback onTap;
  final VoidCallback? onHold;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      onTap: onTap,
      onLongPress: onHold,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: FittedBox(
          child: Text(emoji, style: const TextStyle(fontSize: 28)),
        ),
      ),
    ),
  );
}
