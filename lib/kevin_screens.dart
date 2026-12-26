// Kevin's own screens: sign in, and the person's talk with Kevin.
import 'package:material_ui/material_ui.dart';

import 'kevin.dart';
import 'kevin_api.dart';
import 'kevin_demo.dart';
import 'kevin_report.dart';
import 'look.dart';
import 'parts.dart';
import 'server_ca.dart';

const kevinAwayWords = 'Kevin is at home. He can\'t hear you from here.';

const _otherAppAwayWords =
    'You are signed in to another Kevin app, but Kevin can\'t be reached. '
    'Are you at home or on the VPN?';

/// Pops with true after a good sign-in.
class KevinSignIn extends StatefulWidget {
  const KevinSignIn({
    super.key,
    required this.kevin,
    this.server,
    this.serverCa = const ServerCaChannel(),
    this.onDemo,
  });
  final Kevin kevin;

  /// Starts the Kevin demo, for people with no Kevin server yet. Null
  /// hides the button.
  final VoidCallback? onDemo;

  /// Where the server's CAs are read, and the phone's CAs turned on or off.
  final ServerCaChannel serverCa;

  /// The address to start with (to change Kevin's address).
  final String? server;

  @override
  State<KevinSignIn> createState() => _KevinSignInState();
}

class _KevinSignInState extends State<KevinSignIn> {
  late final _server = TextEditingController(text: widget.server ?? '');
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _note;
  ServerCas _cas = ServerCaChannel.current;
  String? _caNote;

  @override
  void initState() {
    super.initState();
    _loadCas();
    if (widget.server == null) {
      _loadSavedServer();
      _borrowLogin();
    }
  }

  /// Leaves this screen when another Kevin app on the phone is signed in.
  Future<void> _borrowLogin() async {
    final BorrowResult result;
    try {
      result = await widget.kevin.borrowLogin(personAsked: true);
    } catch (_) {
      return; // The person can still sign in here.
    }
    // A sign-in that the person started meanwhile leaves this screen itself.
    if (!mounted || _busy) return;
    if (result == BorrowResult.borrowed) Navigator.of(context).pop(true);
    if (result == BorrowResult.notHome) {
      setState(() => _note = _otherAppAwayWords);
    }
  }

  /// Kevin's last address, so signing in again needs no typing.
  Future<void> _loadSavedServer() async {
    String? saved;
    try {
      saved = await widget.kevin.server();
    } catch (_) {
      return;
    }
    // The person may have started typing while it was read.
    if (saved == null || !mounted || _server.text.isNotEmpty) return;
    setState(() => _server.text = saved!);
  }

  Future<void> _loadCas() async {
    try {
      final cas = await widget.serverCa.load();
      if (mounted) setState(() => _cas = cas);
    } catch (_) {
      // Shown as the public CAs.
    }
  }

  Future<void> _usePhoneCas(bool on) async {
    String? note;
    try {
      final cas = await widget.serverCa.usePhoneCas(on);
      if (mounted) setState(() => _cas = cas);
    } catch (_) {
      note = 'That did not work. Try again.';
    }
    if (mounted) setState(() => _caNote = note);
  }

  /// What Kevin's connection trusts, and the switch for the phone's CAs.
  Widget _caSection(KevinColors k) {
    final cas = _cas;
    if (cas.bundled) {
      return Text(
        'This build trusts your server\'s own certificate authority.',
        style: TextStyle(fontSize: 13, color: k.soft),
      );
    }
    final String words;
    if (!cas.phoneCas) {
      words =
          'Off: the app trusts the usual public certificate authorities. '
          'Turn on if your server uses its own CA and you installed it on '
          'this phone.';
    } else if (cas.names.isEmpty) {
      words =
          'No CA certificate is installed on this phone. Install your '
          'server\'s CA in Android\'s settings, then come back.';
    } else {
      words = 'Kevin trusts only: ${cas.names.join(', ')}';
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Trust certificates installed on this phone'),
          subtitle: Text(words),
          value: cas.phoneCas,
          onChanged: _busy ? null : _usePhoneCas,
        ),
        if (_caNote != null)
          Text(
            _caNote!,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: k.chipInk,
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _server.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      final server = kevinAddress(_server.text);
      await widget.kevin.signIn(server, _email.text, _password.text);
      if (mounted) Navigator.of(context).pop(true);
      return;
    } on KevinError catch (e) {
      _note = e.message;
    } catch (_) {
      _note = 'That did not work. Try again.';
    }
    if (mounted) setState(() => _busy = false);
  }

  /// Starts the demo and leaves, as a good sign-in does.
  void _startDemo() {
    widget.onDemo!();
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    InputDecoration box(String label) => InputDecoration(
      labelText: label,
      filled: true,
      fillColor: k.card,
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: k.edge),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: k.coralText, width: 2),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        backgroundColor: k.bg,
        foregroundColor: k.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: const Text(
          'Sign in to Kevin',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          children: [
            Text(
              'Use the same address, email and password as in the Kevin app. '
              'You must be at home, or on the home VPN.',
              style: TextStyle(fontSize: 16, height: 1.35, color: k.soft),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _server,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: box(
                'Kevin\'s address',
              ).copyWith(hintText: 'https://kevin.example.com'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              autofillHints: const [AutofillHints.username],
              decoration: box('Email'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              onSubmitted: (_) => _busy ? null : _go(),
              decoration: box('Password'),
            ),
            const SizedBox(height: 12),
            Text(
              'The password goes to your home server one time. The app does '
              'not keep it.',
              style: TextStyle(fontSize: 13, color: k.soft),
            ),
            if (_note != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _note!,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: k.chipInk,
                  ),
                ),
              ),
            const SizedBox(height: 20),
            SizedBox(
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
                child: Text(_busy ? 'Signing in' : 'Sign in'),
              ),
            ),
            if (widget.onDemo != null) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: _busy ? null : _startDemo,
                child: const Text('No server yet? Try the demo'),
              ),
            ],
            const SizedBox(height: 16),
            _caSection(k),
          ],
        ),
      ),
    );
  }
}

/// Open the sign-in screen. True if the person is signed in after it, or
/// is trying the demo.
Future<bool> signInToKevin(
  BuildContext context,
  Kevin kevin, {
  String? server,
}) async {
  VoidCallback? onDemo;
  if (kevin is KevinWithDemo) onDemo = kevin.startDemo;
  final signedIn = await Navigator.of(context).push(
    MaterialPageRoute<bool>(
      builder: (_) => KevinSignIn(kevin: kevin, server: server, onDemo: onDemo),
    ),
  );
  return signedIn == true;
}

/// Asks the person, then signs out of Kevin, also in the other Kevin apps on
/// the phone. False when nothing was signed out.
Future<bool> signOutOfKevin(BuildContext context, Kevin kevin) async {
  final messenger = ScaffoldMessenger.of(context);
  void say(String words) =>
      messenger.showSnackBar(SnackBar(content: Text(words)));

  final isDemo = kevin is KevinWithDemo && kevin.inDemo;
  var words =
      'The Kevin buttons and spam protection stop until you sign in again.';
  if (!isDemo) {
    words += ' This also signs out the other Kevin apps on this phone.';
  }
  if (!await _confirmSignOut(context, words)) return false;
  try {
    final waitingCount = await kevin.countOtherWaitingChanges();
    if (waitingCount > 0) {
      if (!context.mounted) return false;
      final changes = waitingCount == 1 ? 'A change' : '$waitingCount changes';
      final lossWords =
          '$changes in the other Kevin apps not sent home yet will be lost.';
      if (!await _confirmSignOut(context, lossWords)) return false;
    }
    if (!await kevin.signOut()) {
      say('Another Kevin app did not answer. Open it to sign out there too.');
    }
    return true;
  } catch (_) {
    say('That did not work. Try again.');
    return false;
  }
}

Future<bool> _confirmSignOut(BuildContext context, String words) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Sign out of Kevin?'),
      content: Text(words),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Sign out'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// Screen 4: the person's own talk with Kevin. Only the person's own words
/// go to Kevin here; no text from another chat does.
class KevinChatScreen extends StatefulWidget {
  const KevinChatScreen({super.key, required this.kevin});
  final Kevin kevin;

  @override
  State<KevinChatScreen> createState() => _KevinChatScreenState();
}

class _KevinChatScreenState extends State<KevinChatScreen> {
  final _box = TextEditingController();
  List<KevinMessage> _talk = const [];
  KevinState? _state;
  String? _note, _waitingFor;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _box.addListener(() => setState(() {}));
    _lifecycle = AppLifecycleListener(onResume: _openAgain);
    _open();
  }

  /// Another Kevin app can have signed out this one, or somebody else can have
  /// signed in there, while this app was away.
  void _openAgain() {
    if (_waitingFor == null) _open();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _box.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    KevinState state;
    try {
      state = await widget.kevin.state();
    } catch (_) {
      state = KevinState.away;
    }
    if (!mounted) return;
    setState(() {
      _state = state;
      if (state == KevinState.signedOut) _talk = const [];
    });
    if (state != KevinState.home) return;
    await _run(() async => _talk = await widget.kevin.talk());
    // With an error note, the talk is an old one: it can't tell if Kevin
    // got the question. Keep the question until the talk loads.
    final talkLoaded = _state == KevinState.home && _note == null;
    if (mounted && talkLoaded) _giveBackUnsent();
  }

  /// A question that did not reach Kevin (no network, or signed out).
  String? _unsent;

  /// Put the question that did not reach Kevin back in the box. Not when the
  /// talk already ends with it: Kevin got it, and only his answer was lost.
  void _giveBackUnsent() {
    final words = _unsent;
    if (words == null) return;
    _unsent = null;
    final asked = [
      for (final message in _talk)
        if (message.fromUser) message.text.trim(),
    ];
    if (asked.isNotEmpty && asked.last == words) return;
    if (_box.text.isEmpty) _box.text = words;
  }

  /// One job for Kevin, with every way it can fail turned into words.
  Future<void> _run(Future<void> Function() job) async {
    String? note;
    try {
      await job();
    } on SignedOut {
      if (mounted) setState(() => _state = KevinState.signedOut);
      return;
    } on NotHome {
      if (mounted) setState(() => _state = KevinState.away);
      return;
    } on KevinError catch (e) {
      note = e.message;
      _modelFailed = e is KevinFailed;
    } catch (_) {
      note = 'That did not work. Try again.';
    }
    if (mounted) setState(() => _note = note);
  }

  /// The last job failed because Kevin's model gave up (not a lost answer).
  bool _modelFailed = false;

  Future<void> _send() async {
    final words = _box.text.trim();
    if (words.isEmpty || _waitingFor != null) return;
    setState(() {
      _waitingFor = words;
      _note = null;
      _modelFailed = false;
      _unsent = null;
      _box.clear();
    });
    await _run(() async => _talk = await widget.kevin.say(words));
    if (!mounted) return;
    if (_note != null && _state == KevinState.home) {
      // Kevin may have got the words before it went wrong, and here he has
      // his tools. So the words do NOT go back in the box for a second
      // send. Show the talk as the server has it, and say what happened.
      // When his model gave up, the server said so: keep those words.
      if (!_modelFailed) {
        _note = 'Kevin did not answer. He may have got your words. Look here before you ask again.';
      }
      try {
        _talk = await widget.kevin.talk();
      } catch (_) {}
      if (!mounted) return;
    }
    if (_state != KevinState.home) _unsent = words;
    setState(() => _waitingFor = null);
  }

  Future<void> _signIn() async {
    if (await signInToKevin(context, widget.kevin)) _open();
  }

  Future<void> _signOut() async {
    if (!await signOutOfKevin(context, widget.kevin)) return;
    if (mounted) {
      setState(() {
        _talk = const [];
        _state = KevinState.signedOut;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final state = _state;
    final home = state == KevinState.home;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: k.peach,
        foregroundColor: k.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        toolbarHeight: MediaQuery.textScalerOf(context).scale(40) + 16,
        title: Row(
          children: [
            KevinFace(asleep: state != null && !home),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Kevin',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    switch (state) {
                      null => 'Looking for Kevin',
                      KevinState.home => 'At home and ready',
                      KevinState.away => 'At home. Not in reach.',
                      KevinState.signedOut => 'Not signed in',
                    },
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: k.ink),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (state != null && state != KevinState.signedOut)
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (_) => _signOut(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'out', child: Text('Sign out of Kevin')),
              ],
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: state == null
                  ? const Center(child: CircularProgressIndicator())
                  : !home
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            state == KevinState.away
                                ? '$kevinAwayWords Turn on the home VPN, then try again.'
                                : 'Sign in to talk to Kevin.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 16,
                              height: 1.35,
                              color: k.soft,
                            ),
                          ),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: state == KevinState.away
                                ? _open
                                : _signIn,
                            style: FilledButton.styleFrom(
                              backgroundColor: k.coralDeep,
                              foregroundColor: Colors.white,
                              minimumSize: const Size(120, 48),
                            ),
                            child: Text(
                              state == KevinState.away
                                  ? 'Try again'
                                  : 'Sign in',
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView(
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                      children: [
                        if (_note != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              _note!,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: k.chipInk,
                              ),
                            ),
                          ),
                        if (_waitingFor != null) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'Kevin is thinking',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: k.soft,
                              ),
                            ),
                          ),
                          _KevinBubble(_waitingFor!, mine: true),
                        ],
                        for (final m in _talk.reversed)
                          if (m.text.isNotEmpty)
                            _KevinBubble(m.text, mine: m.fromUser),
                        if (_talk.isEmpty && _waitingFor == null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 24),
                            child: Text(
                              'Ask Kevin a thing. What you write here goes to '
                              'Kevin at home.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 16, color: k.soft),
                            ),
                          ),
                      ],
                    ),
            ),
            if (home)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _box,
                        minLines: 1,
                        maxLines: 5,
                        textCapitalization: TextCapitalization.sentences,
                        style: TextStyle(fontSize: 16, color: k.ink),
                        decoration: InputDecoration(
                          hintText: 'Ask Kevin',
                          hintStyle: TextStyle(color: k.soft),
                          filled: true,
                          fillColor: k.card,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 12,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide(color: k.edge),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide(
                              color: k.coralText,
                              width: 2,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    RoundButton(
                      icon: Icons.arrow_upward,
                      label: 'Send to Kevin',
                      filled: true,
                      onTap: _waitingFor != null || _box.text.trim().isEmpty
                          ? null
                          : _send,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _KevinBubble extends StatelessWidget {
  const _KevinBubble(this.words, {required this.mine});
  final String words;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    const round = Radius.circular(20), tight = Radius.circular(6);
    final bubble = Container(
      margin: const EdgeInsets.only(top: 8),
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.78,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: mine ? k.coralDeep : k.card,
        border: Border.all(color: mine ? k.coralDeep : k.edge),
        borderRadius: BorderRadius.only(
          topLeft: round,
          topRight: round,
          bottomLeft: mine ? round : tight,
          bottomRight: mine ? tight : round,
        ),
      ),
      child: SelectableText(
        words,
        style: TextStyle(
          fontSize: 16,
          height: 1.4,
          color: mine ? Colors.white : k.ink,
        ),
      ),
    );
    if (mine) return Align(alignment: Alignment.centerRight, child: bubble);
    return Align(
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Flexible(child: bubble),
          ReportKevinButton(feature: 'Chat', kevinWords: words),
        ],
      ),
    );
  }
}
