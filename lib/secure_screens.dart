// The screens of secure chat: sign in, one chat, and a new chat.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'agents.dart';
import 'chat_colors.dart';
import 'chat_screen.dart' show PickedRow;
import 'chat_search.dart';
import 'drafts.dart';
import 'group_details.dart';
import 'kevin.dart';
import 'kevin_api.dart';
import 'kevin_screens.dart';
import 'kevin_ask.dart';
import 'kevin_bar.dart';
import 'link_views.dart';
import 'look.dart';
import 'message_details.dart';
import 'parts.dart';
import 'safety_screen.dart';
import 'secure.dart';
import 'secure_picture.dart';
import 'snooze.dart';
import 'texts.dart';
import 'web_card.dart';
import 'when.dart';

const secureAwayWords =
    'You are away from home. Turn on the VPN to use secure chat. Plain texts still work.';

InputDecoration _box(KevinColors k, String label, {String? hint}) =>
    InputDecoration(
      labelText: label,
      hintText: hint,
      hintStyle: TextStyle(color: k.soft),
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

/// Pops with true after a good sign-in. Secure chat uses the person's
/// Kevin login: no other name or password.
class SecureSignIn extends StatefulWidget {
  const SecureSignIn({super.key, required this.api, required this.kevin});
  final SecureApi api;

  /// The person's Kevin. Null when this phone has no Kevin set up.
  final Kevin? kevin;

  @override
  State<SecureSignIn> createState() => _SecureSignInState();
}

class _SecureSignInState extends State<SecureSignIn> {
  final _server = TextEditingController(text: 'https://secure.example.com');
  bool _busy = false;
  String? _note;

  @override
  void dispose() {
    _server.dispose();
    super.dispose();
  }

  /// A Kevin login token, after signing in to Kevin first if needed. Null
  /// if the person did not sign in.
  Future<String?> _kevinToken(Kevin kevin) async {
    try {
      return await kevin.loginToken();
    } on SignedOut {
      if (!mounted || !await signInToKevin(context, kevin)) return null;
      return kevin.loginToken();
    }
  }

  Future<void> _go() async {
    final kevin = widget.kevin;
    if (kevin == null) {
      setState(
        () => _note = 'Set up Kevin first. Secure chat uses your Kevin login.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      final token = await _kevinToken(kevin);
      if (token != null) {
        await widget.api.signIn(_server.text, token);
        if (mounted) Navigator.of(context).pop(true);
        return;
      }
    } on SecureProblem catch (e) {
      _note = e.words;
    } on NotHome {
      _note = 'Kevin is not in reach. Be at home, or on the home VPN.';
    } on KevinError catch (e) {
      _note = e.message;
    } catch (_) {
      _note = 'That did not work. Try again.';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: k.bg,
        foregroundColor: k.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: const Text(
          'Turn on secure chat',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          children: [
            Text(
              'Secure chat goes through your home server, not as a text '
              'message. Only the phones in the chat can read it. You must '
              'be at home, or on the home VPN.',
              style: TextStyle(fontSize: 16, height: 1.35, color: k.soft),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _server,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: _box(k, 'Secure chat address'),
            ),
            const SizedBox(height: 12),
            Text(
              'It uses your Kevin login. This phone gets its own key for '
              'secure chat; your password is not sent again.',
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
                child: Text(
                  _busy ? 'Turning on' : 'Turn on with my Kevin login',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Turn on secure chat with the person's Kevin login and the secure chat
/// address Kevin's server lists. Signed out of Kevin, his sign-in screen
/// comes first. True if secure chat is on after it.
Future<bool> turnOnSecureChat(
  BuildContext context,
  SecureApi api,
  Kevin? kevin,
) async {
  if (kevin == null) return _openSecureSignIn(context, api, kevin);
  if (!await _signedInToKevin(context, kevin) || !context.mounted) {
    return false;
  }
  String words;
  try {
    final address = await kevin.secureServer();
    if (address == null) {
      // An older server lists no address: the person types it.
      if (!context.mounted) return false;
      return await _openSecureSignIn(context, api, kevin);
    }
    await api.signIn(address, await kevin.loginToken());
    return true;
  } on SignedOut {
    words = 'Sign in to Kevin again, then turn on secure chat.';
  } on UntrustedServer catch (e) {
    words = e.message;
  } on NotHome {
    words = 'Kevin is not in reach. Be at home, or on the home VPN.';
  } on KevinError catch (e) {
    words = e.message;
  } on SecureProblem catch (e) {
    words = e.words;
  } catch (_) {
    words = 'That did not work. Try again.';
  }
  if (!context.mounted) return false;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(words)));
  return false;
}

/// True if Kevin is signed in, after his sign-in screen when he was not.
Future<bool> _signedInToKevin(BuildContext context, Kevin kevin) async {
  KevinState state;
  try {
    state = await kevin.state();
  } catch (_) {
    state = KevinState.away;
  }
  if (state != KevinState.signedOut) return true;
  if (!context.mounted) return false;
  return signInToKevin(context, kevin);
}

/// The screen where the person types the secure chat address.
Future<bool> _openSecureSignIn(
  BuildContext context,
  SecureApi api,
  Kevin? kevin,
) async =>
    await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => SecureSignIn(api: api, kevin: kevin),
      ),
    ) ==
    true;

/// The last [count] messages of a secure chat as lines for Kevin. A private
/// chat gives nothing: this is the one path from a secure chat to Kevin.
List<ChatLine> secureLinesForKevin(
  ChatKind kind,
  List<SecureMessage> messages,
  int count,
) {
  if (!kevinMayRead(kind)) return const [];
  final real = [
    for (final m in messages)
      if (!m.unreadable && m.body.trim().isNotEmpty) m,
  ];
  final from = real.length > count ? real.length - count : 0;
  return [
    for (final m in real.sublist(from))
      ChatLine(m.mine ? 'Me' : m.senderName, m.body.trim(), m.date),
  ];
}

/// Screens 3 and 8: one secure chat, or one private chat.
class SecureChatScreen extends StatefulWidget {
  const SecureChatScreen({
    super.key,
    required this.api,
    required this.texts,
    required this.chat,
    this.kevin,
    this.kevinButtons = const {'replies', 'write', 'sumup'},
    this.onPlainText,
    this.draft,
    this.pictures = const [],
    this.now,
    this.search,
  });
  final SecureApi api;

  /// The search this chat was opened from. Null: it was not. Never set for
  /// a private chat: the search does not look in those.
  final ChatSearch? search;

  /// For hiding a private chat from screen recorders.
  final TextsApi texts;
  final SecureChat chat;
  final Kevin? kevin;

  /// Which Kevin buttons show (Settings).
  final Set<String> kevinButtons;

  /// The person chose to send these words as a plain text. This lets them
  /// pick the phone number. It gives null if they picked none, or the step
  /// that opens the plain chat with the words in the box. The secure
  /// message is taken back only between the two, so the words are never
  /// in no place.
  final Future<VoidCallback?> Function(String words)? onPlainText;

  /// Words that wait in the box: a share from another app.
  final String? draft;

  /// Pictures that wait in the box: picked on an older screen of this chat.
  final List<Picked> pictures;
  final DateTime Function()? now;

  @override
  State<SecureChatScreen> createState() => _SecureChatScreenState();
}

/// A return to the app this soon after the phone's answer is the same
/// visit, not a new one.
const _sameReturn = Duration(seconds: 1);

class _SecureChatScreenState extends State<SecureChatScreen>
    with WidgetsBindingObserver {
  /// The app is in front, so the person can see this chat.
  bool _front = true;

  /// A private chat starts locked. It shows and loads nothing until the
  /// person proves it is them (fingerprint, or the phone's PIN). It locks
  /// again each time the app leaves the screen.
  late bool _locked = widget.chat.private;
  bool _asking = false;
  String? _lockNote;

  /// When the phone last answered the question. On an old phone the answer
  /// comes just before the app is in front again; that return must not ask
  /// a second time.
  DateTime? _answered;
  DateTime _now() => (widget.now ?? DateTime.now)();
  final _box = TextEditingController();
  List<SecureMessage>? _messages;
  SecureState _state = SecureState.home;
  List<String> _typing = const [];

  /// An agent that stopped can't take its own typing note away.
  bool _agentIsOff = false;
  bool _iType = false;
  StreamSubscription<String>? _changes;
  StreamSubscription<(String, List<String>)>? _typingSub;

  SecureChat get chat => widget.chat;
  bool get _private => chat.private;

  /// "Kevin can help" in this chat's settings. Off until someone in the
  /// chat turns it on; the setting is shared with everyone in it.
  late bool _kevinOn = widget.chat.kevinOn;

  /// People here whose security key changed and was not checked yet.
  late List<String> _changedKeys = widget.chat.changedKeys;

  /// The chat's own name. Anyone in the chat may change it.
  late String? _name = widget.chat.name;

  String get _title => secureChatTitle(chat.people, _name);

  /// Kevin may read this chat: set up on this phone, never in a private
  /// chat, and only after someone turned it on.
  bool get _kevinMayHelp =>
      widget.kevin != null && kevinMayRead(chat.kind) && _kevinOn;
  String get _draftKey => 's:${chat.id}';

  /// Pictures the person picked and did not send yet.
  final _picked = <Picked>[];
  bool _picking = false;

  /// An agent reads words only.
  bool get _takesPictures => chat.agent == null;
  bool get _hasUnsent => _box.text.trim().isNotEmpty || _picked.isNotEmpty;

  /// The words and pictures not sent yet. The pictures are now the caller's.
  UnsentDraft _takeUnsent() {
    _draft.handOver();
    final unsent = UnsentDraft(_box.text, List.of(_picked));
    _picked.clear();
    return unsent;
  }

  Future<void> _pick() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final picture = await widget.texts.pickPicture(secure: true);
      if (picture == null) return;
      if (mounted) {
        setState(() => _picked.add(picture));
      } else {
        _forgetPicked([picture]);
      }
    } catch (_) {
      _say('That did not work. Try a different picture.');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _drop(Picked picture) {
    setState(() => _picked.remove(picture));
    _forgetPicked([picture]);
  }

  /// The phone does not have to keep these any more.
  void _forgetPicked(List<Picked> pictures) {
    for (final picture in pictures) {
      widget.texts.dropPicture(picture.token).catchError((_) {});
    }
  }

  late final _draft = DraftKeeper(widget.texts, _draftKey, _box);

  /// Put the kept words in the box. That is not the person typing, so the
  /// others in the chat see no typing dots for it.
  Future<void> _fillDraft() async {
    _box.removeListener(_typed);
    await _draft.start();
    if (!mounted) return;
    _box.addListener(_typed);
    setState(() {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _box.text = widget.draft ?? '';
    _picked.addAll(widget.pictures);
    openDrafts[_draftKey] = _takeUnsent;
    _box.addListener(_typed);
    if (_private) ScreenHide.hold(widget.texts.setSecure);
    chatColors.addListener(_colorChanged);
    loadChatColors(widget.texts);
    _changes = widget.api.changes.listen((what) {
      if (what == chat.id) _load();
      if (what == 'rooms') {
        _look();
        _lookKevin();
      }
    }, onError: (_) {});
    _typingSub = widget.api.typing.listen((t) {
      if (t.$1 == chat.id && mounted) setState(() => _typing = t.$2);
    }, onError: (_) {});
    _look();
    _loadSnooze();
    if (_locked) {
      _unlock();
    } else {
      _show();
    }
  }

  /// The chat is open to the person: tell the phone, and get the messages.
  void _show() {
    widget.api.setFront(_front ? chat.id : null).catchError((_) {});
    _fillDraft();
    _load();
  }

  /// Ask for the fingerprint or the PIN. Only a clear yes opens the chat.
  Future<void> _unlock() async {
    if (!_locked || _asking) return;
    _asking = true;
    Unlock answer;
    try {
      answer = await widget.texts.unlock();
    } catch (_) {
      answer = Unlock.no;
    }
    _asking = false;
    _answered = _now();
    if (!mounted) return;
    if (answer == Unlock.ok) {
      setState(() {
        _locked = false;
        _lockNote = null;
      });
      _show();
    } else {
      setState(
        () => _lockNote = answer == Unlock.noLock
            ? 'This phone has no screen lock. Set a PIN or a fingerprint '
                  'in the phone\'s settings. Then you can open private chats.'
            : null,
      );
    }
  }

  /// The app left the front (Home, another app, a locked phone): a new
  /// message is not read, and the phone must tell the person about it.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final front = state == AppLifecycleState.resumed;
    if (!front) _draft.save();
    // The phone's own "prove it is you" question covers the app for a
    // moment. That is not the person leaving, so nothing locks here. But
    // keep track of "in front": if the person did leave (Home), the return
    // must ask again.
    if (_asking) {
      _front = front;
      return;
    }
    // A private chat locks when the app is no longer shown, and forgets
    // the messages it had on the screen.
    if (_private &&
        !_locked &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden)) {
      setState(() {
        _locked = true;
        _messages = null;
        _typing = const [];
        // The chat was open and the person left: the next return is a new
        // visit, however soon it comes.
        _answered = null;
      });
      // A question that was open above the chat ("Send as a plain text?")
      // goes away with it.
      final route = ModalRoute.of(context);
      if (route != null) Navigator.of(context).popUntil((r) => r == route);
    }
    if (front == _front) return;
    _front = front;
    widget.api.setFront(front && !_locked ? chat.id : null).catchError((_) {});
    if (!front) return;
    if (_locked) {
      // Not when this return IS the end of the phone's question.
      final last = _answered;
      if (last != null && _now().difference(last) < _sameReturn) return;
      _unlock();
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    // A newer screen of the same chat (a share into this one) may have
    // taken the key already. Then the chat stays open for that screen.
    final mine = openDrafts[_draftKey] == _takeUnsent;
    final newer = openDrafts.containsKey(_draftKey) && !mine;
    if (mine) openDrafts.remove(_draftKey);
    WidgetsBinding.instance.removeObserver(this);
    _changes?.cancel();
    _typingSub?.cancel();
    if (_iType) widget.api.setTyping(chat.id, false).catchError((_) {});
    if (!newer) widget.api.close(chat.id).catchError((_) {});
    if (_private) ScreenHide.release(widget.texts.setSecure);
    chatColors.removeListener(_colorChanged);
    _draft.close();
    _forgetPicked(_picked);
    _box.dispose();
    super.dispose();
  }

  void _typed() {
    final on = _box.text.trim().isNotEmpty;
    if (on != _iType) {
      _iType = on;
      widget.api.setTyping(chat.id, on).catchError((_) {});
    }
    setState(() {});
  }

  Future<void> _look() async {
    try {
      final s = await widget.api.state();
      if (mounted) setState(() => _state = s);
    } catch (_) {}
  }

  /// Read the chat's name, Kevin setting and changed keys again: someone
  /// else may have changed the chat.
  Future<void> _lookKevin() async {
    try {
      final chats = await widget.api.chats();
      for (final c in chats) {
        if (c.id != chat.id || !mounted) continue;
        setState(() {
          _name = c.name;
          _kevinOn = c.kevinOn;
          _changedKeys = c.changedKeys;
        });
      }
    } catch (_) {}
  }

  /// Show the safety number with one person of this chat. In a group the
  /// person picks who first.
  Future<void> _openSafetyNumber([String? account]) async {
    final who = account ?? await _pickPerson();
    if (who == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SafetyNumberScreen(
          api: widget.api,
          chat: chat,
          account: who,
          changed: _changedKeys.contains(who),
        ),
      ),
    );
    await _lookKevin();
  }

  /// The one other person here, or the one the person picks from the group.
  Future<String?> _pickPerson() async {
    if (chat.members.isEmpty) return null;
    if (chat.members.length == 1) return chat.members.first;
    return showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Safety number with'),
        children: [
          for (final account in chat.members)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(account),
              child: Text(chat.nameOf(account)),
            ),
        ],
      ),
    );
  }

  /// The chat's key in the archive and among the colors.
  String get _chatKey => 's:${chat.id}';

  /// The color the person picked for this chat. Null: the app's own. A
  /// private chat stays dark, so it never looks like another kind of chat.
  ChatColor? get _color => _private ? null : chatColors.value[_chatKey];

  void _colorChanged() {
    if (mounted) setState(() {});
  }

  void _onMenu(String choice) {
    if (choice == 'kevin') _setKevin(!_kevinOn);
    if (choice == 'safety') _openSafetyNumber();
    if (choice == 'rename') _rename();
    if (choice == 'color') askChatColor(context, widget.texts, _chatKey);
    if (choice == 'snooze') _changeSnooze();
  }

  /// When this chat's snooze ends (see TextsApi.snoozes). Null: it is not
  /// snoozed.
  int? _snoozedUntil;

  Future<void> _loadSnooze() async {
    try {
      final snoozes = await widget.texts.snoozes();
      if (!mounted) return;
      setState(() => _snoozedUntil = snoozes['s:${chat.id}']);
    } catch (_) {
      // The menu offers to snooze.
    }
  }

  Future<void> _changeSnooze() async {
    final until = await changeSnooze(
      context,
      widget.texts,
      key: 's:${chat.id}',
      until: _snoozedUntil,
      now: _now,
      say: _say,
    );
    if (mounted) setState(() => _snoozedUntil = until);
  }

  /// Rename this chat for everyone in it. An empty name shows the people.
  Future<void> _rename() async {
    final typed = await showDialog<String>(
      context: context,
      builder: (_) => ChatNameDialog(
        name: _name ?? '',
        label: 'Chat name',
        helper:
            'Everyone in this chat sees it. Leave it empty to show '
            'the people\'s names.',
      ),
    );
    if (typed == null || !mounted) return;
    final clean = typed.trim();
    try {
      final saved = await widget.api.setName(
        chat.id,
        clean.isEmpty ? null : clean,
      );
      if (mounted) setState(() => _name = saved);
    } on SecureProblem catch (e) {
      _say(e.words);
    } catch (_) {
      _say('The name was not saved. Try again.');
    }
  }

  /// Turn "Kevin can help" on or off for everyone in this chat.
  Future<void> _setKevin(bool on) async {
    try {
      await widget.api.setKevin(chat.id, on);
      if (mounted) setState(() => _kevinOn = on);
      _say(on ? 'Kevin can help in this chat.' : 'Kevin is off in this chat.');
    } on SecureProblem catch (e) {
      _say(e.words);
    } catch (_) {
      _say('That did not work. Try again.');
    }
  }

  /// The searched words in this chat, while the bar for them shows.
  FoundTexts? _found;

  /// Back to the newest messages.
  void _closeSearch() => setState(() => _found = null);

  FoundTexts? _findMessages(List<SecureMessage> messages) {
    final search = widget.search;
    if (search == null || _private) return null;
    final ids = [
      for (final message in messages.reversed)
        if (hasWords(message.body, search.words)) message.id,
    ];
    if (ids.isEmpty) return null;
    return FoundTexts(
      search.words,
      ids,
      position: search.startsAtMatch ? 0 : null,
    );
  }

  Future<void> _load() async {
    // A locked private chat gets no messages, also when a new one comes.
    if (_locked) return;
    try {
      final m = await widget.api.messages(chat.id);
      if (!mounted || _locked) return;
      setState(() {
        // Only the first time: after that the person moves through them.
        if (_messages == null) _found = _findMessages(m);
        _messages = m;
      });
      if (_front) await widget.api.markRead(chat.id);
    } catch (_) {
      if (mounted) setState(() => _messages ??= const []);
    }
  }

  /// A note above the text box, so the box and Send stay in reach.
  void _say(String words) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(words),
        behavior: SnackBarBehavior.floating,
        margin: chatNoteMargin,
      ),
    );
  }

  Future<void> _send() async {
    final body = _box.text.trim();
    if (!_hasUnsent) return;
    final pictures = List.of(_picked);
    _box.clear();
    setState(_picked.clear);
    try {
      await widget.api.send(
        chat.id,
        body,
        pictures: [for (final picture in pictures) picture.token],
      );
      _forgetPicked(pictures);
      // The new message is at the bottom, so show that end of the chat.
      if (mounted && _found != null) _closeSearch();
    } on SecureProblem catch (e) {
      _putBack(body, pictures);
      _say(e.words);
    } catch (_) {
      _putBack(body, pictures);
      _say('That did not work. Try again.');
    }
  }

  /// The message was not taken: the words and pictures go back in the box.
  void _putBack(String body, List<Picked> pictures) {
    if (!mounted) return _forgetPicked(pictures);
    if (_box.text.isEmpty) _box.text = body;
    setState(() => _picked.insertAll(0, pictures));
  }

  /// Take back a picture that did not go out.
  Future<void> _remove(SecureMessage message) async {
    try {
      await widget.api.cancel(chat.id, message.id);
    } on SecureProblem catch (e) {
      _say(e.words);
    } catch (_) {
      _say('That did not work. Try again.');
    }
  }

  /// A secure message that waits for home can go as a plain text, but only
  /// after a clear yes: a plain text is not secure. It never happens by itself.
  Future<void> _asPlainText(SecureMessage m) async {
    if (_locked) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Send as a plain text?'),
        content: const Text(
          'A plain text is not secure. The phone company can read it. '
          'The secure message will not be sent.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Wait for home'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Send as plain text'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted || _locked) return;
    // First the phone number. No number: the secure message stays as it is.
    final go = await widget.onPlainText?.call(m.body);
    if (go == null || !mounted || _locked) return;
    try {
      // Then take the secure one back, so it can't also go out later.
      await widget.api.cancel(chat.id, m.id);
    } on SecureProblem catch (e) {
      return _say(e.words);
    } catch (_) {
      return _say('That did not work. Try again.');
    }
    go();
  }

  /// Home is not in reach and [message] has not left the phone.
  bool _waitsForHome(SecureMessage message) =>
      _state == SecureState.away &&
      message.mine &&
      message.local &&
      message.state != SecureSend.done;

  Future<void> _showDetails(SecureMessage message) => showMessageDetails(
    context,
    secureDetails(
      message,
      chat: chat,
      waiting: _waitsForHome(message),
      now: _now(),
    ),
  );

  /// The line under the title: secure or private.
  Widget _kindLine(KevinColors k) => Row(
    children: [
      Icon(Icons.lock, size: 13, color: _private ? k.peach : k.coralText),
      const SizedBox(width: 4),
      Expanded(
        child: Text(
          _private ? 'Private chat. Kevin is off.' : 'Secure chat',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: _private ? k.peach : k.coralText,
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final messages = _messages;
    final now = (widget.now ?? DateTime.now)();
    final away = _state == SecureState.away;
    final mineColor = _private ? k.ink : _color?.deep ?? k.coralDeep;
    final onMine = _private ? k.bg : Colors.white;
    final group = chat.members.length > 1;
    final found = _found;
    final foundAt = messages == null
        ? -1
        : messages.indexWhere((m) => m.id == found?.currentKey);
    final showsTyping = _typing.isNotEmpty && !_agentIsOff;
    final rowsUnderMessages = showsTyping ? 1 : 0;
    if (_locked) {
      return Scaffold(
        backgroundColor: k.ink,
        appBar: AppBar(
          backgroundColor: k.ink,
          foregroundColor: k.bg,
          elevation: 0,
          scrolledUnderElevation: 0,
          title: const Text('Private chat'),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.lock, size: 56, color: k.peach),
                const SizedBox(height: 16),
                Text(
                  'This private chat is locked.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: k.bg,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _lockNote ??
                      'Use your fingerprint or the phone\'s PIN to open it.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, color: k.peach),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _asking ? null : _unlock,
                  style: FilledButton.styleFrom(
                    backgroundColor: k.bg,
                    foregroundColor: k.ink,
                    minimumSize: const Size(160, 52),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text('Unlock'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        backgroundColor: _private ? k.ink : k.bg,
        foregroundColor: _private ? k.bg : k.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        toolbarHeight: MediaQuery.textScalerOf(context).scale(40) + 16,
        shape: Border(bottom: BorderSide(color: k.edge)),
        actions: [
          // Kevin's mark: "Ask Kevin" about this chat. Only when the chat's
          // settings allow it. Nothing goes to Kevin until a question is sent.
          if (_kevinMayHelp)
            IconButton(
              tooltip: 'Ask Kevin about this chat',
              onPressed: () => showKevinAsk(
                context,
                kevin: widget.kevin!,
                about: _title,
                lines: (count) => secureLinesForKevin(
                  chat.kind,
                  _messages ?? const [],
                  count,
                ),
                onUse: (words) => setState(() {
                  final before = _box.text.trim();
                  final all = before.isEmpty ? words : '$before $words';
                  _box.text = all;
                  _box.selection = TextSelection.collapsed(offset: all.length);
                }),
              ),
              icon: const KevinMark(size: 32),
            ),
          PopupMenuButton<String>(
            tooltip: 'Chat settings',
            onSelected: _onMenu,
            itemBuilder: (_) => [
              if (!_private && chat.agent == null)
                CheckedPopupMenuItem(
                  value: 'kevin',
                  checked: _kevinOn,
                  child: const Text('Kevin can help'),
                ),
              const PopupMenuItem(value: 'rename', child: Text('Rename chat')),
              if (!_private)
                const PopupMenuItem(
                  value: 'color',
                  child: Text('Change color'),
                ),
              PopupMenuItem(
                value: 'snooze',
                child: Text(
                  isSnoozed(_snoozedUntil, _now())
                      ? 'Unsnooze chat'
                      : 'Snooze chat',
                ),
              ),
              const PopupMenuItem(
                value: 'safety',
                child: Text('Safety number'),
              ),
            ],
          ),
        ],
        title: InkWell(
          onTap: _rename,
          child: Row(
            children: [
              Avatar(
                name: chat.people,
                seed: chat.members.isEmpty ? chat.id : chat.members.first,
                size: 40,
                chatKey: _private ? null : _chatKey,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (chat.agent case final agent?)
                      AgentLight(
                        agent: agent,
                        api: widget.api,
                        onStatus: (status) => setState(
                          () => _agentIsOff = status == AgentStatus.off,
                        ),
                      )
                    else
                      _kindLine(k),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            for (final account in _changedKeys)
              _KeyChangedNote(
                name: chat.nameOf(account),
                onTap: () => _openSafetyNumber(account),
              ),
            if (found != null)
              FoundTextsBar(
                found: found,
                onMove: (next) => setState(() => _found = next),
                onClose: _closeSearch,
              ),
            if (away)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFE7A8),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: const Text(
                  secureAwayWords,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    height: 1.35,
                    color: Color(0xFF4A3300),
                  ),
                ),
              ),
            Expanded(
              child: messages == null
                  ? const Center(child: CircularProgressIndicator())
                  : ChatRows.children(
                      targetKey: found?.currentKey,
                      targetIndex: foundAt < 0
                          ? null
                          : rowsUnderMessages + messages.length - 1 - foundAt,
                      children: [
                        if (showsTyping)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              group
                                  ? 'Someone is typing'
                                  : '${chat.people} is typing',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: k.soft,
                              ),
                            ),
                          ),
                        for (var i = messages.length - 1; i >= 0; i--)
                          _SecureBubble(
                            key: ValueKey(messages[i].id),
                            message: messages[i],
                            header:
                                i == 0 ||
                                    messages[i].date
                                            .difference(messages[i - 1].date)
                                            .inMinutes >=
                                        60
                                ? chatWhen(messages[i].date, now)
                                : null,
                            writer: group && !messages[i].mine
                                ? messages[i].senderName
                                : null,
                            mineColor: mineColor,
                            onMine: onMine,
                            waiting: _waitsForHome(messages[i]),
                            onDetails: () => _showDetails(messages[i]),
                            onPlainText: widget.onPlainText == null
                                ? null
                                : () => _asPlainText(messages[i]),
                            onRemove: () => _remove(messages[i]),
                            picture: messages[i].picture == null
                                ? null
                                : (width) => SecurePictureView(
                                    api: widget.api,
                                    chatId: chat.id,
                                    message: messages[i],
                                    width: width,
                                    away: away,
                                    onDetails: () => _showDetails(messages[i]),
                                  ),
                            texts: widget.texts,
                            // Every member counts as a known person: the
                            // relay has no federation, and each account is
                            // a Kevin login on your server. Never a private
                            // chat. With Kevin off, kevin is null.
                            kevin: _kevinMayHelp ? widget.kevin : null,
                            markedWords: found?.words,
                            isCurrentMatch: i == foundAt,
                          ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Center(
                            child: Container(
                              constraints: const BoxConstraints(maxWidth: 310),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: k.chip,
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Text(
                                _private
                                    ? 'Only the phones in this chat can read it. Kevin can\'t read it, sum it up, or search it. This can\'t be changed later.'
                                    : 'Only the phones in this chat can read it. It goes through your home server, not as a text message.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  height: 1.35,
                                  color: k.chipInk,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
            if (_kevinMayHelp && widget.kevinButtons.isNotEmpty)
              KevinBar(
                kevin: widget.kevin!,
                show: widget.kevinButtons,
                lines: (count) => secureLinesForKevin(
                  chat.kind,
                  _messages ?? const [],
                  count,
                ),
                draft: () => _box.text,
                onUse: (words, {required replace}) => setState(() {
                  final before = _box.text.trim();
                  final all = replace || before.isEmpty
                      ? words
                      : '$before $words';
                  _box.text = all;
                  _box.selection = TextSelection.collapsed(offset: all.length);
                }),
              ),
            if (_private)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: k.card,
                  border: Border.all(color: k.edge),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    const KevinFace(size: 22, asleep: true),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Kevin is asleep in this chat. No Kevin buttons here.',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: k.soft,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (_picked.isNotEmpty) PickedRow(picked: _picked, onDrop: _drop),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (_takesPictures) ...[
                    _PictureButton(
                      busy: _picking,
                      onTap: _picked.length < 5 ? _pick : null,
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: TextField(
                      controller: _box,
                      minLines: 1,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      style: TextStyle(fontSize: 16, color: k.ink),
                      decoration: InputDecoration(
                        hintText: _private
                            ? 'Private message'
                            : 'Secure message',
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
                            color: _color?.line(context) ?? mineColor,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  RoundButton(
                    icon: Icons.arrow_upward,
                    label: _private
                        ? 'Send private message'
                        : 'Send secure message',
                    filled: true,
                    fill: _color?.deep,
                    onTap: _hasUnsent ? _send : null,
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

/// "Add a picture", or a ring while the phone gets the picked one ready.
class _PictureButton extends StatelessWidget {
  const _PictureButton({required this.busy, required this.onTap});
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    if (!busy) {
      return RoundButton(
        icon: Icons.image_outlined,
        label: 'Add a picture',
        onTap: onTap,
      );
    }
    return const SizedBox(
      width: 48,
      height: 48,
      child: Padding(
        padding: EdgeInsets.all(12),
        child: CircularProgressIndicator(
          strokeWidth: 3,
          semanticsLabel: 'Getting it ready',
        ),
      ),
    );
  }
}

/// Says that someone's security key changed. A tap opens the safety number.
class _KeyChangedNote extends StatelessWidget {
  const _KeyChangedNote({required this.name, required this.onTap});
  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Material(
        color: const Color(0xFFFFE7A8),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Text(
              '$name has a new security key. Tap to check the safety number '
              'before you trust this chat.',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                height: 1.35,
                color: Color(0xFF4A3300),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SecureBubble extends StatelessWidget {
  const _SecureBubble({
    super.key,
    required this.message,
    required this.header,
    required this.writer,
    required this.mineColor,
    required this.onMine,
    required this.waiting,
    required this.onDetails,
    required this.onPlainText,
    required this.onRemove,
    required this.picture,
    required this.texts,
    required this.kevin,
    this.markedWords,
    this.isCurrentMatch = false,
  });
  final SecureMessage message;

  /// The words the person searched for, to mark them.
  final String? markedWords;

  /// The search is at this text: it gets a thick line around it.
  final bool isCurrentMatch;

  /// For opening links and the place card.
  final TextsApi texts;

  /// Null in a private chat: a link there is never looked up.
  final Kevin? kevin;
  final String? header, writer;
  final Color mineColor, onMine;

  /// Home is not in reach and this message has not left the phone.
  final bool waiting;

  /// Press and hold: on the words from the bar with Copy, on the rest of the
  /// bubble at once.
  final VoidCallback onDetails;
  final VoidCallback? onPlainText;

  /// Take back a picture that did not go out. A plain text can't carry it.
  final VoidCallback onRemove;

  /// The message's picture, at most this wide. Null: it has none.
  final Widget Function(double width)? picture;

  /// The button under a message that did not go out. Null: there is none.
  Widget? _unsentButton(KevinColors k) {
    final onPressed = picture == null ? onPlainText : onRemove;
    if (onPressed == null) return null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: k.chipInk,
          side: BorderSide(color: k.peachEdge),
          minimumSize: const Size(48, 44),
        ),
        child: Text(picture == null ? 'Send as plain text' : 'Remove'),
      ),
    );
  }

  /// The words, with links to tap (the words can still be selected).
  Widget _words(BuildContext context, KevinColors k, Color ink) {
    final style = TextStyle(
      fontSize: 16,
      height: 1.35,
      fontStyle: message.unreadable ? FontStyle.italic : null,
      color: ink,
    );
    if (message.unreadable) return SelectableText(message.body, style: style);
    return LinkText(
      text: message.body,
      style: style,
      linkColor: message.mine ? ink : k.chipInk,
      selectable: true,
      onDetails: onDetails,
      onLink: (url) => askToOpenLink(context, texts, url),
      onPhoneNumber: (number) => callPhoneNumber(context, texts, number),
      markedWords: markedWords,
    );
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final mine = message.mine;
    final failed = message.state == SecureSend.failed;
    var line = Border.all(
      color: mine ? mineColor : k.edge,
      width: waiting || failed ? 2 : 1,
    );
    if (isCurrentMatch) line = Border.all(color: k.ink, width: 3);
    final ink = mine && !(waiting || failed) ? onMine : k.ink;
    final width = MediaQuery.sizeOf(context).width * 0.72;
    final mapLink = message.unreadable ? null : firstMapLink(message.body);
    final webLink = mapLink == null && !message.unreadable
        ? firstWebLink(message.body)
        : null;
    const round = Radius.circular(20), tight = Radius.circular(6);
    Widget note(String words) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        words,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: k.soft,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: mine
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        if (header != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Center(
              child: Text(
                header!,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: k.soft,
                ),
              ),
            ),
          ),
        if (writer != null)
          Padding(
            padding: const EdgeInsets.only(left: 14, bottom: 2, top: 4),
            child: Text(
              writer!,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: k.chipInk,
              ),
            ),
          ),
        ?picture?.call(width),
        if (picture == null || message.body.isNotEmpty)
          GestureDetector(
            onLongPress: onDetails,
            child: Container(
              margin: const EdgeInsets.only(bottom: 4),
              constraints: BoxConstraints(maxWidth: width),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: mine ? (waiting || failed ? k.card : mineColor) : k.card,
                border: line,
                borderRadius: BorderRadius.only(
                  topLeft: round,
                  topRight: round,
                  bottomLeft: mine ? round : tight,
                  bottomRight: mine ? tight : round,
                ),
              ),
              child: _words(context, k, ink),
            ),
          ),
        if (mapLink != null)
          MapCard(
            key: ValueKey(mapLink),
            api: texts,
            url: mapLink,
            kevin: kevin,
            mayLookUp: kevin != null,
            width: width,
          ),
        if (webLink != null && kevin != null)
          WebCard(
            key: ValueKey(webLink),
            api: texts,
            url: webLink,
            kevin: kevin!,
            width: width,
          ),
        if (waiting || failed) ...[
          note(failed ? 'Not sent' : 'Not sent yet. It waits for home.'),
          ?_unsentButton(k),
        ] else if (mine && message.state == SecureSend.sending)
          note('Sending'),
      ],
    );
  }
}

/// Screen 9: a new secure or private chat. Pops with the new [SecureChat].
class SecureNewChat extends StatefulWidget {
  const SecureNewChat({super.key, required this.api, this.private = false});
  final SecureApi api;

  /// Start with "private" chosen.
  final bool private;

  @override
  State<SecureNewChat> createState() => _SecureNewChatState();
}

class _SecureNewChatState extends State<SecureNewChat> {
  final _search = TextEditingController();
  final _name = TextEditingController();
  final _to = <Person>[];
  List<Person> _found = const [];
  late bool _private = widget.private;
  bool _busy = false;
  String? _note;
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _find('');
  }

  @override
  void dispose() {
    _search.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _find(String term) async {
    final mine = ++_asked;
    try {
      final found = await widget.api.people(term.trim());
      if (mounted && mine == _asked) setState(() => _found = found);
    } on SecureProblem catch (e) {
      if (mounted && mine == _asked) setState(() => _note = e.words);
    } catch (_) {}
  }

  Future<void> _start() async {
    if (_to.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _note = null;
    });
    final name = _name.text.trim();
    try {
      final id = await widget.api.create(
        [for (final p in _to) p.id],
        name: name.isEmpty ? null : name,
        private: _private,
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        SecureChat(
          id: id,
          members: [for (final p in _to) p.id],
          names: [for (final p in _to) p.name],
          name: name.isEmpty ? null : name,
          date: DateTime.now(),
          snippet: '',
          unread: 0,
          private: _private,
        ),
      );
      return;
    } on SecureProblem catch (e) {
      _note = e.words;
    } catch (_) {
      _note = 'That did not work. Try again.';
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final shown = [
      for (final p in _found)
        if (!_to.any((t) => t.id == p.id)) p,
    ];
    Widget kind(bool private, String title, String words) {
      final on = _private == private;
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: k.card,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
              color: on ? (private ? k.ink : k.coralText) : k.edge,
              width: on ? 2 : 1,
            ),
          ),
          child: Semantics(
            inMutuallyExclusiveGroup: true,
            checked: on,
            child: ListTile(
              onTap: () => setState(() => _private = private),
              leading: Icon(
                on ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                color: on ? (private ? k.ink : k.coralText) : k.soft,
              ),
              title: Text(
                title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: k.ink,
                ),
              ),
              subtitle: Text(
                words,
                style: TextStyle(fontSize: 14, height: 1.35, color: k.soft),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        backgroundColor: k.bg,
        foregroundColor: k.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: const Text(
          'New secure chat',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                children: [
                  if (_to.isNotEmpty)
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final p in _to)
                          InputChip(
                            label: Text(p.name),
                            labelStyle: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: k.chipInk,
                            ),
                            backgroundColor: k.chip,
                            side: BorderSide(color: k.peachEdge),
                            deleteButtonTooltipMessage: 'Take ${p.name} out',
                            onDeleted: () => setState(() => _to.remove(p)),
                          ),
                      ],
                    ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _search,
                    onChanged: _find,
                    style: TextStyle(fontSize: 16, color: k.ink),
                    decoration: _box(
                      k,
                      _to.isEmpty ? 'To' : 'Add one more person',
                      hint: 'A name on your Kevin server',
                    ),
                  ),
                  for (final p in shown.take(50))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Avatar(name: p.name, seed: p.id, size: 40),
                      title: Text(
                        p.name,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: k.ink,
                        ),
                      ),
                      subtitle: Text(
                        'has Kevin Texts',
                        style: TextStyle(color: k.soft),
                      ),
                      onTap: () => setState(() {
                        _to.add(p);
                        _search.clear();
                      }),
                    ),
                  if (shown.isEmpty && _to.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        _search.text.trim().isEmpty
                            ? 'Type a name to find a person on your Kevin server.'
                            : 'No one found. A person shows here after they '
                                  'turn on secure chat on their phone.',
                        style: TextStyle(fontSize: 15, color: k.soft),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Text(
                    'Kind of chat',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: k.soft,
                    ),
                  ),
                  const SizedBox(height: 6),
                  kind(
                    false,
                    'Secure chat',
                    'Only your phones can read it. Kevin helps when you tap him.',
                  ),
                  kind(
                    true,
                    'Private chat',
                    'Only your phones can read it. Kevin is off in this chat, for good.',
                  ),
                  TextField(
                    controller: _name,
                    maxLength: 60,
                    style: TextStyle(fontSize: 16, color: k.ink),
                    decoration: _box(k, 'Chat name (you can skip this)'),
                  ),
                  if (_note != null)
                    Text(
                      _note!,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: k.chipInk,
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton(
                  onPressed: _to.isEmpty || _busy ? null : _start,
                  style: FilledButton.styleFrom(
                    backgroundColor: _private ? k.ink : k.coralDeep,
                    foregroundColor: Colors.white,
                    textStyle: const TextStyle(
                      fontFamily: 'Nunito',
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  child: Text(
                    _busy
                        ? 'Starting'
                        : _private
                        ? 'Start private chat'
                        : 'Start secure chat',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
