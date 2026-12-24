// The look of Kevin Texts: the same warm colours and font as the Kevin app
// (kevin/lib/look.dart). Keep the colour values the same in both apps.
import 'package:material_ui/material_ui.dart';

/// Light, dark, or as the phone is (Settings). The app follows it.
final appTheme = ValueNotifier<ThemeMode>(ThemeMode.system);
const themeSetting = 'theme';

ThemeMode themeFrom(String? value) => switch (value) {
  'light' => ThemeMode.light,
  'dark' => ThemeMode.dark,
  _ => ThemeMode.system,
};

String? themeValue(ThemeMode mode) => switch (mode) {
  ThemeMode.light => 'light',
  ThemeMode.dark => 'dark',
  ThemeMode.system => null,
};

@immutable
class KevinColors extends ThemeExtension<KevinColors> {
  const KevinColors({
    required this.bg,
    required this.peach,
    required this.card,
    required this.edge,
    required this.peachEdge,
    required this.ink,
    required this.soft,
    required this.coral,
    required this.coralDeep,
    required this.coralText,
    required this.chip,
    required this.chipInk,
  });

  /// bg: the screen. peach: Kevin's own row and a sent plain text.
  /// edge / peachEdge: the line under a card, on bg and on peach.
  final Color bg, peach, card, edge, peachEdge, ink, soft;
  final Color coral, coralDeep, chip, chipInk;

  /// Coral for words, icons and thin lines on bg, card and peach. coralDeep
  /// is only for a fill with white on it: it is too dark to read on dark.
  final Color coralText;

  static const light = KevinColors(
    bg: Color(0xFFFFF6EC),
    peach: Color(0xFFFFD9C4),
    card: Colors.white,
    edge: Color(0xFFEAD9C6),
    peachEdge: Color(0xFFEDBFA6),
    ink: Color(0xFF3B2219),
    soft: Color(0xFF7A5A4C),
    coral: Color(0xFFF0603F),
    coralDeep: Color(0xFFB5401F),
    coralText: Color(0xFFB5401F),
    chip: Color(0xFFFFF1E6),
    chipInk: Color(0xFF8A3B22),
  );
  static const dark = KevinColors(
    bg: Color(0xFF1F1512),
    peach: Color(0xFF3A2620),
    card: Color(0xFF2F211C),
    edge: Color(0xFF120B09),
    peachEdge: Color(0xFF22140F),
    ink: Color(0xFFF6E3D6),
    soft: Color(0xFFC9AC9E),
    coral: Color(0xFFF0603F),
    coralDeep: Color(0xFF9E3518),
    coralText: Color(0xFFFF9A7D),
    chip: Color(0xFF46322B),
    chipInk: Color(0xFFFFC9B3),
  );

  static KevinColors of(BuildContext context) =>
      Theme.of(context).extension<KevinColors>() ?? light;

  @override
  KevinColors copyWith() => this;
  @override
  KevinColors lerp(KevinColors? other, double t) =>
      t < 0.5 || other == null ? this : other;
}

/// The app's theme, light or dark.
ThemeData kevinTheme(Brightness brightness) {
  final k = brightness == Brightness.dark
      ? KevinColors.dark
      : KevinColors.light;
  final scheme =
      ColorScheme.fromSeed(seedColor: k.coral, brightness: brightness).copyWith(
        surface: k.bg,
        onSurface: k.ink,
        onSurfaceVariant: k.soft,
        // The words of a text button are in primary, on the screen's colour.
        primary: k.coralText,
        onPrimary: brightness == Brightness.dark ? k.bg : Colors.white,
      );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    fontFamily: 'Nunito',
    scaffoldBackgroundColor: k.bg,
    // White text on coralDeep is easy to read in both themes.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: k.coralDeep,
        foregroundColor: Colors.white,
      ),
    ),
    extensions: [k],
  );
}

/// Kevin's spam color: the spam badge, mark and card.
const spamOrange = Color(0xFFC25E00);

/// True when the screen above the keyboard has little room for the text
/// size: a phone on its side with the keyboard up, or very big text.
bool littleRoom(BuildContext context) {
  final room =
      MediaQuery.sizeOf(context).height -
      MediaQuery.viewInsetsOf(context).bottom;
  return room / MediaQuery.textScalerOf(context).scale(1) < 420;
}

/// Room under a note in a chat, so the text box and Send stay in reach.
const chatNoteMargin = EdgeInsets.fromLTRB(16, 0, 16, 96);
