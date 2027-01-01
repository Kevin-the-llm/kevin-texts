// Selecting several chats at once in the chat list: the bar at the top with
// what can be done with them, and the mark on a selected chat.
import 'package:material_ui/material_ui.dart';

import 'look.dart';

/// One button of the [SelectionBar].
class SelectionAction {
  const SelectionAction(this.words, this.icon, this.onTap);

  final String words;
  final IconData icon;
  final VoidCallback onTap;
}

/// The bar in place of the list's title while chats are selected.
class SelectionBar extends StatelessWidget {
  const SelectionBar({
    super.key,
    required this.count,
    required this.actions,
    required this.onClose,
  });

  final int count;
  final List<SelectionAction> actions;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return Row(
      children: [
        IconButton(
          tooltip: 'Stop selecting',
          icon: Icon(Icons.close, color: k.ink),
          onPressed: onClose,
        ),
        // Only the number: the words don't fit next to four buttons.
        Expanded(
          child: Text(
            '$count',
            semanticsLabel: '$count selected',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: k.ink,
            ),
          ),
        ),
        for (final action in actions)
          IconButton(
            tooltip: action.words,
            icon: Icon(action.icon, color: k.ink),
            onPressed: action.onTap,
          ),
      ],
    );
  }
}

/// The check mark in place of a selected chat's face.
class SelectedMark extends StatelessWidget {
  const SelectedMark({super.key});

  @override
  Widget build(BuildContext context) => Container(
    width: 48,
    height: 48,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: KevinColors.of(context).coralDeep,
      shape: BoxShape.circle,
    ),
    child: const Icon(Icons.check, color: Colors.white),
  );
}
