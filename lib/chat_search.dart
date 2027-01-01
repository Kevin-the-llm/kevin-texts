// A search inside one chat: the texts that have the searched words, the bar
// that steps through them, and a list that can open at any of its rows.
import 'package:material_ui/material_ui.dart';

import 'look.dart';

/// What a chat was opened with from the search in the chat list.
class ChatSearch {
  const ChatSearch(this.words, {required this.startsAtMatch});
  final String words;

  /// Open at the newest text with [words]. False: the chat was also found by
  /// its name, so it opens at its newest text and the bar offers the matches.
  final bool startsAtMatch;
}

/// True if [text] has [words] in it, in big or small letters.
bool hasWords(String text, String words) =>
    text.toLowerCase().contains(words.toLowerCase());

/// The texts of one chat with [words] in them, and the one on the screen.
class FoundTexts {
  const FoundTexts(this.words, this.keys, {this.position});
  final String words;

  /// One key for each text, newest first.
  final List<String> keys;

  /// Where in [keys] the person is. Null: not at any of them yet.
  final int? position;

  String? get currentKey {
    final at = position;
    return at == null ? null : keys[at];
  }

  /// The next older one, or null at the oldest.
  FoundTexts? get older {
    final at = position;
    final next = at == null ? 0 : at + 1;
    return next < keys.length ? _movedTo(next) : null;
  }

  /// The next newer one, or null at the newest.
  FoundTexts? get newer {
    final at = position;
    return at == null || at == 0 ? null : _movedTo(at - 1);
  }

  FoundTexts _movedTo(int next) => FoundTexts(words, keys, position: next);

  /// The bar's words, such as "2 of 7 with “tickets”".
  String get label {
    final at = position;
    if (at != null) return '${at + 1} of ${keys.length} with “$words”';
    if (keys.length == 1) return '1 text with “$words”';
    return '${keys.length} texts with “$words”';
  }
}

/// The bar over a chat that was opened from a search.
class FoundTextsBar extends StatelessWidget {
  const FoundTextsBar({
    super.key,
    required this.found,
    required this.onMove,
    required this.onClose,
  });
  final FoundTexts found;
  final void Function(FoundTexts next) onMove;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final older = found.older;
    final newer = found.newer;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.only(left: 16),
      decoration: BoxDecoration(
        color: k.chip,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                found.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: k.chipInk,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Older match',
            color: k.chipInk,
            onPressed: older == null ? null : () => onMove(older),
            icon: const Icon(Icons.keyboard_arrow_up),
          ),
          IconButton(
            tooltip: 'Newer match',
            color: k.chipInk,
            onPressed: newer == null ? null : () => onMove(newer),
            icon: const Icon(Icons.keyboard_arrow_down),
          ),
          IconButton(
            tooltip: 'Close search',
            color: k.chipInk,
            onPressed: onClose,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}

/// The rows of a chat, newest (row 0) at the bottom. With a [targetIndex] it
/// opens with that row in the middle of the screen, however far up it is.
class ChatRows extends StatefulWidget {
  const ChatRows({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.targetKey,
    this.targetIndex,
  });

  /// As [ChatRows.new], for a chat that is short enough to make every row.
  ChatRows.children({
    super.key,
    required List<Widget> children,
    this.targetKey,
    this.targetIndex,
  }) : itemCount = children.length,
       itemBuilder = ((_, index) => children[index]);

  final int itemCount;
  final Widget Function(BuildContext context, int index) itemBuilder;

  /// Names the text in row [targetIndex]. A new name moves the list there.
  final String? targetKey;
  final int? targetIndex;

  @override
  State<ChatRows> createState() => _ChatRowsState();
}

class _ChatRowsState extends State<ChatRows> {
  final _olderRows = GlobalKey();
  GlobalKey _targetRow = GlobalKey();

  @override
  void initState() {
    super.initState();
    _centerTarget();
  }

  @override
  void didUpdateWidget(ChatRows old) {
    super.didUpdateWidget(old);
    if (old.targetKey == widget.targetKey) return;
    _targetRow = GlobalKey();
    _centerTarget();
  }

  /// The list opens with the target at the bottom edge. Move it to the
  /// middle, or less far when there is not enough below it.
  void _centerTarget() {
    if (widget.targetIndex == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _targetRow.currentContext;
      if (row != null) Scrollable.ensureVisible(row, alignment: 0.5);
    });
  }

  @override
  Widget build(BuildContext context) {
    final target = widget.targetIndex;
    if (target == null) {
      return ListView.builder(
        reverse: true,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        itemCount: widget.itemCount,
        itemBuilder: widget.itemBuilder,
      );
    }
    // The list starts at [_olderRows] and grows both ways from there, so it
    // never has to build the rows between the newest text and the target.
    return CustomScrollView(
      key: ValueKey(widget.targetKey),
      reverse: true,
      center: _olderRows,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          sliver: SliverList.builder(
            itemCount: target,
            itemBuilder: (context, index) =>
                widget.itemBuilder(context, target - 1 - index),
          ),
        ),
        SliverPadding(
          key: _olderRows,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          sliver: SliverList.builder(
            itemCount: widget.itemCount - target,
            itemBuilder: (context, index) {
              final row = widget.itemBuilder(context, target + index);
              if (index > 0) return row;
              return KeyedSubtree(key: _targetRow, child: row);
            },
          ),
        ),
      ],
    );
  }
}
