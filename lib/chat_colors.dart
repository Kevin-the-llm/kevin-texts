// A color the person picks for one chat: its round picture, their own texts
// and the Send button. It stays on this phone.
import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'texts.dart';

/// The colors to pick from. The phone keeps [name], so never change one.
/// ChatColors.kt has the same names and [deep] values.
enum ChatColor {
  blue(
    'Blue',
    deep: Color(0xFF1F5FA8),
    bright: Color(0xFF9CC9FF),
    softLight: Color(0xFFD3E6FB),
    softDark: Color(0xFF1F3550),
  ),
  teal(
    'Teal',
    deep: Color(0xFF0B6B69),
    bright: Color(0xFF7FD6D2),
    softLight: Color(0xFFCDEDEA),
    softDark: Color(0xFF173C3B),
  ),
  green(
    'Green',
    deep: Color(0xFF2F6B28),
    bright: Color(0xFFA3DB98),
    softLight: Color(0xFFD7F3D0),
    softDark: Color(0xFF243D20),
  ),
  gold(
    'Gold',
    deep: Color(0xFF7A5600),
    bright: Color(0xFFFFD469),
    softLight: Color(0xFFFFE7A8),
    softDark: Color(0xFF453410),
  ),
  pink(
    'Pink',
    deep: Color(0xFFA32B62),
    bright: Color(0xFFFFA9CB),
    softLight: Color(0xFFFFD9E8),
    softDark: Color(0xFF4A2034),
  ),
  purple(
    'Purple',
    deep: Color(0xFF6241A5),
    bright: Color(0xFFCDB5FF),
    softLight: Color(0xFFEBDDFF),
    softDark: Color(0xFF36284F),
  ),
  gray(
    'Gray',
    deep: Color(0xFF56514E),
    bright: Color(0xFFD0C9C4),
    softLight: Color(0xFFE6E1DD),
    softDark: Color(0xFF3B3634),
  );

  const ChatColor(
    this.label, {
    required this.deep,
    required this.bright,
    required this.softLight,
    required this.softDark,
  });
  final String label;

  /// A fill with white on it, in both themes.
  final Color deep;

  /// For thin lines in the dark theme, where [deep] is hard to see.
  final Color bright;

  /// The fill of a sent plain text in each theme, under the normal ink.
  final Color softLight, softDark;

  Color soft(BuildContext context) => _isDark(context) ? softDark : softLight;
  Color line(BuildContext context) => _isDark(context) ? bright : deep;

  static bool _isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;
}

/// Each chat's color, by the chat's key (see archiveKey). A chat with the
/// app's own color is not in it. The screens follow it.
final chatColors = ValueNotifier<Map<String, ChatColor>>(const {});

/// Read the colors from the phone. If that fails, they stay as they were.
Future<void> loadChatColors(TextsApi api) async {
  try {
    final saved = await api.chatColors();
    final loaded = <String, ChatColor>{};
    for (final chat in saved.entries) {
      final color = ChatColor.values.asNameMap()[chat.value];
      if (color != null) loaded[chat.key] = color;
    }
    chatColors.value = loaded;
  } catch (_) {}
}

/// Ask for the color of the chat [chatKey], and save it.
Future<void> askChatColor(
  BuildContext context,
  TextsApi api,
  String chatKey,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final choice = await showModalBottomSheet<ColorChoice>(
    context: context,
    backgroundColor: KevinColors.of(context).card,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => _ColorSheet(current: chatColors.value[chatKey]),
  );
  if (choice == null) return;
  try {
    await api.setChatColor(chatKey, choice.color?.name);
  } catch (_) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text('The color was not saved. Try again.'),
        behavior: SnackBarBehavior.floating,
        margin: chatNoteMargin,
      ),
    );
    return;
  }
  await loadChatColors(api);
}

/// What the person tapped. [color] null: the app's own color.
class ColorChoice {
  const ColorChoice(this.color);
  final ChatColor? color;
}

class _ColorSheet extends StatelessWidget {
  const _ColorSheet({required this.current});
  final ChatColor? current;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Chat color',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: k.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Only you see it.',
              style: TextStyle(fontSize: 14, color: k.soft),
            ),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.center,
              runSpacing: 12,
              children: [
                _ColorButton(
                  label: 'Default',
                  fill: k.coralDeep,
                  isCurrent: current == null,
                  choice: const ColorChoice(null),
                ),
                for (final color in ChatColor.values)
                  _ColorButton(
                    label: color.label,
                    fill: color.deep,
                    isCurrent: current == color,
                    choice: ColorChoice(color),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One round color with its name. The chat's color now has a check mark.
class _ColorButton extends StatelessWidget {
  const _ColorButton({
    required this.label,
    required this.fill,
    required this.isCurrent,
    required this.choice,
  });
  final String label;
  final Color fill;
  final bool isCurrent;
  final ColorChoice choice;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return Semantics(
      button: true,
      selected: isCurrent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.of(context).pop(choice),
        child: SizedBox(
          width: 80,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
                  child: isCurrent
                      ? const Icon(Icons.check, color: Colors.white)
                      : null,
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: k.ink,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
