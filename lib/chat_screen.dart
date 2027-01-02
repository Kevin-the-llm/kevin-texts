// Screen 2: one chat.
import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'chat_colors.dart';
import 'chat_search.dart';
import 'drafts.dart';
import 'emoji_picker.dart';
import 'file_tiles.dart';
import 'group_details.dart';
import 'kevin.dart';
import 'kevin_ask.dart';
import 'kevin_bar.dart';
import 'link_views.dart';
import 'look.dart';
import 'message_actions.dart';
import 'message_details.dart';
import 'parts.dart';
import 'reaction_fix.dart';
import 'reactions.dart';
import 'remember.dart';
import 'scheduled.dart';
import 'sims.dart';
import 'snooze.dart';
import 'spam.dart';
import 'texts.dart';
import 'voice.dart';
import 'web_card.dart';
import 'when.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.api,
    required this.threadId,
    required this.title,
    required this.addresses,
    this.names = const [],
    this.draft,
    this.pictures = const [],
    this.now,
    this.kevin,
    this.kevinButtons = const {'replies', 'write', 'sumup'},
    required this.kind,
    this.kevinOff = false,
    this.search,
    this.startKey,
    this.startTime,
    this.onForward,
  });
  final TextsApi api;

  /// The search this chat was opened from. Null: it was not.
  final ChatSearch? search;

  /// Open at the text with this key (a starred one, or one that Kevin links
  /// to). Null: at the newest.
  final String? startKey;

  /// The time in ms of that text. The phone can give a deleted text's id to a
  /// new one, so the chat opens at the newest when it does not match. Null:
  /// the caller knows that the text is there.
  final int? startTime;

  /// Let the person pick a chat for texts from this one. [kevinOff]: some of
  /// the words may be from a private chat, so Kevin must not read them there.
  final void Function(Launch share, {required bool kevinOff})? onForward;

  /// Kevin, for the Kevin buttons. Null: this app has no Kevin.
  final Kevin? kevin;

  /// Which Kevin buttons show (Settings).
  final Set<String> kevinButtons;

  /// What kind of chat this is. It has no default on purpose: each place
  /// that opens a chat must say it, so a private chat can't be opened as a
  /// plain one by a forgotten line. Kevin has no buttons in a private chat.
  final ChatKind kind;

  /// Kevin is off for this visit, though the chat is a plain one: the words
  /// in the box came from a private chat (the person chose to send them as
  /// a plain text). The yes was for a plain text, not for Kevin.
  final bool kevinOff;
  final int threadId;
  final String title;

  /// The phone numbers in the chat. More than one makes it a group.
  final List<String> addresses;

  /// A name for each number in [addresses], if known.
  final List<String> names;

  /// Words to put in the box, from a "send a text" link.
  final String? draft;

  /// Pictures that wait in the box with [draft]: a share from another app.
  /// The chat owns them from now on (it drops the ones it does not send).
  final List<Picked> pictures;
  final DateTime Function()? now;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  final _box = TextEditingController();
  final _picked = <Picked>[];
  List<TextMessage>? _texts;
  String? _error;
  bool _picking = false;

  /// True only while the phone's picker is on top, not while a video encodes
  /// after it. Leaving the app during the encode must close the chat.
  bool _inPicker = false;
  StreamSubscription<void>? _changes;

  bool get _group => widget.addresses.length > 1;
  bool get _canSend => widget.addresses.isNotEmpty;

  /// The name the person gave this group, as the phone last told it.
  String? _groupName;
  bool _knowsName = false;

  /// The title: the chat's name, or its people. Until the phone told the
  /// name, the title this screen was opened with.
  String get _title {
    final people = widget.names.join(', ');
    final t = !_knowsName || (_groupName == null && people.isEmpty)
        ? widget.title
        : _groupName ?? people;
    return t.isEmpty ? 'No number' : t;
  }

  /// A chat's name is read from the phone, so it is right from each place
  /// that opens a chat (the list, a notification, a new text, a widget).
  Future<void> _loadGroupName() async {
    if (!_canRename) return;
    try {
      final name = await widget.api.groupName(widget.threadId);
      if (!mounted) return;
      setState(() {
        _groupName = name;
        _knowsName = true;
      });
    } catch (_) {
      // The title stays as it was.
    }
  }

  bool get _hasDetails => widget.kind == ChatKind.plain && _group;

  /// Any plain text chat can have a name of its own, groups or not.
  bool get _canRename =>
      widget.kind == ChatKind.plain && widget.addresses.isNotEmpty;

  /// The name at the top: a group opens Group details, a chat with one
  /// person asks for a name right away.
  void _tapTitle() {
    if (_hasDetails) {
      _details();
      return;
    }
    _renameOneOnOne();
  }

  /// Name a chat with one person. Only this phone knows the name.
  Future<void> _renameOneOnOne() async {
    final typed = await showDialog<String>(
      context: context,
      builder: (_) => ChatNameDialog(
        name: _groupName ?? '',
        label: 'Chat name',
        helper:
            'Only you see this name. Leave it empty to show the '
            'contact\'s name.',
      ),
    );
    if (typed == null || !mounted) return;
    final clean = typed.trim();
    try {
      final saved = await widget.api.setGroupName(
        widget.threadId,
        clean.isEmpty ? null : clean,
      );
      if (!mounted) return;
      setState(() {
        _groupName = saved;
        _knowsName = true;
      });
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The name was not saved. Try again.')),
      );
    }
  }

  /// When this chat's snooze ends (see TextsApi.snoozes). Null: it is not
  /// snoozed.
  int? _snoozedUntil;

  DateTime _now() => (widget.now ?? DateTime.now)();

  Future<void> _loadSnooze() async {
    try {
      final snoozes = await widget.api.snoozes();
      if (!mounted) return;
      setState(() => _snoozedUntil = snoozes['t:${widget.threadId}']);
    } catch (_) {
      // The menu offers to snooze.
    }
  }

  Future<void> _changeSnooze() async {
    final until = await changeSnooze(
      context,
      widget.api,
      key: 't:${widget.threadId}',
      until: _snoozedUntil,
      now: _now,
      say: _say,
    );
    if (mounted) setState(() => _snoozedUntil = until);
  }

  PopupMenuItem<String> _snoozeItem() => PopupMenuItem(
    value: 'snooze',
    child: SnoozeTile(
      until: _snoozedUntil,
      now: _now(),
      contentPadding: EdgeInsets.zero,
    ),
  );

  Future<void> _details() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GroupDetailsScreen(
          api: widget.api,
          threadId: widget.threadId,
          name: _groupName,
          addresses: widget.addresses,
          names: widget.names,
        ),
      ),
    );
    if (mounted) _loadGroupName();
  }

  String get _draftKey => 't:${widget.threadId}';

  /// The chat's key in the archive and among the colors.
  String get _chatKey => 't:${widget.threadId}';

  /// The color the person picked for this chat. Null: the app's own.
  ChatColor? get _color => chatColors.value[_chatKey];

  void _colorChanged() {
    if (mounted) setState(() {});
  }

  /// The words and pictures not sent yet. The pictures are now the
  /// caller's: this screen no longer drops them when it closes.
  /// (A method: two tear-offs of it from one screen are equal.)
  UnsentDraft _takeUnsent() {
    _draft?.handOver();
    final draft = UnsentDraft(_box.text, List.of(_picked));
    _picked.clear();
    return draft;
  }

  /// Keeps the typed words. Null when they are from a private chat: kept
  /// here, a Kevin button could read them on a later visit.
  DraftKeeper? _draft;

  @override
  void initState() {
    super.initState();
    _box.text = widget.draft ?? '';
    if (!widget.kevinOff) {
      _draft = DraftKeeper(widget.api, _draftKey, _box)..start();
    }
    _picked.addAll(widget.pictures);
    openDrafts[_draftKey] = _takeUnsent;
    _box.addListener(() => setState(() {}));
    WidgetsBinding.instance.addObserver(this);
    _changes = widget.api.changes.listen((_) => _load(), onError: (_) {});
    if (widget.kind == ChatKind.private) _hide(true);
    SpamScan.thinking.addListener(_spamThinks);
    chatColors.addListener(_colorChanged);
    loadChatColors(widget.api);
    _onScreen(true);
    _openChat();
    _loadGroupName();
    _loadSnooze();
    _loadPrivateMarks();
    _loadSpamFolderMark();
    _loadMemory();
    _loadSims();
  }

  /// The phone's SIMs and this chat's. Null: not read yet.
  ChatSims? _sims;

  Future<void> _loadSims() async {
    try {
      final sims = await widget.api.chatSims(widget.threadId);
      if (mounted) setState(() => _sims = sims);
    } catch (_) {
      // The phone then picks the SIM, as with no choice.
    }
  }

  /// Ask which SIM this chat uses. False: the person chose none.
  Future<bool> _chooseSim(ChatSims sims) async {
    if (!mounted) return false;
    final simId = await askSim(context, sims);
    if (simId == null) return false;
    try {
      await widget.api.chooseSim(widget.threadId, simId);
    } catch (_) {
      _say('The SIM was not changed. Try again.');
      return false;
    }
    await _loadSims();
    return true;
  }

  /// False: the phone needs to know which SIM, and the person chose none.
  Future<bool> _hasSim() async {
    final sims = _sims;
    if (sims == null || !sims.hasChoice || sims.current != null) return true;
    return _chooseSim(sims);
  }

  /// Whether Kevin remembers this chat. Null: his memory is off, or this chat
  /// can't have it, or the choice in Settings leaves it out. Then the menu
  /// does not offer it.
  bool? _isRemembered;

  Future<void> _loadMemory() async {
    if (widget.kind != ChatKind.plain || !_kevinHere) return;
    try {
      final isMemoryOn = await widget.api.setting(memorySinceSetting) != null;
      final isRemembered = await remembersChat(
        widget.api,
        widget.threadId,
        widget.addresses,
        widget.names,
      );
      if (!mounted || !isMemoryOn) return;
      setState(() => _isRemembered = isRemembered);
    } catch (_) {}
  }

  /// "Kevin remembers this chat" in the menu. Turning it on asks first.
  Future<void> _switchMemory() async {
    final turnOn = _isRemembered != true;
    if (turnOn && !await _agreesToMemory()) return;
    try {
      await changeChatMemory(widget.api, widget.threadId, turnOn);
    } catch (_) {
      return _say('That did not save. Try again.');
    }
    if (!mounted) return;
    setState(() => _isRemembered = turnOn);
    _say(
      turnOn
          ? 'Kevin remembers new texts in this chat.'
          : 'Kevin gets no new texts from this chat.',
    );
  }

  Future<bool> _agreesToMemory() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Let Kevin remember this chat?'),
        content: const Text(
          'Kevin reads the new texts in this chat by himself, also when the '
          'app is closed, and can remind you of what they say. Texts from '
          'before now never go to him. What he wants to remember waits for '
          'your yes in the Kevin app.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Let him'),
          ),
        ],
      ),
    );
    return yes == true && mounted;
  }

  void _pickColor() => askChatColor(context, widget.api, _chatKey);

  static const _colorMenu = PopupMenuItem(
    value: 'color',
    child: ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(Icons.palette_outlined),
      title: Text('Change color'),
    ),
  );

  /// The menu's line for Kevin's memory. A list: it is not always there.
  List<PopupMenuEntry<String>> _memoryMenu() {
    final isRemembered = _isRemembered;
    if (isRemembered == null) return const [];
    return [
      PopupMenuItem(
        value: 'memory',
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.psychology_outlined),
          title: const Text('Kevin remembers this chat'),
          trailing: isRemembered ? const Icon(Icons.check) : null,
        ),
      ),
    ];
  }

  /// The chat's spam mark, read on open, for the "Not spam" card of a chat
  /// in "Spam & blocked". Not the same as [_spam]: that needs Kevin.
  String? _spamFolderMark;

  Future<void> _loadSpamFolderMark() async {
    if (widget.kind != ChatKind.plain) return;
    try {
      final mark = await widget.api.setting(spamKey(widget.threadId));
      if (mounted) setState(() => _spamFolderMark = mark);
    } catch (_) {}
  }

  /// "Not spam" on the card: the chat goes back to the chats and stays
  /// open. The number is unblocked if "Mark as spam" blocked it.
  Future<void> _notSpam() async {
    final number = widget.addresses.first;
    var unblocked = false;
    try {
      unblocked = await takeOutOfSpam(widget.api, widget.threadId, number);
    } catch (_) {
      return _say('That did not save. Try again.');
    }
    if (mounted) setState(() => _spamFolderMark = 'fine');
    if (_spam?.mayScan == true) _spamSaved('fine');
    if (unblocked) {
      _say('Moved to your chats. $number is unblocked.');
    } else {
      _say('Moved to your chats.');
    }
  }

  /// Marks of the texts sent here from a private chat. Null until read:
  /// then Kevin gets nothing from this chat, also when the read fails.
  Set<String>? _privateMarks;

  Future<void> _loadPrivateMarks() async {
    try {
      final saved = await widget.api.setting(privateTextsKey(widget.threadId));
      if (mounted) setState(() => _privateMarks = readPrivateMarks(saved));
    } catch (_) {}
  }

  /// The person sends [body] here as a plain text from a private chat: Kevin
  /// must never read it, also on later visits. Saved BEFORE the send, and
  /// false if it could not be saved: then the text does not go out.
  Future<bool> _rememberPrivate(String body) async {
    final key = privateTextsKey(widget.threadId);
    try {
      final saved = addPrivateMark(await widget.api.setting(key), body);
      await widget.api.setSetting(key, saved);
      _privateMarks = readPrivateMarks(saved);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _spamThinks() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _changes?.cancel();
    SpamScan.thinking.removeListener(_spamThinks);
    chatColors.removeListener(_colorChanged);
    if (widget.kind == ChatKind.private) _hide(false);
    _onScreen(false);
    // A newer screen of the same chat may have taken the key already.
    if (openDrafts[_draftKey] == _takeUnsent) openDrafts.remove(_draftKey);
    for (final p in _picked) {
      widget.api.dropPicture(p.token).catchError((_) {});
    }
    // A copy for another app stays no longer than the chat is open.
    widget.api.forgetViewCopies().catchError((_) {});
    widget.api.stopSound().catchError((_) {});
    _draft?.close();
    _box.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final front = state == AppLifecycleState.resumed;
    if (!front) _draft?.save();
    // Choosing a picture opens another app. The chat is still "open".
    if (_inPicker && !front) return;
    if (front) _inPicker = false;
    _onScreen(front);
    if (front) {
      _load();
      // The phone's settings can have another SIM for texts now.
      _loadSims();
    }
  }

  void _hide(bool on) => on
      ? ScreenHide.hold(widget.api.setSecure)
      : ScreenHide.release(widget.api.setSecure);

  /// The chat screen that is on top. A new chat screen starts before the
  /// old one is taken away, so the old one must not clear the new one's mark.
  static _ChatScreenState? _top;

  bool _front = true;
  void _onScreen(bool on) {
    _front = on;
    if (on) {
      _top = this;
    } else if (identical(_top, this)) {
      _top = null;
    } else {
      return;
    }
    widget.api.setOpenThread(on ? widget.threadId : null).catchError((_) {});
  }

  /// The searched words in this chat, while the bar for them shows.
  FoundTexts? _found;

  /// The text the chat was opened at, until the person goes to the newest.
  late String? _startKey = widget.startKey;

  /// The text the list is moved to. Null: the newest one.
  String? get _targetKey => _found?.currentKey ?? _startKey;

  /// How many of the newest texts are read. A search can need more.
  int _textLimit = _usualTextLimit;
  static const _usualTextLimit = 200;

  /// As TextStore.MAX_TEXTS on the phone.
  static const _mostTexts = 20000;

  /// Read the texts. From a search: look up its matches first, so the chat
  /// does not show its newest texts for a moment and then jump.
  Future<void> _openChat() async {
    final search = widget.search;
    if (search != null) _found = await _findTexts(search);
    if (mounted) await _load();
  }

  Future<FoundTexts?> _findTexts(ChatSearch search) async {
    try {
      final matches = await widget.api.textsWithWords(
        widget.threadId,
        search.words,
      );
      await _loadLinks();
      final keys = [
        for (final text in matches.reversed)
          if (!_isHiddenReaction(text)) text.key,
      ];
      if (keys.isEmpty) return null;
      return FoundTexts(
        search.words,
        keys,
        position: search.startsAtMatch ? 0 : null,
      );
    } catch (_) {
      // The chat still opens, at its newest text.
      return null;
    }
  }

  /// "Liked “…”" quotes the searched words but shows as an emoji, so there
  /// is no text to go to.
  bool _isHiddenReaction(TextMessage text) =>
      _links.containsKey(fixedLinkKey(text)) ||
      parseReaction(text.body) != null;

  /// The chat's texts, far enough back to have the one named [key] in them.
  Future<List<TextMessage>> _readTexts(String? key) async {
    while (true) {
      final texts = await widget.api.messages(
        widget.threadId,
        limit: _textLimit,
      );
      final hasKey = key == null || texts.any((text) => text.key == key);
      final isAll = texts.length < _textLimit || _textLimit >= _mostTexts;
      if (hasKey || isAll) return texts;
      _textLimit = min(_textLimit * 4, _mostTexts);
    }
  }

  /// An arrow in the search bar: go to another match.
  Future<void> _goToMatch(FoundTexts next) async {
    final before = _found;
    final List<TextMessage> texts;
    try {
      texts = await _readTexts(next.currentKey);
    } catch (_) {
      return _say('The app could not read this chat.');
    }
    // The person closed the search or tapped an arrow again meanwhile.
    if (!mounted || _found != before) return;
    setState(() {
      _texts = texts;
      _found = next;
    });
  }

  /// Back to the newest texts.
  void _closeSearch() => setState(() {
    _found = null;
    _startKey = null;
    _textLimit = _usualTextLimit;
  });

  Future<void> _load() async {
    final key = _targetKey;
    try {
      final texts = await _readTexts(key);
      // An arrow moved the search meanwhile: these may not reach its text.
      if (mounted && key != _targetKey) return await _load();
      await _loadLinks();
      await _loadStars();
      if (!mounted) return;
      setState(() {
        _texts = texts;
        if (_startKey != null && !_hasStartText(texts)) {
          _startKey = null;
          _textLimit = _usualTextLimit;
        }
        _error = null;
        // A picked text can be gone: deleted, or now shown as a reaction.
        final shownKeys = {for (final text in _shownTexts()) text.key};
        _pickedKeys.retainAll(shownKeys);
      });
      // The person sees the chat, so its texts are read.
      if (_front) await widget.api.markRead(widget.threadId);
      if (!_spamLooked) {
        _spamLooked = true;
        _lookForSpam(texts);
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'The app could not read this chat.');
    }
  }

  /// Whether the text to start at is in [texts], at the time it should have.
  bool _hasStartText(List<TextMessage> texts) {
    final time = widget.startTime;
    if (time == null) return true;
    return texts.any(
      (text) =>
          text.key == _startKey && text.date.millisecondsSinceEpoch == time,
    );
  }

  /// The texts with a star: key to time (see TextsApi.stars).
  Map<String, int> _stars = const {};

  bool _hasStar(TextMessage text) =>
      _stars[text.key] == text.date.millisecondsSinceEpoch;

  Future<void> _loadStars() async {
    try {
      final stars = await widget.api.stars(widget.threadId);
      if (mounted) setState(() => _stars = stars);
    } catch (_) {
      // The chat shows without its stars.
    }
  }

  /// The keys of the texts the person picked. Not empty: a tap on a text
  /// picks it, and the top bar has what to do with them.
  final _pickedKeys = <String>{};
  bool get _isPicking => _pickedKeys.isNotEmpty;

  List<TextMessage> _shownTexts() => _applied(_texts ?? const []).$1;

  /// The picked texts, oldest first.
  List<TextMessage> _pickedTexts() => [
    for (final text in _shownTexts())
      if (_pickedKeys.contains(text.key)) text,
  ];

  void _switchPicked(TextMessage text) => setState(() {
    if (!_pickedKeys.remove(text.key)) _pickedKeys.add(text.key);
  });

  void _stopPicking() {
    if (mounted) setState(_pickedKeys.clear);
  }

  /// Give [texts] a star, or take the stars away when all of them have one.
  Future<void> _switchStars(List<TextMessage> texts) async {
    final turnOn = !texts.every(_hasStar);
    try {
      for (final text in texts) {
        await widget.api.setStar(text, turnOn);
      }
    } catch (_) {
      _say('That did not save. Try again.');
    }
    await _loadStars();
    _stopPicking();
  }

  Future<void> _copyTexts(List<TextMessage> texts) async {
    await Clipboard.setData(ClipboardData(text: wordsOfTexts(texts)));
    _say('Text copied.');
    _stopPicking();
  }

  Future<void> _saveMedia(List<TextMessage> texts) async {
    _stopPicking();
    _say(await saveToGallery(widget.api, mediaOfTexts(texts)));
  }

  /// Delete [texts] and the reactions on them, after a yes.
  Future<void> _deleteTexts(List<TextMessage> texts) async {
    if (!await askToDeleteTexts(context, texts.length) || !mounted) return;
    final keys = {for (final text in texts) text.key};
    final reactions = reactionsOnTexts(_texts ?? const [], _links, keys);
    var chatIsGone = false;
    try {
      chatIsGone = await widget.api.deleteTexts(widget.threadId, [
        ...texts,
        ...reactions,
      ]);
    } catch (_) {
      _say('Not everything was deleted. Try again.');
    }
    _stopPicking();
    if (!mounted) return;
    // Looking for a text that is gone would read the whole chat.
    if (keys.contains(_targetKey)) _closeSearch();
    // The phone gives a new text here another chat id, so this screen would
    // not show it. Words in the box are kept by staying open.
    final hasUnsent = _box.text.trim().isNotEmpty || _picked.isNotEmpty;
    // In a bubble there is no screen under this one.
    if (chatIsGone && !hasUnsent && Navigator.of(context).canPop()) {
      Navigator.of(context).pop(true);
      return;
    }
    await _load();
  }

  /// A text with words, a picture or a video can go to another chat.
  bool _canForward(List<TextMessage> texts) =>
      widget.onForward != null &&
      (wordsOfTexts(texts).isNotEmpty || mediaOfTexts(texts).isNotEmpty);

  /// Forward [texts] as one text: their words, and what fits of their
  /// pictures. Nothing is sent until the person taps Send in the other chat.
  Future<void> _forward(List<TextMessage> texts) async {
    final media = mediaOfTexts(texts);
    var ready = const Launch(share: true);
    if (media.isNotEmpty) {
      // Started here, not in the builder: that can run more than once.
      final work = widget.api.forwardMedia(
        pictures: [
          for (final part in media)
            if (part.isImage) part.id,
        ],
        videos: [
          for (final part in media)
            if (part.isVideo) part.id,
        ],
      );
      final answer = await showDialog<Launch>(
        context: context,
        barrierDismissible: false,
        builder: (_) => GettingReadyDialog(api: widget.api, work: work),
      );
      if (answer == null) return;
      ready = answer;
    }
    final allParts = texts.expand((text) => text.parts).length;
    final share = Launch(
      share: true,
      body: wordsOfTexts(texts),
      pictures: ready.pictures,
      videos: ready.videos,
      alone: ready.alone,
      more: ready.more,
      tooLong: ready.tooLong,
      // Other files, such as contact cards, can't be sent yet.
      failed: ready.failed + allParts - media.length,
    );
    if (!mounted) return;
    _stopPicking();
    widget.onForward?.call(
      share,
      kevinOff: widget.kevinOff || texts.any(_mayBePrivate),
    );
  }

  /// The top bar while texts are picked.
  PickedTextsBar _pickedTextsBar() {
    final texts = _pickedTexts();
    final hasWords = wordsOfTexts(texts).isNotEmpty;
    final hasMedia = mediaOfTexts(texts).isNotEmpty;
    return PickedTextsBar(
      count: texts.length,
      allStarred: texts.every(_hasStar),
      onClose: _stopPicking,
      onStar: () => _switchStars(texts),
      onDelete: () => _deleteTexts(texts),
      onCopy: hasWords ? () => _copyTexts(texts) : null,
      onSave: hasMedia ? () => _saveMedia(texts) : null,
      onForward: _canForward(texts) ? () => _forward(texts) : null,
    );
  }

  /// Press and hold a text: react with an emoji, or pick what to do with the
  /// text. [marks] are the reactions on it.
  Future<void> _hold(TextMessage t, List<ReactionMark> marks) async {
    final hasWords = t.body.trim().isNotEmpty;
    final k = KevinColors.of(context);
    final media = mediaOfTexts([t]);
    final pick = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: k.card,
      // As tall as its lines need: half a screen would hide the last ones.
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (context) => SafeArea(
        // A phone on its side has no room for all of it at once.
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasWords) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
                  // One row, as in Google Messages.
                  child: Row(
                    children: [
                      for (final e in reactionEmoji)
                        Expanded(
                          child: IconButton(
                            tooltip: 'React with $e',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minHeight: 52),
                            onPressed: () => Navigator.of(context).pop(e),
                            icon: FittedBox(
                              child: Text(
                                e,
                                style: const TextStyle(fontSize: 28),
                              ),
                            ),
                          ),
                        ),
                      Expanded(
                        child: IconButton(
                          tooltip: 'More emoji',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minHeight: 52),
                          onPressed: () =>
                              Navigator.of(context).pop('more emoji'),
                          icon: Icon(
                            Icons.add_reaction_outlined,
                            size: 28,
                            color: k.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_canSend)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(
                      'A reaction goes out as a short text. Google Messages '
                      'and iPhones show it as an emoji on this text.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: k.soft),
                    ),
                  ),
                ListTile(
                  leading: Icon(Icons.copy, color: k.ink),
                  title: const Text('Copy text'),
                  onTap: () => Navigator.of(context).pop('copy'),
                ),
              ],
              if (_canForward([t]))
                ListTile(
                  leading: Icon(Icons.forward_outlined, color: k.ink),
                  title: const Text('Forward'),
                  onTap: () => Navigator.of(context).pop('forward'),
                ),
              if (media.isNotEmpty)
                ListTile(
                  leading: Icon(Icons.download_outlined, color: k.ink),
                  title: Text(saveLabel(media)),
                  onTap: () => Navigator.of(context).pop('save'),
                ),
              ListTile(
                leading: Icon(
                  _hasStar(t) ? Icons.star : Icons.star_border,
                  color: k.ink,
                ),
                title: Text(_hasStar(t) ? 'Remove star' : 'Star'),
                onTap: () => Navigator.of(context).pop('star'),
              ),
              if (looksLikeReaction(t.body))
                ListTile(
                  leading: Icon(Icons.add_reaction_outlined, color: k.chipInk),
                  title: const Text('This is a reaction'),
                  subtitle: const Text('Show it as an emoji on its text'),
                  onTap: () => Navigator.of(context).pop('fix'),
                ),
              ListTile(
                leading: Icon(Icons.info_outline, color: k.ink),
                title: const Text('Details'),
                onTap: () => Navigator.of(context).pop('details'),
              ),
              ListTile(
                leading: Icon(Icons.checklist, color: k.ink),
                title: const Text('Select more'),
                onTap: () => Navigator.of(context).pop('select'),
              ),
              ListTile(
                leading: Icon(Icons.delete_outline, color: k.ink),
                title: const Text('Delete'),
                onTap: () => Navigator.of(context).pop('delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (pick == null || !mounted) return;
    if (pick == 'copy') return _copyTexts([t]);
    if (pick == 'forward') return _forward([t]);
    if (pick == 'save') return _saveMedia([t]);
    if (pick == 'star') return _switchStars([t]);
    if (pick == 'select') return _switchPicked(t);
    if (pick == 'delete') return _deleteTexts([t]);
    if (pick == 'fix') return _fix(t);
    if (pick == 'details') return _showDetails(t, marks);
    if (!_canSend) return;
    if (pick == 'more emoji') {
      final emoji = await pickEmoji(context, widget.api);
      // The chat can change while the person looks for an emoji.
      if (emoji == null || !mounted || !_canSend) return;
      return _react(t, emoji);
    }
    return _react(t, pick);
  }

  /// Send [emoji] as a reaction to [t].
  Future<void> _react(TextMessage t, String emoji) async {
    final words = reactionText(emoji, t.body);
    // A reaction quotes the text's words: if they came from a private chat,
    // the reaction is marked too, or Kevin and link-peek could read them.
    final private = widget.kevinOff || _mayBePrivate(t);
    if (private && !await _rememberPrivate(words)) {
      _say('The reaction was not sent. Try again.');
      return;
    }
    // Remember which text it is for, so it always shows on that text.
    final at = DateTime.now().millisecondsSinceEpoch;
    final key = sentLinkKey(words, at);
    await _saveLink(key, ReactionLink(t.key, emoji, at));
    // Not sent: take back only this link.
    if (!await _deliver(words)) _saveLink(key, null);
  }

  Future<void> _showDetails(TextMessage t, List<ReactionMark> marks) =>
      showMessageDetails(
        context,
        textDetails(
          t,
          people: widget.addresses,
          personOf: (number) => personWithNumber(_nameFor(number), number),
          reactions: marks,
          now: (widget.now ?? DateTime.now)(),
        ),
      );

  /// "This is a reaction": the fix screen, then pick its text.
  Future<void> _fix(TextMessage t) async {
    final emoji = await Navigator.of(context).push(
      MaterialPageRoute<String>(
        builder: (_) => ReactionFixScreen(text: t, group: _group),
      ),
    );
    if (emoji == null || !mounted) return;
    setState(() => _fixing = (t, emoji));
  }

  /// Reactions this phone knows for sure (my own, and fixed by hand).
  Map<String, ReactionLink> _links = const {};

  /// "This is a reaction": the text being fixed, and its emoji. While set,
  /// a tap on a text picks it as the one the reaction is for.
  (TextMessage, String)? _fixing;

  Future<void> _loadLinks() async {
    try {
      final raw = await widget.api.reactionLinks(widget.threadId);
      if (!mounted) return;
      setState(
        () => _links = {
          for (final e in raw.entries)
            if (ReactionLink.parse(e.value) != null)
              e.key: ReactionLink.parse(e.value)!,
        },
      );
    } catch (_) {}
  }

  Future<void> _saveLink(String link, ReactionLink? value) async {
    _links = {..._links};
    if (value == null) {
      _links.remove(link);
    } else {
      _links[link] = value;
    }
    // "Undo" can be tapped after the person left the chat: still save it.
    if (mounted) setState(() {});
    try {
      await widget.api.setReactionLink(widget.threadId, link, value?.stored);
    } catch (_) {}
  }

  /// The person tapped the text a reaction is for.
  Future<void> _pickTarget(TextMessage target) async {
    final fixing = _fixing;
    if (fixing == null) return;
    final (reaction, emoji) = fixing;
    setState(() => _fixing = null);
    if (target.key == reaction.key) return;
    final link = fixedLinkKey(reaction);
    final before = _links[link];
    await _saveLink(link, ReactionLink(target.key, emoji));
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text('Fixed. The $emoji shows on that text now.'),
        behavior: SnackBarBehavior.floating,
        margin: chatNoteMargin,
        // A bar with a button stays for good if this is not said.
        persist: false,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => _saveLink(link, before),
        ),
      ),
    );
  }

  bool _spamLooked = false;

  /// Where spam protection stands for this chat. Null: not looked yet.
  SpamResult? _spam;

  /// What Kevin's mark in the top bar shows.
  SpamMark get _spamMark {
    final mark = _spam?.mark ?? SpamMark.none;
    // Kevin thinks about this chat (the chat list can have started it).
    if (SpamScan.thinking.value.contains(widget.threadId) &&
        (mark == SpamMark.none || mark == SpamMark.notScanned)) {
      return SpamMark.thinking;
    }
    return mark;
  }

  /// Spam protection: Kevin makes a best guess about the first texts from a
  /// number that is not a contact. Only when the person turned it on, only
  /// one time for each chat, and never a word to Kevin from a contact, a
  /// group, or a secure or private chat (see spamCheckMayRun). The chat
  /// list can have started the scan before: then this waits for that one.
  Future<void> _lookForSpam(List<TextMessage> texts) async {
    final kevin = widget.kevin;
    if (kevin == null ||
        widget.kevinOff ||
        !spamCheckMayRun(
          kind: widget.kind,
          addresses: widget.addresses,
          names: widget.names,
        )) {
      return;
    }
    final result = await SpamScan.run(
      api: widget.api,
      kevin: kevin,
      threadId: widget.threadId,
      number: widget.addresses.first,
      texts: texts,
    );
    if (!mounted) return;
    setState(() => _spam = result);
  }

  /// Kevin guessed spam and the person did not answer yet: the spam card
  /// stays on the chat until they answer it or reply in the chat.
  bool get _spamAsks => _spam?.mayScan == true && _spam?.saved == 'spam';

  void _spamSaved(String saved) {
    if (mounted) setState(() => _spam = SpamResult(true, saved));
  }

  /// Kevin has a mark in this chat: he is there, and he may read it.
  bool get _kevinHere =>
      widget.kevin != null && !widget.kevinOff && kevinMayRead(widget.kind);

  /// A tap on Kevin's mark: the "Ask Kevin" sheet for this chat. Nothing
  /// goes to Kevin until the person sends a question there.
  void _askKevin() {
    final kevin = widget.kevin;
    if (kevin == null || !_kevinHere) return;
    // Spam protection covers the chat, but Kevin was away: try now. He
    // still gets the first texts only one time.
    final spam = _spam;
    if (spam != null && spam.mayScan && spam.saved == null) {
      _lookForSpam(_texts ?? const []);
    }
    showKevinAsk(
      context,
      kevin: kevin,
      about: _title,
      lines: _linesForKevin,
      onUse: (words) => _useWords(words, replace: false),
      spam: spam,
      onFine: () => _spamChoice(false),
      onSpam: () => _spamChoice(true),
    );
  }

  /// Words from Kevin go in the text box. They are added to what the person
  /// typed; only "Help me write" replaces it: it was made from it.
  void _useWords(String words, {required bool replace}) => setState(() {
    final before = _box.text.trim();
    final all = replace || before.isEmpty ? words : '$before $words';
    _box.text = all;
    _box.selection = TextSelection.collapsed(offset: all.length);
  });

  /// The person's answer to Kevin's spam guess, from the spam card or from
  /// the "Ask Kevin" sheet. Spam: the chat goes to the archive with a spam
  /// badge (not blocked: "Mark as spam" in the menu blocks).
  Future<void> _spamChoice(bool spam) async {
    try {
      await answerSpam(widget.api, widget.threadId, spam: spam);
    } catch (_) {
      return _say('That did not save. Try again.');
    }
    _spamSaved(spam ? 'confirmed' : 'fine');
    if (!spam) return;
    _say('The chat is in Spam & blocked.');
    // True tells the chat list to read the archive again.
    if (mounted) Navigator.of(context).maybePop(true);
  }

  /// The call button: only a plain chat with one number that can be called.
  bool get _canCall =>
      widget.kind == ChatKind.plain &&
      widget.addresses.length == 1 &&
      canBeCalled(widget.addresses.first);

  Future<void> _call() async {
    final opened = await widget.api.openCallApp(widget.addresses.first);
    if (!opened) _say('No app on this phone can make a call.');
  }

  /// "Mark as spam" in the menu: only a plain chat with one number.
  bool get _canMarkSpam =>
      widget.kind == ChatKind.plain && widget.addresses.length == 1;

  /// The person says this chat is spam: the number goes on the phone's block
  /// list and the chat goes to Spam & blocked. Nothing goes to Kevin.
  Future<void> _markSpam() async {
    final number = widget.addresses.first;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.report_outlined),
        title: const Text('Mark as spam?'),
        content: Text(
          'This blocks $number and moves the chat to Spam & blocked. '
          'You can unblock the number in Settings.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Mark as spam'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    var ok = false;
    try {
      ok = await widget.api.block(number);
    } catch (_) {}
    if (!ok) return _say('The phone did not block it. Try again.');
    // At once, before the rest can fail: spam protection must not send
    // this chat to Kevin or offer the block again.
    try {
      await widget.api.setSetting(spamKey(widget.threadId), 'blocked');
      if (_spam?.mayScan == true) _spamSaved('blocked');
    } catch (_) {}
    var archived = false;
    try {
      // The archive first, then the pin (as the chat list does). The key is
      // the chat list's archiveKey for a text chat. The chat is open, so
      // it has no unread texts.
      await widget.api.setArchived('t:${widget.threadId}', 0);
      archived = true;
      await widget.api.setPinned('t:${widget.threadId}', false);
    } catch (_) {}
    _say(
      archived
          ? '$number is blocked. The chat is in Spam & blocked.'
          : '$number is blocked, but the chat did not move to Spam & blocked.',
    );
    // True tells the chat list to read the archive again.
    if (archived && mounted) Navigator.of(context).maybePop(true);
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

  /// False if the phone did not take the text, or no SIM was chosen.
  Future<bool> _deliver(String body, {List<int> pictures = const []}) async {
    if (!await _hasSim()) return false;
    var ok = false;
    try {
      ok = await widget.api.send(
        widget.addresses,
        body,
        pictures: pictures,
        thread: widget.threadId,
      );
    } catch (_) {}
    if (!ok) _say('The phone did not take the text.');
    return ok;
  }

  bool _sending = false;
  Future<void> _send() async {
    final body = _box.text.trim();
    if (_isEmpty || !_canSend || _sending) return;
    final pictures = List.of(_picked);
    if (pictures.any((p) => p.isVoice)) {
      widget.api.stopSound().catchError((_) {});
    }
    setState(() {
      _sending = true;
      _box.clear();
      _picked.clear();
    });
    var ok = true;
    if (widget.kevinOff && body.isNotEmpty) {
      ok = await _rememberPrivate(body);
      if (!ok) _say('The text was not sent. Try again.');
    }
    if (ok) {
      ok = await _deliver(body, pictures: [for (final p in pictures) p.token]);
    }
    if (!mounted) return;
    // A reply means the person knows this number: no spam card any more.
    if (ok && _spamAsks) _spamChoice(false);
    // The new text is at the bottom, so show that end of the chat.
    if (ok && _targetKey != null) _closeSearch();
    setState(() {
      _sending = false;
      // The words and pictures go back if the phone refused them.
      if (!ok) {
        if (_box.text.isEmpty) _box.text = body;
        _picked.insertAll(0, pictures);
      }
    });
  }

  /// Hold Send: pick a time, and the text waits on the phone until then.
  Future<void> _sendLater() async {
    if (widget.kevinOff) {
      // Its private mark (_rememberPrivate) could be dropped before the text
      // goes out, and then Kevin could read it.
      return _say('Words from a private chat can\'t be scheduled.');
    }
    final now = widget.now ?? DateTime.now;
    final sendAt = await askSendTime(context, widget.api, now);
    if (sendAt == null || !mounted || _sending) return;
    // Nobody may be there to choose a SIM when it goes out.
    if (!await _hasSim() || !mounted) return;
    final body = _box.text.trim();
    final pictures = [for (final p in _picked) p.token];
    setState(() => _sending = true);
    var ok = false;
    try {
      ok = await widget.api.scheduleText(
        widget.threadId,
        widget.addresses,
        body,
        sendAt,
        pictures: pictures,
      );
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (!ok) return;
      _box.clear();
      _picked.clear();
    });
    _say(
      ok
          ? 'Scheduled for ${sendWhen(sendAt, now())}.'
          : 'The text was not scheduled. Try again.',
    );
  }

  /// True while one more picture or video can go in this text.
  bool get _canAdd => _picked.length < 5 && !_picked.any((p) => p.goesAlone);

  /// True while the text box has nothing to send.
  bool get _isEmpty => _box.text.trim().isEmpty && _picked.isEmpty;

  /// The longest voice message that fits, while one is being recorded.
  Duration? _longestRecording;
  bool _isStartingRecording = false;

  Future<void> _startRecording() async {
    setState(() => _isStartingRecording = true);
    Duration? longest;
    try {
      longest = await widget.api.startRecording();
      if (longest == null) {
        _say('The phone can\'t record now. Try again after a call.');
      }
    } on MicrophoneNotAllowed {
      _say(
        'To record, let Kevin Texts use the microphone in the phone\'s '
        'settings.',
      );
    } catch (_) {
      _say('That did not work. Try again.');
    }
    final appState = WidgetsBinding.instance.lifecycleState;
    final hasLeft =
        !mounted ||
        appState == AppLifecycleState.hidden ||
        appState == AppLifecycleState.paused;
    if (hasLeft && longest != null) {
      // The person left meanwhile, so nothing would stop the recording.
      widget.api.cancelRecording().catchError((_) {});
      longest = null;
    }
    if (!mounted) return;
    setState(() {
      _isStartingRecording = false;
      _longestRecording = longest;
    });
  }

  /// The recording ended. [voice]: what to send. Null: nothing.
  void _endRecording(Picked? voice) => setState(() {
    _longestRecording = null;
    if (voice != null) _picked.add(voice);
  });

  Future<void> _pick() async {
    if (_picking || !_canAdd) return;
    setState(() => _picking = true);
    _inPicker = true;
    try {
      final p = await widget.api.pickPicture();
      if (p == null || !mounted) return;
      _addPicked(p);
    } on VideoTooLong catch (e) {
      _say(videoTooLongWords(e.seconds));
    } catch (_) {
      _say('That did not work. Try a different picture or video.');
    } finally {
      _inPicker = false;
      if (mounted) setState(() => _picking = false);
    }
  }

  /// Put [p] in the text, or say why it can't go there.
  void _addPicked(Picked p) {
    if (!fitsWith(_picked, p)) {
      widget.api.dropPicture(p.token).catchError((_) {});
      _say('A ${p.kind} goes in a text on its own. Send the pictures first.');
      return;
    }
    setState(() => _picked.add(p));
  }

  /// A GIF or a sticker that the person tapped in the keyboard.
  Future<void> _insertFromKeyboard(KeyboardInsertedContent content) async {
    if (_picking || _isStartingRecording) return _say('Wait a moment.');
    if (!_canAdd) return _say('This text is full. Send it first.');
    setState(() => _picking = true);
    try {
      final bytes = content.data;
      final p = bytes == null ? null : await widget.api.insertPicture(bytes);
      if (!mounted) return;
      if (p == null) return _say('That did not work. Try a different one.');
      _addPicked(p);
    } catch (_) {
      if (mounted) _say('That did not work. Try a different one.');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _drop(Picked p) {
    setState(() => _picked.remove(p));
    if (p.isVoice) widget.api.stopSound().catchError((_) {});
    widget.api.dropPicture(p.token).catchError((_) {});
  }

  /// Failed texts that are being sent again, or were. A text that went out
  /// again stays in here: it can still be on the screen for a moment, and a
  /// second tap must not send it a second time.
  final _resent = <String>{};

  /// Send a failed text again. The failed one goes away only after the
  /// phone took the new one, so the words are never lost.
  Future<void> _retry(TextMessage t) async {
    if (!_canSend || !_resent.add(t.key)) return;
    // The new copy is my newest text: it must keep a private-chat mark.
    if (_mayBePrivate(t) && !await _rememberPrivate(t.body)) {
      _resent.remove(t.key);
      _say('The text was not sent. Try again.');
      return;
    }
    if (!await _deliver(t.body)) {
      _resent.remove(t.key);
      return;
    }
    try {
      await widget.api.deleteMessage(t.id, mms: t.mms);
    } catch (_) {
      // The new text is out. The old failed one stays; that is safe.
    }
  }

  /// The last [count] texts as lines for Kevin. Every path from this chat to
  /// Kevin goes through here, and a private chat gives nothing.
  List<ChatLine> _linesForKevin(int count) {
    if (widget.kevinOff || !kevinMayRead(widget.kind)) return const [];
    final privateMarks = _privateMarks;
    if (privateMarks == null) return const [];
    // The texts as the person sees them (no reaction texts). The window of
    // [count] is cut FIRST, then texts from a private chat are taken out:
    // so the window never reaches older than the kept marks.
    final all = applyReactions(_texts ?? const [], _links).$1;
    final window = all.length > count ? all.sublist(all.length - count) : all;
    final shown = <TextMessage>[];
    for (final t in window) {
      final fromPrivate =
          t.mine && privateMarks.contains(privateTextMark(t.body));
      if (!fromPrivate) shown.add(t);
    }
    return linesForKevin(
      shown,
      count,
      nameOf: (t) => _writer(t) ?? (_group ? t.address : widget.title),
    );
  }

  /// A link in [t] may go to the home server for its place card or website
  /// preview: only the person's own texts and saved contacts' texts, never a private
  /// chat or words that came from one, and never with Kevin off.
  /// [newestMine]: see [_newestMine].
  bool _mayLookUp(TextMessage t, Set<String> newestMine) {
    if (widget.kevin == null || widget.kevinOff) return false;
    if (!kevinMayRead(widget.kind)) return false;
    final marks = _privateMarks;
    if (marks == null) return false;
    if (t.mine) {
      return newestMine.contains(t.key) &&
          !marks.contains(privateTextMark(t.body));
    }
    final from = t.address.isEmpty && widget.addresses.length == 1
        ? widget.addresses.first
        : t.address;
    return _isContact(from);
  }

  /// [t] is mine and may have come from a private chat: it has a mark, it
  /// is older than my newest texts (its mark may be gone), or the marks
  /// could not be read.
  bool _mayBePrivate(TextMessage t) {
    if (!t.mine) return false;
    final marks = _privateMarks;
    if (marks == null) return true;
    if (marks.contains(privateTextMark(t.body))) return true;
    return !_newestMine(_texts ?? const []).contains(t.key);
  }

  /// The keys of my newest [privateTextsKept] texts. Only these can still
  /// have a private-chat mark (older marks are dropped), so an older text
  /// of mine is never looked up: it may have come from a private chat.
  Set<String> _newestMine(List<TextMessage> texts) {
    final keys = <String>{};
    for (final t in texts.reversed) {
      if (keys.length >= privateTextsKept) break;
      if (t.mine) keys.add(t.key);
    }
    return keys;
  }

  /// [number] is in the chat and has a contact's name (not just the number).
  bool _isContact(String number) {
    for (
      var i = 0;
      i < widget.addresses.length && i < widget.names.length;
      i++
    ) {
      if (!sameNumber(widget.addresses[i], number)) continue;
      final name = widget.names[i].trim();
      return name.isNotEmpty && name != widget.addresses[i].trim();
    }
    return false;
  }

  /// In a group, the name of the person who wrote a text.
  String? _writer(TextMessage t) {
    if (!_group || t.mine || t.address.isEmpty) return null;
    return _nameFor(t.address);
  }

  /// The name of the person in this chat with [number], or the number.
  String _nameFor(String number) {
    for (
      var i = 0;
      i < widget.addresses.length && i < widget.names.length;
      i++
    ) {
      if (sameNumber(widget.addresses[i], number)) return widget.names[i];
    }
    return number;
  }

  List<TextMessage>? _appliedTexts;
  Map<String, ReactionLink>? _appliedLinks;
  (List<TextMessage>, Map<String, List<ReactionMark>>) _lastApplied = (
    const [],
    const {},
  );

  /// [applyReactions], once for each read. A search can load thousands of
  /// texts, and the screen builds again with each letter the person types.
  (List<TextMessage>, Map<String, List<ReactionMark>>) _applied(
    List<TextMessage> texts,
  ) {
    final isSame =
        identical(texts, _appliedTexts) && identical(_links, _appliedLinks);
    if (!isSame) {
      _lastApplied = applyReactions(texts, _links);
      _appliedTexts = texts;
      _appliedLinks = _links;
    }
    return _lastApplied;
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final texts = _texts;
    // Reaction texts become small emoji on the text they are for.
    final (shown, marks) = texts == null
        ? (const <TextMessage>[], const <String, List<ReactionMark>>{})
        : _applied(texts);
    final found = _found;
    final foundAt = shown.indexWhere((t) => t.key == _targetKey);
    final newestMine = _newestMine(texts ?? const []);
    // "Delivered" shows under my newest text that the phone company
    // reported as delivered, not under each one.
    String? lastDelivered;
    for (final t in shown.reversed) {
      if (t.mine && t.delivered) {
        lastDelivered = t.key;
        break;
      }
    }
    final now = (widget.now ?? DateTime.now)();
    final title = _title;
    final asPicture = _group || _picked.isNotEmpty;
    final voice = _picked.where((p) => p.isVoice).firstOrNull;
    final longestRecording = _longestRecording;
    final chat = Scaffold(
      appBar: _isPicking ? _pickedTextsBar() : AppBar(
        backgroundColor: k.bg,
        foregroundColor: k.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        // Two lines of words: the bar grows with the person's font size.
        toolbarHeight: MediaQuery.textScalerOf(context).scale(40) + 16,
        shape: Border(bottom: BorderSide(color: k.edge)),
        title: InkWell(
          onTap: _canRename ? _tapTitle : null,
          child: Row(
            children: [
              Avatar(
                name: title,
                seed: widget.addresses.isEmpty ? '' : widget.addresses.first,
                size: 40,
                chatKey: _chatKey,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      _group
                          ? 'Group text, ${widget.addresses.length} people'
                          : 'Text message',
                      style: TextStyle(fontSize: 13, color: k.soft),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          if (_kevinHere)
            IconButton(
              tooltip: switch (_spamMark) {
                SpamMark.thinking => 'Kevin is checking this chat',
                SpamMark.ok => 'Kevin thinks this chat is OK',
                SpamMark.spam => 'Kevin thinks this may be spam',
                _ => 'Ask Kevin about this chat',
              },
              onPressed: _askKevin,
              icon: KevinScanMark(mark: _spamMark),
            ),
          if (_canCall)
            IconButton(
              tooltip: 'Call',
              onPressed: _call,
              icon: const Icon(Icons.call_outlined),
            ),
          if (_hasDetails)
            PopupMenuButton<String>(
              tooltip: 'More',
              icon: const Icon(Icons.more_vert),
              onSelected: (pick) {
                if (pick == 'details') _details();
                if (pick == 'color') _pickColor();
                if (pick == 'snooze') _changeSnooze();
                if (pick == 'memory') _switchMemory();
              },
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'details',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.group_outlined),
                    title: Text('Group details'),
                  ),
                ),
                _colorMenu,
                _snoozeItem(),
                ..._memoryMenu(),
              ],
            ),
          if (_canMarkSpam)
            PopupMenuButton<String>(
              tooltip: 'More',
              icon: const Icon(Icons.more_vert),
              onSelected: (pick) {
                if (pick == 'rename') _renameOneOnOne();
                if (pick == 'color') _pickColor();
                if (pick == 'spam') _markSpam();
                if (pick == 'snooze') _changeSnooze();
                if (pick == 'memory') _switchMemory();
              },
              itemBuilder: (context) => [
                const PopupMenuItem(
                  value: 'rename',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.edit_outlined),
                    title: Text('Rename chat'),
                  ),
                ),
                _colorMenu,
                const PopupMenuItem(
                  value: 'spam',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.report_outlined),
                    title: Text('Mark as spam'),
                  ),
                ),
                _snoozeItem(),
                ..._memoryMenu(),
              ],
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_fixing != null)
              Container(
                margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
                decoration: BoxDecoration(
                  color: k.ink,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Tap the text this ${_fixing!.$2} is for',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: k.bg,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _fixing = null),
                      style: TextButton.styleFrom(foregroundColor: k.peach),
                      child: const Text('Cancel'),
                    ),
                  ],
                ),
              ),
            if (found != null)
              FoundTextsBar(
                found: found,
                onMove: _goToMatch,
                onClose: _closeSearch,
              ),
            if (isInSpamFolder(_spamFolderMark))
              _InSpamCard(
                blocked: _spamFolderMark == 'blocked',
                number: widget.addresses.first,
                onNotSpam: _notSpam,
              ),
            if (_spamAsks)
              _SpamCard(
                number: widget.addresses.first,
                onFine: () => _spamChoice(false),
                onSpam: () => _spamChoice(true),
              ),
            Expanded(
              child: _error != null
                  ? Center(
                      child: Text(_error!, style: TextStyle(color: k.soft)),
                    )
                  : texts == null
                  ? const Center(child: CircularProgressIndicator())
                  : texts.isEmpty
                  ? Center(
                      child: Text(
                        'No texts in this chat yet.',
                        style: TextStyle(fontSize: 16, color: k.soft),
                      ),
                    )
                  : ChatRows(
                      targetKey: _targetKey,
                      targetIndex: foundAt < 0
                          ? null
                          : shown.length - 1 - foundAt,
                      itemCount: shown.length,
                      itemBuilder: (_, i) {
                        final at = shown.length - 1 - i;
                        final t = shown[at];
                        final before = at == 0 ? null : shown[at - 1];
                        final onTap = _tapOn(t);
                        final bubble = _Bubble(
                          api: widget.api,
                          text: t,
                          marks: marks[t.key] ?? const [],
                          delivered: t.key == lastDelivered,
                          onHold:
                              onTap ?? () => _hold(t, marks[t.key] ?? const []),
                          onTap: onTap,
                          isStarred: _hasStar(t),
                          mineFill: _color?.soft(context) ?? k.peach,
                          writer: _writer(t),
                          // A line with the time after a gap of an hour.
                          header:
                              before == null ||
                                  t.date.difference(before.date).inMinutes >= 60
                              ? chatWhen(t.date, now)
                              : null,
                          onRetry: () => _retry(t),
                          onLink: (url) =>
                              askToOpenLink(context, widget.api, url),
                          onPhoneNumber: (number) =>
                              callPhoneNumber(context, widget.api, number),
                          kevin: widget.kevin,
                          mayLookUp: _mayLookUp(t, newestMine),
                          markedWords: found?.words,
                          isCurrentMatch: at == foundAt,
                        );
                        return PickableText(
                          key: ValueKey(t.key),
                          isPicked: _pickedKeys.contains(t.key),
                          onTap: _isPicking ? onTap : null,
                          child: bubble,
                        );
                      },
                    ),
            ),
            if (!_canSend)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Text(
                  'This chat has no phone number.',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: k.soft,
                  ),
                ),
              )
            else ...[
              ConstrainedBox(
                // Many scheduled texts scroll; the chat stays in view.
                constraints: const BoxConstraints(maxHeight: 180),
                child: ScheduledList(
                  api: widget.api,
                  now: widget.now ?? DateTime.now,
                  threadId: widget.threadId,
                  onEdit: (words) => _useWords(words, replace: false),
                ),
              ),
              if (widget.kevin != null &&
                  widget.kevinButtons.isNotEmpty &&
                  !widget.kevinOff &&
                  kevinMayRead(widget.kind))
                KevinBar(
                  kevin: widget.kevin!,
                  show: widget.kevinButtons,
                  lines: _linesForKevin,
                  draft: () => _box.text,
                  onUse: _useWords,
                ),
              if (_sims != null && _sims!.hasChoice)
                SimLine(chatSims: _sims!, onTap: () => _chooseSim(_sims!)),
              if (voice != null)
                UnsentVoice(
                  key: ValueKey(voice.token),
                  api: widget.api,
                  voice: voice,
                  onDrop: () => _drop(voice),
                )
              else if (_picked.isNotEmpty)
                PickedRow(picked: _picked, onDrop: _drop),
              if (longestRecording != null)
                RecordingBar(
                  api: widget.api,
                  longest: longestRecording,
                  onEnd: _endRecording,
                )
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (_picking)
                        const SizedBox(
                          width: 48,
                          height: 48,
                          child: Padding(
                            padding: EdgeInsets.all(12),
                            child: CircularProgressIndicator(
                              strokeWidth: 3,
                              semanticsLabel: 'Getting it ready',
                            ),
                          ),
                        )
                      else
                        RoundButton(
                          icon: Icons.image_outlined,
                          label: 'Add a picture or video',
                          onTap: _canAdd ? _pick : null,
                        ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _box,
                          minLines: 1,
                          maxLines: 5,
                          textCapitalization: TextCapitalization.sentences,
                          // Turns on the GIF and sticker buttons of the keyboard.
                          contentInsertionConfiguration:
                              ContentInsertionConfiguration(
                                onContentInserted: _insertFromKeyboard,
                              ),
                          style: TextStyle(fontSize: 16, color: k.ink),
                          decoration: InputDecoration(
                            hintText: _group
                                ? 'Group text'
                                : voice != null
                                ? 'Voice message'
                                : asPicture
                                ? 'Picture text'
                                : 'Text message',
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
                                color: _color?.line(context) ?? k.coralText,
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (_isEmpty)
                        RoundButton(
                          icon: Icons.mic_none,
                          label: 'Record a voice message',
                          onTap: _sending || _picking || _isStartingRecording
                              ? null
                              : _startRecording,
                        )
                      else
                        RoundButton(
                          icon: Icons.arrow_upward,
                          label: 'Send',
                          filled: true,
                          fill: _color?.deep,
                          onTap: _sending ? null : _send,
                          onHold: _sendLater,
                          holdHint: 'send later',
                        ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
    // Back first stops the picking, then leaves the chat.
    return PopScope(
      canPop: !_isPicking,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _stopPicking();
      },
      child: chat,
    );
  }

  /// What a tap on [text] does now. Null: nothing special.
  VoidCallback? _tapOn(TextMessage text) {
    if (_fixing != null) return () => _pickTarget(text);
    if (_isPicking) return () => _switchPicked(text);
    return null;
  }
}

/// True if two written phone numbers are the same phone. "+1 555 010 0100"
/// and "5550100100" are: one may have the country code and one not.
bool sameNumber(String a, String b) {
  final x = a.replaceAll(RegExp(r'[^0-9]'), '');
  final y = b.replaceAll(RegExp(r'[^0-9]'), '');
  if (x.isEmpty || y.isEmpty) return a.trim() == b.trim();
  if (x == y) return true;
  final (long, short) = x.length >= y.length ? (x, y) : (y, x);
  return short.length >= 7 && long.endsWith(short);
}

/// True if [address] is a phone number a person can call. Not an e-mail, a
/// company name, or a short code of 5 or 6 digits: those only send texts.
bool canBeCalled(String address) {
  final onlyPhoneSigns = RegExp(r'^[0-9+() .-]+$').hasMatch(address);
  if (!onlyPhoneSigns) return false;
  final digits = address.replaceAll(RegExp(r'[^0-9]'), '');
  return digits.length >= 7;
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.api,
    required this.text,
    required this.writer,
    required this.header,
    required this.onRetry,
    this.marks = const [],
    this.onHold,
    this.delivered = false,
    this.onTap,
    this.isStarred = false,
    required this.mineFill,
    required this.onLink,
    required this.onPhoneNumber,
    required this.kevin,
    required this.mayLookUp,
    this.markedWords,
    this.isCurrentMatch = false,
  });

  /// The words the person searched for, to mark them.
  final String? markedWords;

  /// The search is at this text: it gets a thick line around it.
  final bool isCurrentMatch;

  /// Tap: only while texts are picked, or a reaction is being fixed.
  final VoidCallback? onTap;

  /// The person gave this text a star.
  final bool isStarred;

  /// The colour behind my own texts.
  final Color mineFill;

  /// A tap on a link in the words.
  final void Function(String url) onLink;

  /// A tap on a phone number in the words.
  final void Function(String number) onPhoneNumber;

  /// For the place card of a short map link (see [MapCard]) and the website
  /// preview (see [WebCard]).
  final Kevin? kevin;
  final bool mayLookUp;

  /// The round reaction badge on the bottom-right corner of the text, as in
  /// Google Messages: one emoji in a circle, or a few with a count.
  Widget _withBadge(KevinColors k, Widget bubble) {
    if (marks.isEmpty) return bubble;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16, right: 8),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          bubble,
          Positioned(
            right: -10,
            bottom: -16,
            child: Semantics(
              label: 'Reactions: ${[for (final m in marks) m.emoji].join(' ')}',
              excludeSemantics: true,
              child: Container(
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: k.card,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: k.bg, width: 2),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x403B2219),
                      blurRadius: 3,
                      offset: Offset(0, 1),
                    ),
                  ],
                ),
                alignment: Alignment.center,
                child: Text(
                  _markText(marks),
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: k.ink,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Show "Delivered" under it.
  final bool delivered;
  final TextsApi api;
  final TextMessage text;

  /// The emoji reactions on this text.
  final List<ReactionMark> marks;

  /// Press and hold: what the person can do with this text.
  final VoidCallback? onHold;
  final String? writer, header;
  final VoidCallback onRetry;

  /// The words, with links to tap. While a reaction is being fixed, a tap
  /// picks this text, so the links are plain words then.
  Widget _words(KevinColors k, String words) {
    final style = TextStyle(fontSize: 16, height: 1.35, color: k.ink);
    if (onTap != null || words != text.body) return Text(words, style: style);
    return LinkText(
      text: words,
      style: style,
      linkColor: k.chipInk,
      onLink: onLink,
      onPhoneNumber: onPhoneNumber,
      markedWords: markedWords,
    );
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final mine = text.mine;
    final failed = text.state == TextState.failed;
    var line = Border.all(color: mine ? mineFill : k.edge);
    if (failed) line = Border.all(color: k.coralText, width: 2);
    if (isCurrentMatch) line = Border.all(color: k.ink, width: 3);
    final pictures = [
      for (final p in text.parts)
        if (p.isImage || p.isVideo) p,
    ];
    final files = [
      for (final part in text.parts)
        if (!part.isImage && !part.isVideo) part,
    ];
    const round = Radius.circular(20), tight = Radius.circular(6);
    final shape = BorderRadius.only(
      topLeft: round,
      topRight: round,
      bottomLeft: mine ? round : tight,
      bottomRight: mine ? tight : round,
    );
    final width = MediaQuery.sizeOf(context).width * 0.72;
    Widget note(String words) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      // As wide as a bubble, on the bubble's side, also when it wraps.
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: Text(
          words,
          textAlign: mine ? TextAlign.end : TextAlign.start,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: k.soft,
          ),
        ),
      ),
    );
    final words = text.waiting ? 'A picture text is on its way.' : text.body;
    final mapLink = words == text.body ? firstMapLink(words) : null;
    final webLink = mapLink == null && words == text.body && mayLookUp
        ? firstWebLink(words)
        : null;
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
        _withBadge(
          k,
          GestureDetector(
            onLongPress: onHold,
            onTap: onTap,
            child: Column(
              crossAxisAlignment: mine
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                for (final p in pictures)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: ClipRRect(
                      borderRadius: shape,
                      // While a reaction is being fixed, a tap picks this
                      // text; the picture does not open.
                      child: IgnorePointer(
                        ignoring: onTap != null,
                        child: PartPicture(api: api, part: p, width: width),
                      ),
                    ),
                  ),
                for (final file in files)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: ClipRRect(
                      borderRadius: shape,
                      // As for a picture: a tap may pick this text instead.
                      child: IgnorePointer(
                        ignoring: onTap != null,
                        child: FileTile(api: api, part: file, width: width),
                      ),
                    ),
                  ),
                if (words.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(bottom: 4),
                    constraints: BoxConstraints(maxWidth: width),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: mine ? mineFill : k.card,
                      border: line,
                      borderRadius: shape,
                    ),
                    child: _words(k, words),
                  ),
                if (text.code case final code?)
                  // As for the map card: a tap may pick this text instead.
                  IgnorePointer(
                    ignoring: onTap != null,
                    child: CopyCodeButton(code: code),
                  ),
                if (mapLink != null)
                  // It stays while texts are picked, so the chat does not
                  // jump, but a tap on it picks the text.
                  IgnorePointer(
                    ignoring: onTap != null,
                    child: MapCard(
                      key: ValueKey(mapLink),
                      api: api,
                      url: mapLink,
                      kevin: kevin,
                      mayLookUp: mayLookUp,
                      width: width,
                    ),
                  ),
                if (webLink != null)
                  IgnorePointer(
                    ignoring: onTap != null,
                    child: WebCard(
                      key: ValueKey(webLink),
                      api: api,
                      url: webLink,
                      kevin: kevin!,
                      width: width,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (isStarred)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Icon(
              Icons.star,
              size: 16,
              color: k.coralText,
              semanticLabel: 'Starred',
            ),
          ),
        if (text.state == TextState.sending) note('Sending'),
        if (delivered && text.state == TextState.done) note('Delivered'),
        if (failed && text.parts.isNotEmpty) ...[
          if (text.error == noAnswer) note(whyNotSent(noAnswer)!),
          note(_howToSendAgain(text)),
        ] else if (failed) ...[
          if (whyNotSent(text.error) case final why?) note(why),
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: TextButton.icon(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                foregroundColor: k.chipInk,
                minimumSize: const Size(48, 44),
                textStyle: const TextStyle(
                  fontFamily: 'Nunito',
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
              icon: const Icon(Icons.error_outline, size: 18),
              label: Text(
                text.error == noAnswer
                    ? 'Tap to send it again.'
                    : 'Not sent. Tap to send again.',
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// What to do with a picture text that failed: its files can't go back to the
/// text box.
String _howToSendAgain(TextMessage text) {
  final mayHaveGoneOut = text.error == noAnswer;
  if (text.parts.any((part) => part.isAudio)) {
    return mayHaveGoneOut
        ? 'To send it again, record it again.'
        : 'Not sent. Record it again and send it.';
  }
  final hasVideo = text.parts.any((part) => part.isVideo);
  final thing = hasVideo ? 'video' : 'picture';
  return mayHaveGoneOut
      ? 'To send it again, add the $thing again.'
      : 'Not sent. Add the $thing again and send it.';
}

/// The reactions as one short line: each emoji once, with a count if more
/// than one person used it.
String _markText(List<ReactionMark> marks) {
  final count = <String, int>{};
  for (final m in marks) {
    count[m.emoji] = (count[m.emoji] ?? 0) + 1;
  }
  return [
    for (final e in count.entries) e.value > 1 ? '${e.key} ${e.value}' : e.key,
  ].join(' ');
}

/// One picture of a picture text. It is read from the phone when it comes
/// on the screen. A tap shows it large.
class PartPicture extends StatefulWidget {
  const PartPicture({
    super.key,
    required this.api,
    required this.part,
    required this.width,
  });
  final TextsApi api;
  final TextPart part;
  final double width;

  /// The last pictures shown, so a scroll back does not read them again.
  static final _seen = <int, Uint8List>{};

  @override
  State<PartPicture> createState() => _PartPictureState();
}

class _PartPictureState extends State<PartPicture> {
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _bytes = PartPicture._seen[widget.part.id];
    if (_bytes == null) _read();
  }

  Future<void> _read() async {
    Uint8List? bytes;
    try {
      bytes = widget.part.isVideo
          ? await widget.api.videoThumb(widget.part.id)
          : await widget.api.part(widget.part.id, side: 800);
    } catch (_) {}
    if (bytes != null) {
      if (PartPicture._seen.length >= 30) {
        PartPicture._seen.remove(PartPicture._seen.keys.first);
      }
      PartPicture._seen[widget.part.id] = bytes;
    }
    if (!mounted) return;
    setState(() {
      _bytes = bytes;
      _failed = bytes == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final bytes = _bytes;
    if (bytes == null && _failed && widget.part.isVideo) {
      // No first frame, but the video itself may still play.
      return Semantics(
        button: true,
        label: 'A video. Tap to play it.',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _play,
          child: Container(
            width: widget.width,
            height: 120,
            color: k.chip,
            alignment: Alignment.center,
            child: Icon(Icons.play_circle_outline, size: 56, color: k.chipInk),
          ),
        ),
      );
    }
    if (bytes == null) {
      return Container(
        width: widget.width,
        height: 120,
        color: k.chip,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(12),
        child: _failed
            ? Text(
                'This picture can\'t be shown.',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: k.chipInk,
                ),
              )
            : const CircularProgressIndicator(),
      );
    }
    if (widget.part.isVideo) return _video(bytes);
    return Semantics(
      button: true,
      label: 'A picture. Tap to see it large.',
      child: GestureDetector(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                _Large(api: widget.api, part: widget.part, small: bytes),
          ),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: widget.width, maxHeight: 360),
          child: Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true),
        ),
      ),
    );
  }

  /// A video: its first frame with a play mark. A tap plays it in the
  /// phone's video player.
  Widget _video(Uint8List frame) => Semantics(
    button: true,
    label: 'A video. Tap to play it.',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _play,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.width, maxHeight: 360),
        // The frame sets the size; the play mark only sits on top of it.
        child: Stack(
          children: [
            Image.memory(frame, fit: BoxFit.cover, gaplessPlayback: true),
            const Positioned.fill(child: _PlayMark(size: 56)),
          ],
        ),
      ),
    ),
  );

  /// Play the video. Its first frame is not needed for that.
  Future<void> _play() async {
    final ok = await widget.api
        .openVideo(widget.part.id)
        .catchError((_) => false);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This video can\'t be played.'),
          behavior: SnackBarBehavior.floating,
          margin: chatNoteMargin,
        ),
      );
    }
  }
}

/// The pictures and videos that wait above the text box, each with a button
/// to take it out.
class PickedRow extends StatelessWidget {
  const PickedRow({super.key, required this.picked, required this.onDrop});
  final List<Picked> picked;
  final void Function(Picked) onDrop;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return SizedBox(
      height: 92,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        children: [
          for (final p in picked)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Image.memory(
                      p.small,
                      width: 84,
                      height: 84,
                      fit: BoxFit.cover,
                      semanticLabel: 'A ${p.kind} to send',
                    ),
                  ),
                  if (p.video)
                    const Positioned.fill(
                      child: _PlayMark(size: 32),
                    ),
                  Positioned(
                    right: 0,
                    top: 0,
                    child: IconButton(
                      onPressed: () => onDrop(p),
                      tooltip: 'Take this ${p.kind} out',
                      style: IconButton.styleFrom(
                        backgroundColor: k.ink,
                        foregroundColor: k.bg,
                        minimumSize: const Size(44, 44),
                      ),
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// A round "play" mark on a video's little picture.
class _PlayMark extends StatelessWidget {
  const _PlayMark({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Center(
      child: Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(
          color: Color(0x99000000),
          shape: BoxShape.circle,
        ),
        child: Icon(Icons.play_arrow, color: Colors.white, size: size * 0.7),
      ),
    ),
  );
}

/// One picture on the whole screen. Pinch to zoom.
class _Large extends StatelessWidget {
  const _Large({required this.api, required this.part, required this.small});
  final TextsApi api;
  final TextPart part;
  final Uint8List small;

  Future<void> _save(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final note = await saveToGallery(api, [part]);
    messenger.showSnackBar(SnackBar(content: Text(note)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      actions: [
        IconButton(
          tooltip: 'Save to gallery',
          onPressed: () => _save(context),
          icon: const Icon(Icons.download_outlined),
        ),
      ],
    ),
    body: FutureBuilder<Uint8List?>(
      future: api.part(part.id, side: 2000).catchError((_) => null),
      builder: (_, large) => InteractiveViewer(
        maxScale: 5,
        child: Center(
          child: Image.memory(
            large.data ?? small,
            gaplessPlayback: true,
            semanticLabel: 'A picture',
          ),
        ),
      ),
    ),
  );
}

/// Kevin thinks this chat is spam. The card stays on top of the chat until
/// the person answers it, or replies in the chat. The text box still works.
class _SpamCard extends StatelessWidget {
  const _SpamCard({
    required this.number,
    required this.onFine,
    required this.onSpam,
  });
  final String number;
  final VoidCallback onFine;
  final VoidCallback onSpam;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: k.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: spamOrange, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Is this spam?',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: k.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Kevin thinks the texts from $number may be spam or a scam. '
            'Kevin can be wrong. Do not tap a link in them if you are not sure.',
            style: TextStyle(fontSize: 14, height: 1.35, color: k.ink),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: onFine,
                  child: const Text('Not spam'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: spamOrange),
                  onPressed: onSpam,
                  child: const Text('Spam'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A chat in "Spam & blocked": it says why, and "Not spam" brings the chat
/// back to the chats (as in Google Messages).
class _InSpamCard extends StatelessWidget {
  const _InSpamCard({
    required this.blocked,
    required this.number,
    required this.onNotSpam,
  });

  /// "Mark as spam" blocked the number, so "Not spam" unblocks it.
  final bool blocked;
  final String number;
  final VoidCallback onNotSpam;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    var words = 'This chat is in Spam & blocked. It does not notify you.';
    if (blocked) {
      words = 'You blocked $number. This chat is in Spam & blocked.';
    }
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: k.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: spamOrange, width: 2),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              words,
              style: TextStyle(fontSize: 14, height: 1.35, color: k.ink),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(onPressed: onNotSpam, child: const Text('Not spam')),
        ],
      ),
    );
  }
}
