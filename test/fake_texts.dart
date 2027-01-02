import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:kevintexts/chat_list.dart';
import 'package:kevintexts/kevin.dart' show Kevin;
import 'package:kevintexts/memory_choice.dart';
import 'package:kevintexts/remember.dart' show memoryChatKey;
import 'package:kevintexts/spam.dart'
    show RescanResult, SpamScan, rescanWords, spamTries;
import 'package:kevintexts/texts.dart';

/// A phone with texts in memory, for the screen tests.
class FakeTexts implements TextsApi {
  FakeTexts({this.ready = true});

  bool ready;
  bool allowDefault = true, sendWorks = true;
  List<ChatThread> threadList = [];
  Map<int, List<TextMessage>> texts = {};
  List<Contact> contactList = [];
  Launch? launch;
  int? openThread;

  /// (to, words) for each send. [sentPictures] has the tokens, in step.
  final sent = <(String, String)>[];
  final sentPictures = <List<int>>[];
  final threadsAsked = <List<String>>[];
  final dropped = <int>[];
  Picked? nextPick;

  /// For each pick asked for: was it for a secure chat?
  final picksForSecure = <bool>[];
  final partsAsked = <int>[];
  final read = <int>[];
  final deleted = <int>[];
  final asked = <String>[];
  final _changes = StreamController<void>.broadcast();
  final _launches = StreamController<void>.broadcast();

  void change() => _changes.add(null);
  void launchNow() => _launches.add(null);

  @override
  Stream<void> get changes => _changes.stream;
  @override
  Stream<void> get launches => _launches.stream;

  @override
  Future<TextsStatus> status() async => TextsStatus(
    isDefault: ready,
    canRead: ready,
    canSend: ready,
    canContacts: ready,
    canNotify: ready,
    knowsOwnNumber: knowsOwnNumber,
  );

  @override
  Future<bool> requestDefault() async {
    asked.add('default');
    return allowDefault;
  }

  @override
  Future<bool> requestPermissions() async {
    asked.add('permissions');
    ready = true;
    return true;
  }

  @override
  Future<Launch?> takeLaunch() async {
    final l = launch;
    launch = null;
    return l;
  }

  /// Each limit the screens asked the chat list with (null: all).
  final listAsked = <int?>[];

  /// Set: the full list waits until the test ends it.
  Completer<void>? fullListWaits;

  @override
  Future<List<ChatThread>> threads({int? limit}) async {
    listAsked.add(limit);
    if (limit == null) {
      await fullListWaits?.future;
      return threadList;
    }
    final sorted = List.of(threadList)
      ..sort((a, b) => b.date.compareTo(a.date));
    return [
      for (var i = 0; i < sorted.length; i++)
        if (i < limit || sorted[i].pinned) sorted[i],
    ];
  }

  @override
  Future<List<TextMessage>> messages(int threadId, {int limit = 200}) async {
    final all = texts[threadId] ?? const <TextMessage>[];
    return all.sublist(max(0, all.length - limit));
  }

  @override
  Future<bool> send(
    List<String> addresses,
    String body, {
    List<int> pictures = const [],
    int? thread,
  }) async {
    sent.add((addresses.join(','), body));
    sentPictures.add(pictures);
    return sendWorks;
  }

  /// The phone's SIMs, and the one its settings have for texts (-1: none).
  List<Sim> sims = const [Sim(1, 'Home')];
  int usualSim = 1;

  /// The SIM chosen for a chat, by chat.
  final chosenSims = <int, int>{};

  @override
  Future<ChatSims> chatSims(int threadId) async =>
      ChatSims(sims, chosenSims[threadId] ?? usualSim);

  @override
  Future<void> chooseSim(int threadId, int simId) async =>
      chosenSims[threadId] = simId;

  /// The texts that wait, as the phone keeps them, by chat.
  final scheduled = <int, List<ScheduledText>>{};
  final scheduledPictures = <List<int>>[];
  bool scheduleWorks = true, onTime = true;
  int onTimeAsked = 0;

  @override
  Future<bool> scheduleText(
    int threadId,
    List<String> addresses,
    String body,
    DateTime sendAt, {
    List<int> pictures = const [],
  }) async {
    if (!scheduleWorks) return false;
    scheduledPictures.add(pictures);
    final waiting = scheduled.putIfAbsent(threadId, () => []);
    waiting.add(
      ScheduledText(
        id: waiting.length + 1,
        title: addresses.join(', '),
        body: body,
        sendAt: sendAt,
        pictures: pictures.length,
      ),
    );
    change();
    return true;
  }

  @override
  Future<List<ScheduledText>> scheduledTexts({int? threadId}) async => [
    for (final chat in scheduled.entries)
      if (threadId == null || chat.key == threadId) ...chat.value,
  ];

  ScheduledText? _takeScheduled(int id) {
    for (final waiting in scheduled.values) {
      for (final text in waiting) {
        if (text.id != id) continue;
        waiting.remove(text);
        return text;
      }
    }
    return null;
  }

  @override
  Future<bool> moveScheduledText(int id, DateTime sendAt) async {
    for (final waiting in scheduled.values) {
      final at = waiting.indexWhere((text) => text.id == id);
      if (at < 0) continue;
      final old = waiting[at];
      waiting[at] = ScheduledText(
        id: id,
        title: old.title,
        body: old.body,
        sendAt: sendAt,
        pictures: old.pictures,
      );
      return true;
    }
    return false;
  }

  @override
  Future<bool> sendScheduledText(int id) async {
    if (!sendWorks) return false;
    final text = _takeScheduled(id);
    if (text == null) return false;
    sent.add((text.title, text.body));
    return true;
  }

  @override
  Future<bool> deleteScheduledText(int id) async => _takeScheduled(id) != null;

  @override
  Future<bool> maySendOnTime() async => onTime;

  @override
  Future<bool> askToSendOnTime() async {
    onTimeAsked++;
    return true;
  }

  @override
  Future<void> markRead(int threadId) async => read.add(threadId);

  /// The chats marked as unread. One in [onlySent] has no text that came in.
  final markedUnread = <int>[];
  final onlySent = <int>{};
  @override
  Future<bool> markUnread(int threadId) async {
    if (onlySent.contains(threadId)) return false;
    markedUnread.add(threadId);
    return true;
  }

  /// The chats in the trash, and those that left it for good.
  final trash = <TrashedChat>[];
  final goneForGood = <int>[];

  /// The phone refuses [deleteForGood].
  bool deleteForGoodFails = false;

  @override
  Future<void> moveToTrash(int threadId) async {
    final chat = threadList.firstWhere((t) => t.id == threadId);
    threadList = [
      for (final t in threadList)
        if (t.id != threadId) t,
    ];
    trash.add(
      TrashedChat(
        chat: chat,
        count: texts[threadId]?.length ?? 1,
        snippet: chat.snippet,
        goneAt: DateTime.now().add(const Duration(days: 30)),
      ),
    );
  }

  @override
  Future<List<TrashedChat>> trashedChats() async => List.of(trash);

  @override
  Future<void> restoreChat(int threadId) async {
    final trashed = trash.firstWhere((t) => t.chat.id == threadId);
    trash.remove(trashed);
    threadList = [...threadList, trashed.chat];
    change();
  }

  @override
  Future<void> deleteForGood(int threadId) async {
    if (deleteForGoodFails) throw Exception('not deleted');
    trash.removeWhere((t) => t.chat.id == threadId);
    goneForGood.add(threadId);
  }

  List<int> get idsInTrash => [for (final t in trash) t.chat.id];

  /// As TextStore.threadsWithWords on the phone.
  @override
  Future<Set<int>> chatsWithWords(String words) async => {
    for (final chat in texts.entries)
      if (chat.value.any(
        (text) => text.body.toLowerCase().contains(words.toLowerCase()),
      ))
        chat.key,
  };

  /// As TextStore.textsWithWords on the phone.
  @override
  Future<List<TextMessage>> textsWithWords(int threadId, String words) async =>
      [
        for (final text in texts[threadId] ?? const <TextMessage>[])
          if (text.body.toLowerCase().contains(words.toLowerCase())) text,
      ];

  /// Saved reaction links, by chat.
  final links = <int, Map<String, String>>{};
  @override
  Future<Map<String, String>> reactionLinks(int threadId) async =>
      Map.of(links[threadId] ?? const {});
  @override
  Future<void> setReactionLink(int threadId, String link, String? value) async {
    final m = links.putIfAbsent(threadId, () => {});
    if (value == null) {
      m.remove(link);
    } else {
      m[link] = value;
    }
  }

  /// Emoji that this phone has no picture for.
  final missingEmoji = <String>{};
  @override
  Future<Set<String>> drawableEmoji(List<String> emoji) async =>
      emoji.toSet().difference(missingEmoji);

  /// Numbers that are NOT in the contacts.
  final strangers = <String>{'+15550199'};
  @override
  Future<bool> isStranger(String number) async => strangers.contains(number);
  @override
  Future<List<TextMessage>> firstIncoming(int threadId, int limit) async => [
    for (final t in texts[threadId] ?? const <TextMessage>[])
      if (!t.mine) t,
  ].take(limit).toList();

  /// The phone's block list, and the app's settings.
  final blockList = <String>[];

  /// The phone says no to [block].
  bool blockRefused = false;
  final settings = <String, String>{};

  /// True: reading the block list fails, as on a phone that says no.
  bool failBlocked = false;

  @override
  Future<List<String>> blocked() async {
    if (failBlocked) throw Exception('no block list');
    return List.of(blockList);
  }

  @override
  Future<bool> block(String number) async {
    if (blockRefused) return false;
    blockList.add(number);
    return true;
  }

  /// True: unblocking fails, as when the phone says no.
  bool failUnblock = false;

  @override
  Future<void> unblock(String number) async {
    if (failUnblock) throw Exception('no unblock');
    blockList.remove(number);
    // The phone forgets the "blocked" marks of the number (Blocked.kt).
    for (final chat in threadList) {
      final mark = 'spam.${chat.id}';
      if (chat.addresses.contains(number) && settings[mark] == 'blocked') {
        settings.remove(mark);
      }
    }
  }

  /// How many reads of a setting fail first (the phone gave an error).
  final failReadsOf = <String, int>{};
  @override
  Future<String?> setting(String key) async {
    final fails = failReadsOf[key] ?? 0;
    if (fails > 0) {
      failReadsOf[key] = fails - 1;
      throw StateError('no read');
    }
    return settings[key];
  }

  /// A setting save fails (the phone gave an error).
  bool settingsFail = false;
  @override
  Future<void> setSetting(String key, String? value) async {
    if (settingsFail) throw StateError('no save');
    if (value == null) {
      settings.remove(key);
    } else {
      settings[key] = value;
    }
  }

  /// The typed words the phone keeps, by chat.
  final drafts = <String, String>{};

  @override
  Future<String?> draft(String chatKey) async => drafts[chatKey];

  @override
  Future<void> setDraft(String chatKey, String? words) async {
    if (words == null) {
      drafts.remove(chatKey);
    } else {
      drafts[chatKey] = words;
    }
  }

  @override
  Future<int?> claimSpam(int threadId) async {
    if (!await spamOpen(threadId)) return null;
    final at = clock();
    settings['spam.$threadId'] = 'asked';
    spamTriesOf[threadId] = (spamTriesOf[threadId] ?? 0) + 1;
    spamClaimedAt[threadId] = at;
    return at.millisecondsSinceEpoch;
  }

  /// The same rule as Logic.spamOpen on the phone.
  @override
  Future<bool> spamOpen(int threadId) async {
    if ((spamTriesOf[threadId] ?? 0) >= spamTries) return false;
    final mark = settings['spam.$threadId'];
    if (mark == null) return true;
    final at = spamClaimedAt[threadId];
    if (mark != 'asked' || at == null) return false;
    return clock().difference(at) > const Duration(minutes: 5);
  }

  /// Tries and the start of the last try, by chat; [clock] is "now".
  final spamTriesOf = <int, int>{};
  final spamClaimedAt = <int, DateTime>{};
  DateTime Function() clock = DateTime.now;

  /// Runs just before [releaseSpam] or [answerSpam] looks (a test's tap).
  void Function()? beforeRelease;

  bool _owns(int threadId, int ticket) =>
      settings['spam.$threadId'] == 'asked' &&
      spamClaimedAt[threadId]?.millisecondsSinceEpoch == ticket;

  @override
  Future<String?> answerSpam(int threadId, int ticket, String mark) async {
    beforeRelease?.call();
    if (!_owns(threadId, ticket)) return settings['spam.$threadId'];
    settings['spam.$threadId'] = mark;
    spamClaimedAt.remove(threadId);
    return mark;
  }

  @override
  Future<bool> releaseSpam(int threadId, int ticket) async {
    beforeRelease?.call();
    if (!_owns(threadId, ticket)) return false;
    spamClaimedAt.remove(threadId);
    if ((spamTriesOf[threadId] ?? 0) < spamTries) {
      settings.remove('spam.$threadId');
    }
    return true;
  }

  /// The spam history lines, as "chat event".
  final spamLog = <String>[];

  @override
  Future<void> logSpam(int threadId, String event) async =>
      spamLog.add('$threadId $event');

  /// The error history, as "where: type".
  final errorLog = <String>[];

  /// What the phone gives for a debug log. Null: it can't be read.
  Map<String, Object?>? debugLogParts = const {};
  final sharedTexts = <String>[];

  /// No app on the phone can send text.
  bool noAppToShare = false;

  @override
  Future<void> logError(String where, String type, List<String> places) async =>
      errorLog.add('$where: $type');

  @override
  Future<Map<String, Object?>> debugLog() async =>
      debugLogParts ?? (throw StateError('no debug log'));

  @override
  Future<bool> shareText(String text) async {
    if (noAppToShare) return false;
    sharedTexts.add(text);
    return true;
  }

  /// The Kevin the background rescan uses (Android's engine with no screen
  /// has its own; a test gives one here). Null: startRescan says no.
  Kevin? rescanKevin;
  RescanStatus rescanNow = const RescanStatus();
  bool _rescanStop = false;

  /// The background rescan that runs, for a test to wait for.
  Future<void>? rescanJob;

  /// The phone refuses the background job, with its own end words.
  bool rescanRefused = false;

  @override
  Future<bool> startRescan(List<RescanChat> chats) async {
    if (rescanRefused) {
      rescanNow = RescanStatus(
        words: 'The check could not start. Try again.',
        finished: DateTime.now().millisecondsSinceEpoch,
      );
      return false;
    }
    final kevin = rescanKevin;
    if (kevin == null || rescanNow.running) return false;
    _rescanStop = false;
    rescanNow = RescanStatus(running: true, all: chats.length);
    rescanJob = () async {
      RescanResult? result;
      try {
        result = await SpamScan.rescan(
          api: this,
          kevin: kevin,
          chats: chats,
          onProgress: (done) => rescanNow = RescanStatus(
            running: true,
            stopping: _rescanStop,
            done: done,
            all: chats.length,
          ),
          stop: () => _rescanStop,
        );
      } catch (_) {}
      rescanNow = RescanStatus(
        done: rescanNow.done,
        all: chats.length,
        words: rescanWords(result, stopped: _rescanStop),
        finished: DateTime.now().millisecondsSinceEpoch,
      );
    }();
    return true;
  }

  @override
  Future<RescanStatus> rescanStatus() async => rescanNow;

  @override
  Future<void> stopRescan() async {
    _rescanStop = true;
    if (rescanNow.running) {
      rescanNow = RescanStatus(
        running: true,
        stopping: true,
        done: rescanNow.done,
        all: rescanNow.all,
      );
    }
  }

  /// The same rule as AppSettings.resetSpam on the phone.
  @override
  Future<bool> resetSpam(int threadId) async {
    final at = spamClaimedAt[threadId];
    final running =
        settings['spam.$threadId'] == 'asked' &&
        at != null &&
        clock().difference(at) <= const Duration(minutes: 5);
    if (running) return false;
    settings.remove('spam.$threadId');
    spamTriesOf.remove(threadId);
    spamClaimedAt.remove(threadId);
    return true;
  }

  @override
  Future<List<MemoryChat>> memoryChats() async {
    final rule = MemoryRule.parse(settings[memoryRuleSetting]);
    final ids = {
      for (final key in settings.keys)
        ?int.tryParse(key.replaceFirst('memory.', '')),
      if (rule.choice != MemoryChoice.picked) ...texts.keys,
    };
    return [
      for (final id in ids)
        (
          id: id,
          mark: settings[memoryChatKey(id)] ?? '',
          addresses: memoryPeople.keys.toList(),
          names: memoryPeople.values.toList(),
        ),
    ];
  }

  /// The people of every chat in [memoryChats]: number and name.
  Map<String, String> memoryPeople = {'+15550199': 'Dana'};

  @override
  Future<Map<int, String>> spamMarks() async => {
    for (final e in settings.entries)
      if (e.key.startsWith('spam.') && int.tryParse(e.key.substring(5)) != null)
        int.parse(e.key.substring(5)): e.value,
  };

  /// The archive, as the phone keeps it.
  final archive = <String, int>{};

  /// [setArchived] throws.
  bool archiveFails = false;

  @override
  Future<Map<String, int>> archived() async => Map.of(archive);

  @override
  Future<void> setArchived(String key, int? unread) async {
    if (archiveFails) throw Exception('archive failed');
    if (unread == null) {
      archive.remove(key);
    } else {
      archive[key] = unread;
    }
  }

  /// The snoozed chats, as the phone keeps them. [snoozeFails]: saving one
  /// throws.
  final snoozed = <String, int>{};
  bool snoozeFails = false;

  @override
  Future<Map<String, int>> snoozes() async => Map.of(snoozed);

  @override
  Future<void> setSnoozed(String key, int? until) async {
    if (snoozeFails) throw Exception('snooze failed');
    if (until == null) {
      snoozed.remove(key);
    } else {
      snoozed[key] = until;
    }
  }

  /// Group names, by chat. [nameFails]: saving one throws.
  final groupNames = <int, String>{};
  bool nameFails = false;

  @override
  Future<String?> groupName(int threadId) async => groupNames[threadId];

  @override
  Future<String?> setGroupName(int threadId, String? name) async {
    if (nameFails) throw Exception('name not saved');
    if (name == null) {
      groupNames.remove(threadId);
    } else {
      groupNames[threadId] = name;
    }
    return name;
  }

  /// The pinned secure chats: key to place. A text chat's pin is in
  /// [threadList].
  final securePins = <String, int>{};

  /// The picked chat colors, by chat key. [colorFails]: a save throws.
  final savedColors = <String, String>{};
  bool colorFails = false;

  @override
  Future<Map<String, String>> chatColors() async => Map.of(savedColors);

  @override
  Future<void> setChatColor(String key, String? color) async {
    if (colorFails) throw StateError('no save');
    if (color == null) {
      savedColors.remove(key);
    } else {
      savedColors[key] = color;
    }
  }

  /// [setPinned] throws.
  bool pinFails = false;

  @override
  Future<List<String>> pins() async {
    final places = {
      for (final t in threadList)
        if (t.pinned) 't:${t.id}': t.pinRank,
      ...securePins,
    };
    return places.keys.toList()
      ..sort((a, b) => places[a]!.compareTo(places[b]!));
  }

  @override
  Future<void> setPinned(String key, bool on) async {
    if (pinFails) throw Exception('pin failed');
    final order = await pins();
    order.remove(key);
    if (on) order.add(key);
    _savePins(order);
  }

  /// The last order [setPinOrder] was given.
  List<String>? pinOrder;

  @override
  Future<void> setPinOrder(List<String> keys) async {
    pinOrder = keys;
    _savePins(keys);
  }

  void _savePins(List<String> order) {
    threadList = withPinOrder(threadList, order);
    securePins.clear();
    for (final key in order) {
      if (key.startsWith('s:')) securePins[key] = order.indexOf(key);
    }
  }

  @override
  Future<void> deleteMessage(int id, {bool mms = false}) async =>
      deleted.add(id);

  /// The phone refuses [deleteTexts].
  bool deleteFails = false;

  @override
  Future<bool> deleteTexts(int threadId, List<TextMessage> gone) async {
    if (deleteFails) throw Exception('not deleted');
    final keys = {for (final text in gone) text.key};
    deleted.addAll([for (final text in gone) text.id]);
    texts[threadId]?.removeWhere((text) => keys.contains(text.key));
    return texts[threadId]?.isEmpty ?? true;
  }

  /// The texts with a star.
  final starred = <TextMessage>[];

  @override
  Future<Map<String, int>> stars(int threadId) async => {
    for (final text in starred)
      if (text.threadId == threadId)
        text.key: text.date.millisecondsSinceEpoch,
  };

  @override
  Future<void> setStar(TextMessage text, bool on) async {
    starred.removeWhere((other) => other.key == text.key);
    if (on) starred.add(text);
  }

  @override
  Future<List<StarredText>> starredTexts() async => [
    for (final text in starred)
      StarredText(
        text,
        threadList.firstWhere((chat) => chat.id == text.threadId),
      ),
  ];

  /// The part ids saved to the gallery. [saveWorks] false: none can be.
  final savedMedia = <int>[];
  bool saveWorks = true;

  @override
  Future<int> saveMedia(List<int> partIds) async {
    if (!saveWorks) return 0;
    savedMedia.addAll(partIds);
    return partIds.length;
  }

  /// Set: making a forward ready waits until the test ends it.
  Completer<void>? forwardWaits;

  @override
  Future<Launch> forwardMedia({
    required List<int> pictures,
    required List<int> videos,
  }) async {
    await forwardWaits?.future;
    return Launch(
      share: true,
      pictures: [
        for (final id in videos) Picked(id, onePixel, video: true),
        if (videos.isEmpty)
          for (final id in pictures) Picked(id, onePixel),
      ],
      alone: videos.isEmpty ? 0 : pictures.length,
    );
  }

  @override
  Future<int> threadFor(List<String> addresses) async {
    threadsAsked.add(addresses);
    return 99;
  }

  @override
  Future<Picked?> pickPicture({bool secure = false}) async {
    picksForSecure.add(secure);
    final problem = pickError;
    if (problem != null) throw problem;
    return pickWaits?.future ?? nextPick;
  }

  /// Set: the pick (and a video's encode after it) stays open until the
  /// test ends it.
  Completer<Picked?>? pickWaits;

  Object? pickError;

  /// What the keyboard put in the text, and what the phone makes of it.
  final inserted = <Uint8List>[];
  Picked? nextInsert;
  @override
  Future<Picked?> insertPicture(Uint8List bytes) async {
    inserted.add(bytes);
    return nextInsert;
  }

  @override
  Future<void> dropPicture(int token) async => dropped.add(token);

  final videosOpened = <int>[];
  var viewCopiesForgotten = 0;
  @override
  Future<void> forgetViewCopies() async => viewCopiesForgotten++;

  /// Attached files by their id, as the phone keeps them.
  final files = <int, Uint8List>{};
  @override
  Future<Uint8List?> smallFile(int id) async => files[id];

  final filesOpened = <int>[];
  var fileOpens = FileOpened.opened;
  @override
  Future<FileOpened> openFile(int id) async {
    filesOpened.add(id);
    return fileOpens;
  }

  /// The sound that is loaded, and where it is. A test moves it along.
  int? loadedSound;
  SoundState? sound;
  var soundsWork = true;
  @override
  Future<Duration?> soundLength(int id) async => const Duration(seconds: 8);
  @override
  Future<bool> toggleSound(int id, {bool unsent = false}) async {
    if (!soundsWork) return false;
    final current = loadedSound == id ? sound : null;
    loadedSound = id;
    sound = SoundState(
      playing: !(current?.playing ?? false),
      position: current?.position ?? Duration.zero,
    );
    return true;
  }

  @override
  Future<SoundState?> soundState(int id, {bool unsent = false}) async =>
      loadedSound == id ? sound : null;
  @override
  Future<void> stopSound() async => loadedSound = null;

  /// The microphone: what it gives, and if it is on.
  var isMicrophoneAllowed = true;
  Duration? longestRecording = const Duration(minutes: 9);
  Picked? nextRecording;
  var isRecording = false;

  /// Set: the phone asks for the microphone until the test ends it.
  Completer<void>? recordingWaits;

  @override
  Future<Duration?> startRecording() async {
    await recordingWaits?.future;
    if (!isMicrophoneAllowed) throw const MicrophoneNotAllowed();
    isRecording = longestRecording != null;
    return longestRecording;
  }

  @override
  Future<Picked?> finishRecording() async {
    isRecording = false;
    return nextRecording;
  }

  @override
  Future<void> cancelRecording() async => isRecording = false;
  @override
  Future<Uint8List?> videoThumb(int id) async => thumb;
  Uint8List? thumb;
  @override
  Future<bool> openVideo(int id) async {
    videosOpened.add(id);
    return openWorks;
  }

  bool openWorks = true;

  @override
  Future<Uint8List?> part(int id, {int side = 600}) async {
    partsAsked.add(id);
    return onePixel;
  }

  /// Each call to hide or show the app for screen recorders.
  final secure = <bool>[];
  @override
  Future<void> setSecure(bool on) async => secure.add(on);

  /// What the phone answers to "prove it is you", and how often it was asked.
  Unlock unlockGives = Unlock.ok;
  int unlockAsked = 0;
  @override
  Future<Unlock> unlock() async {
    unlockAsked++;
    return unlockWaits?.future ?? unlockGives;
  }

  /// Set: the question stays open until the test ends it.
  Completer<Unlock>? unlockWaits;

  /// Each link the app asked the phone to open, and what the phone says.
  final opened = <String>[];
  bool openGives = true;
  @override
  Future<bool> openLink(String url) async {
    opened.add(url);
    return openGives;
  }

  /// Each number the app gave the call app, and what the phone says.
  final called = <String>[];
  bool callAppOpens = true;
  /// The phone has a page for bubbles, and how often it was opened.
  bool hasBubbles = true;
  int bubbleSettingsOpened = 0;
  @override
  Future<bool> openBubbleSettings() async {
    if (hasBubbles) bubbleSettingsOpened++;
    return hasBubbles;
  }

  @override
  Future<bool> openCallApp(String number) async {
    called.add(number);
    return callAppOpens;
  }

  int waiting = 0;
  int fetches = 0;
  bool knowsOwnNumber = true;
  String? ownNumber;

  @override
  Future<void> setOwnNumber(String? number) async {
    ownNumber = number;
    knowsOwnNumber = number != null;
  }

  @override
  Future<int> waitingPictureTexts() async => waiting;
  @override
  Future<void> fetchWaiting() async {
    fetches++;
    waiting = 0;
  }


  @override
  Future<void> setOpenThread(int? threadId) async => openThread = threadId;
  @override
  Future<List<Contact>> contacts() async => contactList;
}

ChatThread thread(
  int id,
  String name,
  String snippet, {
  int unread = 0,
  DateTime? date,
  List<String>? addresses,
  bool pinned = false,
  int pinRank = 0,
}) => ChatThread(
  pinned: pinned,
  pinRank: pinRank,
  id: id,
  date: date ?? DateTime(2026, 11, 21, 16, 12),
  addresses: addresses ?? ['+1555010$id'],
  names: [name],
  snippet: snippet,
  unread: unread,
);

TextMessage text(
  int id,
  String body, {
  bool mine = false,
  TextState state = TextState.done,
  DateTime? date,
  bool mms = false,
  bool waiting = false,
  int error = 0,
  List<TextPart> parts = const [],
  String address = '+15550107',
  DateTime? sentDate,
  int size = 0,
  bool delivered = false,
}) => TextMessage(
  sentDate: sentDate,
  size: size,
  delivered: delivered,
  mms: mms,
  waiting: waiting,
  error: error,
  parts: parts,
  id: id,
  threadId: 7,
  address: address,
  body: body,
  date: date ?? DateTime(2026, 11, 21, 9, id),
  mine: mine,
  state: state,
);

/// A real picture file with one pixel in it, for the screens to show.
final Uint8List onePixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);
