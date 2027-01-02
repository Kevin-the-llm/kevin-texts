// Kevin's memory of texts: the new texts of the chats the person switched on
// go to Kevin's inbox at home, which makes memories and reminders of them.
// Android starts it a while after a text (MemoryJob.kt).
//
// It is off until the person turns it on in Settings, where they also choose
// for which chats (lib/memory_choice.dart). Only texts from after that go.
// Secure and private chats never do.
import 'dart:math';

import 'chat_screen.dart' show sameNumber;
import 'kevin.dart';
import 'kevin_demo.dart';
import 'memory_choice.dart';
import 'spam.dart' show spamKey;
import 'texts.dart';

/// When the person turned Kevin's memory on, in ms. Not set: it is off.
const memorySinceSetting = 'memory_since';

/// The setting that holds a chat's [MemoryMark] or [memoryChatOff]. Not set:
/// the person did not pick the chat.
String memoryChatKey(int threadId) => 'memory.$threadId';

/// In place of a mark: the person took this chat out of those that count
/// without being picked.
const memoryChatOff = 'off';

/// How many of a chat's newest texts one look reads.
const memoryReads = 200;

/// Texts go to the inbox in pieces of about this many letters: Kevin reads no
/// more than 6000 of one item.
const memoryPieceLetters = 5000;

/// How many texts from earlier that day go along with new ones. A plan is often
/// made over several texts: "Bowling tonight?", and later "Sure, 7 works".
const memoryTextsBefore = 10;

/// How far Kevin has read in one chat.
class MemoryMark {
  const MemoryMark({
    required this.since,
    this.lastPlainId = 0,
    this.lastPictureId = 0,
    this.isPicked = true,
  });

  /// The mark of a chat that is switched on now.
  MemoryMark.startingAt(DateTime now) : this(since: now.millisecondsSinceEpoch);

  /// Nothing from before this moment goes to Kevin, in ms.
  final int since;

  /// The newest texts he got. Plain and picture texts are numbered apart.
  final int lastPlainId, lastPictureId;

  /// False for a chat that counts only because of the choice in Settings.
  final bool isPicked;

  static const _notPicked = '.auto';

  /// Null if the setting holds something else.
  static MemoryMark? parse(String? saved) {
    var words = saved ?? '';
    final isPicked = !words.endsWith(_notPicked);
    if (!isPicked) {
      words = words.substring(0, words.length - _notPicked.length);
    }
    final numbers = [for (final part in words.split('.')) int.tryParse(part)];
    if (numbers.length != 3 || numbers.contains(null)) return null;
    return MemoryMark(
      since: numbers[0]!,
      lastPlainId: numbers[1]!,
      lastPictureId: numbers[2]!,
      isPicked: isPicked,
    );
  }

  String get saved {
    final numbers = '$since.$lastPlainId.$lastPictureId';
    return isPicked ? numbers : '$numbers$_notPicked';
  }

  /// Whether [text] came after this mark and after [memorySince], in ms.
  bool isOlderThan(TextMessage text, int memorySince) {
    return !wasRead(text) && mayGo(text, memorySince);
  }

  /// Whether Kevin got [text] before.
  bool wasRead(TextMessage text) =>
      text.id <= (text.mms ? lastPictureId : lastPlainId);

  /// Whether [text] is from after the chat and the memory were switched on.
  bool mayGo(TextMessage text, int memorySince) {
    final start = since > memorySince ? since : memorySince;
    // The phone keeps a picture text's time in whole seconds.
    final startSecond = start - start % 1000;
    return text.date.millisecondsSinceEpoch >= startSecond;
  }

  /// The mark once Kevin got [texts].
  MemoryMark after(Iterable<TextMessage> texts) {
    var plainId = lastPlainId;
    var pictureId = lastPictureId;
    for (final text in texts) {
      if (text.mms && text.id > pictureId) pictureId = text.id;
      if (!text.mms && text.id > plainId) plainId = text.id;
    }
    return MemoryMark(
      since: since,
      lastPlainId: plainId,
      lastPictureId: pictureId,
      isPicked: isPicked,
    );
  }
}

/// Turns Kevin's memory on or off, at home and on this phone. Gives how it is
/// now. Off holds on this phone at once, also when Kevin is out of reach.
Future<bool> changeMemory(TextsApi api, Kevin kevin, bool on) async {
  if (!on) await api.setSetting(memorySinceSetting, null);
  final isOn = await kevin.setMemorySwitch(on);
  final now = DateTime.now().millisecondsSinceEpoch;
  await api.setSetting(memorySinceSetting, isOn ? '$now' : null);
  return isOn;
}

/// The person turned Kevin on again: he does not read what came while he was
/// off.
Future<void> skipTextsUntilNow(TextsApi api) async {
  if (await api.setting(memorySinceSetting) == null) return;
  final now = DateTime.now().millisecondsSinceEpoch;
  await api.setSetting(memorySinceSetting, '$now');
}

/// Chooses for which chats the memory counts. Only texts from now on go.
Future<void> changeMemoryChoice(TextsApi api, MemoryChoice choice) =>
    api.setSetting(
      memoryRuleSetting,
      MemoryRule.startingAt(choice, DateTime.now()).saved,
    );

/// Whether Kevin remembers this chat. Null: the choice in Settings leaves the
/// chat out, so it has no switch of its own.
Future<bool?> remembersChat(
  TextsApi api,
  int threadId,
  List<String> addresses,
  List<String> names,
) async {
  final rule = MemoryRule.parse(await api.setting(memoryRuleSetting));
  final saved = await api.setting(memoryChatKey(threadId));
  if (rule.choice == MemoryChoice.picked) {
    return MemoryMark.parse(saved)?.isPicked ?? false;
  }
  if (!rule.covers(addresses, names)) return null;
  return saved != memoryChatOff;
}

/// Switches one chat on or off for Kevin's memory.
Future<void> changeChatMemory(TextsApi api, int threadId, bool on) async {
  final rule = MemoryRule.parse(await api.setting(memoryRuleSetting));
  final isPicking = rule.choice == MemoryChoice.picked;
  String? saved;
  if (on) {
    final now = DateTime.now().millisecondsSinceEpoch;
    saved = MemoryMark(since: now, isPicked: isPicking).saved;
  } else if (!isPicking) {
    saved = memoryChatOff;
  }
  await api.setSetting(memoryChatKey(threadId), saved);
}

class Remembering {
  Remembering._();

  static Future<bool>? _running;

  /// Gives Kevin the new texts of every chat that counts. False: he
  /// was out of reach, so it has to run again later.
  static Future<bool> run(TextsApi api, Kevin kevin) =>
      _running ??= _run(api, kevinForSpam(kevin)).whenComplete(() {
        // A block body: `whenComplete` would wait for the returned future.
        _running = null;
      });

  static Future<bool> _run(TextsApi api, Kevin kevin) async {
    try {
      if (await api.setting(kevinOffSetting) == 'on') return true;
      final since = int.tryParse(await api.setting(memorySinceSetting) ?? '');
      if (since == null) return true;
      final state = await kevin.state();
      if (state == KevinState.signedOut) {
        // The next login can be another person's.
        await api.setSetting(memorySinceSetting, null);
        return true;
      }
      if (state != KevinState.home) return false;
      for (final chat in await api.memoryChats()) {
        final isStillOn = await _readChat(api, kevin, chat, since);
        if (isStillOn) continue;
        await api.setSetting(memorySinceSetting, null);
        return true;
      }
      return true;
    } catch (_) {
      // Kevin went away, or the phone gave an error.
      return false;
    }
  }

  /// Gives Kevin what is new in one chat. False when the server says that the
  /// person turned the memory off.
  static Future<bool> _readChat(
    TextsApi api,
    Kevin kevin,
    MemoryChat chat,
    int memorySince,
  ) async {
    final rule = MemoryRule.parse(await api.setting(memoryRuleSetting));
    final mark = _markFor(chat, rule);
    if (mark == null) return true;
    if (_isSpam(await api.setting(spamKey(chat.id)))) return true;
    final texts = await api.messages(chat.id, limit: memoryReads);
    final start = max(memorySince, rule.since);
    final fresh = [
      for (final text in texts)
        if (!text.waiting && mark.isOlderThan(text, start)) text,
    ];
    if (fresh.isEmpty) return true;
    final readBefore = [
      for (final text in texts)
        if (!text.waiting && mark.wasRead(text) && mark.mayGo(text, start))
          text,
    ];
    final marks = readPrivateMarks(await api.setting(privateTextsKey(chat.id)));
    final maybePrivate = _maybePrivate(texts, marks);
    List<TextMessage> allowedOf(List<TextMessage> some) {
      final allowed = [
        for (final text in some)
          if (text.body.trim().isNotEmpty &&
              text.state != TextState.failed &&
              !maybePrivate.contains(text.key))
            text,
      ];
      if (rule.choice != MemoryChoice.contacts) return allowed;
      return withoutStrangers(allowed, chat);
    }

    final allowed = allowedOf(fresh);
    final before = textsBefore(allowed, allowedOf(readBefore));
    for (final piece in inPieces([...before, ...allowed])) {
      final item = memoryItem(chat, piece);
      if (item == null) continue;
      if (!await kevin.sendForMemory(item)) return false;
    }
    await _saveMark(api, chat, mark.after(fresh));
    return true;
  }

  /// How far Kevin has read in [chat], or null when it does not count.
  static MemoryMark? _markFor(MemoryChat chat, MemoryRule rule) {
    final mark = MemoryMark.parse(chat.mark);
    if (rule.choice == MemoryChoice.picked) {
      return mark != null && mark.isPicked ? mark : null;
    }
    if (chat.mark == memoryChatOff) return null;
    if (!rule.covers(chat.addresses, chat.names)) return null;
    return mark ?? MemoryMark(since: rule.since, isPicked: false);
  }

  static bool _isSpam(String? mark) =>
      mark == 'spam' || mark == 'confirmed' || mark == 'blocked';

  /// The person's own texts that came, or could have come, from a private
  /// chat. Only their newest [privateTextsKept] still have a mark, so an older
  /// one may be private too.
  static Set<String> _maybePrivate(List<TextMessage> texts, Set<String> marks) {
    final keys = <String>{};
    var ownTexts = 0;
    for (final text in texts.reversed) {
      if (!text.mine) continue;
      ownTexts++;
      final isTooOld = ownTexts > privateTextsKept;
      if (isTooOld || marks.contains(privateTextMark(text.body))) {
        keys.add(text.key);
      }
    }
    return keys;
  }

  /// Saves how far Kevin read, unless the person changed the chat's switch
  /// meanwhile.
  static Future<void> _saveMark(
    TextsApi api,
    MemoryChat chat,
    MemoryMark mark,
  ) async {
    final key = memoryChatKey(chat.id);
    if ((await api.setting(key) ?? '') == chat.mark) {
      await api.setSetting(key, mark.saved);
    }
  }
}

/// The last of [readBefore] from the day of the first new text, so that Kevin
/// can tell what the new ones are about. They fill at most half a piece: a
/// piece of old texts alone would reach Kevin as something new.
List<TextMessage> textsBefore(
  List<TextMessage> newTexts,
  List<TextMessage> readBefore,
) {
  if (newTexts.isEmpty) return const [];
  final before = <TextMessage>[];
  var letters = 0;
  for (final text in readBefore.reversed) {
    if (!_isSameDay(text.date, newTexts.first.date)) break;
    letters += _lineLetters(text);
    if (letters > memoryPieceLetters / 2) break;
    before.add(text);
    if (before.length == memoryTextsBefore) break;
  }
  return before.reversed.toList();
}

/// About how many letters the line of [text] takes: a long text is cut to 600,
/// and its line has a name too.
int _lineLetters(TextMessage text) => text.body.length.clamp(0, 600) + 45;

/// [texts] in pieces for the inbox: each from one day, because "tomorrow"
/// counts from there, and none too long for Kevin.
List<List<TextMessage>> inPieces(List<TextMessage> texts) {
  final pieces = <List<TextMessage>>[];
  var letters = 0;
  for (final text in texts) {
    final last = pieces.isEmpty ? null : pieces.last.last;
    final isNewDay = last == null || !_isSameDay(last.date, text.date);
    final lineLetters = _lineLetters(text);
    if (isNewDay || letters + lineLetters > memoryPieceLetters) {
      pieces.add([]);
      letters = 0;
    }
    pieces.last.add(text);
    letters += lineLetters;
  }
  return pieces;
}

bool _isSameDay(DateTime one, DateTime other) =>
    one.year == other.year && one.month == other.month && one.day == other.day;

/// [texts] of [chat] in the form Kevin's inbox takes from every app, or null
/// when they have no words. They always count as written by others, so what
/// Kevin learns waits for the person's yes.
Map<String, Object?>? memoryItem(MemoryChat chat, List<TextMessage> texts) {
  final withWords = [
    for (final text in texts)
      if (text.body.trim().isNotEmpty) text,
  ];
  if (withWords.isEmpty) return null;
  final lines = linesForKevin(
    withWords,
    withWords.length,
    nameOf: (text) => _nameOf(text, chat),
  );
  final last = withWords.last;
  final sentAt = last.date.toUtc();
  return {
    'source': 'text',
    // The time too: another phone with this login has its own numbers.
    'source_id': '${chat.id}.${_textId(last)}',
    'change': 'new',
    'written_by': 'others',
    'text': textForMemory(chat.names.join(', '), lines),
    'sent_at': sentAt.toIso8601String(),
    // One for each line of the texts, so that Kevin can link to the right one.
    'text_ids': [for (final text in withWords) _textId(text)],
  };
}

String _textId(TextMessage text) =>
    '${text.key}.${text.date.millisecondsSinceEpoch}';

/// The name of the person who sent [text], or their number.
String _nameOf(TextMessage text, MemoryChat chat) {
  if (chat.names.length == 1) return chat.names.first;
  final place = chat.addresses.indexWhere(
    (address) => sameNumber(address, text.address),
  );
  final hasName = place >= 0 && place < chat.names.length;
  return hasName ? chat.names[place] : text.address;
}
