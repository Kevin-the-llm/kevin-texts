// Screen 1: the list of chats.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'chat_colors.dart';
import 'chat_screen.dart';
import 'chat_search.dart';
import 'chat_selection.dart';
import 'kevin.dart';
import 'kevin_screens.dart';
import 'look.dart';
import 'new_chat.dart';
import 'parts.dart';
import 'reactions.dart';
import 'secure.dart';
import 'secure_screens.dart';
import 'settings.dart';
import 'share.dart';
import 'snooze.dart';
import 'spam.dart';
import 'starred.dart';
import 'texts.dart';
import 'when.dart';

/// The rows of the chat list: pinned chats first, then the rest, newest
/// first. Text chats and secure chats are together in both parts. [query]
/// also filters the secure ones; [found]: the secure chats with it in an
/// older message.
List<Object> chatRows(
  List<ChatThread> texts,
  List<SecureChat> secure,
  String query, {
  Set<String> found = const {},
}) {
  final q = query.trim().toLowerCase();
  final all = <Object>[
    ...texts,
    for (final c in secure)
      if (q.isEmpty ||
          c.title.toLowerCase().contains(q) ||
          (!c.private && found.contains(c.id)) ||
          c.snippet.toLowerCase().contains(q))
        c,
  ];
  final rest = [
    for (final chat in all)
      if (!isPinned(chat)) chat,
  ];
  rest.sort(newestFirst);
  return [...pinsInOrder(all), ...rest];
}

/// The person pinned [chat], a text chat or a secure chat.
bool isPinned(Object chat) =>
    chat is SecureChat ? chat.pinned : (chat as ChatThread).pinned;

int _pinRankOf(Object chat) =>
    chat is SecureChat ? chat.pinRank : (chat as ChatThread).pinRank;

/// Newest chat first. The phone keeps a text chat's time in whole seconds,
/// so two chats can have the same time: then the newer chat (higher id)
/// comes first, the same as the app icon's list (TextStore.newestThreads).
int newestFirst(Object a, Object b) {
  DateTime when(Object o) => o is SecureChat ? o.date : (o as ChatThread).date;
  final byTime = when(b).compareTo(when(a));
  if (byTime != 0 || a is! ChatThread || b is! ChatThread) return byTime;
  return b.id.compareTo(a.id);
}

/// The pinned chats in [all], in the person's order. Two with the same
/// place keep the order they had in [all].
List<T> pinsInOrder<T extends Object>(List<T> all) {
  final pins = [
    for (final chat in all)
      if (isPinned(chat)) chat,
  ];
  final at = {for (var i = 0; i < pins.length; i++) archiveKey(pins[i]): i};
  pins.sort((a, b) {
    final c = _pinRankOf(a).compareTo(_pinRankOf(b));
    return c != 0 ? c : at[archiveKey(a)]!.compareTo(at[archiveKey(b)]!);
  });
  return pins;
}

/// The pinned chats' keys after the person drags the pin at [from] to
/// [to] (both are places among the pins; [to] counts the list without the
/// dragged one). A [to] past the last pin means the last place.
List<String> movePin(List<String> pins, int from, int to) {
  if (from < 0 || from >= pins.length) return pins;
  final out = [...pins];
  final id = out.removeAt(from);
  out.insert(to.clamp(0, out.length), id);
  return out;
}

/// The text chats [all] with the pins that [order] says (keys, top first).
List<ChatThread> withPinOrder(List<ChatThread> all, List<String> order) => [
  for (final t in all)
    t.copyWith(
      pinned: order.contains(archiveKey(t)),
      pinRank: order.indexOf(archiveKey(t)),
    ),
];

/// The same for the secure chats [all].
List<SecureChat> secureWithPinOrder(
  List<SecureChat> all,
  List<String> order,
) => [
  for (final c in all)
    c.copyWith(
      pinned: order.contains(archiveKey(c)),
      pinRank: order.indexOf(archiveKey(c)),
    ),
];

/// The key of a chat in the archive and among the pins: `t:` and the chat
/// number for a text chat, `s:` and the room id for a secure chat.
String archiveKey(Object chat) =>
    chat is SecureChat ? 's:${chat.id}' : 't:${(chat as ChatThread).id}';

int _unreadOf(Object chat) =>
    chat is SecureChat ? chat.unread : (chat as ChatThread).unread;

/// Archived: the chat is in [archive] and has no MORE unread messages than
/// when it was archived. A new message that comes in brings it back by
/// itself. (Not the chat's time: the phone's text store moves a chat's
/// time when a stuck text is marked failed or a sent one is marked sent,
/// with no new message.) The stored number is the unread count at that
/// moment; a very big one is a time from an older version: then 0.
bool isArchived(Map<String, int> archive, Object chat) {
  final v = archive[archiveKey(chat)];
  if (v == null) return false;
  // A spam chat stays in the archive when more texts come.
  if (v == spamArchived) return true;
  final unreadThen = v > 1000000000 ? 0 : v;
  return _unreadOf(chat) <= unreadThen;
}

/// The folders of the chat list. Spam and blocked chats have their own,
/// as in Google Messages, apart from the chats the person archived.
enum _Folder { chats, archived, spam }

/// The big title at the top of [folder].
String _folderTitle(_Folder folder) => switch (folder) {
  _Folder.chats => 'Texts',
  _Folder.archived => 'Archived',
  _Folder.spam => 'Spam & blocked',
};

/// The newest chats, read again, put over the list the screen already has:
/// a chat in [newest] takes the place of its old row. An old row stays only
/// if [newest] could not have had it: an unpinned chat older than every
/// unpinned chat in [newest]. So a chat that was deleted, or unpinned, does
/// not stay on the screen. Newest first.
List<ChatThread> mergeNewest(List<ChatThread> newest, List<ChatThread>? had) {
  if (had == null) return newest;
  final ids = {for (final t in newest) t.id};
  DateTime? oldest;
  for (final t in newest) {
    if (!t.pinned && (oldest == null || t.date.isBefore(oldest))) {
      oldest = t.date;
    }
  }
  return [
    ...newest,
    for (final t in had)
      if (!ids.contains(t.id) &&
          !t.pinned &&
          oldest != null &&
          t.date.isBefore(oldest))
        t,
  ]..sort(newestFirst);
}

/// The words under a chat in the list. A reaction text shows as
/// "Reaction" and its emoji, not as the iPhone or Google words.
String listSnippet(String snippet) {
  final r = parseReaction(snippet);
  if (r != null) return r.removed ? 'Reaction removed' : 'Reaction ${r.emoji}';
  return snippet.replaceAll('\n', ' ');
}

/// Pinned chats first, in the person's order; then the rest, as they were
/// (newest first).
List<ChatThread> pinnedFirst(List<ChatThread> all) => [
  ...pinsInOrder(all),
  for (final t in all)
    if (!t.pinned) t,
];

/// The chats whose name, number or last text has [query] in it, and the
/// chats in [found]: the ones with it in an older text.
List<ChatThread> filterThreads(
  List<ChatThread> all,
  String query, {
  Set<int> found = const {},
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return all;
  return [
    for (final t in all)
      if (found.contains(t.id) ||
          nameHasWords(t, q) ||
          t.snippet.toLowerCase().contains(q))
        t,
  ];
}

/// True if [words] are in the chat's name, or in the name or number of a
/// person in it.
bool nameHasWords(ChatThread chat, String words) {
  if (hasWords(chat.title, words)) return true;
  // A group with a name is still found by its people.
  if (chat.names.any((name) => hasWords(name, words))) return true;
  final notDigits = RegExp(r'[^0-9]');
  final digits = words.replaceAll(notDigits, '');
  if (digits.length < 3) return false;
  return chat.addresses.any(
    (address) => address.replaceAll(notDigits, '').contains(digits),
  );
}

/// The newest chats come first, so the list shows at once. The rest come
/// after, in the background.
const _firstLook = 30;

ChatThread? _threadWithId(List<ChatThread> threads, int? id) {
  if (id == null) return null;
  for (final thread in threads) {
    if (thread.id == id) return thread;
  }
  return null;
}

/// The chat with [id]. The quick first list has the newest chats, which is
/// where a shortcut's chat almost always is. Only an old chat waits for the
/// whole list, which takes seconds on a phone with many texts.
Future<ChatThread?> findChat(
  TextsApi api,
  int id, {
  List<ChatThread>? newest,
}) async {
  final quickList = newest ?? await api.threads(limit: _firstLook);
  final quickFind = _threadWithId(quickList, id);
  if (quickFind != null) return quickFind;
  return _threadWithId(await api.threads(), id);
}

class ChatListScreen extends StatefulWidget {
  const ChatListScreen({
    super.key,
    required this.api,
    this.kevin,
    this.secure,
    this.now,
  });
  final TextsApi api;

  /// Kevin. Null: this app has no Kevin (some tests).
  final Kevin? kevin;

  /// Secure chat. Null: this app has none (some tests).
  final SecureApi? secure;

  /// The time "now", for tests.
  final DateTime Function()? now;

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen>
    with WidgetsBindingObserver {
  List<ChatThread>? _threads;
  String? _error;
  String _query = '';

  /// The chats with the searched words [_foundFor] in any text.
  Set<int> _foundTexts = const {};
  Set<String> _foundSecure = const {};
  String _foundFor = '';

  /// A search of every text waits for the person to stop typing, or runs.
  bool _searching = false;
  Timer? _searchWait;
  int _waiting = 0;
  bool _knowsOwnNumber = true;
  bool _fetching = false;
  KevinState? _kevin;

  /// Settings: Kevin on or off, and which Kevin buttons show.
  bool _kevinOn = true;
  Set<String> _kevinButtons = parseKevinButtons(null);

  /// Kevin, or null when he is turned off in Settings.
  Kevin? get _k => _kevinOn ? widget.kevin : null;
  SecureState _secureState = SecureState.signedOut;
  List<SecureChat> _secureChats = const [];

  /// The archive (see isArchived), and the folder the screen shows.
  Map<String, int> _archive = const {};

  /// The snoozed chats, and a timer for when the next snooze ends.
  Map<String, int> _snoozes = const {};
  Timer? _snoozeEnds;

  /// The pinned chats' keys (see archiveKey), top first.
  List<String> _pinOrder = const [];
  _Folder _folder = _Folder.chats;

  /// The keys (see archiveKey) of the selected chats. Not empty: the person
  /// is selecting, and a tap on a chat selects it or lets it go.
  Set<String> _selectedKeys = const {};

  /// The row a drag started on, so a hold with no move opens the menu.
  int? _dragFrom;
  Offset? _downAt;
  bool _wentFar = false;

  /// Chats that were pinned when they were archived. They are pinned
  /// again when they come back (Undo, or Unarchive).
  final _wasPinned = <String, List<String>>{};
  StreamSubscription<String>? _secureChanges;
  StreamSubscription<void>? _changes, _launches;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _changes = widget.api.changes.listen((_) => _load(), onError: (_) {});
    _launches = widget.api.launches.listen((_) => _launch());
    _secureChanges = widget.secure?.changes.listen(
      (what) => what == 'rooms' ? _loadSecure() : null,
      onError: (_) {},
    );
    _load();
    _launch();
    _findKevin();
    _loadSecure();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _lookAgain?.cancel();
    _snoozeEnds?.cancel();
    _changes?.cancel();
    _launches?.cancel();
    _secureChanges?.cancel();
    _searchWait?.cancel();
    super.dispose();
  }

  /// The list holds only the newest chats, and the rest are on their way.
  bool _more = false;
  int _loads = 0;

  Future<void> _loadSnoozes() async {
    try {
      final snoozes = await widget.api.snoozes();
      if (mounted) _showSnoozes(snoozes);
    } catch (_) {
      // The marks stay as they were.
    }
  }

  void _showSnoozes(Map<String, int> snoozes) {
    setState(() => _snoozes = snoozes);
    _snoozeEnds?.cancel();
    final now = _now();
    int? nextEnd;
    for (final until in snoozes.values) {
      if (until == snoozedAlways || !isSnoozed(until, now)) continue;
      if (nextEnd == null || until < nextEnd) nextEnd = until;
    }
    if (nextEnd == null) return;
    _snoozeEnds = Timer(
      Duration(milliseconds: nextEnd - now.millisecondsSinceEpoch),
      _loadSnoozes,
    );
  }

  DateTime _now() => (widget.now ?? DateTime.now)();

  bool _isSnoozed(Object chat) => isSnoozed(_snoozes[archiveKey(chat)], _now());

  /// Snooze [chat] for a time the person picks, or end its snooze.
  Future<void> _snooze(Object chat) async {
    final key = archiveKey(chat);
    await changeSnooze(
      context,
      widget.api,
      key: key,
      until: _snoozes[key],
      now: _now,
      say: _say,
    );
    if (mounted) await _loadSnoozes();
  }

  Future<void> _load() async {
    final mine = ++_loads;
    await loadChatColors(widget.api);
    _loadSnoozes();
    // The archive first, on its own: archived chats must not show before
    // it is read, and a failed chat list must not leave it unread.
    try {
      final archive = await widget.api.archived();
      if (mounted) setState(() => _archive = archive);
    } catch (_) {}
    try {
      final pinOrder = await widget.api.pins();
      if (mounted) setState(() => _pinOrder = pinOrder);
    } catch (_) {}
    try {
      final first = await widget.api.threads(limit: _firstLook);
      if (!mounted || mine != _loads) return;
      setState(() {
        _threads = pinnedFirst(mergeNewest(first, _threads));
        _error = null;
        _more = true;
      });
    } catch (_) {}
    try {
      final threads = await widget.api.threads();
      if (mine != _loads) return;
      // These two are small extras. If one fails, the chats still show.
      var waiting = 0;
      var knows = true;
      try {
        waiting = await widget.api.waitingPictureTexts();
        knows = (await widget.api.status()).knowsOwnNumber;
      } catch (_) {}
      if (!mounted) return;
      if (mine != _loads) return;
      setState(() {
        _threads = pinnedFirst(threads);
        _error = null;
        _more = false;
        _waiting = waiting;
        _knowsOwnNumber = knows;
      });
      await _repairSpam(threads);
      _leaveArchive(threads);
      _refreshSpamSeen(threads);
      _scanAhead(threads);
    } catch (_) {
      if (mounted && mine == _loads) {
        setState(() {
          _more = false;
          if (_threads == null) _error = 'The app could not read the texts.';
        });
      }
    }
  }

  bool _scanning = false;

  /// Chats the person takes out of the archive right now: their spam mark
  /// becomes "fine" a moment later, so no repair puts them back.
  final Set<int> _unarchiving = {};

  /// Spam chats that fell out of the archive go back in (repairSpamArchive).
  Future<void> _repairSpam(List<ChatThread> threads) async {
    try {
      final marks = await widget.api.spamMarks();
      final ids = {for (final t in threads) t.id}..removeAll(_unarchiving);
      final repaired = await repairSpamArchive(
        widget.api,
        _archive,
        marks,
        ids,
      );
      if (repaired == 0) return;
      final archive = await widget.api.archived();
      if (mounted) setState(() => _archive = archive);
    } catch (_) {
      // The next load tries again.
    }
  }

  /// Each chat's spam mark (see spamKey), for the spam badge on its row.
  Map<int, String> _spamMarks = const {};

  /// A spam chat the person brings back from the archive: they say it is
  /// not spam. It notifies again and loses its badge.
  Future<void> _notSpamAnyMore(ChatThread chat) async {
    if (_spamMarks[chat.id] != 'confirmed') return;
    await widget.api.setSetting(spamKey(chat.id), 'fine');
    if (mounted) setState(() => _spamMarks = {..._spamMarks, chat.id: 'fine'});
  }

  /// Undo of that: the chat is spam again.
  Future<void> _spamAgain(ChatThread chat) async {
    await widget.api.setSetting(spamKey(chat.id), 'confirmed');
    if (mounted) {
      setState(() => _spamMarks = {..._spamMarks, chat.id: 'confirmed'});
    }
  }

  /// "Not spam" on a chat in "Spam & blocked": it goes back to the chats,
  /// and its number is unblocked if "Mark as spam" blocked it.
  Future<void> _notSpam(ChatThread chat) async {
    var unblocked = false;
    try {
      unblocked = await takeOutOfSpam(
        widget.api,
        chat.id,
        chat.addresses.first,
      );
    } catch (_) {
      _say('That did not work. Try again.');
      _load();
      return;
    }
    if (!mounted) return;
    setState(() {
      _spamMarks = {..._spamMarks, chat.id: 'fine'};
      _archive = {..._archive}..remove(archiveKey(chat));
    });
    if (unblocked) {
      _say('Moved to your chats. ${chat.addresses.first} is unblocked.');
    } else {
      _say('Moved to your chats.');
    }
    _load();
  }

  /// The folder [chat] shows in. Spam goes to "Spam & blocked", even while
  /// it is out of the archive for a moment (repairSpamArchive).
  _Folder _folderOf(Object chat) {
    if (chat is ChatThread && isInSpamFolder(_spamMarks[chat.id])) {
      return _Folder.spam;
    }
    if (isArchived(_archive, chat)) return _Folder.archived;
    return _Folder.chats;
  }

  /// What the person saw in "Spam & blocked" (see spamSeenSetting). Null
  /// until it is read: then nothing counts as new.
  Map<int, int>? _spamSeen;

  /// How many chats in "Spam & blocked" have texts the person did not see.
  int get _newSpam {
    final seen = _spamSeen;
    if (seen == null) return 0;
    return newSpamCount(spamUnread(_threads ?? const [], _spamMarks), seen);
  }

  /// Bring [_spamSeen] up to date with the full list of [threads]. The first
  /// time, all spam that is there already counts as seen.
  Future<void> _refreshSpamSeen(List<ChatThread> threads) async {
    try {
      // Not _loadSpamMarks: it hides an error, and with no marks all that
      // was seen would be forgotten.
      final marks = await widget.api.spamMarks();
      final saved = await widget.api.setting(spamSeenSetting);
      if (!mounted) return;
      final before = _spamSeen ?? parseSpamSeen(saved);
      final unread = spamUnread(threads, marks);
      final looking = before == null || _folder == _Folder.spam;
      final seen = looking ? unread : lowerSpamSeen(before, unread);
      setState(() => _spamSeen = seen);
      final value = spamSeenValue(seen);
      if (value != saved) await widget.api.setSetting(spamSeenSetting, value);
    } catch (_) {
      // Only the count: the next load tries again.
    }
  }

  /// Show "Spam & blocked": all that is in it now counts as seen.
  void _openSpam() {
    final unread = spamUnread(_threads ?? const [], _spamMarks);
    final seen = {...?_spamSeen, ...unread};
    setState(() {
      _folder = _Folder.spam;
      _spamSeen = seen;
    });
    widget.api
        .setSetting(spamSeenSetting, spamSeenValue(seen))
        .catchError((_) {});
  }

  /// Settings, with a quiet count of new spam on it.
  Widget _settingsButton(KevinColors k) {
    final newSpam = _newSpam;
    return IconButton(
      tooltip: newSpam == 0
          ? 'Settings'
          : 'Settings. $newSpam new in Spam & blocked',
      icon: Badge(
        isLabelVisible: newSpam > 0,
        backgroundColor: quietCountColor(context),
        textColor: k.chipInk,
        largeSize: 20,
        offset: const Offset(10, -10),
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
        label: ExcludeSemantics(child: Text('$newSpam')),
        child: Icon(Icons.settings_outlined, color: k.ink),
      ),
      onPressed: _openSettings,
    );
  }

  /// The person types in the search box: names and last texts match at
  /// once, and every older text after a short stop.
  void _search(String query) {
    _searchWait?.cancel();
    final words = query.trim();
    // One letter is in almost every chat.
    final searchesTexts = words.length >= 2;
    setState(() {
      _query = query;
      _searching = searchesTexts;
      // More letters only take chats away, so what was found stays until
      // the new answer.
      final sameStart = _foundFor.isNotEmpty && words.startsWith(_foundFor);
      if (!searchesTexts || !sameStart) {
        _foundTexts = const {};
        _foundSecure = const {};
        _foundFor = '';
      }
    });
    if (searchesTexts) {
      _searchWait = Timer(
        const Duration(milliseconds: 300),
        () => _searchTexts(words),
      );
    }
  }

  /// What the chat screen looks for when [chat] is opened from the search.
  /// Null: no search, or one letter, which is in almost every text.
  ChatSearch? _searchInTexts(ChatThread chat) {
    final words = _query.trim();
    if (words.length < 2) return null;
    return ChatSearch(words, startsAtMatch: !nameHasWords(chat, words));
  }

  /// The same for a secure chat. Never for a private one.
  ChatSearch? _searchInSecure(SecureChat chat) {
    final words = _query.trim();
    if (words.length < 2 || chat.private) return null;
    return ChatSearch(words, startsAtMatch: !hasWords(chat.title, words));
  }

  /// Find the chats with [words] in any of their texts.
  Future<void> _searchTexts(String words) async {
    var texts = const <int>{};
    var secure = const <String>{};
    try {
      texts = await widget.api.chatsWithWords(words);
    } catch (_) {
      // The names and last texts still match.
    }
    try {
      secure = await widget.secure?.chatsWithWords(words) ?? const {};
    } catch (_) {}
    if (!mounted || _query.trim() != words) return;
    setState(() {
      _foundTexts = texts;
      _foundSecure = secure;
      _foundFor = words;
      _searching = false;
    });
  }

  /// The words in place of the list when the folder shows no chat.
  String _emptyWords(List<ChatThread> all) {
    if (_more) return 'Loading older chats';
    if (_query.trim().isNotEmpty) return 'No chat has those words.';
    if (_folder == _Folder.archived) return 'No archived chats.';
    if (_folder == _Folder.spam) return 'No spam or blocked chats.';
    if (all.isEmpty && _secureChats.isEmpty) return 'No texts yet.';
    // The main list shows a row for archived chats, so the rest is spam.
    return 'No chats here. The others are in Spam & blocked, in Settings.';
  }

  bool _isSpam(ChatThread t) => switch (_spamMarks[t.id]) {
    'spam' || 'confirmed' || 'blocked' => true,
    _ => false,
  };

  Future<void> _loadSpamMarks() async {
    try {
      final marks = await widget.api.spamMarks();
      if (mounted) setState(() => _spamMarks = marks);
    } catch (_) {}
  }

  /// Spam protection, ahead of time: Kevin checks each chat from an unknown
  /// number that he did not check yet, also old and read ones (the first
  /// sweep after the person turns it on). New texts are checked as they
  /// come (SpamRunner.kt). The same rules as in the chat: only when the
  /// person turned it on, only a plain chat with one number that is in no
  /// contact, and one time for each chat. Archived chats are skipped.
  Future<void> _scanAhead(List<ChatThread> threads) async {
    final kevin = _k;
    await _loadSpamMarks();
    if (kevin == null || _scanning) return;
    _scanning = true;
    try {
      await SpamScan.sweep(
        api: widget.api,
        kevin: kevin,
        threads: [
          for (final t in threads)
            if (!isArchived(_archive, t)) t,
        ],
        marks: _spamMarks,
        stop: () => !mounted,
      );
    } catch (_) {
    } finally {
      _scanning = false;
      await _loadSpamMarks();
    }
  }

  Future<void> _loadSecure() async {
    final secure = widget.secure;
    if (secure == null) return;
    try {
      final state = await secure.state();
      final chats = state == SecureState.signedOut
          ? const <SecureChat>[]
          : await secure.chats();
      if (!mounted) return;
      setState(() {
        _secureState = state;
        _secureChats = chats;
      });
      _leaveArchive(chats);
      if (state != SecureState.signedOut) await _renewSecure(secure);
    } catch (_) {}
  }

  /// Renew the secure chat login quietly when it ends soon. Without a Kevin
  /// login at hand nothing happens now; the next visit tries again.
  Future<void> _renewSecure(SecureApi secure) async {
    final kevin = widget.kevin;
    if (kevin == null || !await secure.renewDue()) return;
    try {
      await secure.renew(await kevin.loginToken());
    } catch (_) {}
  }

  Future<void> _turnOnSecure() async {
    if (await turnOnSecureChat(context, widget.secure!, widget.kevin)) {
      _loadSecure();
    }
    // Turning on secure chat may have signed in to Kevin too.
    _findKevin();
  }

  /// The "Undo" bar of the list must not cover the text box or the button of
  /// the next screen.
  void _clearBar() => ScaffoldMessenger.of(context).clearSnackBars();

  Future<void> _openSecure(
    SecureChat chat, {
    String? draft,
    ChatSearch? search,
  }) async {
    _clearBar();
    // The chat may be open with words typed: keep them.
    final merged = mergeDraft(
      openDrafts['s:${chat.id}']?.call(),
      draft,
      const [],
    );
    // One screen of a chat at a time, as for a text chat.
    Navigator.of(context).popUntil((r) => r.isFirst);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SecureChatScreen(
          api: widget.secure!,
          texts: widget.api,
          chat: chat,
          kevin: _k,
          kevinButtons: _kevinButtons,
          // The person chose to send the words as a plain text: they pick
          // the phone number, and the words wait in the box.
          // Words from a private chat stay away from Kevin there too.
          onPlainText: (words) =>
              _plainChatFor(words, kevinOff: chat.private || !chat.kevinOn),
          draft: merged.words,
          pictures: merged.pictures,
          search: search,
          now: widget.now,
        ),
      ),
    );
    _loadSnoozes();
    _loadSecure();
  }

  Future<void> _newSecure({required bool private}) async {
    _clearBar();
    final chat = await Navigator.of(context).push(
      MaterialPageRoute<SecureChat>(
        builder: (_) => SecureNewChat(api: widget.secure!, private: private),
      ),
    );
    if (chat != null && mounted) _openSecure(chat);
  }

  /// "New": a plain text, or, with secure chat on, a secure or private chat.
  Future<void> _new() async {
    if (widget.secure == null || _secureState == SecureState.signedOut) {
      return _newChat();
    }
    final k = KevinColors.of(context);
    final pick = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: k.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: Icon(Icons.sms_outlined, color: k.ink),
              title: const Text('Text message'),
              subtitle: const Text('To any phone number. Not secure.'),
              onTap: () => Navigator.of(context).pop('text'),
            ),
            ListTile(
              leading: Icon(Icons.lock_outline, color: k.coralText),
              title: const Text('Secure chat'),
              subtitle: const Text(
                'To people with this app. Kevin can help if you turn it on.',
              ),
              onTap: () => Navigator.of(context).pop('secure'),
            ),
            ListTile(
              leading: Icon(Icons.lock, color: k.ink),
              title: const Text('Private chat'),
              subtitle: const Text('Secure, and Kevin is off for good.'),
              onTap: () => Navigator.of(context).pop('private'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || pick == null) return;
    if (pick == 'text') return _newChat();
    _newSecure(private: pick == 'private');
  }

  /// The app is in front, so the person can see the list.
  bool _front = true;

  /// The next look for a Kevin who is away.
  Timer? _lookAgain;
  static const _lookAgainAfter = Duration(seconds: 15);

  /// The network can come back while the app is away, so look again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final front = state == AppLifecycleState.resumed;
    if (front == _front) return;
    _front = front;
    if (front) {
      _findKevin();
    } else {
      _lookAgain?.cancel();
    }
  }

  /// Is Kevin in reach? Asked when the list opens, not for every new text.
  /// While he is away, asked again and again, so the button is never wrong
  /// for long after the network comes back.
  Future<void> _findKevin() async {
    _lookAgain?.cancel();
    try {
      final off = await widget.api.setting(kevinOffSetting) == 'on';
      final buttons = parseKevinButtons(
        await widget.api.setting(kevinButtonsSetting),
      );
      if (mounted) {
        setState(() {
          _kevinOn = !off;
          _kevinButtons = buttons;
        });
      }
    } catch (_) {}
    final kevin = _k;
    if (kevin == null) return;
    KevinState state;
    try {
      if (_front) await kevin.borrowLogin();
      state = await kevin.state();
    } catch (_) {
      state = KevinState.away;
    }
    if (!mounted) return;
    setState(() => _kevin = state);
    _lookAgain?.cancel();
    if (_front && state == KevinState.away) {
      _lookAgain = Timer(_lookAgainAfter, _findKevin);
    }
  }

  Future<void> _openKevin() async {
    _clearBar();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => KevinChatScreen(kevin: widget.kevin!),
      ),
    );
    _findKevin();
  }

  /// A new message brought an archived chat back: it leaves the archive for
  /// good, as in Google Messages, so reading that message (for example from
  /// the notification) does not hide the chat again.
  void _leaveArchive(List<Object> chats) {
    for (final c in chats) {
      final key = archiveKey(c);
      if (_archive.containsKey(key) && !isArchived(_archive, c)) {
        if (c is ChatThread) widget.api.logSpam(c.id, 'new text, left archive');
        setState(() => _archive = {..._archive}..remove(key));
        widget.api.setArchived(key, null).catchError((_) {});
      }
    }
  }

  /// The person said [chat] is spam.
  bool _isConfirmedSpam(Object chat) =>
      chat is ChatThread && _spamMarks[chat.id] == 'confirmed';

  /// Archive a chat, or bring it back, and load the list again.
  /// [undo]: show a short "Undo" (after a swipe or the menu).
  /// [asSpam]: Undo of an Unarchive of a spam chat: it goes back as spam.
  Future<void> _setArchived(
    Object chat,
    bool on, {
    bool undo = true,
    bool asSpam = false,
  }) async {
    final wasSpam = !on && _isConfirmedSpam(chat);
    final worked = await _changeArchive(chat, on, asSpam: asSpam);
    if (!mounted) return;
    if (!worked) {
      _say('That did not work. Try again.');
      return;
    }
    if (undo) {
      _sayWithUndo(
        on ? 'Chat archived' : 'Chat back in the list',
        () => _setArchived(chat, !on, undo: false, asSpam: wasSpam),
      );
    }
    _load();
  }

  /// A short note with an "Undo" button.
  void _sayWithUndo(String words, VoidCallback onUndo) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(words),
        // A bar with a button stays for good if this is not said.
        persist: false,
        action: SnackBarAction(label: 'Undo', onPressed: onUndo),
      ),
    );
  }

  /// Archive a chat, or bring it back. A pinned chat is unpinned first.
  /// False if the phone did not save it: then the chat is as it was.
  Future<bool> _changeArchive(
    Object chat,
    bool on, {
    bool asSpam = false,
  }) async {
    final key = archiveKey(chat);
    final before = _archive[key];
    final value = asSpam ? spamArchived : _unreadOf(chat);
    setState(() {
      _archive = {..._archive};
      if (on) {
        _archive[key] = value;
      } else {
        _archive.remove(key);
      }
    });
    var unpinned = false;
    final unarchiving = !on && chat is ChatThread;
    if (unarchiving) _unarchiving.add(chat.id);
    if (chat is ChatThread) {
      widget.api.logSpam(chat.id, on ? 'person archived' : 'person unarchived');
    }
    try {
      // The archive first: unpinning makes the list read everything again,
      // and it must already find this chat archived.
      await widget.api.setArchived(key, on ? value : null);
      if (!on && chat is ChatThread) await _notSpamAnyMore(chat);
      if (asSpam && chat is ChatThread) await _spamAgain(chat);
      if (on && isPinned(chat)) {
        final order = _pinOrder;
        await widget.api.setPinned(key, false);
        unpinned = true;
        _wasPinned[key] = order;
      }
      final order = on ? null : _wasPinned.remove(key);
      if (order != null) await _pinAt(key, order);
    } catch (_) {
      final order = unpinned ? _wasPinned.remove(key) : null;
      if (order != null) {
        _pinAt(key, order).catchError((_) {});
      }
      if (!mounted) return false;
      setState(() {
        _archive = {..._archive};
        if (before == null) {
          _archive.remove(key);
        } else {
          _archive[key] = before;
        }
      });
      return false;
    } finally {
      if (unarchiving) _unarchiving.remove(chat.id);
    }
    return true;
  }

  /// Select [chat], or let it go if it is selected.
  void _toggleSelected(Object chat) {
    final key = archiveKey(chat);
    final selected = {..._selectedKeys};
    if (!selected.remove(key)) selected.add(key);
    setState(() => _selectedKeys = selected);
  }

  void _stopSelecting() => setState(() => _selectedKeys = const {});

  /// Stop selecting, do [change] to each of [chats], and load the list again.
  /// [change] gives false, or throws, for a chat it could not change.
  Future<void> _changeEach(
    List<Object> chats,
    Future<bool> Function(Object chat) change,
  ) async {
    _stopSelecting();
    var failed = 0;
    for (final chat in chats) {
      try {
        if (!await change(chat)) failed++;
      } catch (_) {
        failed++;
      }
    }
    if (!mounted) return;
    if (failed > 0) _sayNotChanged(failed, chats.length);
    _load();
    _loadSecure();
  }

  void _sayNotChanged(int failed, int all) {
    if (all == 1) {
      _say('That did not work. Try again.');
    } else {
      _say('That did not work for $failed of $all chats.');
    }
  }

  /// Show [chats] as unread, or as read.
  Future<void> _setUnread(List<Object> chats, bool unread) async {
    var onlySent = 0;
    await _changeEach(chats, (chat) async {
      if (!unread) {
        await _markRead(chat);
      } else if (!await _markUnread(chat)) {
        onlySent++;
      }
      return true;
    });
    if (onlySent > 0) {
      _say('A chat with no text from someone else can\'t be unread.');
    }
  }

  Future<void> _markRead(Object chat) async {
    if (chat is SecureChat) {
      await widget.secure!.markRead(chat.id);
    } else {
      await widget.api.markRead((chat as ChatThread).id);
    }
  }

  /// False if no text ever came in on [chat].
  Future<bool> _markUnread(Object chat) async {
    if (chat is SecureChat) {
      await widget.secure!.markUnread(chat.id);
      return true;
    }
    return widget.api.markUnread((chat as ChatThread).id);
  }

  Future<void> _setPinned(List<Object> chats, bool pinned) =>
      _changeEach(chats, (chat) async {
        await widget.api.setPinned(archiveKey(chat), pinned);
        return true;
      });

  /// Archive [chats], or bring them back, with one "Undo" for all of them.
  Future<void> _archiveSelected(List<Object> chats, bool on) async {
    final changed = <Object>[];
    final wasSpam = <Object>{};
    await _changeEach(chats, (chat) async {
      if (!on && _isConfirmedSpam(chat)) wasSpam.add(chat);
      final worked = await _changeArchive(chat, on);
      if (worked) changed.add(chat);
      return worked;
    });
    // A note about a chat that failed is more important than "Undo".
    if (!mounted || changed.length < chats.length) return;
    final count = changed.length == 1 ? 'Chat' : '${changed.length} chats';
    _sayWithUndo(
      on ? '$count archived' : '$count back in the list',
      // Last one first, so each pin finds its old place again.
      () => _changeEach(
        changed.reversed.toList(),
        (chat) => _changeArchive(chat, !on, asSpam: wasSpam.contains(chat)),
      ),
    );
  }

  Future<void> _deleteSelected(List<Object> chats) async {
    if (chats.any((chat) => chat is SecureChat)) {
      _say('Secure chats can\'t be deleted here. Tap them to let them go.');
      return;
    }
    final threads = chats.cast<ChatThread>();
    final sure = threads.length == 1
        ? await _sure(threads.single)
        : await _sureOfAll(threads.length);
    if (!sure || !mounted) return;
    await _changeEach(chats, (chat) async {
      await widget.api.moveToTrash((chat as ChatThread).id);
      return true;
    });
  }

  /// What the person can do with the [selected] chats in this folder.
  List<SelectionAction> _selectionActions(List<Object> selected) {
    final anyUnread = selected.any((chat) => _unreadOf(chat) > 0);
    final allPinned = selected.every(isPinned);
    final archived = _folder == _Folder.archived;
    return [
      if (_folder == _Folder.chats)
        SelectionAction(
          allPinned ? 'Unpin' : 'Pin to the top',
          allPinned ? Icons.push_pin_outlined : Icons.push_pin,
          () => _setPinned(selected, !allPinned),
        ),
      if (anyUnread)
        SelectionAction(
          'Mark as read',
          Icons.mark_chat_read_outlined,
          () => _setUnread(selected, false),
        )
      else if (_canBeUnread)
        SelectionAction(
          'Mark as unread',
          Icons.mark_chat_unread_outlined,
          () => _setUnread(selected, true),
        ),
      if (_folder != _Folder.spam)
        SelectionAction(
          archived ? 'Unarchive' : 'Archive',
          archived ? Icons.unarchive_outlined : Icons.archive_outlined,
          () => _archiveSelected(selected, !archived),
        ),
      SelectionAction(
        'Delete',
        Icons.delete_outline,
        () => _deleteSelected(selected),
      ),
    ];
  }

  /// An archived chat can't be marked as unread: one more unread text is what
  /// takes a chat out of the archive (see isArchived).
  bool get _canBeUnread => _folder != _Folder.archived;

  /// The choices for [chat] that text chats and secure chats share.
  List<Widget> _sharedTiles(Object chat) {
    final unread = _unreadOf(chat) > 0;
    return [
      if (unread)
        const _ChoiceTile(Icons.mark_chat_read_outlined, 'Mark as read', 'read')
      else if (_canBeUnread)
        const _ChoiceTile(
          Icons.mark_chat_unread_outlined,
          'Mark as unread',
          'unread',
        ),
      // Spam makes no notification anyway.
      if (_folder != _Folder.spam)
        SnoozeTile(
          until: _snoozes[archiveKey(chat)],
          now: _now(),
          onTap: () => Navigator.of(context).pop('snooze'),
        ),
      const _ChoiceTile(Icons.checklist, 'Select chats', 'select'),
    ];
  }

  /// Press and hold a secure chat: pin it, mark it as unread, snooze it, select
  /// it, archive it, or bring it back.
  Future<void> _secureMenu(SecureChat c) async {
    final k = KevinColors.of(context);
    final archived = isArchived(_archive, c);
    final pick = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: k.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Text(
                  c.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: k.ink,
                  ),
                ),
              ),
              // An archived chat is not pinned (it would stay hidden here).
              if (_folder == _Folder.chats) _PinTile(pinned: c.pinned),
              ..._sharedTiles(c),
              ListTile(
                leading: Icon(
                  archived ? Icons.unarchive_outlined : Icons.archive_outlined,
                  color: k.ink,
                ),
                title: Text(archived ? 'Unarchive' : 'Archive'),
                onTap: () => Navigator.of(context).pop('archive'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || pick == null) return;
    if (pick == 'archive') return _setArchived(c, !archived);
    if (pick == 'snooze') return _snooze(c);
    if (pick == 'select') return _toggleSelected(c);
    if (pick == 'read') return _setUnread([c], false);
    if (pick == 'unread') return _setUnread([c], true);
    try {
      await widget.api.setPinned(archiveKey(c), !c.pinned);
    } catch (_) {
      _say('That did not work. Try again.');
    }
    _load();
  }

  /// Pin the chat [key] again in its old place: [order] is the pins as they
  /// were when it was unpinned. (A plain pin goes to the bottom.)
  Future<void> _pinAt(String key, List<String> order) async {
    await widget.api.setPinned(key, true);
    await widget.api.setPinOrder(order);
  }

  /// The person dragged the pin at [from] to [to]. A pin stays among the
  /// pins: a drop below them puts it last. The list moves at once; the new
  /// order is saved on the phone.
  Future<void> _movePin(List<Object> pins, int from, int to) async {
    final order = movePin([for (final c in pins) archiveKey(c)], from, to);
    setState(() => _pinOrder = order);
    try {
      await widget.api.setPinOrder(order);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('The new order was not saved.')),
        );
      }
      _load();
    }
  }

  /// Press and hold a chat: pin it, mark it as unread, snooze it, select
  /// it, archive it, or delete it.
  Future<void> _menu(ChatThread t) async {
    final k = KevinColors.of(context);
    final pick = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: k.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Text(
                  t.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: k.ink,
                  ),
                ),
              ),
              if (_folder == _Folder.spam)
                ListTile(
                  leading: Icon(Icons.check_circle_outline, color: k.ink),
                  title: const Text('Not spam'),
                  onTap: () => Navigator.of(context).pop('not spam'),
                ),
              // An archived chat is not pinned (it would stay hidden here).
              if (_folder == _Folder.chats) _PinTile(pinned: t.pinned),
              ..._sharedTiles(t),
              if (_folder != _Folder.spam)
                ListTile(
                  leading: Icon(
                    isArchived(_archive, t)
                        ? Icons.unarchive_outlined
                        : Icons.archive_outlined,
                    color: k.ink,
                  ),
                  title: Text(
                    isArchived(_archive, t) ? 'Unarchive' : 'Archive',
                  ),
                  onTap: () => Navigator.of(context).pop('archive'),
                ),
              ListTile(
                leading: Icon(Icons.delete_outline, color: k.chipInk),
                title: const Text('Delete chat'),
                onTap: () => Navigator.of(context).pop('delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || pick == null) return;
    if (pick == 'archive') return _setArchived(t, !isArchived(_archive, t));
    if (pick == 'not spam') return _notSpam(t);
    if (pick == 'snooze') return _snooze(t);
    if (pick == 'select') return _toggleSelected(t);
    if (pick == 'read') return _setUnread([t], false);
    if (pick == 'unread') return _setUnread([t], true);
    try {
      if (pick == 'pin') {
        await widget.api.setPinned(archiveKey(t), !t.pinned);
      } else if (await _sure(t)) {
        await widget.api.moveToTrash(t.id);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('That did not work. Try again.')),
        );
      }
    }
    _load();
  }

  Future<bool> _sure(ChatThread t) => _askToDelete(
    'Delete this chat?',
    'The chat with ${t.title} goes to the Trash in Settings. You can get it '
        'back for 30 days. Scheduled texts in it are deleted now.',
  );

  Future<bool> _sureOfAll(int count) => _askToDelete(
    'Delete $count chats?',
    'They go to the Trash in Settings. You can get them back for 30 days. '
        'Scheduled texts in them are deleted now.',
  );

  Future<bool> _askToDelete(String title, String words) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(words),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep it'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Delete'),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _fetchWaiting() async {
    if (_fetching) return;
    setState(() => _fetching = true);
    try {
      await widget.api.fetchWaiting();
    } catch (_) {}
    // The fetch takes some seconds. The list loads again when a text comes.
    await Future<void>.delayed(const Duration(seconds: 3));
    if (mounted) setState(() => _fetching = false);
    _load();
  }

  Future<void> _askOwnNumber() async {
    final box = TextEditingController();
    final number = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Your phone number'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This phone did not tell the app its number. The app needs '
              'it to know which person in a group text is you. It stays on '
              'this phone.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: box,
              autofocus: true,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Your number'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(box.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (number == null || !mounted) return;
    if (!looksLikeNumber(number)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That is not a phone number.')),
      );
      return;
    }
    try {
      await widget.api.setOwnNumber(number);
    } catch (_) {}
    _load();
  }

  /// The app was opened from a notification, a "send a text" link or an
  /// app icon shortcut.
  Future<void> _launch() async {
    try {
      final launch = await widget.api.takeLaunch();
      if (launch == null || !mounted) return;
      if (launch.share) {
        await _share(launch);
        return;
      }
      if (launch.newChat) return await _newChat();
      var id = launch.threadId;
      var title = '';
      var addresses = <String>[];
      var names = <String>[];
      // Read now, before any wait: the person may open a screen meanwhile.
      final listWasOnTop = _listIsOnTop();
      if (id != null) {
        final found = await findChat(widget.api, id, newest: _threads);
        if (found != null) {
          title = found.title;
          addresses = found.addresses;
          names = found.names;
        } else if (launch.to.isEmpty) {
          // An old notification for a chat that was deleted: show the list.
          return;
        } else {
          // A widget whose chat was deleted. The phone gave the next chat
          // with these people a new id, so find it by its numbers.
          id = null;
        }
      }
      if (id == null) {
        if (launch.to.isEmpty) {
          return await _newChat(body: launch.body);
        }
        addresses = launch.to;
        names = [for (final n in launch.to) await _nameFor(n)];
        title = names.join(', ');
        id = await widget.api.threadFor(launch.to);
      }
      if (!mounted || id < 0) return;
      // The person opened a chat (or another screen) while this one was
      // looked up. Taking it away now would close their keyboard.
      if (listWasOnTop && !_listIsOnTop()) return;
      _open(
        id,
        title,
        addresses,
        names: names,
        draft: launch.body,
        startKey: launch.textKey,
        startTime: launch.textTime,
      );
    } catch (_) {
      // A launch that can't be read opens the list, which is on screen.
    }
  }

  /// True when the chat list is the screen on top, with no chat over it.
  bool _listIsOnTop() => ModalRoute.of(context)?.isCurrent ?? true;

  /// Another app shared words or pictures. The person picks the chat (or
  /// tapped its face in the share menu), and it opens with a draft.
  /// A forward from a chat comes here too ([isForward]). [kevinOff]: see
  /// ChatScreen.onForward.
  Future<void> _share(
    Launch share, {
    bool isForward = false,
    bool kevinOff = false,
  }) async {
    final note = shareNote(share);
    if (shareIsEmpty(share)) {
      _say(note ?? 'There was nothing to share.', inChat: isForward);
      return;
    }
    // All chats, not the quick first list: an old chat must be there to
    // find. The archive and the secure chats too, as they may not be read yet.
    List<ChatThread> threads;
    Map<String, int> archive;
    try {
      threads = await widget.api.threads();
      archive = await widget.api.archived();
    } catch (_) {
      _dropShared(share);
      _say('The chats did not load. Try again.', inChat: isForward);
      return;
    }
    await _loadSecure();
    var face = _threadWithId(threads, share.threadId);
    // A face of an archived chat (a spam chat) is never opened at once.
    if (face != null && isArchived(archive, face)) face = null;
    if (!mounted) return _dropShared(share);
    final Object? picked =
        face ??
        await Navigator.of(context).push(
          MaterialPageRoute<Object>(
            builder: (_) => ShareScreen(
              share: share,
              texts: threads,
              secure: _secureChats,
              archive: archive,
              title: isForward ? 'Forward to' : 'Share to',
              kevinOff: kevinOff,
            ),
          ),
        );
    if (!mounted) return _dropShared(share);
    if (picked is ChatThread) {
      _open(
        picked.id,
        picked.title,
        picked.addresses,
        names: picked.names,
        draft: share.body,
        pictures: share.pictures,
        kevinOff: kevinOff,
      );
    } else if (picked is SecureChat) {
      // The share screen lets a secure chat be picked only with no pictures.
      _dropShared(share);
      _openSecure(picked, draft: share.body);
    } else if (picked is ShareToNew) {
      final open = await _plainChatFor(
        share.body,
        pictures: share.pictures,
        kevinOff: kevinOff,
      );
      if (open == null) return _dropShared(share);
      open();
    } else {
      return _dropShared(share);
    }
    if (note != null) _say(note, inChat: true);
  }

  /// The share was not used: forget its pictures.
  void _dropShared(Launch share) {
    for (final p in share.pictures) {
      widget.api.dropPicture(p.token).catchError((_) {});
    }
  }

  /// [inChat]: a chat is open now, so the note floats above its text box.
  void _say(String words, {bool inChat = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(words),
        behavior: inChat ? SnackBarBehavior.floating : null,
        margin: inChat ? chatNoteMargin : null,
      ),
    );
  }

  /// The name to show for a phone number: from a chat, then from the
  /// contacts, then the number itself.
  Future<String> _nameFor(String number) async {
    try {
      for (final t in _threads ?? await widget.api.threads()) {
        // The person's name, not the chat's title: a chat with one person
        // may have a name of its own, which is not theirs.
        if (t.addresses.length == 1 && sameNumber(t.addresses.first, number)) {
          if (t.names.isNotEmpty) return t.names.first;
        }
      }
      for (final c in await widget.api.contacts()) {
        if (sameNumber(c.number, number)) return c.name;
      }
    } catch (_) {}
    return number;
  }

  void _open(
    int id,
    String title,
    List<String> addresses, {
    List<String> names = const [],
    String? draft,
    List<Picked> pictures = const [],
    bool kevinOff = false,
    ChatSearch? search,
    String? startKey,
    int? startTime,
  }) {
    _clearBar();
    // The chat may be open with words typed: keep them (before it closes).
    final merged = mergeDraft(openDrafts['t:$id']?.call(), draft, pictures);
    for (final p in merged.left) {
      widget.api.dropPicture(p.token).catchError((_) {});
    }
    if (merged.left.isNotEmpty) {
      _say('Not all of it fits in one text. Some was left out.', inChat: true);
    }
    Navigator.of(context).popUntil((r) => r.isFirst);
    Navigator.of(context)
        .push(
          MaterialPageRoute<bool>(
            builder: (_) => ChatScreen(
              api: widget.api,
              threadId: id,
              title: title,
              addresses: addresses,
              names: names,
              kevin: _k,
              kevinButtons: _kevinButtons,
              // A chat from the phone's text store is a plain chat.
              kind: ChatKind.plain,
              kevinOff: kevinOff,
              draft: merged.words,
              search: search,
              startKey: startKey,
              startTime: startTime,
              pictures: merged.pictures,
              now: widget.now,
              onForward: (share, {required kevinOff}) =>
                  _share(share, isForward: true, kevinOff: kevinOff),
            ),
          ),
        )
        .then((_) {
          // The chat can have moved: "Mark as spam" or "Not spam" in it.
          if (mounted) _load();
        });
  }

  Future<void> _newChat({String? body}) async =>
      (await _plainChatFor(body))?.call();

  /// The person picks who gets a plain text. Null: they picked no one, or
  /// the number did not work. If not, the step that opens that chat, with
  /// [body] in the box.
  Future<VoidCallback?> _plainChatFor(
    String? body, {
    List<Picked> pictures = const [],
    bool kevinOff = false,
  }) async {
    _clearBar();
    final picked = await Navigator.of(context).push(
      MaterialPageRoute<List<Contact>>(
        builder: (_) => NewChatScreen(api: widget.api),
      ),
    );
    if (picked == null || picked.isEmpty || !mounted) return null;
    try {
      final numbers = [for (final c in picked) c.number];
      final id = await widget.api.threadFor(numbers);
      // A typed number may be a contact's number.
      final names = [
        for (final c in picked)
          c.name == c.number ? await _nameFor(c.number) : c.name,
      ];
      if (mounted && id >= 0) {
        return () {
          if (!mounted) return;
          _open(
            id,
            names.join(', '),
            numbers,
            names: names,
            draft: body,
            pictures: pictures,
            kevinOff: kevinOff,
          );
        };
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('That number did not work.')),
        );
      }
    }
    return null;
  }

  /// "Starred" in Settings: a tap on a text opens its chat.
  Future<void> _openStarred() async {
    final starred = await Navigator.of(context).push(
      MaterialPageRoute<StarredText>(
        builder: (_) => StarredScreen(api: widget.api, now: widget.now),
      ),
    );
    if (starred == null || !mounted) return;
    final chat = starred.chat;
    _open(
      chat.id,
      chat.title,
      chat.addresses,
      names: chat.names,
      startKey: starred.text.key,
    );
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          api: widget.api,
          kevin: widget.kevin,
          secure: widget.secure,
          onOwnNumber: _askOwnNumber,
          onArchived: () => setState(() => _folder = _Folder.archived),
          newSpam: _newSpam,
          onSpam: _openSpam,
          onStarred: _openStarred,
        ),
      ),
    );
    _findKevin();
    _loadSecure();
    _load();
  }

  /// The title of the folder, with Settings and Kevin on the main list.
  Widget _titleRow(KevinColors k) {
    return Row(
      children: [
        if (_folder != _Folder.chats)
          IconButton(
            tooltip: 'Back to the chats',
            icon: Icon(Icons.arrow_back, color: k.ink),
            onPressed: () => setState(() => _folder = _Folder.chats),
          ),
        Expanded(
          child: Text(
            _folderTitle(_folder),
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              color: k.ink,
            ),
          ),
        ),
        if (_folder == _Folder.chats) _settingsButton(k),
        // Kevin: one tap opens the talk with him, like the
        // Gemini button in Google's texting app.
        if (_k != null && _folder == _Folder.chats)
          IconButton(
            tooltip: switch (_kevin) {
              KevinState.away => 'Kevin (away from home)',
              KevinState.signedOut => 'Kevin (sign in)',
              _ => 'Kevin',
            },
            onPressed: _openKevin,
            iconSize: 44,
            padding: const EdgeInsets.all(4),
            icon: KevinMark(
              size: 44,
              away: _kevin == KevinState.away || _kevin == KevinState.signedOut,
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final all = _threads;
    final shown = all == null
        ? null
        : filterThreads(all, _query, found: _foundTexts);
    final every = shown == null
        ? null
        : chatRows(
            withPinOrder(shown, _pinOrder),
            secureWithPinOrder(_secureChats, _pinOrder),
            _query,
            found: _foundSecure,
          );
    final rows = every == null
        ? null
        : [
            for (final c in every)
              if (_folderOf(c) == _folder) c,
          ];
    // From the rows on the screen, so a chat that went away meanwhile is not
    // changed or counted.
    final selected = [
      for (final chat in rows ?? const <Object>[])
        if (_selectedKeys.contains(archiveKey(chat))) chat,
    ];
    final selecting = selected.isNotEmpty;
    // Pins can be dragged into a new order, but not while a search hides
    // some of them, or while the person selects chats. Archived chats are
    // never pinned.
    final pins =
        rows == null ||
            selecting ||
            _folder != _Folder.chats ||
            _query.trim().isNotEmpty
        ? const <Object>[]
        : rows.takeWhile(isPinned).toList();
    final archivedCount = _folder != _Folder.chats || every == null
        ? 0
        : every.where((c) => _folderOf(c) == _Folder.archived).length;
    final now = (widget.now ?? DateTime.now)();
    Widget swipe(Object chat, Widget row) {
      // Spam leaves its folder only with "Not spam", never with a swipe.
      if (_folder == _Folder.spam || selecting) return row;
      final back = _folder == _Folder.archived;
      Widget side(Alignment a) => Container(
        color: k.coralDeep,
        alignment: a,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Icon(
          back ? Icons.unarchive_outlined : Icons.archive_outlined,
          color: Colors.white,
        ),
      );
      return Dismissible(
        key: ValueKey('${archiveKey(chat)} $back'),
        background: side(Alignment.centerLeft),
        secondaryBackground: side(Alignment.centerRight),
        onDismissed: (_) => _setArchived(chat, !back),
        child: row,
      );
    }

    // [holdDrags]: the row is in the part of the list that can be dragged.
    Widget chatRow(Object chat, {bool holdDrags = false}) {
      final isSelected = selecting ? selected.contains(chat) : null;
      void toggle() => _toggleSelected(chat);
      if (chat is SecureChat) {
        return swipe(
          chat,
          _SecureRow(
            chat: chat,
            now: now,
            onTap: selecting
                ? toggle
                : () => _openSecure(chat, search: _searchInSecure(chat)),
            onHold: selecting ? toggle : () => _secureMenu(chat),
            holdDrags: holdDrags,
            selected: isSelected,
            snoozed: _isSnoozed(chat),
          ),
        );
      }
      final t = chat as ChatThread;
      return swipe(
        t,
        _Row(
          thread: t,
          now: now,
          onTap: selecting
              ? toggle
              : () => _open(
                  t.id,
                  t.title,
                  t.addresses,
                  names: t.names,
                  search: _searchInTexts(t),
                ),
          onHold: selecting ? toggle : () => _menu(t),
          holdDrags: holdDrags,
          selected: isSelected,
          snoozed: _isSnoozed(t),
          spam: _isSpam(t),
        ),
      );
    }

    return PopScope(
      canPop: _folder == _Folder.chats && !selecting,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (selecting) return _stopSelecting();
        setState(() => _folder = _Folder.chats);
      },
      child: Scaffold(
        floatingActionButton: _folder != _Folder.chats || selecting
            ? null
            : FloatingActionButton.extended(
                onPressed: _new,
                backgroundColor: k.coralDeep,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
                icon: const Icon(Icons.add),
                label: const Text(
                  'New text',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 12, 8),
                child: selecting
                    ? SelectionBar(
                        count: selected.length,
                        actions: _selectionActions(selected),
                        onClose: _stopSelecting,
                      )
                    : _titleRow(k),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: TextField(
                  // A new search would hide chats that are selected.
                  enabled: !selecting,
                  onChanged: _search,
                  textInputAction: TextInputAction.search,
                  style: TextStyle(fontSize: 16, color: k.ink),
                  decoration: InputDecoration(
                    hintText: 'Search chats',
                    hintStyle: TextStyle(color: k.soft),
                    prefixIcon: Icon(Icons.search, color: k.soft),
                    filled: true,
                    fillColor: k.card,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(99),
                      borderSide: BorderSide(color: k.edge),
                    ),
                    disabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(99),
                      borderSide: BorderSide(color: k.edge),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(99),
                      borderSide: BorderSide(color: k.coralText, width: 2),
                    ),
                  ),
                ),
              ),
              if (_folder == _Folder.chats &&
                  widget.secure != null &&
                  _secureState == SecureState.signedOut)
                _Card(
                  words: 'Secure chat is off. Turn it on to chat through your home server.',
                  button: 'Turn on',
                  onTap: _turnOnSecure,
                ),
              if (_folder == _Folder.chats && _waiting > 0)
                _Card(
                  words: _waiting == 1
                      ? 'A picture text did not arrive yet. The phone could not fetch it.'
                      : '$_waiting picture texts did not arrive yet. The phone could not fetch them.',
                  button: _fetching ? 'Trying' : 'Try again',
                  onTap: _fetching ? null : _fetchWaiting,
                ),
              if (_folder == _Folder.chats && !_knowsOwnNumber)
                _Card(
                  words: 'Group texts need your phone number.',
                  button: 'Add my number',
                  onTap: _askOwnNumber,
                ),
              Expanded(
                child: _error != null
                    ? _Note(_error!)
                    : rows == null
                    ? const Center(child: CircularProgressIndicator())
                    : rows.isEmpty && archivedCount == 0
                    ? _Note(
                        _searching && !_more ? 'Looking' : _emptyWords(all!),
                      )
                    : Listener(
                        // How far the finger went since it touched down: a
                        // hold that ends near where it began opens the menu,
                        // even after a drag away and back.
                        onPointerDown: (e) {
                          _downAt = e.position;
                          _wentFar = false;
                        },
                        onPointerMove: (e) {
                          final at = _downAt;
                          if (at != null && (e.position - at).distance > 24) {
                            _wentFar = true;
                          }
                        },
                        child: CustomScrollView(
                          slivers: [
                            // Only the pins can be moved (and only they get
                            // the screen reader's move actions).
                            SliverReorderableList(
                              itemCount: pins.length,
                              proxyDecorator: (child, _, _) => Material(
                                elevation: 6,
                                color: Theme.of(context)
                                    .scaffoldBackgroundColor,
                                child: child,
                              ),
                              onReorderStart: (i) => _dragFrom = i,
                              onReorderEnd: (_) {
                                final from = _dragFrom;
                                _dragFrom = null;
                                if (from != null &&
                                    from < pins.length &&
                                    !_wentFar) {
                                  final chat = pins[from];
                                  if (chat is SecureChat) {
                                    _secureMenu(chat);
                                  } else {
                                    _menu(chat as ChatThread);
                                  }
                                }
                              },
                              onReorderItem: (from, to) =>
                                  _movePin(pins, from, to),
                              itemBuilder: (_, i) {
                                final chat = pins[i];
                                return ReorderableDelayedDragStartListener(
                                  key: ValueKey('drag ${archiveKey(chat)}'),
                                  index: i,
                                  child: chatRow(chat, holdDrags: true),
                                );
                              },
                            ),
                            SliverPadding(
                              padding: const EdgeInsets.only(bottom: 96),
                              sliver: SliverList.builder(
                                itemCount:
                                    rows.length -
                                    pins.length +
                                    (archivedCount > 0 ? 1 : 0) +
                                    (_more ? 1 : 0),
                                itemBuilder: (_, j) {
                                  final i = j + pins.length;
                                  if (i == rows.length && archivedCount > 0) {
                                    return ListTile(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 20,
                                          ),
                                      leading: Icon(
                                        Icons.archive_outlined,
                                        color: k.soft,
                                      ),
                                      title: Text(
                                        'Archived ($archivedCount)',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: k.ink,
                                        ),
                                      ),
                                      onTap: selecting
                                          ? null
                                          : () => setState(
                                              () => _folder = _Folder.archived,
                                            ),
                                    );
                                  }
                                  if (i >= rows.length) {
                                    return Padding(
                                      padding: const EdgeInsets.all(16),
                                      child: Center(
                                        child: Text(
                                          'Loading older chats',
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: k.soft,
                                          ),
                                        ),
                                      ),
                                    );
                                  }
                                  return chatRow(rows[i]);
                                },
                              ),
                            ),
                          ],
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

/// A soft card above the chats: one thing the person should know, and one
/// button for it.
class _Card extends StatelessWidget {
  const _Card({required this.words, required this.button, required this.onTap});
  final String words, button;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: k.chip,
        border: Border.all(color: k.peachEdge),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              words,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: k.ink,
              ),
            ),
          ),
          TextButton(
            onPressed: onTap,
            style: TextButton.styleFrom(
              foregroundColor: k.chipInk,
              minimumSize: const Size(48, 44),
              textStyle: const TextStyle(
                fontFamily: 'Nunito',
                fontSize: 14,
                fontWeight: FontWeight.w800,
              ),
            ),
            child: Text(button),
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
    child: Text(
      text,
      style: TextStyle(fontSize: 16, color: KevinColors.of(context).soft),
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.thread,
    required this.now,
    required this.onTap,
    required this.onHold,
    this.holdDrags = false,
    this.spam = false,
    this.selected,
    this.snoozed = false,
  });
  final ChatThread thread;
  final DateTime now;
  final VoidCallback onTap;

  /// Snoozed: a small clock next to the name.
  final bool snoozed;

  /// Kevin, or the person, said this chat is spam: an orange spam badge.
  final bool spam;

  /// The person selects chats, and this one is selected or not. Null: they
  /// do not select now.
  final bool? selected;

  /// Press and hold: the menu with Pin, Archive, Delete and more.
  final VoidCallback onHold;

  /// A pinned row: press and hold picks it up to drag it. The list opens
  /// the menu if it is let go in the same place.
  final bool holdDrags;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final unread = thread.unread > 0;
    final when = listWhen(thread.date, now);
    return Semantics(
      button: true,
      label:
          '${thread.title}. ${spam ? 'Spam. ' : ''}'
          '${thread.pinned ? 'Pinned. ' : ''}'
          '${snoozed ? 'Snoozed. ' : ''}'
          '${unread ? '${thread.unread} new. ' : ''}'
          '${thread.snippet}. $when',
      excludeSemantics: true,
      onTap: onTap,
      onLongPress: onHold,
      selected: selected,
      onLongPressHint: selected == null ? 'more choices' : null,
      child: InkWell(
        onTap: onTap,
        onLongPress: holdDrags ? null : onHold,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(
            children: [
              if (selected == true)
                const SelectedMark()
              else
                Avatar(
                  name: thread.title,
                  seed: thread.addresses.isEmpty ? '' : thread.addresses.first,
                  chatKey: archiveKey(thread),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            thread.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: unread
                                  ? FontWeight.w800
                                  : FontWeight.w700,
                              color: k.ink,
                            ),
                          ),
                        ),
                        if (spam) const _SpamBadge(),
                        if (thread.pinned) const _PinMark(),
                        if (snoozed) const SnoozeMark(),
                      ],
                    ),
                    Text(
                      listSnippet(thread.snippet),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: unread ? FontWeight.w700 : FontWeight.w400,
                        color: unread ? k.ink : k.soft,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        when,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: unread
                              ? FontWeight.w700
                              : FontWeight.w400,
                          color: unread ? k.chipInk : k.soft,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (unread)
                    Container(
                      constraints: const BoxConstraints(minWidth: 20),
                      height: 20,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: k.coralDeep,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        '${thread.unread}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    )
                  else
                    const SizedBox(height: 20),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Pin to the top" or "Unpin" in a chat's press and hold menu.
class _PinTile extends StatelessWidget {
  const _PinTile({required this.pinned});
  final bool pinned;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(
      pinned ? Icons.push_pin_outlined : Icons.push_pin,
      color: KevinColors.of(context).ink,
    ),
    title: Text(pinned ? 'Unpin' : 'Pin to the top'),
    onTap: () => Navigator.of(context).pop('pin'),
  );
}

/// One choice in a chat's press and hold menu. The menu closes with [pick].
class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile(this.icon, this.words, this.pick);
  final IconData icon;
  final String words, pick;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon, color: KevinColors.of(context).ink),
    title: Text(words),
    onTap: () => Navigator.of(context).pop(pick),
  );
}

/// The small tilted pin next to a pinned chat's name.
class _PinMark extends StatelessWidget {
  const _PinMark();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 6),
    child: Transform.rotate(
      angle: 0.6,
      child: Icon(
        Icons.push_pin,
        size: 18,
        color: KevinColors.of(context).coralText,
      ),
    ),
  );
}

/// The orange "Spam" badge next to a chat's name.
class _SpamBadge extends StatelessWidget {
  const _SpamBadge();

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(left: 6),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      color: spamOrange,
      borderRadius: BorderRadius.circular(99),
    ),
    child: const Text(
      'Spam',
      style: TextStyle(
        color: Colors.white,
        fontSize: 11,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}

/// One secure or private chat in the list.
class _SecureRow extends StatelessWidget {
  const _SecureRow({
    required this.chat,
    required this.now,
    required this.onTap,
    required this.onHold,
    this.holdDrags = false,
    this.selected,
    this.snoozed = false,
  });
  final SecureChat chat;
  final DateTime now;
  final VoidCallback onTap;

  /// See _Row.snoozed.
  final bool snoozed;

  /// See _Row.selected.
  final bool? selected;

  /// Press and hold: the menu with Pin, Archive and more.
  final VoidCallback onHold;

  /// A pinned row that can be dragged (see _Row.holdDrags).
  final bool holdDrags;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final unread = chat.unread > 0;
    final when = chat.date.millisecondsSinceEpoch == 0
        ? ''
        : listWhen(chat.date, now);
    return Semantics(
      button: true,
      label:
          '${chat.title}. ${chat.private ? 'Private chat' : 'Secure chat'}. '
          '${chat.pinned ? 'Pinned. ' : ''}'
          '${snoozed ? 'Snoozed. ' : ''}'
          '${unread ? '${chat.unread} new. ' : ''}${chat.snippet}. $when',
      excludeSemantics: true,
      onTap: onTap,
      onLongPress: onHold,
      selected: selected,
      onLongPressHint: selected == null ? 'more choices' : null,
      child: InkWell(
        onTap: onTap,
        onLongPress: holdDrags ? null : onHold,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(
            children: [
              if (selected == true)
                const SelectedMark()
              else if (chat.private)
                Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: k.ink,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.lock, color: k.bg, size: 20),
                )
              else
                Avatar(
                  name: chat.people,
                  seed: chat.members.isEmpty ? chat.id : chat.members.first,
                  chatKey: archiveKey(chat),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            chat.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: unread
                                  ? FontWeight.w800
                                  : FontWeight.w700,
                              color: k.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (chat.private)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: k.ink,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              'Private',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: k.bg,
                              ),
                            ),
                          )
                        else
                          Icon(Icons.lock, size: 14, color: k.coralText),
                        if (chat.pinned) const _PinMark(),
                        if (snoozed) const SnoozeMark(),
                      ],
                    ),
                    Text(
                      chat.snippet.isEmpty
                          ? (chat.private ? 'Private chat' : 'Secure chat')
                          : chat.snippet.replaceAll('\n', ' '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: unread ? FontWeight.w700 : FontWeight.w400,
                        color: unread ? k.ink : k.soft,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    when,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: unread ? FontWeight.w700 : FontWeight.w400,
                      color: unread ? k.chipInk : k.soft,
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (unread)
                    Container(
                      constraints: const BoxConstraints(minWidth: 20),
                      height: 20,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: k.coralDeep,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        '${chat.unread}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    )
                  else
                    const SizedBox(height: 20),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
