// Spam protection: the one scan of a chat from an unknown number. Android
// starts it when a text comes (SpamRunner.kt), the chat list sweeps the old
// chats, and an open chat starts it too: the answer is there before the
// person opens the chat.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'chat_screen.dart' show sameNumber;
import 'kevin.dart';
import 'kevin_demo.dart';
import 'remember.dart';
import 'texts.dart';

/// What Kevin's mark shows in an open chat.
enum SpamMark {
  /// Spam protection does not cover this chat: no mark.
  none,

  /// The chat may be scanned, but Kevin gave no answer (yet).
  notScanned,

  /// Kevin reads the texts now.
  thinking,

  /// Kevin, or the person, said the texts are fine.
  ok,

  /// Kevin, or the person, said the texts are spam.
  spam,
}

/// Where the scan of one chat stands.
class SpamResult {
  const SpamResult(this.mayScan, this.saved, {this.askedNow = false});

  /// Spam protection does not cover this chat.
  static const notCovered = SpamResult(false, null);

  /// Spam protection is on and the number is in no contact.
  final bool mayScan;

  /// The chat's saved mark: null (Kevin was not asked), "asked" (a try runs,
  /// was killed, or all tries got no answer), "unclear" (no clear answer),
  /// "ok", "spam" (Kevin's guess, the person did not answer yet),
  /// "fine" (the person said so), "confirmed" (spam for sure: the person
  /// said so, or Kevin with spam_auto on) or "blocked".
  final String? saved;

  /// This scan sent the texts to Kevin (not an older one).
  final bool askedNow;

  SpamMark get mark => !mayScan
      ? SpamMark.none
      : switch (saved) {
          'ok' || 'fine' => SpamMark.ok,
          'spam' || 'confirmed' || 'blocked' => SpamMark.spam,
          _ => SpamMark.notScanned,
        };
}

/// The setting that holds a chat's spam mark.
String spamKey(int threadId) => 'spam.$threadId';

/// How many times a chat's check is tried when Kevin gives no answer.
const spamTries = 3;

/// The archive value of a spam chat: it stays in the archive when more
/// texts come (see isArchived). Kotlin reads it too (Notifier).
const spamArchived = -1;

/// Spam for sure: the chat gets the "confirmed" mark and goes to the
/// archive for good. The number is not blocked: Kevin can be wrong.
Future<void> putInSpam(TextsApi api, int threadId) async {
  // The mark first: then no check asks about this chat again.
  await api.logSpam(threadId, 'person said spam');
  await api.setSetting(spamKey(threadId), 'confirmed');
  await api.setArchived('t:$threadId', spamArchived);
  await api.setPinned('t:$threadId', false);
}

/// Whether a chat with spam mark [mark] belongs in "Spam & blocked": spam
/// for sure, or blocked with "Mark as spam".
bool isInSpamFolder(String? mark) => mark == 'confirmed' || mark == 'blocked';

/// The setting that remembers what the person saw in "Spam & blocked": each
/// chat's unread count when they last looked there, as "id:count,id:count".
const spamSeenSetting = 'spam_seen';

/// The saved [spamSeenSetting] as chat id to unread count. Null: never saved.
Map<int, int>? parseSpamSeen(String? value) {
  if (value == null) return null;
  final seen = <int, int>{};
  for (final entry in value.split(',')) {
    final parts = entry.split(':');
    if (parts.length != 2) continue;
    final threadId = int.tryParse(parts[0]);
    final unread = int.tryParse(parts[1]);
    if (threadId != null && unread != null) seen[threadId] = unread;
  }
  return seen;
}

/// [seen] in the form [parseSpamSeen] reads. A chat with no unread texts is
/// left out: a missing chat counts as 0, and the value stays short.
String spamSeenValue(Map<int, int> seen) {
  final entries = <String>[];
  for (final entry in seen.entries) {
    if (entry.value > 0) entries.add('${entry.key}:${entry.value}');
  }
  return entries.join(',');
}

/// The unread count of each chat of [threads] in "Spam & blocked".
Map<int, int> spamUnread(List<ChatThread> threads, Map<int, String> marks) => {
  for (final thread in threads)
    if (isInSpamFolder(marks[thread.id])) thread.id: thread.unread,
};

/// How many chats have more unread texts than when the person last looked.
/// Counts, not times, as in the archive: the phone moves a chat's time
/// without a new message.
int newSpamCount(Map<int, int> unread, Map<int, int> seen) {
  var count = 0;
  for (final entry in unread.entries) {
    if (entry.value > (seen[entry.key] ?? 0)) count++;
  }
  return count;
}

/// [seen] after a fresh look at the [unread] counts. A chat the person read
/// goes down to its new count, so the next text in it counts as new. Chats
/// that left the folder are forgotten.
Map<int, int> lowerSpamSeen(Map<int, int> seen, Map<int, int> unread) {
  final lowered = <int, int>{};
  for (final entry in unread.entries) {
    final before = seen[entry.key];
    if (before == null) continue;
    lowered[entry.key] = before < entry.value ? before : entry.value;
  }
  return lowered;
}

/// "Not spam": the chat leaves "Spam & blocked" for the main list, it
/// notifies again, and Kevin does not check it again. A number that "Mark
/// as spam" blocked is unblocked. Gives true if it unblocked [number].
Future<bool> takeOutOfSpam(TextsApi api, int threadId, String number) async {
  final mark = await api.setting(spamKey(threadId));
  final blocked = mark == 'blocked';
  // Unblock first: if it fails, the chat keeps its mark, so a retry
  // still unblocks. Then the mark, so no repair puts the chat back.
  if (blocked) await api.unblock(number);
  await api.logSpam(threadId, 'person said not spam');
  await api.setSetting(spamKey(threadId), 'fine');
  await api.setArchived('t:$threadId', null);
  return blocked;
}

/// The chats with [number] that "Mark as spam" put away.
Future<List<int>> _chatsBlockedWith(TextsApi api, String number) async {
  final marks = await api.spamMarks();
  return [
    for (final chat in await api.threads())
      if (marks[chat.id] == 'blocked' &&
          chat.addresses.any((address) => sameNumber(address, number)))
        chat.id,
  ];
}

/// "Unblock" in Settings: the chats that "Mark as spam" put away with
/// [number] go back to the main list.
Future<void> unblockNumber(TextsApi api, String number) async {
  var chats = const <int>[];
  try {
    chats = await _chatsBlockedWith(api, number);
  } catch (_) {
    // The number is still unblocked. Its chat then stays in the archive.
  }
  // The phone clears the chats' "blocked" marks here (Blocked.kt).
  await api.unblock(number);
  for (final chat in chats) {
    await api.setArchived('t:$chat', null);
  }
}

/// The person's answer to Kevin's guess: spam (to the archive) or fine.
Future<void> answerSpam(TextsApi api, int threadId, {required bool spam}) =>
    spam ? putInSpam(api, threadId) : api.setSetting(spamKey(threadId), 'fine');

/// Whether the person wrote in a chat (cantTell: too long to see).
enum _Wrote { yes, no, cantTell }

/// How many chats a rescan checks at the same time, each in its own
/// question: one chat's texts never sit next to another's.
const rescanAtOnce = 3;

/// What a rescan did with one chat.
enum _Rescanned { ok, spam, noAnswer, skipped }

/// How a rescan went.
class RescanResult {
  const RescanResult(
    this.checked,
    this.spam, {
    this.skipped = 0,
    this.noAnswer = 0,
    this.kevinAway = false,
    this.signedOut = false,
  });

  /// Chats Kevin read and gave an answer for.
  final int checked;

  /// Chats this rescan did not check: the person wrote in them, a long
  /// chat, a contact now, texts that could not be read, or another check
  /// of them ran at that moment.
  final int skipped;

  /// Chats Kevin got but gave no answer for: they keep their old mark.
  final int noAnswer;

  /// Of those, the chats he thinks are spam.
  final int spam;

  /// It stopped early: Kevin is out of reach.
  final bool kevinAway;

  /// It stopped early because the person signed out of Kevin.
  final bool signedOut;
}

/// Spam chats ("confirmed") of [threadIds] that are not in the archive as
/// spam go back in. Taking a chat out of the archive makes it "fine", so a
/// "confirmed" chat out of it is a write that went wrong. Gives the count.
Future<int> repairSpamArchive(
  TextsApi api,
  Map<String, int> archive,
  Map<int, String> marks,
  Set<int> threadIds,
) async {
  var repaired = 0;
  for (final entry in marks.entries) {
    if (entry.value != 'confirmed') continue;
    if (!threadIds.contains(entry.key)) continue;
    final key = 't:${entry.key}';
    if (archive[key] == spamArchived) continue;
    await api.logSpam(entry.key, 'repair, archive was ${archive[key]}');
    await api.setArchived(key, spamArchived);
    repaired++;
  }
  // No chat ids: the count is enough to see it in a log.
  if (repaired > 0) debugPrint('spam archive: put back $repaired');
  return repaired;
}

/// The words that end a rescan, for Settings and the notification.
/// [stopped]: the person tapped Stop.
String rescanWords(RescanResult? r, {bool stopped = false}) {
  if (r == null) return 'The check stopped with an error. Try again.';
  final found = r.spam == 1 ? '1 looks like spam' : '${r.spam} look like spam';
  final chats = r.checked == 1 ? '1 chat' : '${r.checked} chats';
  var done = 'Kevin checked $chats. $found.';
  if (r.noAnswer == 1) {
    done += ' 1 got no answer and keeps its old mark.';
  } else if (r.noAnswer > 1) {
    done += ' ${r.noAnswer} got no answer and keep their old mark.';
  }
  if (r.skipped == 1) {
    done += ' 1 was skipped, for example a chat you wrote in.';
  } else if (r.skipped > 1) {
    done += ' ${r.skipped} were skipped, for example chats you wrote in.';
  }
  if (r.signedOut) return 'You signed out of Kevin. $done';
  if (r.kevinAway) return 'Kevin went out of reach. $done';
  if (stopped) return 'Stopped. $done';
  return done;
}

/// The line from Android's background rescan (RescanService.kt).
const rescanChannel = MethodChannel('io.github.kevin_the_llm.kevintexts/rescan');

/// The background rescan, in the engine with no screen: get the chats from
/// Android, check them, tell Android the progress and the end words.
Future<void> runRescanJob(TextsApi api, Kevin kevin) async {
  var stopped = false;
  rescanChannel.setMethodCallHandler((call) async {
    if (call.method == 'stop') stopped = true;
    return null;
  });
  RescanResult? result;
  try {
    final raw = await rescanChannel.invokeListMethod<Object?>('ready') ?? [];
    final chats = <RescanChat>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final id = item['id'];
      final number = item['number'];
      if (id is num && number is String) {
        chats.add((id: id.toInt(), number: number));
      }
    }
    final state = await kevin.state();
    if (state != KevinState.home) {
      result = RescanResult(
        0,
        0,
        kevinAway: true,
        signedOut: state == KevinState.signedOut,
      );
    } else {
      result = await SpamScan.rescan(
        api: api,
        kevin: kevin,
        chats: chats,
        onProgress: (done) =>
            rescanChannel.invokeMethod<void>('progress', {'done': done}),
        stop: () => stopped,
      );
    }
  } catch (_) {
    // The words below say it stopped with an error.
  }
  final complete = result != null && !result.kevinAway && !stopped;
  await rescanChannel.invokeMethod<void>('done', {
    'words': rescanWords(result, stopped: stopped),
    'complete': complete,
  });
}

/// The line from Android (SpamRunner.kt): it asks for the check of a chat
/// that just got a text, also when the app is closed.
const spamChannel = MethodChannel('io.github.kevin_the_llm.kevintexts/spam');

/// Answer Android's calls in this Flutter engine. "scan" gives back the
/// chat's spam mark after the check, "remember" whether it is done for now.
void answerSpamCalls(TextsApi api, Kevin kevin) {
  spamChannel.setMethodCallHandler((call) async {
    if (call.method == 'remember') return Remembering.run(api, kevin);
    if (call.method != 'scan') return null;
    final args = call.arguments as Map;
    final threadId = (args['thread'] as num).toInt();
    final number = args['number'] as String;
    final r = await SpamScan.run(
      api: api,
      kevin: kevin,
      threadId: threadId,
      number: number,
      ahead: true,
      by: 'new text',
    );
    return r.mayScan ? r.saved : null;
  });
}

class SpamScan {
  SpamScan._();

  static final _running = <int, Future<SpamResult>>{};

  /// The chats Kevin reads right now. An open chat shows him thinking.
  static final thinking = ValueNotifier<Set<int>>(const {});

  /// Kevin makes a best guess about the first texts of chat [threadId] from
  /// [number]. The caller checked spamCheckMayRun first. Kevin answers about
  /// a chat one time (with no answer, at most [spamTries] tries); a second
  /// call while the first one runs gets the same answer. [texts] are the chat's texts if the caller
  /// has them (used only if the phone can't give the first ones). [ahead]:
  /// the chat is not open (the chat list starts the check).
  static Future<SpamResult> run({
    required TextsApi api,
    required Kevin kevin,
    required int threadId,
    required String number,
    List<TextMessage> texts = const [],
    bool ahead = false,
    String by = 'open chat',
  }) async {
    // Before the chat is opened: only with the newer yes (see spamAhead).
    if (ahead && await api.setting(spamSetting) != spamAhead) {
      return SpamResult.notCovered;
    }
    return _running[threadId] ??= _scan(api, kevin, threadId, number, texts, by)
        .whenComplete(() {
          // A block body on purpose: `remove` gives back this same future, and
          // whenComplete would wait for it for all time.
          _running.remove(threadId);
        });
  }

  /// Kevin checks every chat from an unknown number that he did not check
  /// yet, read or not, one at a time. [marks] are the saved spam marks. It
  /// stops when Kevin is out of reach; the next sweep goes on from there.
  static Future<void> sweep({
    required TextsApi api,
    required Kevin kevin,
    required List<ChatThread> threads,
    required Map<int, String> marks,
    bool Function()? stop,
  }) async {
    for (final t in threads) {
      if (stop != null && stop()) return;
      if (await api.setting(spamSetting) != spamAhead) return;
      // "asked" may be a try that was killed: the check below looks.
      final mark = marks[t.id];
      if (mark != null && mark != 'asked') continue;
      final mayRun = spamCheckMayRun(
        kind: ChatKind.plain,
        addresses: t.addresses,
        names: t.names,
      );
      if (!mayRun) continue;
      // The person replied in this chat: they know the number. Saved, so
      // no later check (a new text, or opening it) sends it to Kevin.
      final wrote = await _replied(api, t.id);
      if (wrote == null) continue;
      // The sweep checks only chats with no answer yet: "fine" is safe here.
      if (wrote != _Wrote.no) {
        await api.setSetting(spamKey(t.id), 'fine');
        continue;
      }
      final r = await run(
        api: api,
        kevin: kevin,
        threadId: t.id,
        number: t.addresses.first,
        ahead: true,
        by: 'sweep',
      );
      // No answer: stop if Kevin is out of reach. (A chat with no texts
      // from the number gives no answer too: then go on.)
      final noAnswer = r.mayScan && r.saved == null;
      if (noAnswer && await kevin.state() != KevinState.home) return;
    }
  }

  /// Did the person write in chat [threadId]? Null: the texts could not be
  /// read (then no check now, and no mark).
  static Future<_Wrote?> _replied(TextsApi api, int threadId) async {
    try {
      final texts = await api.messages(threadId, limit: startedByMeReads);
      if (texts.any((t) => t.mine)) return _Wrote.yes;
      // A long chat: a reply can be older than these texts. Privacy first.
      if (texts.length >= startedByMeReads) return _Wrote.cantTell;
      return _Wrote.no;
    } catch (_) {
      return null;
    }
  }

  /// The chats a rescan looks at: plain chats with one number that has no
  /// contact name. Not chats that are spam for sure (in the archive as spam,
  /// or blocked): a rescan never takes a chat out of the spam archive.
  static List<RescanChat> rescanChats(
    List<ChatThread> threads,
    Map<String, int> archive,
    Map<int, String> marks,
  ) {
    final chats = <RescanChat>[];
    for (final t in threads) {
      final mark = marks[t.id];
      if (mark == 'confirmed' || mark == 'blocked') continue;
      if (archive['t:${t.id}'] == spamArchived) continue;
      final mayRun = spamCheckMayRun(
        kind: ChatKind.plain,
        addresses: t.addresses,
        names: t.names,
      );
      if (mayRun) chats.add((id: t.id, number: t.addresses.first));
    }
    return chats;
  }

  /// The person asked Kevin to check [chats] again (Settings). Each chat's
  /// old answer is forgotten, also one the person gave, and Kevin checks it
  /// as new. A chat the person replied in or started never goes to him.
  /// With no answer, the old mark comes back. It stops when Kevin is out of
  /// reach or [stop] says so. [onProgress] gets the chats looked at.
  static Future<RescanResult> rescan({
    required TextsApi api,
    required Kevin kevin,
    required List<RescanChat> chats,
    void Function(int done)? onProgress,
    bool Function()? stop,
  }) async {
    var checked = 0;
    var spam = 0;
    var skipped = 0;
    var noAnswer = 0;
    var looked = 0;
    var next = 0;
    var kevinAway = false;
    var signedOut = false;
    Object? failed;
    StackTrace? failedAt;
    bool stopped() => kevinAway || failed != null || (stop != null && stop());

    /// One worker: takes the next chat until none is left or it must stop.
    /// An error stops the other workers too, as it did with one at a time.
    Future<void> worker() async {
      while (next < chats.length && !stopped()) {
        final chat = chats[next++];
        final _Rescanned outcome;
        try {
          outcome = await _rescanOne(api, kevin, chat);
        } catch (error, at) {
          failed ??= error;
          failedAt ??= at;
          return;
        }
        looked++;
        onProgress?.call(looked);
        if (outcome == _Rescanned.skipped) skipped++;
        if (outcome == _Rescanned.ok || outcome == _Rescanned.spam) checked++;
        if (outcome == _Rescanned.spam) spam++;
        if (outcome != _Rescanned.noAnswer) continue;
        noAnswer++;
        // No answer for a chat Kevin should have read: is he out of reach?
        final state = await kevin.state();
        if (state == KevinState.signedOut) signedOut = true;
        if (state != KevinState.home) kevinAway = true;
      }
    }

    // A few chats at a time, each in its own question (owner, 2026-11-27).
    await Future.wait([for (var i = 0; i < rescanAtOnce; i++) worker()]);
    final error = failed;
    if (error != null) Error.throwWithStackTrace(error, failedAt!);
    return RescanResult(
      checked,
      spam,
      skipped: skipped,
      noAnswer: noAnswer,
      kevinAway: kevinAway,
      signedOut: signedOut,
    );
  }

  /// One chat of a rescan.
  static Future<_Rescanned> _rescanOne(
    TextsApi api,
    Kevin kevin,
    RescanChat chat,
  ) async {
    kevin = kevinForSpam(kevin);
    final key = spamKey(chat.id);
    final before = await api.setting(key);
    // The person replied in this chat: they know the number, and it stays
    // away from Kevin, as in the sweep.
    final wrote = await _replied(api, chat.id);
    if (wrote == null) return _Rescanned.skipped;
    if (wrote == _Wrote.yes && before != 'fine') {
      await api.setSetting(key, 'fine');
    }
    // A long chat can't show a reply: its old mark stays, unless it has none.
    if (wrote == _Wrote.cantTell && (before == null || before == 'asked')) {
      await api.setSetting(key, 'fine');
    }
    if (wrote != _Wrote.no) {
      return _Rescanned.skipped;
    }
    // A check of this chat runs now: not read again, and not counted.
    if (!await api.resetSpam(chat.id)) return _Rescanned.skipped;
    final r = await run(
      api: api,
      kevin: kevin,
      threadId: chat.id,
      number: chat.number,
      by: 'rescan',
    );
    final saved = r.saved;
    final answered = saved != null && saved != 'asked';
    // No answer from Kevin: the chat keeps what it had. Not while another
    // check owns it: that check's answer must not be overwritten.
    if (!answered && before != null && await api.resetSpam(chat.id)) {
      await api.setSetting(key, before);
    }
    // Kevin did not read it (the person started it, or it is a contact).
    if (!r.mayScan || (answered && !r.askedNow)) return _Rescanned.skipped;
    if (!answered) return _Rescanned.noAnswer;
    if (saved == 'spam' || saved == 'confirmed') return _Rescanned.spam;
    return _Rescanned.ok;
  }

  /// The person sent the first text of chat [threadId]. Null: the texts
  /// could not be read (then no check now, and no mark).
  static Future<bool?> _startedByMe(TextsApi api, int threadId) async {
    try {
      final texts = await api.messages(threadId, limit: startedByMeReads);
      final wrote = texts.any((t) => t.mine);
      if (!wrote) return false;
      // A long chat: its first text is not in this list. The person wrote
      // in it, so their words stay away from Kevin (privacy first).
      if (texts.length >= startedByMeReads) return true;
      return texts.first.mine;
    } catch (_) {
      return null;
    }
  }

  /// How many texts [_startedByMe] reads to find a chat's first text.
  @visibleForTesting
  static const startedByMeReads = 200;

  /// For tests: forget the scans that run.
  @visibleForTesting
  static void reset() {
    _running.clear();
    thinking.value = const {};
  }

  static Future<SpamResult> _scan(
    TextsApi api,
    Kevin kevin,
    int threadId,
    String number,
    List<TextMessage> texts,
    String by,
  ) async {
    kevin = kevinForSpam(kevin);
    final key = spamKey(threadId);
    try {
      if (!spamOn(await api.setting(spamSetting))) {
        return SpamResult.notCovered;
      }
      // Kevin off in Settings: nothing goes to him, though the spam setting
      // is kept. Read here, each time, not only when a screen opens.
      if (await api.setting(kevinOffSetting) == 'on') {
        return SpamResult.notCovered;
      }
      final before = await api.setting(key);
      // "asked" with no answer yet: a try that runs, or one that was killed
      // (the phone stopped the app). Android says which (spamOpen).
      if (before != null && before != 'asked') return SpamResult(true, before);
      if (before == 'asked' && !await api.spamOpen(threadId)) {
        return SpamResult(true, before);
      }
      // The phone says for sure that the number is in no contact. In
      // doubt (no permission, an error), nothing goes to Kevin.
      if (!await api.isStranger(number)) return SpamResult.notCovered;
      // The person started this chat: they know the number, so its replies
      // never go to Kevin. Saved, so no later check reads the chat again.
      final startedByMe = await _startedByMe(api, threadId);
      if (startedByMe == null) return SpamResult.notCovered;
      if (startedByMe) {
        await api.setSetting(key, 'fine');
        return const SpamResult(true, 'fine');
      }
      // The chat's FIRST texts from that number, not the newest.
      var first = await api.firstIncoming(threadId, spamReads);
      if (first.isEmpty) {
        first = [
          for (final t in texts)
            if (!t.mine && !t.waiting) t,
        ].take(spamReads).toList();
      }
      final lines = linesForKevin(first, spamReads, nameOf: (_) => number);
      if (lines.isEmpty) return const SpamResult(true, null);
      _think(threadId, true);
      // Only when Kevin is home. Any answer counts as done, a clear one or
      // not. With NO answer (an error, an empty reply, too slow) the check
      // is tried again later, at most [spamTries] times (the owner's choice).
      if (await kevin.state() != KevinState.home) {
        return const SpamResult(true, null);
      }
      // Two checks can start at once (the chat list and a new text): only
      // one of them sends the texts.
      final ticket = await api.claimSpam(threadId);
      if (ticket == null) return SpamResult(true, await api.setting(key));
      await api.logSpam(threadId, 'asked Kevin, by $by');
      String? answer;
      try {
        answer = await askWithLimit(kevin, spamPrompt(lines));
      } catch (_) {
        // The answer did not come.
      }
      if (answer == null) return await _noAnswer(api, threadId, ticket);
      // Each write below happens only if this try still owns the chat: a
      // mark the person set while Kevin thought (a block) stays.
      final guess = parseSpam(answer);
      final auto = await api.setting(spamAutoSetting) == 'on';
      final mark = switch (guess) {
        null => 'unclear',
        true => auto ? 'confirmed' : 'spam',
        false => 'ok',
      };
      final saved = await api.answerSpam(threadId, ticket, mark);
      if (saved == 'confirmed' && mark == 'confirmed') {
        await api.setArchived('t:$threadId', spamArchived);
        await api.setPinned('t:$threadId', false);
      }
      return SpamResult(true, saved, askedNow: true);
    } catch (error) {
      // Kevin is away, or the phone gave an error. Nothing is said, but the
      // error type goes in the spam history (a lost archive write hid here).
      await api.logSpam(threadId, 'check error ${error.runtimeType}, by $by');
      return SpamResult.notCovered;
    } finally {
      _think(threadId, false);
    }
  }

  /// Kevin gave no answer. The chat is checked again later (its next text,
  /// the next sweep, or opening it) until it had [spamTries] tries.
  /// Android counts the tries (claimSpam) and keeps "asked" after the last.
  static Future<SpamResult> _noAnswer(
    TextsApi api,
    int threadId,
    int ticket,
  ) async {
    // The person (a block) or a newer try can own the chat now: then it
    // stays as it is.
    final released = await api.releaseSpam(threadId, ticket);
    final mark = await api.setting(spamKey(threadId));
    return SpamResult(true, mark, askedNow: released);
  }

  static void _think(int threadId, bool on) {
    if (thinking.value.contains(threadId) == on) return;
    thinking.value = on
        ? {...thinking.value, threadId}
        : ({...thinking.value}..remove(threadId));
  }
}
