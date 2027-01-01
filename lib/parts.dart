// Small parts that more than one screen uses.
import 'package:material_ui/material_ui.dart';

import 'chat_colors.dart';
import 'look.dart';
import 'spam.dart';

/// The colour pairs for the round picture of a person: background, letters.
const _tags = [
  (Color(0xFFCFEBFF), Color(0xFF0B4A75)),
  (Color(0xFFD7F3D0), Color(0xFF22591A)),
  (Color(0xFFEBDDFF), Color(0xFF4D2A8A)),
  (Color(0xFFFFE7A8), Color(0xFF6B4A00)),
  (Color(0xFFFFD9C4), Color(0xFF8A3B22)),
];

/// One or two letters for a name. A phone number gets "#".
String initials(String name) {
  final words = name
      .split(RegExp(r'[\s,]+'))
      .where(
        (w) => w.isNotEmpty && RegExp(r'^\p{L}', unicode: true).hasMatch(w),
      )
      .toList();
  if (words.isEmpty) return '#';
  if (words.length == 1) return words[0].characters.first.toUpperCase();
  return (words[0].characters.first + words[1].characters.first).toUpperCase();
}

/// A quiet count: soft colours, so it does not look like unread texts.
/// The dark theme's own peach is too close to the card behind it.
Color quietCountColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFF5A4036)
    : KevinColors.of(context).peach;

/// The round picture of a person or a group: letters on a soft colour. The
/// colour comes from [seed] (the phone number), so it stays the same, unless
/// the person picked one for the chat.
class Avatar extends StatelessWidget {
  const Avatar({
    super.key,
    required this.name,
    required this.seed,
    this.size = 48,
    this.chatKey,
  });
  final String name, seed;

  /// The chat's key (see archiveKey), for its picked color. Null: this is a
  /// person, not a chat.
  final String? chatKey;
  final double size;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: chatColors,
    builder: (_, colors, _) {
      final picked = colors[chatKey];
      if (picked != null) return _circle(picked.deep, Colors.white);
      final (background, letters) = _seedColors();
      return _circle(background, letters);
    },
  );

  (Color, Color) _seedColors() {
    var sum = 0;
    for (final c in seed.codeUnits) {
      sum = (sum + c) % 9973;
    }
    return _tags[sum % _tags.length];
  }

  Widget _circle(Color background, Color letters) {
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: background, shape: BoxShape.circle),
        child: Text(
          initials(name),
          style: TextStyle(
            color: letters,
            fontWeight: FontWeight.w800,
            fontSize: size * 0.38,
          ),
        ),
      ),
    );
  }
}

/// A round button with one picture in it.
class RoundButton extends StatelessWidget {
  const RoundButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.onHold,
    this.holdHint,
    this.filled = false,
    this.fill,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  /// Press and hold, and what it does, for a screen reader. Without it, a
  /// hold shows the label.
  final VoidCallback? onHold;
  final String? holdHint;
  final bool filled;

  /// The colour of a [filled] button, with white on it. Null: the app's own.
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final off = onTap == null;
    final fillNow = off ? k.edge : fill ?? k.coralDeep;
    return Semantics(
      button: true,
      enabled: !off,
      label: label,
      onLongPressHint: onHold == null ? null : holdHint,
      child: Tooltip(
        message: label,
        // The label must not show up on top of what a hold opens.
        triggerMode: onHold == null ? null : TooltipTriggerMode.manual,
        excludeFromSemantics: true,
        child: Material(
          color: filled ? fillNow : k.card,
          shape: CircleBorder(
            side: filled ? BorderSide.none : BorderSide(color: k.edge),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            onLongPress: off ? null : onHold,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Icon(
                icon,
                size: 22,
                color: filled ? (off ? k.soft : Colors.white) : k.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Kevin's face: a round peach head with two eyes and a smile.
class KevinFace extends StatelessWidget {
  const KevinFace({super.key, this.size = 44, this.asleep = false});
  final double size;

  /// Grey, with closed eyes: Kevin is off here.
  final bool asleep;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _KevinPainter(asleep)),
    ),
  );
}

class _KevinPainter extends CustomPainter {
  _KevinPainter(this.asleep);
  final bool asleep;

  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 44;
    final c = Offset(size.width / 2, size.height / 2);
    final ink = Paint()..color = const Color(0xFF3B2219);
    canvas.drawCircle(
      c,
      22 * u,
      Paint()
        ..color = asleep ? const Color(0xFFEAD9C6) : const Color(0xFFFFF6EC),
    );
    canvas.drawCircle(
      c.translate(0, -1 * u),
      13 * u,
      Paint()
        ..color = asleep ? const Color(0xFFC9AC9E) : const Color(0xFFFA9F7C),
    );
    canvas.drawCircle(
      c.translate(0, -1 * u),
      13 * u,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5 * u
        ..color = asleep ? const Color(0xFF7A5A4C) : const Color(0xFFB5573A),
    );
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6 * u
      ..strokeCap = StrokeCap.round
      ..color = ink.color;
    if (asleep) {
      canvas.drawLine(
        c.translate(-7 * u, -2 * u),
        c.translate(-3 * u, -2 * u),
        line,
      );
      canvas.drawLine(
        c.translate(3 * u, -2 * u),
        c.translate(7 * u, -2 * u),
        line,
      );
    } else {
      canvas.drawCircle(c.translate(-4.5 * u, -2 * u), 1.8 * u, ink);
      canvas.drawCircle(c.translate(4.5 * u, -2 * u), 1.8 * u, ink);
      canvas.drawPath(
        Path()
          ..moveTo(c.dx - 3.5 * u, c.dy + 3 * u)
          ..quadraticBezierTo(c.dx, c.dy + 6 * u, c.dx + 3.5 * u, c.dy + 3 * u),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(_KevinPainter old) => old.asleep != asleep;
}

/// Kevin's button mark: his white octopus shape (the same shape as the
/// Kevin app's notification icon) on a coral circle. Grey when he can't be
/// reached.
class KevinMark extends StatelessWidget {
  const KevinMark({super.key, this.size = 44, this.away = false});
  final double size;
  final bool away;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _KevinMarkPainter(
          away ? const Color(0xFF9C8478) : const Color(0xFFB5401F),
        ),
      ),
    ),
  );
}

/// Kevin's mark in an open chat (a tap opens "Ask Kevin"), with what spam
/// protection found: a ring that turns while he thinks, a green check when
/// the texts are OK, an orange "!" when they may be spam, and no badge when
/// he did not check or spam protection does not cover the chat.
class KevinScanMark extends StatelessWidget {
  const KevinScanMark({super.key, required this.mark, this.size = 32});
  final SpamMark mark;
  final double size;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final badge = switch (mark) {
      SpamMark.ok => (const Color(0xFF2E7D32), Icons.check),
      SpamMark.spam => (spamOrange, Icons.priority_high),
      _ => null,
    };
    return SizedBox(
      width: size + 8,
      height: size + 8,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (mark == SpamMark.thinking)
            SizedBox(
              width: size + 7,
              height: size + 7,
              child: const CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Color(0xFFB5401F),
              ),
            ),
          KevinMark(size: size),
          if (badge != null)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: badge.$1,
                  shape: BoxShape.circle,
                  border: Border.all(color: k.bg, width: 2),
                ),
                child: Icon(badge.$2, size: 12, color: Colors.white),
              ),
            ),
        ],
      ),
    );
  }
}

class _KevinMarkPainter extends CustomPainter {
  _KevinMarkPainter(this.circle);
  final Color circle;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawCircle(
      Offset(size.width / 2, size.height / 2),
      size.width / 2,
      Paint()..color = circle,
    );
    // The shape is drawn on a 24 x 24 grid, at 70% of the circle.
    final s = size.width * 0.7 / 24;
    canvas.save();
    canvas.translate(size.width * 0.15, size.height * 0.13);
    canvas.scale(s);
    final white = Paint()..color = const Color(0xFFFFFFFF);
    // The head, with two eye holes.
    final head = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: const Offset(12, 9), radius: 6.6))
      ..addOval(
        Rect.fromCenter(
          center: const Offset(10.25, 9.7),
          width: 2.3,
          height: 2.9,
        ),
      )
      ..addOval(
        Rect.fromCenter(
          center: const Offset(13.75, 9.7),
          width: 2.3,
          height: 2.9,
        ),
      );
    canvas.drawPath(head, white);
    // The body.
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(12, 14.6), width: 12.4, height: 6.2),
      white,
    );
    // Four arms.
    final arm = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    void curve(
      double x0,
      double y0,
      double cx,
      double cy,
      double x1,
      double y1,
    ) => canvas.drawPath(
      Path()
        ..moveTo(x0, y0)
        ..quadraticBezierTo(cx, cy, x1, y1),
      arm,
    );
    curve(7.6, 15.6, 5.6, 19.4, 2.9, 18.7);
    curve(10.3, 16.6, 9.6, 20.6, 7.4, 21.4);
    curve(13.7, 16.6, 14.4, 20.6, 16.6, 21.4);
    curve(16.4, 15.6, 18.4, 19.4, 21.1, 18.7);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_KevinMarkPainter old) => old.circle != circle;
}

/// Hides the app from screenshots and screen recorders while a private chat
/// is on the screen. A count, not a yes/no: a new chat screen starts before
/// the old one is taken away, and the app must stay hidden in between.
class ScreenHide {
  static int _holders = 0;

  /// [set] turns the phone's flag on or off (TextsApi.setSecure).
  static void hold(Future<void> Function(bool on) set) {
    _holders++;
    if (_holders == 1) set(true).catchError((_) {});
  }

  static void release(Future<void> Function(bool on) set) {
    if (_holders == 0) return;
    _holders--;
    if (_holders == 0) set(false).catchError((_) {});
  }
}
