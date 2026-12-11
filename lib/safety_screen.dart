// The safety number screen: two people compare a number, or scan a code, to
// know that secure chat gave each phone the other's real key.
import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'secure.dart';

/// What comparing with the camera found.
enum _Scan { none, same, different }

class SafetyNumberScreen extends StatefulWidget {
  const SafetyNumberScreen({
    super.key,
    required this.api,
    required this.chat,
    required this.account,
    required this.changed,
  });
  final SecureApi api;
  final SecureChat chat;

  /// The other person's account id.
  final String account;

  /// Their key is not the one this phone knows them by.
  final bool changed;

  @override
  State<SafetyNumberScreen> createState() => _SafetyNumberScreenState();
}

class _SafetyNumberScreenState extends State<SafetyNumberScreen> {
  SafetyNumber? _number;
  String? _problem;
  _Scan _scan = _Scan.none;
  late bool _changed = widget.changed;

  String get _name => widget.chat.nameOf(widget.account);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final number = await widget.api.safetyNumber(
        widget.chat.id,
        widget.account,
      );
      if (mounted) setState(() => _number = number);
    } on SecureProblem catch (e) {
      if (mounted) setState(() => _problem = e.words);
    } catch (_) {
      if (mounted) setState(() => _problem = 'That did not work. Try again.');
    }
  }

  /// Read the other phone's code with the camera and compare.
  Future<void> _scanTheirs() async {
    final number = _number;
    if (number == null) return;
    final seen = await widget.api.scanCode();
    if (seen == null || !mounted) return;
    if (seen.trim() != number.digits) {
      setState(() => _scan = _Scan.different);
      return;
    }
    setState(() => _scan = _Scan.same);
    if (_changed) await _trust();
  }

  /// The person says the numbers are the same: accept the new key.
  Future<void> _trust() async {
    final number = _number;
    if (number == null) return;
    try {
      await widget.api.trustKey(widget.chat.id, widget.account, number.digits);
      if (mounted) setState(() => _changed = false);
    } on SecureProblem catch (e) {
      if (mounted) setState(() => _problem = e.words);
    } catch (_) {
      if (mounted) setState(() => _problem = 'That did not work. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final number = _number;
    return Scaffold(
      backgroundColor: k.bg,
      appBar: AppBar(
        backgroundColor: k.bg,
        foregroundColor: k.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: const Text('Safety number'),
      ),
      body: SafeArea(
        // Not a lazy list: the buttons at the end exist before a scroll.
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_changed) _Note(words: _changedWords(_name), warning: true),
              if (_scan == _Scan.same)
                _Note(words: 'The codes match. This really is $_name.'),
              if (_scan == _Scan.different)
                _Note(
                  words:
                      'The codes do not match. Do not trust this chat until '
                      'you know why.',
                  warning: true,
                ),
              if (_problem != null) _Note(words: _problem!, warning: true),
              Text(
                'Compare this with $_name in person or on a call. Their phone '
                'shows it under the same menu. If both phones show the same '
                'number, nobody is in the middle.',
                style: TextStyle(fontSize: 15, height: 1.4, color: k.ink),
              ),
              const SizedBox(height: 20),
              if (number == null && _problem == null)
                const Center(child: CircularProgressIndicator()),
              if (number != null) ...[
                Center(child: SafetyCodeView(rows: number.code, size: 220)),
                const SizedBox(height: 20),
                _Digits(groups: number.groups),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: _scanTheirs,
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('Scan their code'),
                ),
                if (_changed) ...[
                  const SizedBox(height: 10),
                  OutlinedButton(
                    onPressed: _trust,
                    child: const Text('The numbers are the same'),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _changedWords(String name) =>
    '$name has a new security key. That is normal after a new phone or a '
    'new install. Compare the number below before you trust this chat.';

/// A short coloured note at the top of the screen.
class _Note extends StatelessWidget {
  const _Note({required this.words, this.warning = false});
  final String words;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: warning ? const Color(0xFFFFE7A8) : const Color(0xFFCDEFD3),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        words,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          height: 1.35,
          color: warning ? const Color(0xFF4A3300) : const Color(0xFF0F3D1A),
        ),
      ),
    );
  }
}

/// The 60 digits, three groups of five to a line.
class _Digits extends StatelessWidget {
  const _Digits({required this.groups});
  final List<String> groups;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final lines = <String>[];
    for (var start = 0; start < groups.length; start += 3) {
      final end = start + 3 > groups.length ? groups.length : start + 3;
      lines.add(groups.sublist(start, end).join('  '));
    }
    return SelectableText(
      lines.join('\n'),
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 22,
        height: 1.5,
        fontWeight: FontWeight.w800,
        fontFeatures: const [FontFeature.tabularFigures()],
        color: k.ink,
      ),
    );
  }
}

/// A QR code, drawn from its rows of '1' (dark) and '0' (light).
class SafetyCodeView extends StatelessWidget {
  const SafetyCodeView({super.key, required this.rows, required this.size});
  final List<String> rows;
  final double size;

  @override
  Widget build(BuildContext context) {
    // Always dark on white, also in the dark theme: cameras read that best.
    return Semantics(
      label: 'Safety number code',
      child: CustomPaint(size: Size.square(size), painter: _CodePainter(rows)),
    );
  }
}

class _CodePainter extends CustomPainter {
  _CodePainter(this.rows);
  final List<String> rows;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    if (rows.isEmpty) return;
    final square = size.width / rows.length;
    final dark = Paint()..color = Colors.black;
    for (var y = 0; y < rows.length; y++) {
      final row = rows[y];
      for (var x = 0; x < row.length; x++) {
        if (row[x] != '1') continue;
        // A hair wider than one square, so no light line shows between two.
        canvas.drawRect(
          Rect.fromLTWH(x * square, y * square, square + 0.5, square + 0.5),
          dark,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_CodePainter old) => old.rows != rows;
}
