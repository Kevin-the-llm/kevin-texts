// The first screen on a new phone: make this the texting app.
import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'texts.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({
    super.key,
    required this.api,
    required this.status,
    required this.onDone,
  });
  final TextsApi api;
  final TextsStatus status;

  /// Called after each answer. The caller reads the status again.
  final VoidCallback onDone;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  bool _busy = false;
  String? _note;

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      final isDefault =
          widget.status.isDefault || await widget.api.requestDefault();
      if (!isDefault) {
        _note = 'The phone did not change its texting app. You can try again.';
      } else if (!await widget.api.requestPermissions()) {
        _note = 'The app can\'t read texts without that. You can try again.';
      }
    } catch (_) {
      _note = 'That did not work. You can try again.';
    }
    if (!mounted) return;
    setState(() => _busy = false);
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    Widget point(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 7, right: 12),
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: k.coralDeep,
                shape: BoxShape.circle,
              ),
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 16, height: 1.35, color: k.ink),
            ),
          ),
        ],
      ),
    );
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The words can scroll at a large font size. The button below
              // them is always on the screen.
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Kevin Texts',
                        style: TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          color: k.ink,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Make this your texting app.',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: k.soft,
                        ),
                      ),
                      const SizedBox(height: 28),
                      point(
                        'Your texts stay on this phone. The app shows the texts the phone already has.',
                      ),
                      point('New texts come to this app, not to the old one.'),
                      point(
                        'The phone asks you to allow texts, contacts and notifications.',
                      ),
                      point(
                        'You can go back to the old app at any time, in the phone\'s settings.',
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (_note != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _note!,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: k.chipInk,
                    ),
                  ),
                ),
              SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton(
                  onPressed: _busy ? null : _go,
                  style: FilledButton.styleFrom(
                    backgroundColor: k.coralDeep,
                    foregroundColor: Colors.white,
                    textStyle: const TextStyle(
                      fontFamily: 'Nunito',
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  child: Text(
                    widget.status.isDefault
                        ? 'Allow texts'
                        : 'Make it my texting app',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
