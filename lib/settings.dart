// One place for the app's settings.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'agents.dart';
import 'debug_log.dart';
import 'kevin.dart';
import 'kevin_api.dart' show KevinError;
import 'kevin_demo.dart';
import 'kevin_screens.dart';
import 'look.dart';
import 'memory_choice.dart';
import 'parts.dart' show quietCountColor;
import 'remember.dart';
import 'scheduled.dart';
import 'secure.dart';
import 'secure_screens.dart';
import 'spam.dart';
import 'texts.dart';
import 'trash.dart';
import 'web_card.dart';

/// Setting keys that the phone side (Kotlin, AppSettings) reads.
const lockWordsSetting = 'lock_words'; // "hide"
const deliverySetting = 'delivery'; // "on"
const secureReceiptsSetting = 'secure_receipts'; // "off"

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.api,
    this.kevin,
    this.secure,
    required this.onOwnNumber,
    required this.onArchived,
    required this.onSpam,
    required this.onStarred,
    this.newSpam = 0,
  });
  final TextsApi api;
  final Kevin? kevin;
  final SecureApi? secure;

  /// Ask for this phone's own number (the chat list has the question).
  final Future<void> Function() onOwnNumber;

  /// Show the archived chats.
  final VoidCallback onArchived;

  /// Show "Spam & blocked", and how many chats in it are new.
  final VoidCallback onSpam;

  /// Show the texts with a star.
  final VoidCallback onStarred;
  final int newSpam;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  KevinState? _kevin;
  String? _kevinServer;
  SecureState? _secure;
  String? _secureServer;

  /// Secure chat is being turned on now: the switch waits.
  bool _secureTurningOn = false;

  /// Signing out waits for the other Kevin apps: the button waits.
  bool _isSigningOut = false;
  late final AppLifecycleListener _lifecycle;
  TextsStatus? _status;
  List<String>? _blocked;
  bool _looked = false;

  /// The app's own settings, as read. A key that could not be read is
  /// missing from [_read], and its switch can't be used (no wrong state).
  final Map<String, String?> _set = {};
  final Set<String> _read = {};

  static const _keys = [
    kevinOffSetting,
    kevinButtonsSetting,
    spamSetting,
    spamAutoSetting,
    lockWordsSetting,
    deliverySetting,
    secureReceiptsSetting,
    memoryRuleSetting,
    websitePreviewsSetting,
  ];

  @override
  void initState() {
    super.initState();
    // Another Kevin app can sign this one out while it is away.
    _lifecycle = AppLifecycleListener(onResume: _look);
    _look();
    _readRescan(first: true);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _rescanWatch?.cancel();
    super.dispose();
  }

  Future<void> _look() async {
    KevinState? kevin;
    String? kevinServer;
    SecureState? secure;
    String? secureServer;
    TextsStatus? status;
    List<String>? blocked;
    final got = <String, String?>{};
    try {
      kevin = await widget.kevin?.state();
      kevinServer = await widget.kevin?.server();
    } catch (_) {
      kevin ??= KevinState.away;
    }
    try {
      secure = await widget.secure?.state();
      secureServer = await widget.secure?.server();
    } catch (_) {}
    for (final k in _keys) {
      try {
        got[k] = await widget.api.setting(k);
      } catch (_) {}
    }
    try {
      status = await widget.api.status();
    } catch (_) {}
    try {
      blocked = await widget.api.blocked();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _kevin = kevin;
      _kevinServer = kevinServer;
      _secure = secure;
      _secureServer = secureServer;
      _status = status;
      _blocked = blocked;
      _looked = true;
      _set
        ..clear()
        ..addAll(got);
      _read
        ..clear()
        ..addAll(got.keys);
    });
    _lookAtMemory();
  }

  /// Whether Kevin remembers things from texts. Null: there is no switch,
  /// because the server can't do it or Kevin was not asked yet.
  bool? _remembers;

  /// The switch waits for Kevin's server.
  bool _isChangingMemory = false;

  /// Ask on its own, so that the other settings do not wait for the server.
  Future<void> _lookAtMemory() async {
    final kevin = widget.kevin;
    if (kevin == null) return;
    var isOnHere = false;
    bool? remembers;
    try {
      isOnHere = await widget.api.setting(memorySinceSetting) != null;
      final isOnAtHome = await kevin.memorySwitch();
      if (isOnAtHome != null) remembers = isOnAtHome && isOnHere;
    } catch (_) {
      // Kevin is away: show what this phone does.
      remembers = isOnHere ? true : null;
    }
    if (mounted) setState(() => _remembers = remembers);
  }

  Future<void> _changeMemory(bool on) async {
    if (on && !await _agreesToMemory()) return;
    if (!mounted) return;
    setState(() => _isChangingMemory = true);
    try {
      final remembers = await changeMemory(widget.api, widget.kevin!, on);
      if (mounted) setState(() => _remembers = remembers);
    } on KevinError catch (e) {
      _memoryNotChanged(on, e.message);
    } catch (_) {
      _memoryNotChanged(on, 'Kevin is out of reach. Try again at home.');
    } finally {
      if (mounted) setState(() => _isChangingMemory = false);
    }
  }

  /// Kevin's server did not take the change. Off still holds on this phone.
  void _memoryNotChanged(bool on, String why) {
    if (on) return _say(why);
    if (mounted) setState(() => _remembers = false);
    _say(
      'Off on this phone. Kevin\'s server was not told, so another phone with '
      'your login may still send him texts.',
    );
  }

  Future<bool> _agreesToMemory() => _sure(
    'Turn on Kevin\'s memory?',
    'Kevin then remembers things from your chats, and reminds you in time. '
        'You choose which chats under the switch. He reads only new texts, '
        'also when the app is closed. Secure and private chats never go to '
        'him.',
    'Turn on',
  );

  MemoryChoice get _memoryChoice =>
      MemoryRule.parse(_set[memoryRuleSetting]).choice;

  /// Asks for which chats the memory counts.
  Future<void> _chooseMemoryChats() async {
    final choice = await showDialog<MemoryChoice>(
      context: context,
      builder: (_) => _MemoryChoiceDialog(now: _memoryChoice),
    );
    if (!mounted || choice == null || choice == _memoryChoice) return;
    try {
      await changeMemoryChoice(widget.api, choice);
      final saved = await widget.api.setting(memoryRuleSetting);
      if (mounted) setState(() => _set[memoryRuleSetting] = saved);
    } catch (_) {
      _say('That did not work. Try again.');
    }
  }

  /// Kevin gets no texts that came while he was off.
  Future<bool> _startMemoryAgain(bool on) async {
    if (!on) return true;
    try {
      await skipTextsUntilNow(widget.api);
      return true;
    } catch (_) {
      _say('That did not work. Try again.');
      return false;
    }
  }

  /// Previews made before the switch moved must not stay.
  Future<bool> _startPreviewsAgain(bool on) async {
    forgetWebsitePreviews();
    return true;
  }

  /// The background rescan as last read. Null: not read yet.
  RescanStatus? _rescan;

  /// The chats are being read, before the background rescan starts.
  bool _preparing = false;

  /// The end of the last rescan this screen already said (its time).
  int _saidFinish = 0;
  Timer? _rescanWatch;

  /// Read where the background rescan stands; while it runs, again each
  /// second. When one ends while this screen is open, say its end words.
  Future<void> _readRescan({bool first = false}) async {
    RescanStatus status;
    try {
      status = await widget.api.rescanStatus();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    if (first) _saidFinish = status.finished;
    final words = status.words;
    if (!status.running && status.finished > _saidFinish && words != null) {
      _saidFinish = status.finished;
      _say(words);
    }
    setState(() => _rescan = status);
    _rescanWatch?.cancel();
    if (status.running) {
      _rescanWatch = Timer(const Duration(seconds: 1), _readRescan);
    }
  }

  /// "Check all chats again": Kevin checks every chat from an unknown
  /// number again, also ones he or the person judged. Chats in "Spam &
  /// blocked" stay there. It runs in the background (RescanService.kt).
  Future<void> _rescanAll() async {
    final kevin = widget.kevin;
    if (kevin == null || _preparing || _rescan?.running == true) return;
    // The demo's made-up answers never judge real texts (kevinForSpam).
    if (kevin is KevinWithDemo && kevin.inDemo) {
      _say('The demo does not check your texts. Sign in to your own Kevin.');
      return;
    }
    // Say it before the question: nothing can run without Kevin. The
    // check can take a while (Kevin away): a second tap does nothing then.
    setState(() => _preparing = true);
    final bool ready;
    try {
      ready = await _kevinReady(kevin);
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
    if (!ready || !mounted) return;
    if (!await _sure(
      'Check all chats again?',
      'Kevin reads the first texts of each chat from a number that is NOT '
          'in your contacts again, a few chats at a time and each on its own, '
          'and forgets his old '
          'answers and yours. Chats in Spam & blocked stay there. '
          'Chats you started or replied in never go to Kevin. It runs in '
          'the background: a notification shows how far it is.',
      'Check again',
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _preparing = true);
    try {
      await _startRescan(kevin);
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
    _readRescan();
  }

  /// Kevin is signed in and at home; else it says why not.
  Future<bool> _kevinReady(Kevin kevin) async {
    final state = await kevin.state();
    if (state == KevinState.signedOut) {
      _say('Sign in to Kevin first.');
      return false;
    }
    if (state != KevinState.home) {
      _say('Kevin is out of reach. Try again at home.');
      return false;
    }
    return true;
  }

  Future<void> _startRescan(Kevin kevin) async {
    if (!await _kevinReady(kevin)) return;
    final List<RescanChat> chats;
    try {
      chats = SpamScan.rescanChats(
        await widget.api.threads(),
        await widget.api.archived(),
        await widget.api.spamMarks(),
      );
    } catch (_) {
      return _say('The app could not read the chats. Try again.');
    }
    if (await widget.api.startRescan(chats)) return;
    // A start that failed on the phone has its own end words: _readRescan
    // says them. Say something only if there are none.
    final status = await widget.api.rescanStatus();
    if (status.finished <= _saidFinish) {
      _say('The check did not start. Try again.');
    }
  }

  /// The words under "Check all chats again".
  String _rescanLine() {
    final status = _rescan;
    if (_preparing) return 'Getting your chats ready…';
    if (status != null && status.running) {
      if (status.stopping) return 'Stopping after the chats Kevin checks now…';
      if (status.all == 0) return 'Getting your chats ready…';
      return 'Looked at ${status.done} of ${status.all} chats. You can '
          'leave this screen.';
    }
    return 'Kevin checks every chat from an unknown number again. Chats '
        'in Spam & blocked stay there.';
  }

  /// The words under the secure chat switch.
  String _secureLine(bool secureIn) {
    if (_secureTurningOn) return 'Turning on…';
    if (_secure == null) return 'Looking';
    if (secureIn) return 'On. Secure chats go through your home server.';
    return 'Off. Turning it on uses your Kevin login.';
  }

  void _say(String words) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(words)));
  }

  Future<bool> _sure(String title, String words, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(words),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(yes),
            ),
          ],
        ),
      ) ==
      true;

  /// Save one setting, and show it at once. On an error it goes back.
  Future<void> _put(String key, String? value) async {
    final before = _set[key];
    setState(() => _set[key] = value);
    try {
      await widget.api.setSetting(key, value);
    } catch (_) {
      if (mounted) setState(() => _set[key] = before);
      _say('That did not work. Try again.');
    }
  }

  /// A switch for a setting. [onValue]: the stored value that means "on"
  /// for this switch; off stores [offValue].
  Widget _switch(
    String key,
    String title,
    String words, {
    required bool Function(String? v) isOn,
    required String? Function(bool on) store,
    Future<bool> Function(bool on)? ask,
  }) {
    final known = _read.contains(key);
    return SwitchListTile(
      title: Text(title),
      subtitle: Text(known ? words : '$words (could not be read)'),
      value: known && isOn(_set[key]),
      onChanged: !known
          ? null
          : (on) async {
              if (ask != null && !await ask(on)) return;
              _put(key, store(on));
            },
    );
  }

  Future<void> _kevinSignIn({String? server}) async {
    if (!await signInToKevin(context, widget.kevin!, server: server)) return;
    await _forgetMemorySwitch();
    _look();
  }

  VoidCallback? _loginButtonAction(bool isSignedIn) {
    if (_isSigningOut) return null;
    return isSignedIn ? _kevinSignOut : _kevinSignIn;
  }

  /// The memory was turned on by one login: the next one turns it on anew.
  Future<void> _forgetMemorySwitch() async {
    try {
      await widget.api.setSetting(memorySinceSetting, null);
    } catch (_) {}
  }

  /// The Kevin server that can take a debug log: the person's own, while they
  /// are signed in and Kevin is on.
  Kevin? _kevinForLog() {
    final kevin = widget.kevin;
    final isSignedIn = _kevin != null && _kevin != KevinState.signedOut;
    final isDemo = kevin is KevinWithDemo && kevin.inDemo;
    final isOff = _set[kevinOffSetting] == 'on';
    if (!isSignedIn || isDemo || isOff) return null;
    return kevin;
  }

  Future<void> _kevinSignOut() async {
    setState(() => _isSigningOut = true);
    final isSignedOut = await signOutOfKevin(context, widget.kevin!);
    if (isSignedOut) await _forgetMemorySwitch();
    if (!mounted) return;
    setState(() => _isSigningOut = false);
    _look();
  }

  /// Turning on can sign in to Kevin too, so both are read again after it.
  Future<void> _secureOn() async {
    setState(() => _secureTurningOn = true);
    await turnOnSecureChat(context, widget.secure!, widget.kevin);
    if (!mounted) return;
    setState(() => _secureTurningOn = false);
    _look();
  }

  Future<void> _secureOff() async {
    if (!await _sure(
      'Turn off secure chat?',
      'Your secure chats leave this phone. If you turn it on again, this '
          'phone can\'t read the old messages.',
      'Turn off',
    )) {
      return;
    }
    try {
      await widget.secure!.signOut();
    } catch (_) {
      _say('That did not work. Try again.');
    }
    _look();
  }

  Future<void> _openBubbleSettings() async {
    var opened = false;
    try {
      opened = await widget.api.openBubbleSettings();
    } catch (_) {}
    if (!opened) _say('This phone has no chat bubbles. They need Android 11.');
  }

  Future<void> _makeDefault() async {
    try {
      await widget.api.requestDefault();
    } catch (_) {}
    _look();
  }

  /// The chats that are not on the main page, first, as in Google Messages.
  Widget _folders(KevinColors k) => Card(
    margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    elevation: 0,
    color: k.card,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: BorderSide(color: k.edge),
    ),
    child: Column(
      children: [
        ListTile(
          leading: const Icon(Icons.star_border),
          title: const Text('Starred'),
          trailing: const Icon(Icons.chevron_right),
          onTap: widget.onStarred,
        ),
        ListTile(
          leading: const Icon(Icons.archive_outlined),
          title: const Text('Archived'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _showFolder(widget.onArchived),
        ),
        ListTile(
          leading: const Icon(Icons.report_outlined),
          title: const Text('Spam & blocked'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.newSpam > 0) _newSpamCount(k),
              const Icon(Icons.chevron_right),
            ],
          ),
          onTap: () => _showFolder(widget.onSpam),
        ),
        ListTile(
          leading: const Icon(Icons.delete_outline),
          title: const Text('Trash'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => TrashScreen(api: widget.api),
            ),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.schedule),
          title: const Text('Scheduled texts'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ScheduledScreen(api: widget.api),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _newSpamCount(KevinColors k) => Container(
    margin: const EdgeInsets.only(right: 12),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: quietCountColor(context),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      '${widget.newSpam} new',
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w800,
        color: k.chipInk,
      ),
    ),
  );

  /// The chat list shows the folder, so Settings closes first.
  void _showFolder(VoidCallback show) {
    Navigator.of(context).pop();
    show();
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    Widget head(String words) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 4),
      child: Text(
        words,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          color: k.coralText,
        ),
      ),
    );
    final kevinIn = _kevin != null && _kevin != KevinState.signedOut;
    final secureIn = _secure != null && _secure != SecureState.signedOut;
    final kevinOn = _set[kevinOffSetting] != 'on';
    final buttons = parseKevinButtons(_set[kevinButtonsSetting]);
    final status = _status;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          _folders(k),
          if (widget.kevin != null) ...[
            head('Kevin'),
            _switch(
              kevinOffSetting,
              'Kevin',
              'Turn off to hide every Kevin button. Your login stays.',
              isOn: (v) => v != 'on',
              store: (on) => on ? null : 'on',
              ask: _startMemoryAgain,
            ),
            ListTile(
              title: const Text('Kevin\'s login'),
              subtitle: Text(switch (_kevin) {
                null => 'Looking for Kevin',
                KevinState.home => 'Signed in. Kevin is at home.',
                KevinState.away => 'Signed in. Kevin can\'t be reached now.',
                KevinState.signedOut => 'Not signed in.',
              }),
              trailing: _kevin == null
                  ? null
                  : TextButton(
                      onPressed: _loginButtonAction(kevinIn),
                      child: Text(kevinIn ? 'Sign out' : 'Sign in'),
                    ),
            ),
            ListTile(
              title: const Text('Kevin\'s address'),
              subtitle: Text(_kevinServer ?? 'Not set'),
              trailing: TextButton(
                onPressed: () => _kevinSignIn(server: _kevinServer),
                child: const Text('Change'),
              ),
            ),
            if (kevinOn && _read.contains(kevinButtonsSetting))
              for (final b in kevinButtonNames.entries)
                CheckboxListTile(
                  title: Text('Show "${b.value}"'),
                  value: buttons.contains(b.key),
                  onChanged: (on) {
                    final next = {...buttons};
                    on == true ? next.add(b.key) : next.remove(b.key);
                    _put(
                      kevinButtonsSetting,
                      [
                        for (final key in kevinButtonNames.keys)
                          if (next.contains(key)) key,
                      ].join(','),
                    );
                  },
                ),
            if (kevinOn && _remembers != null)
              SwitchListTile(
                key: const Key('memory-switch'),
                title: const Text('Kevin\'s memory'),
                subtitle: const Text(
                  'Kevin remembers things from your chats, and reminds you '
                  'in time.',
                ),
                value: _remembers!,
                onChanged: _isChangingMemory ? null : _changeMemory,
              ),
            if (kevinOn && _remembers == true)
              ListTile(
                key: const Key('memory-chats'),
                title: const Text('Chats Kevin remembers'),
                subtitle: Text(
                  '${_memoryChoice.title}. ${_memoryChoice.words}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _chooseMemoryChats,
              ),
            if (kevinOn)
              _switch(
                spamSetting,
                'Spam protection',
                _set[spamSetting] == spamOnOpen
                    ? 'Kevin makes a best guess about texts from numbers that '
                          'are not in your contacts, when you open the chat. '
                          'Turn this off and on again to let him check new '
                          'texts before you open the chat.'
                    : 'Kevin checks texts from numbers that are not in your '
                          'contacts as they come, and asks you when he thinks '
                          'a chat is spam.',
                isOn: spamOn,
                store: (on) => on ? spamAhead : null,
                ask: (on) async =>
                    !on ||
                    await _sure(
                      'Turn on spam protection?',
                      'Kevin checks your chats from numbers that are NOT in '
                          'your contacts now, old ones too. After that he '
                          'checks each new one when its first text comes, '
                          'also when the app is closed. The first texts of '
                          'each chat go to Kevin one time. Texts from your '
                          'contacts, group texts, and secure and private chats '
                          'never go to Kevin.',
                      'Turn on',
                    ),
              ),
            if (kevinOn && spamOn(_set[spamSetting]))
              _switch(
                spamAutoSetting,
                'Archive spam by itself',
                'When Kevin thinks a chat is spam, it goes to Spam & '
                    'blocked, and he does not ask you first. The number is '
                    'not blocked.',
                isOn: (v) => v == 'on',
                store: (on) => on ? 'on' : null,
              ),
            // Only with the newer yes: the older one lets Kevin read only
            // the chats the person opens.
            if (kevinOn && _set[spamSetting] == spamAhead)
              ListTile(
                key: const Key('spam-rescan'),
                leading: const Icon(Icons.refresh),
                title: const Text('Check all chats again'),
                subtitle: Text(_rescanLine()),
                trailing: _rescan?.running == true && _rescan?.stopping != true
                    ? TextButton(
                        onPressed: () => widget.api.stopRescan(),
                        child: const Text('Stop'),
                      )
                    : null,
                onTap: _preparing || _rescan?.running == true
                    ? null
                    : _rescanAll,
              ),
            if (kevinOn)
              _switch(
                websitePreviewsSetting,
                'Website previews',
                'Shows the title and picture of a website under a link from '
                    'you or a contact. Your Kevin server opens the website, '
                    'not this phone. Never in private chats.',
                isOn: (v) => v != 'off',
                store: (on) => on ? null : 'off',
                ask: _startPreviewsAgain,
              ),
          ],
          head('Texts'),
          ListTile(
            title: const Text('Default texting app'),
            subtitle: Text(
              status == null
                  ? 'Looking'
                  : status.isDefault
                  ? 'Kevin Texts is the phone\'s texting app.'
                  : 'Another app gets your texts now.',
            ),
            trailing: status == null || status.isDefault
                ? null
                : TextButton(
                    onPressed: _makeDefault,
                    child: const Text('Make it this app'),
                  ),
          ),
          _switch(
            lockWordsSetting,
            'Hide words in notifications',
            'A text notification says who wrote, not the words.',
            isOn: (v) => v == 'hide',
            store: (on) => on ? 'hide' : null,
          ),
          ListTile(
            leading: const Icon(Icons.bubble_chart_outlined),
            title: const Text('Chat bubbles'),
            subtitle: Text(
              _set[lockWordsSetting] == 'hide'
                  ? 'Off while words are hidden in notifications.'
                  : 'Chats that float over other apps. Choose which ones.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: _openBubbleSettings,
          ),
          _switch(
            deliverySetting,
            'Delivery reports',
            'Ask the phone company to say when a plain text arrived. '
                'Shows "Delivered" under it. Not for group or picture texts.',
            isOn: (v) => v == 'on',
            store: (on) => on ? 'on' : null,
          ),
          ListTile(
            leading: const Icon(Icons.phone_outlined),
            title: const Text('My phone number'),
            subtitle: Text(
              status == null || status.knowsOwnNumber
                  ? 'The app knows it. Group texts work.'
                  : 'Not known. Group texts need it.',
            ),
            onTap: () async {
              await widget.onOwnNumber();
              _look();
            },
          ),
          ListTile(
            key: const Key('blocked-numbers'),
            leading: const Icon(Icons.block),
            title: const Text('Blocked numbers'),
            subtitle: Text(switch (_blocked?.length) {
              null when !_looked => 'Looking',
              null => 'The block list could not be read.',
              0 => 'None',
              1 => '1 number',
              final n => '$n numbers',
            }),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => BlockedScreen(api: widget.api),
                ),
              );
              _look();
            },
          ),
          if (widget.secure != null) ...[
            head('Secure chat'),
            SwitchListTile(
              key: const Key('secure-switch'),
              title: const Text('Secure chat'),
              subtitle: Text(_secureLine(secureIn)),
              value: secureIn,
              onChanged: _secure == null || _secureTurningOn
                  ? null
                  : (on) => on ? _secureOn() : _secureOff(),
            ),
            ListTile(
              title: const Text('Secure chat address'),
              subtitle: Text(
                secureIn
                    ? '${_secureServer ?? 'Not known'}\nTo use another '
                          'address, turn secure chat off and on again.'
                    : 'Kevin\'s server gives it when you turn secure chat on.',
              ),
            ),
            for (final agent in ServerAgent.values)
              AgentSwitch(
                agent: agent,
                api: widget.secure!,
                secureOn: secureIn,
              ),
            _switch(
              secureReceiptsSetting,
              'Read marks and typing dots',
              'Turn off so others in a secure chat do not see when you '
                  'read their message or type.',
              isOn: (v) => v != 'off',
              store: (on) => on ? null : 'off',
            ),
          ],
          head('Look'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: ValueListenableBuilder<ThemeMode>(
              valueListenable: appTheme,
              builder: (_, mode, _) => SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(value: ThemeMode.light, label: Text('Light')),
                  ButtonSegment(value: ThemeMode.dark, label: Text('Dark')),
                  ButtonSegment(value: ThemeMode.system, label: Text('Phone')),
                ],
                selected: {mode},
                onSelectionChanged: (pick) {
                  appTheme.value = pick.first;
                  widget.api
                      .setSetting(themeSetting, themeValue(pick.first))
                      .catchError((_) {});
                },
              ),
            ),
          ),
          head('About'),
          ListTile(
            title: const Text('Kevin Texts'),
            subtitle: Text('Version ${status?.version ?? '(not known)'}.'),
          ),
          ListTile(
            key: const Key('debug-log'),
            leading: const Icon(Icons.bug_report_outlined),
            title: const Text('Send debug log'),
            subtitle: const Text('Recent errors, with none of your messages.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    DebugLogScreen(api: widget.api, kevin: _kevinForLog()),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The phone's block list, on its own page (it can be long).
class BlockedScreen extends StatefulWidget {
  const BlockedScreen({super.key, required this.api});
  final TextsApi api;

  @override
  State<BlockedScreen> createState() => _BlockedScreenState();
}

class _BlockedScreenState extends State<BlockedScreen> {
  List<String>? _blocked;
  bool _looked = false;

  @override
  void initState() {
    super.initState();
    _look();
  }

  Future<void> _look() async {
    List<String>? blocked;
    try {
      blocked = await widget.api.blocked();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _blocked = blocked;
      _looked = true;
    });
  }

  void _say(String words) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(words)));
  }

  Future<void> _unblock(String number) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Unblock $number?'),
        content: const Text('This number can text and call you again.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Unblock'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    try {
      await unblockNumber(widget.api, number);
    } catch (_) {
      _say('That did not work. Try again.');
    }
    _look();
  }

  @override
  Widget build(BuildContext context) {
    final blocked = _blocked;
    return Scaffold(
      appBar: AppBar(title: const Text('Blocked numbers')),
      body: !_looked
          ? const Center(child: CircularProgressIndicator())
          : blocked == null
          ? const Center(child: Text('The block list could not be read.'))
          : blocked.isEmpty
          ? const Center(child: Text('No blocked numbers.'))
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 32),
              itemCount: blocked.length,
              itemBuilder: (_, i) => ListTile(
                leading: const Icon(Icons.block),
                title: Text(blocked[i]),
                trailing: TextButton(
                  onPressed: () => _unblock(blocked[i]),
                  child: const Text('Unblock'),
                ),
              ),
            ),
    );
  }
}

/// The choice of chats for Kevin's memory. Gives the one the person taps.
class _MemoryChoiceDialog extends StatelessWidget {
  const _MemoryChoiceDialog({required this.now});

  final MemoryChoice now;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Chats Kevin remembers'),
    contentPadding: const EdgeInsets.symmetric(vertical: 16),
    scrollable: true,
    content: RadioGroup<MemoryChoice>(
      groupValue: now,
      onChanged: (choice) => Navigator.of(context).pop(choice),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final choice in MemoryChoice.values)
            RadioListTile<MemoryChoice>(
              value: choice,
              title: Text(choice.title),
              subtitle: Text(choice.words),
            ),
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 12, 24, 0),
            child: Text(
              'Only texts from now on count. You can take out one chat in its '
              'menu. Secure and private chats never go to Kevin.',
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
    ],
  );
}
