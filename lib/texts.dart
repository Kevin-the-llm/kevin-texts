// The phone's plain texts (SMS). The other end of this line is the Android
// side: android/.../TextsBridge.kt. Nothing here talks to a server.
import 'dart:async';

import 'package:flutter/services.dart';

import 'moving_picture.dart';

/// What the app may do on this phone right now.
class TextsStatus {
  const TextsStatus({
    required this.isDefault,
    required this.canRead,
    required this.canSend,
    required this.canContacts,
    required this.canNotify,
    this.knowsOwnNumber = true,
    this.version,
  });

  /// The app's version, for Settings.
  final String? version;

  /// The phone's main texting app. Only that app gets new texts.
  final bool isDefault;
  final bool canRead, canSend, canContacts, canNotify;

  /// Ready to show and send texts.
  /// False if neither the SIM nor the person told the app this phone's
  /// number. Group texts need it.
  final bool knowsOwnNumber;

  bool get ready => isDefault && canRead && canSend;

  static TextsStatus fromMap(Map<Object?, Object?> m) => TextsStatus(
    isDefault: m['isDefault'] == true,
    canRead: m['canRead'] == true,
    canSend: m['canSend'] == true,
    canContacts: m['canContacts'] == true,
    canNotify: m['canNotify'] == true,
    knowsOwnNumber: m['knowsOwnNumber'] != false,
    version: m['version'] is String ? m['version'] as String : null,
  );
}

/// One chat for a rescan: its id and its one phone number.
typedef RescanChat = ({int id, String number});

/// One chat that Kevin may remember: its people and its mark, which says up to
/// where he read (MemoryMark in remember.dart). The mark is empty for a chat
/// that has none.
typedef MemoryChat = ({
  int id,
  String mark,
  List<String> addresses,
  List<String> names,
});

/// Where the background rescan stands (RescanJob.status in Kotlin).
class RescanStatus {
  const RescanStatus({
    this.running = false,
    this.stopping = false,
    this.done = 0,
    this.all = 0,
    this.words,
    this.finished = 0,
  });

  final bool running;

  /// The person tapped Stop; the chats Kevin checks now still end.
  final bool stopping;
  final int done;
  final int all;

  /// The end words of the last rescan, if one ended.
  final String? words;

  /// When the last rescan ended, in ms (0: none since the app started).
  final int finished;
}

/// One chat in the list.
class ChatThread {
  const ChatThread({
    required this.id,
    required this.date,
    required this.addresses,
    required this.names,
    required this.snippet,
    required this.unread,
    this.pinned = false,
    this.pinRank = 0,
    this.groupName,
  });

  final int id;
  final DateTime date;

  /// The name the person gave this chat, if any. Only on this phone.
  final String? groupName;

  /// The phone numbers in the chat. More than one for a group.
  final List<String> addresses;

  /// A contact's name for each number, or the number itself.
  final List<String> names;
  final String snippet;
  final int unread;

  /// The person pinned it to the top of the list.
  final bool pinned;

  /// Where it is among the pinned chats: 0 is the top. The person sets the
  /// order by dragging.
  final int pinRank;

  ChatThread copyWith({bool? pinned, int? pinRank}) => ChatThread(
    id: id,
    date: date,
    addresses: addresses,
    names: names,
    snippet: snippet,
    unread: unread,
    pinned: pinned ?? this.pinned,
    pinRank: pinRank ?? this.pinRank,
    groupName: groupName,
  );

  /// The name the person gave the chat, or the names of its people
  /// (Logic.chatTitle).
  String get title =>
      groupName ?? (names.isEmpty ? 'No number' : names.join(', '));

  static ChatThread fromMap(Map<Object?, Object?> m) => ChatThread(
    id: _int(m['id']),
    date: DateTime.fromMillisecondsSinceEpoch(_int(m['date'])),
    addresses: _strings(m['addresses']),
    names: _strings(m['names']),
    snippet: '${m['snippet'] ?? ''}',
    unread: _int(m['unread']),
    pinned: m['pinned'] == true,
    pinRank: _int(m['pinRank']),
    groupName: m['groupName'] is String ? m['groupName'] as String : null,
  );
}

enum TextState { done, sending, failed }

/// One attached file of a picture text.
class TextPart {
  const TextPart(this.id, this.mime, this.name);
  final int id;
  final String mime, name;
  bool get isImage => mime.startsWith('image/');
  bool get isVideo => mime.startsWith('video/');
  bool get isAudio => mime.startsWith('audio/');
  bool get isContactCard =>
      const ['text/x-vcard', 'text/vcard', 'text/directory'].contains(mime) ||
      name.toLowerCase().endsWith('.vcf');
}

/// How it went to open a file in another app (AttachedFiles.kt).
enum FileOpened {
  opened,

  /// The phone has no app for this kind of file.
  noApp,

  /// The file is itself an app, so it is not opened.
  isApp,
  failed,
}

/// A sound that the phone has loaded: it plays, or is paused.
class SoundState {
  const SoundState({required this.playing, required this.position});
  final bool playing;
  final Duration position;
}

/// A picture or a video the person chose to send, or a voice message. The
/// phone keeps the file itself under [token]; [small] is a little picture of
/// it for the screen.
class Picked {
  const Picked(
    this.token,
    this.small, {
    this.video = false,
    this.gif = false,
  }) : voiceLength = null;

  /// A voice message. It has no little picture.
  Picked.voice(this.token, Duration length)
    : small = Uint8List(0),
      video = false,
      gif = false,
      voiceLength = length;
  final int token;
  final Uint8List small;
  final bool video;

  /// A GIF that moves, or a sticker that does.
  final bool gif;

  /// How long the voice message is. Null for a picture or a video.
  final Duration? voiceLength;
  bool get isVoice => voiceLength != null;

  /// A video, a GIF or a voice message can fill a whole text: it goes on its
  /// own.
  bool get goesAlone => video || gif || isVoice;

  /// What it is, for the person.
  String get kind {
    if (isVoice) return 'voice message';
    if (video) return 'video';
    if (gif) return 'GIF';
    return 'picture';
  }
}

/// The person did not let the app use the microphone.
class MicrophoneNotAllowed implements Exception {
  const MicrophoneNotAllowed();
}

/// A SIM that is on in this phone.
class Sim {
  const Sim(this.id, this.name);
  final int id;
  final String name;
}

/// The phone's SIMs, and the one that a chat's texts go out from.
class ChatSims {
  const ChatSims(this.sims, this.currentId);
  final List<Sim> sims;
  final int currentId;

  /// With one SIM there is nothing to choose.
  bool get hasChoice => sims.length > 1;

  /// Null: the phone is set to ask each time, and no SIM is chosen here.
  Sim? get current {
    for (final sim in sims) {
      if (sim.id == currentId) return sim;
    }
    return null;
  }

  static ChatSims fromMap(Map<Object?, Object?> m) {
    final sims = m['sims'];
    return ChatSims([
      for (final sim in sims is List ? sims : const [])
        if (sim is Map) Sim(_int(sim['id']), '${sim['name'] ?? ''}'),
    ], _int(m['current']));
  }
}

/// A text that waits on the phone until [sendAt].
class ScheduledText {
  const ScheduledText({
    required this.id,
    required this.title,
    required this.body,
    required this.sendAt,
    this.pictures = 0,
    this.videos = 0,
    this.voiceMessages = 0,
    this.mayHaveFailed = false,
    this.simName,
  });
  final int id;

  /// The title of its chat.
  final String title;
  final String body;
  final DateTime sendAt;
  final int pictures, videos, voiceMessages;

  /// It was tried and did not end well. It waits for the person: sent again
  /// by itself, it could go out twice.
  final bool mayHaveFailed;

  /// The SIM chosen for it. Null: none was chosen, or it is gone.
  final String? simName;

  bool get hasAttachments => pictures + videos + voiceMessages > 0;

  /// Its words, and what is attached.
  String get preview {
    if (voiceMessages > 0) {
      return body.isEmpty ? 'A voice message' : 'A voice message: $body';
    }
    if (videos > 0) return body.isEmpty ? 'A video' : 'A video: $body';
    if (pictures == 0) return body;
    final count = pictures == 1 ? 'A picture' : '$pictures pictures';
    return body.isEmpty ? count : '$count: $body';
  }

  static ScheduledText fromMap(Map<Object?, Object?> m) => ScheduledText(
    id: _int(m['id']),
    title: '${m['title'] ?? ''}',
    body: '${m['body'] ?? ''}',
    sendAt: DateTime.fromMillisecondsSinceEpoch(_int(m['sendAt'])),
    pictures: _int(m['pictures']),
    videos: _int(m['videos']),
    voiceMessages: _int(m['voiceMessages']),
    mayHaveFailed: m['mayHaveFailed'] == true,
    simName: m['sim'] is String ? m['sim'] as String : null,
  );
}

/// The picked video is too long for one text, even made small.
class VideoTooLong implements Exception {
  const VideoTooLong(this.seconds);

  /// About the longest video that fits, in seconds.
  final int seconds;
}

/// Words for a video that does not fit in a text. [seconds] 0: its length
/// fits, but it could not be made small enough.
String videoTooLongWords(int seconds) {
  if (seconds <= 0) {
    return 'That video could not be made small enough for a text. Try a shorter one.';
  }
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  final most = minutes == 0
      ? '$seconds seconds'
      : rest == 0
      ? '$minutes minute${minutes == 1 ? '' : 's'}'
      : '$minutes min $rest s';
  return 'That video is too long for a text. A text can hold about $most of video.';
}

/// Words and pictures typed in a chat and not sent yet.
class UnsentDraft {
  const UnsentDraft(this.words, this.pictures);
  final String words;
  final List<Picked> pictures;
}

/// The chats that are open now, by chat key (`t:<thread>`, `s:<room>`),
/// each with a way to take its unsent draft. A chat that is opened again
/// (a share, a notification) keeps those words instead of losing them.
final openDrafts = <String, UnsentDraft Function()>{};

/// The draft of a chat that had [old] in its box and gets [words] and
/// [pictures] now: the old ones first. [left] are the pictures past the
/// five a text holds; they are not used.
({String? words, List<Picked> pictures, List<Picked> left}) mergeDraft(
  UnsentDraft? old,
  String? words,
  List<Picked> pictures,
) {
  final oldWords = old?.words.trim() ?? '';
  final newWords = words?.trim() ?? '';
  String? merged;
  if (oldWords.isEmpty) {
    merged = words;
  } else if (newWords.isEmpty) {
    merged = old!.words;
  } else {
    merged = '$oldWords\n$newWords';
  }
  final kept = <Picked>[];
  final left = <Picked>[];
  for (final p in [...?old?.pictures, ...pictures]) {
    if (fitsWith(kept, p)) {
      kept.add(p);
    } else {
      left.add(p);
    }
  }
  return (words: merged, pictures: kept, left: left);
}

/// True if [next] can go in one text with [chosen]: at most five pictures,
/// or one video, GIF or voice message on its own.
bool fitsWith(List<Picked> chosen, Picked next) {
  if (chosen.isEmpty) return true;
  if (next.goesAlone || chosen.any((p) => p.goesAlone)) return false;
  return chosen.length < 5;
}

/// One text in a chat.
class TextMessage {
  const TextMessage({
    required this.id,
    required this.threadId,
    required this.address,
    required this.body,
    required this.date,
    required this.mine,
    required this.state,
    this.mms = false,
    this.waiting = false,
    this.delivered = false,
    this.error = 0,
    this.parts = const [],
    this.sentDate,
    this.size = 0,
    this.code,
  });

  final int id, threadId;
  final String address, body;
  final DateTime date;

  /// The user sent it.
  final bool mine;
  final TextState state;

  /// A picture or group text. Its [id] is not in the same list as a plain
  /// text's id, so the two are told apart by this.
  final bool mms;

  /// The phone company holds it and the phone has not fetched it yet.
  final bool waiting;

  /// The phone company reported that it arrived (delivery reports on).
  final bool delivered;

  /// Why the phone did not send it ([whyNotSent]); 0 or -1 for no reason.
  final int error;
  final List<TextPart> parts;

  /// When it left the sender's phone, if the phone knows. [date] is when it
  /// came in here, or when the user wrote it.
  final DateTime? sentDate;

  /// A picture text's size in bytes; 0 if the phone does not know.
  final int size;

  /// The sign-in code in a text that came in (VerificationCode.kt), or null.
  final String? code;

  /// One name for this text in a list, different for a plain text and a
  /// picture text with the same [id].
  String get key => '${mms ? 'm' : 's'}$id';

  static TextMessage fromMap(Map<Object?, Object?> m) => TextMessage(
    id: _int(m['id']),
    threadId: _int(m['thread']),
    address: '${m['address'] ?? ''}',
    body: '${m['body'] ?? ''}',
    date: DateTime.fromMillisecondsSinceEpoch(_int(m['date'])),
    mine: m['mine'] == true,
    state: switch (m['state']) {
      'failed' => TextState.failed,
      'sending' => TextState.sending,
      _ => TextState.done,
    },
    mms: m['mms'] == true,
    waiting: m['waiting'] == true,
    delivered: m['delivered'] == true,
    error: _int(m['error']),
    parts: [
      for (final p in m['parts'] is List ? m['parts'] as List : const [])
        if (p is Map)
          TextPart(_int(p['id']), '${p['mime'] ?? ''}', '${p['name'] ?? ''}'),
    ],
    sentDate: _int(m['sentDate']) > 0
        ? DateTime.fromMillisecondsSinceEpoch(_int(m['sentDate']))
        : null,
    size: _int(m['size']),
    code: m['code'] is String ? m['code'] as String : null,
  );
}

/// A chat in the trash, and how many texts of it are there.
class TrashedChat {
  const TrashedChat({
    required this.chat,
    required this.count,
    required this.snippet,
    required this.goneAt,
  });
  final ChatThread chat;
  final int count;

  /// The words of its newest text there.
  final String snippet;

  /// When it is deleted for good.
  final DateTime goneAt;

  static TrashedChat fromMap(Map<Object?, Object?> m) {
    final chat = m['chat'], count = m['count'], goneAt = m['goneAt'];
    return TrashedChat(
      chat: ChatThread.fromMap(chat is Map ? chat : const {}),
      count: count is int ? count : 0,
      snippet: '${m['snippet'] ?? ''}',
      goneAt: DateTime.fromMillisecondsSinceEpoch(goneAt is int ? goneAt : 0),
    );
  }
}

/// A text with a star, and the chat it is in.
class StarredText {
  const StarredText(this.text, this.chat);
  final TextMessage text;
  final ChatThread chat;

  static StarredText fromMap(Map<Object?, Object?> m) {
    final chat = m['chat'], text = m['text'];
    return StarredText(
      TextMessage.fromMap(text is Map ? text : const {}),
      ChatThread.fromMap(chat is Map ? chat : const {}),
    );
  }
}

/// A failed text's code: the phone never said how it went (Logic.kt).
const noAnswer = -2;

/// The reason a plain text did not go out, for the person, with its code.
/// Null if the phone gave no reason. 1 and up are Android's own codes
/// (SmsManager.RESULT_...); -2 and -3 are this app's (Logic.kt). -1 is
/// Android's "no code", and what older versions of this app saved.
String? whyNotSent(int code) {
  if (code == 0 || code == -1) return null;
  final words = switch (code) {
    noAnswer => 'It may have been sent: the phone did not say.',
    -3 => 'The phone refused it.',
    2 => 'The phone\'s radio is off. Check airplane mode.',
    4 => 'There is no cell service.',
    5 || 106 => 'Too many texts in a short time. Wait a while.',
    6 => 'The SIM only allows some numbers.',
    7 || 8 => 'The phone does not allow texts to this short number.',
    // Airplane mode gives 100 on some phones (seen on Android 11).
    9 || 100 =>
      'The phone\'s radio is off or not ready. Check airplane mode, then '
          'restart the phone.',
    10 || 102 => 'The phone company refused it.',
    17 || 112 || 116 => 'The phone company\'s network had a problem.',
    20 || 117 => 'The phone company or SIM does not allow it.',
    32 => 'No SIM is chosen for texts. Check the SIM settings.',
    120 => 'There is no SIM.',
    122 => 'The phone company blocks texts for now.',
    _ => 'The phone could not send it.',
  };
  return '$words (Code $code)';
}

class Contact {
  const Contact(this.name, this.number);
  final String name, number;
}

/// Why the app was opened: from a notification, or to write to a number.
class Launch {
  const Launch({
    this.threadId,
    this.to = const [],
    this.body,
    this.share = false,
    this.pictures = const [],
    this.videos = 0,
    this.failed = 0,
    this.more = 0,
    this.newChat = false,
    this.alone = 0,
    this.tooLong,
    this.textKey,
    this.textTime,
  });
  final int? threadId;

  /// Kevin's link to one text of the chat: its key and its time in ms.
  final String? textKey;
  final int? textTime;
  final List<String> to;
  final String? body;

  /// From another app's share menu. [threadId] is set when the person
  /// tapped a chat's face there; if not, they pick the chat.
  final bool share;

  /// Shared pictures, ready to send (tokens, as from [TextsApi.pickPicture]).
  final List<Picked> pictures;

  /// Shared files that were left out: videos past the one a text holds,
  /// files that could not be read, pictures past the five a text holds, and
  /// pictures left out because a video goes on its own ([alone]).
  final int videos, failed, more, alone;

  /// Set when the shared video was too long: about the longest that fits,
  /// in seconds.
  final int? tooLong;

  /// The app icon's "New conversation": pick who to text.
  final bool newChat;

  static Launch? fromMap(Map<Object?, Object?>? m) {
    if (m == null) return null;
    if (m['share'] == true) return _shareFromMap(m);
    if (m['new'] == true) return const Launch(newChat: true);
    final thread = m['thread'];
    final to = _strings(m['to']);
    // A widget names the chat and, in case that chat is gone, its numbers.
    if (thread is int) {
      return Launch(
        threadId: thread,
        to: to,
        textKey: m['text'] as String?,
        textTime: m['textTime'] as int?,
      );
    }
    final body = m['body'];
    if (to.isEmpty && body is! String) return null;
    return Launch(to: to, body: body is String ? body : null);
  }
}

/// A share from another app (ShareIn.kt).
Launch _shareFromMap(Map<Object?, Object?> m) {
  final thread = m['thread'];
  final body = m['body'];
  final pictures = <Picked>[];
  final raw = m['pictures'];
  if (raw is List) {
    for (final p in raw) {
      if (p is! Map) continue;
      final token = p['token'], small = p['small'];
      if (token is int && small is Uint8List) {
        pictures.add(
          Picked(
            token,
            small,
            video: p['video'] == true,
            gif: p['movingGif'] == true,
          ),
        );
      }
    }
  }
  return Launch(
    threadId: thread is int ? thread : null,
    body: body is String ? body : null,
    share: true,
    pictures: pictures,
    videos: _int(m['videos']),
    failed: _int(m['failed']),
    more: _int(m['more']),
    alone: _int(m['alone']),
    tooLong: m['tooLong'] is int ? m['tooLong'] as int : null,
  );
}

int _int(Object? v) => v is int ? v : 0;
List<String> _strings(Object? v) => v is List
    ? [
        for (final x in v)
          if (x is String) x,
      ]
    : const [];

/// The answer to "prove it is you".
enum Unlock {
  ok,

  /// Not proved: a wrong try, or the person closed the question.
  no,

  /// The phone has no screen lock, so it can't ask.
  noLock,
}

/// What the screens need from the phone's texts. Tests use a fake one.
abstract interface class TextsApi {
  /// Fires when a text arrives, is sent, is read, or is deleted.
  Stream<void> get changes;

  /// Fires when the open app is asked to show something. Then [takeLaunch].
  Stream<void> get launches;
  Future<TextsStatus> status();

  /// Ask the phone to make this its texting app. True if it now is.
  Future<bool> requestDefault();

  /// Ask for what is still missing. True if the app may read texts.
  Future<bool> requestPermissions();
  Future<Launch?> takeLaunch();

  /// The chats, newest first. [limit]: only the newest that many, plus all
  /// pinned chats. That one is quick, for the first look at the list.
  Future<List<ChatThread>> threads({int? limit});

  /// The newest [limit] texts of a chat, oldest first.
  Future<List<TextMessage>> messages(int threadId, {int limit});

  /// The chats with [words] in any of their texts, also old ones.
  Future<Set<int>> chatsWithWords(String words);

  /// The texts of one chat with [words] in them, also old ones, oldest first.
  Future<List<TextMessage>> textsWithWords(int threadId, String words);

  /// Send to one person or to a group. With [pictures] (tokens from
  /// [pickPicture]) or more than one person, it goes as a picture text.
  /// [thread]: the chat, so it shows in the phone's share menu.
  /// False if the phone did not take the text at all.
  Future<bool> send(
    List<String> addresses,
    String body, {
    List<int> pictures,
    int? thread,
  });

  /// The phone's SIMs, and the one that [send] uses for this chat.
  Future<ChatSims> chatSims(int threadId);

  /// Send this chat's texts from the SIM [simId] from now on.
  Future<void> chooseSim(int threadId, int simId);

  /// Keep a text on the phone and send it at [sendAt]. [pictures] as in
  /// [send]. False if the phone did not take it.
  Future<bool> scheduleText(
    int threadId,
    List<String> addresses,
    String body,
    DateTime sendAt, {
    List<int> pictures,
  });

  /// The texts that wait, the next one first. No [threadId]: in all chats.
  Future<List<ScheduledText>> scheduledTexts({int? threadId});

  /// Give a scheduled text another time. False: it already went out.
  Future<bool> moveScheduledText(int id, DateTime sendAt);

  /// Send a scheduled text now. False: it did not go out.
  Future<bool> sendScheduledText(int id);

  /// Forget a scheduled text. False: it already went out.
  Future<bool> deleteScheduledText(int id);

  /// False: Android may send a scheduled text late (up to about an hour)
  /// until the person lets the app wake up at an exact time.
  Future<bool> maySendOnTime();

  /// Open the phone's switch for that. False if the phone has none.
  Future<bool> askToSendOnTime();
  Future<void> markRead(int threadId);

  /// Mark the newest text that came in on a chat as not read. False if no
  /// text ever came in on it.
  Future<bool> markUnread(int threadId);

  /// Put a chat in the trash for 30 days. Its scheduled texts are deleted.
  /// A text that comes later starts the chat again without the old texts.
  Future<void> moveToTrash(int threadId);

  /// The chats in the trash.
  Future<List<TrashedChat>> trashedChats();

  /// Take a chat out of the trash, back to where it was.
  Future<void> restoreChat(int threadId);

  /// Delete what the trash holds of a chat now. There is no way back.
  Future<void> deleteForGood(int threadId);

  /// Hide the app from screenshots and screen recorders, or show it again.
  /// On while a private chat is on the screen.
  Future<void> setSecure(bool on);

  /// Ask the person to prove it is them: a fingerprint, or the phone's PIN.
  /// The phone asks. The app gets only the answer.
  Future<Unlock> unlock();

  /// Open a link from a text in the browser or a maps app, after the person
  /// said yes. Only web links and "geo:" map spots. False if nothing can
  /// open it.
  Future<bool> openLink(String url);

  /// Open the phone's own call app with [number] filled in. The person
  /// starts the call there. False if the phone has no call app.
  Future<bool> openCallApp(String number);

  /// Open the phone's page that says which chats may float in a bubble.
  /// False if the phone has none (before Android 11).
  Future<bool> openBubbleSettings();

  /// The name the person gave a chat, or null. Groups and chats with one
  /// person alike.
  Future<String?> groupName(int threadId);

  /// Name a chat, or take its name away (null). Only this phone knows
  /// the name. Gives the name as it was saved.
  Future<String?> setGroupName(int threadId, String? name);

  /// The color the person picked for each chat: the chat's key (see
  /// archiveKey) to the color's name (see ChatColor).
  Future<Map<String, String>> chatColors();

  /// Pick a chat's color, or give it the app's own again (null).
  Future<void> setChatColor(String key, String? color);

  /// The pinned chats' keys (see archiveKey), top first. Text chats and
  /// secure chats share one order.
  Future<List<String>> pins();

  /// Keep the chat [key] at the top of the list, or let it go.
  Future<void> setPinned(String key, bool on);

  /// Put the pinned chats in this order, top first. A new pin goes to the
  /// bottom of the pins.
  Future<void> setPinOrder(List<String> keys);

  /// True only if the app may read the contacts and [number] is in none of
  /// them. False when in doubt.
  Future<bool> isStranger(String number);

  /// The first [limit] plain texts that came in on a chat, oldest first.
  Future<List<TextMessage>> firstIncoming(int threadId, int limit);

  /// Reactions this phone knows for sure in one chat (see ReactionLink).
  Future<Map<String, String>> reactionLinks(int threadId);

  /// Save a reaction link, or remove it ([value] null).
  Future<void> setReactionLink(int threadId, String link, String? value);

  /// The ones of [emoji] that this phone has a picture for.
  Future<Set<String>> drawableEmoji(List<String> emoji);

  /// The phone's own block list.
  Future<List<String>> blocked();

  /// Put a number on the phone's block list. False if the phone said no.
  Future<bool> block(String number);
  Future<void> unblock(String number);

  /// One of the app's own settings, or null if it was never set.
  Future<String?> setting(String key);
  Future<void> setSetting(String key, String? value);

  /// The words typed in a chat and not sent yet, or null. [chatKey]:
  /// `t:<thread>` or `s:<secure chat>`. The phone keeps them sealed.
  Future<String?> draft(String chatKey);
  Future<void> setDraft(String chatKey, String? words);

  /// Mark chat [threadId] as sent to Kevin for a spam check ("asked"), as
  /// one more try, only if [spamOpen]. Gives the try's ticket, or null:
  /// another check has it, or had it.
  Future<int?> claimSpam(int threadId);

  /// The try with [ticket] got Kevin's [mark]. Saved only if that try still
  /// owns the chat (a mark the person set meanwhile stays). Gives back the
  /// chat's mark after it.
  Future<String?> answerSpam(int threadId, int ticket, String mark);

  /// The try with [ticket] got no answer: if it still owns the chat, the
  /// chat may be tried again (or stays "asked" after its last try).
  Future<bool> releaseSpam(int threadId, int ticket);

  /// Kevin may check chat [threadId] now: no answer yet (a try that was
  /// killed counts as none), and tries left.
  Future<bool> spamOpen(int threadId);

  /// The chats with a mark for Kevin's memory. Unless the person picks the
  /// chats, also every chat with a text since they made that choice.
  Future<List<MemoryChat>> memoryChats();

  /// Every chat's spam mark (see spamKey), by chat id.
  Future<Map<int, String>> spamMarks();

  /// Write one line in the phone's spam history (SpamLog.kt): fixed words,
  /// never a text or a number. It never fails.
  Future<void> logSpam(int threadId, String event);

  /// Write one error in the phone's error history (ErrorLog.kt): its type and
  /// where in the code it was, never its message. It never fails.
  Future<void> logError(String where, String type, List<String> places);

  /// What a debug log is made of (DebugLog.kt). See debugLogText.
  Future<Map<String, Object?>> debugLog();

  /// Let the person pick an app to send [text] with. False: there is none.
  Future<bool> shareText(String text);

  /// Start "Check all chats again" in the background (RescanService.kt).
  /// False: one runs already, or Android did not allow it.
  Future<bool> startRescan(List<RescanChat> chats);

  /// Where the background rescan stands.
  Future<RescanStatus> rescanStatus();

  /// Stop the background rescan after the chats Kevin checks now.
  Future<void> stopRescan();

  /// Forget chat [threadId]'s spam check (mark and tries), for a rescan.
  /// False: a check of it runs now, and nothing changed.
  Future<bool> resetSpam(int threadId);

  /// The archived chats: key (see archiveKey) to the chat's unread count
  /// when it was archived.
  Future<Map<String, int>> archived();

  /// Archive a chat with its unread count now, or bring it back (null).
  Future<void> setArchived(String key, int? unread);

  /// The snoozed chats: key (see archiveKey) to the time the snooze ends, in
  /// milliseconds, or snoozedAlways.
  Future<Map<String, int>> snoozes();

  /// Snooze a chat until [until], or end its snooze (null).
  Future<void> setSnoozed(String key, int? until);
  Future<void> deleteMessage(int id, {bool mms});

  /// Delete these texts of one chat, with their stars and reaction links.
  /// True if the chat has no texts left: then the chat is gone too. Throws
  /// if the phone did not delete all of them.
  Future<bool> deleteTexts(int threadId, List<TextMessage> texts);

  /// The stars in one chat: a text's key to its time in ms. The phone can
  /// give a deleted text's id to a new one, so both must match.
  Future<Map<String, int>> stars(int threadId);

  /// Give a text a star, or take it away.
  Future<void> setStar(TextMessage text, bool on);

  /// Every text with a star, from all chats.
  Future<List<StarredText>> starredTexts();

  /// Save pictures and videos of picture texts (part ids) to the phone's
  /// gallery. Gives how many were saved.
  Future<int> saveMedia(List<int> partIds);

  /// Make pictures and videos of picture texts (part ids) ready to send
  /// again. The answer is a share with no words (see [Launch.share]).
  Future<Launch> forwardMedia({
    required List<int> pictures,
    required List<int> videos,
  });

  /// The chat for these phone numbers. The phone makes one if there is none.
  Future<int> threadFor(List<String> addresses);

  /// Let the person choose a picture or a video to send. Null if they chose
  /// none. A video is made small first (it takes some seconds); one that
  /// can't fit even then throws [VideoTooLong].
  /// [secure]: for a secure chat, so pictures only, and not made as small.
  Future<Picked?> pickPicture({bool secure = false});

  /// Make a picture ready to send: a GIF or a sticker from the keyboard. Null
  /// if the phone can't use it.
  Future<Picked?> insertPicture(Uint8List bytes);

  /// Forget a chosen picture that will not be sent.
  Future<void> dropPicture(int token);

  /// A picture of a picture text, made small: its long side is near [side].
  Future<Uint8List?> part(int id, {int side});

  /// A little picture of a picture text's video: its first frame.
  Future<Uint8List?> videoThumb(int id);

  /// Play a picture text's video in the phone's video player. False if it
  /// could not be read.
  Future<bool> openVideo(int id);

  /// Delete the copies of videos and files made for other apps (a chat
  /// closes).
  Future<void> forgetViewCopies();

  /// The bytes of an attached file. Null if it can't be read.
  Future<Uint8List?> smallFile(int id);

  /// Open an attached file in the phone's app for it.
  Future<FileOpened> openFile(int id);

  /// How long a sound is. Null if the phone can't read it.
  Future<Duration?> soundLength(int id);

  /// Play a sound, or pause it when it plays. Any other sound stops. False
  /// if it can't be played. [unsent]: [id] is the token of a voice message
  /// that is not sent yet.
  Future<bool> toggleSound(int id, {bool unsent});

  /// Where a sound is. Null when it did not start or has ended.
  Future<SoundState?> soundState(int id, {bool unsent});

  /// Stop any sound (a chat closes).
  Future<void> stopSound();

  /// Start to record a voice message. Gives the longest one that fits in a
  /// text, or null if the phone can't record now. Throws
  /// [MicrophoneNotAllowed] when the person said no to the microphone.
  Future<Duration?> startRecording();

  /// Stop, and give the voice message. Null if nothing was recorded.
  Future<Picked?> finishRecording();

  /// Stop, and keep nothing.
  Future<void> cancelRecording();

  /// This phone's own number, typed by the person. Null forgets it.
  Future<void> setOwnNumber(String? number);

  /// How many picture texts the phone company holds that the phone could
  /// not fetch yet.
  Future<int> waitingPictureTexts();

  /// Try again to fetch them.
  Future<void> fetchWaiting();

  /// Tell the phone which chat is on the screen, so it shows no
  /// notification for it. Null: no chat is on the screen.
  Future<void> setOpenThread(int? threadId);
  Future<List<Contact>> contacts();
}

class Texts implements TextsApi {
  Texts() {
    _methods.setMethodCallHandler((call) async {
      if (call.method == 'launch') _launches.add(null);
    });
  }

  static const _methods = MethodChannel('io.github.kevin_the_llm.kevintexts/texts');
  static const _events = EventChannel('io.github.kevin_the_llm.kevintexts/changes');
  final _launches = StreamController<void>.broadcast();

  @override
  late final Stream<void> changes = _events.receiveBroadcastStream().map<void>(
    (_) {},
  );

  @override
  Stream<void> get launches => _launches.stream;

  @override
  Future<TextsStatus> status() async => TextsStatus.fromMap(
    await _methods.invokeMapMethod<Object?, Object?>('status') ?? const {},
  );

  @override
  Future<bool> requestDefault() async =>
      await _methods.invokeMethod<bool>('requestDefault') ?? false;

  @override
  Future<bool> requestPermissions() async =>
      await _methods.invokeMethod<bool>('requestPermissions') ?? false;

  @override
  Future<Launch?> takeLaunch() async {
    final launch = await _methods.invokeMapMethod<Object?, Object?>(
      'takeLaunch',
    );
    if (launch == null) return null;
    return Launch.fromMap(await _withGifsReady(launch));
  }

  @override
  Future<List<ChatThread>> threads({int? limit}) async => [
    for (final m
        in await _methods.invokeListMethod<Object?>('threads', {
              'limit': limit,
            }) ??
            const [])
      if (m is Map) ChatThread.fromMap(m),
  ];

  @override
  Future<List<TextMessage>> messages(int threadId, {int limit = 200}) async => [
    for (final m
        in await _methods.invokeListMethod<Object?>('messages', {
              'thread': threadId,
              'limit': limit,
            }) ??
            const [])
      if (m is Map) TextMessage.fromMap(m),
  ];

  @override
  Future<bool> send(
    List<String> addresses,
    String body, {
    List<int> pictures = const [],
    int? thread,
  }) async =>
      await _methods.invokeMethod<bool>('send', {
        'addresses': addresses,
        'body': body,
        'pictures': pictures,
        'thread': ?thread,
      }) ??
      false;

  @override
  Future<ChatSims> chatSims(int threadId) async => ChatSims.fromMap(
    await _methods.invokeMapMethod<Object?, Object?>('chatSims', {
          'thread': threadId,
        }) ??
        const {},
  );

  @override
  Future<void> chooseSim(int threadId, int simId) => _methods
      .invokeMethod<void>('chooseSim', {'thread': threadId, 'sim': simId});

  @override
  Future<bool> scheduleText(
    int threadId,
    List<String> addresses,
    String body,
    DateTime sendAt, {
    List<int> pictures = const [],
  }) async =>
      await _methods.invokeMethod<bool>('scheduleText', {
        'thread': threadId,
        'addresses': addresses,
        'body': body,
        'pictures': pictures,
        'sendAt': sendAt.millisecondsSinceEpoch,
      }) ??
      false;

  @override
  Future<List<ScheduledText>> scheduledTexts({int? threadId}) async {
    final found = await _methods.invokeListMethod<Object?>('scheduledTexts', {
      'thread': threadId,
    });
    return [
      for (final m in found ?? const [])
        if (m is Map) ScheduledText.fromMap(m),
    ];
  }

  @override
  Future<bool> moveScheduledText(int id, DateTime sendAt) async =>
      await _methods.invokeMethod<bool>('moveScheduledText', {
        'id': id,
        'sendAt': sendAt.millisecondsSinceEpoch,
      }) ??
      false;

  @override
  Future<bool> sendScheduledText(int id) async =>
      await _methods.invokeMethod<bool>('sendScheduledText', {'id': id}) ??
      false;

  @override
  Future<bool> deleteScheduledText(int id) async =>
      await _methods.invokeMethod<bool>('deleteScheduledText', {'id': id}) ??
      false;

  @override
  Future<bool> maySendOnTime() async =>
      await _methods.invokeMethod<bool>('maySendOnTime') ?? true;

  @override
  Future<bool> askToSendOnTime() async =>
      await _methods.invokeMethod<bool>('askToSendOnTime') ?? false;

  @override
  Future<void> markRead(int threadId) =>
      _methods.invokeMethod<void>('markRead', {'thread': threadId});

  @override
  Future<bool> markUnread(int threadId) async =>
      await _methods.invokeMethod<bool>('markUnread', {'thread': threadId}) ??
      false;

  @override
  Future<Set<int>> chatsWithWords(String words) async {
    final found = await _methods.invokeListMethod<int>('chatsWithWords', {
      'words': words,
    });
    return {...?found};
  }

  @override
  Future<List<TextMessage>> textsWithWords(int threadId, String words) async {
    final found = await _methods.invokeListMethod<Object?>('textsWithWords', {
      'thread': threadId,
      'words': words,
    });
    return [
      for (final text in found ?? const [])
        if (text is Map) TextMessage.fromMap(text),
    ];
  }

  @override
  Future<void> moveToTrash(int threadId) =>
      _methods.invokeMethod<void>('moveToTrash', {'thread': threadId});

  @override
  Future<List<TrashedChat>> trashedChats() async {
    final found = await _methods.invokeListMethod<Object?>('trashedChats');
    return [
      for (final trashed in found ?? const [])
        if (trashed is Map) TrashedChat.fromMap(trashed),
    ];
  }

  @override
  Future<void> restoreChat(int threadId) =>
      _methods.invokeMethod<void>('restoreChat', {'thread': threadId});

  @override
  Future<void> deleteForGood(int threadId) =>
      _methods.invokeMethod<void>('deleteForGood', {'thread': threadId});

  @override
  Future<void> setSecure(bool on) =>
      _methods.invokeMethod<void>('setSecure', {'on': on});

  @override
  Future<Unlock> unlock() async {
    try {
      return switch (await _methods.invokeMethod<String>('unlock')) {
        'ok' => Unlock.ok,
        'noLock' => Unlock.noLock,
        // Any other answer is a no.
        _ => Unlock.no,
      };
    } catch (_) {
      return Unlock.no;
    }
  }

  @override
  Future<bool> openLink(String url) async {
    try {
      return await _methods.invokeMethod<bool>('openLink', {'url': url}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openBubbleSettings() async =>
      await _methods.invokeMethod<bool>('openBubbleSettings') ?? false;

  @override
  Future<bool> openCallApp(String number) async {
    try {
      final opened = await _methods.invokeMethod<bool>('openCallApp', {
        'number': number,
      });
      return opened ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<Map<String, String>> reactionLinks(int threadId) async {
    final m = await _methods.invokeMapMethod<String, Object?>('reactionLinks', {
      'thread': threadId,
    });
    return {
      for (final e in (m ?? const {}).entries)
        if (e.value is String) e.key: e.value as String,
    };
  }

  @override
  Future<Set<String>> drawableEmoji(List<String> emoji) async {
    final drawable = await _methods.invokeListMethod<String>('drawableEmoji', {
      'emoji': emoji,
    });
    return {...?drawable};
  }

  @override
  Future<void> setReactionLink(int threadId, String link, String? value) =>
      _methods.invokeMethod<void>('setReactionLink', {
        'thread': threadId,
        'link': link,
        'value': value,
      });

  @override
  Future<bool> isStranger(String number) async {
    try {
      return await _methods.invokeMethod<bool>('isStranger', {
            'number': number,
          }) ==
          true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<TextMessage>> firstIncoming(int threadId, int limit) async => [
    for (final m
        in await _methods.invokeListMethod<Object?>('firstIncoming', {
              'thread': threadId,
              'limit': limit,
            }) ??
            const [])
      if (m is Map) TextMessage.fromMap(m),
  ];

  @override
  Future<List<String>> blocked() async => [
    for (final n
        in await _methods.invokeListMethod<Object?>('blocked') ?? const [])
      if (n is String) n,
  ];

  @override
  Future<bool> block(String number) async =>
      await _methods.invokeMethod<bool>('block', {'number': number}) ?? false;

  @override
  Future<void> unblock(String number) =>
      _methods.invokeMethod<void>('unblock', {'number': number});

  @override
  Future<String?> setting(String key) =>
      _methods.invokeMethod<String>('setting', {'key': key});

  @override
  Future<void> setSetting(String key, String? value) =>
      _methods.invokeMethod<void>('setSetting', {'key': key, 'value': value});

  @override
  Future<int?> claimSpam(int threadId) async {
    final ticket = await _methods.invokeMethod<int>('claimSpam', {
      'thread': threadId,
    });
    return ticket == null || ticket <= 0 ? null : ticket;
  }

  @override
  Future<String?> answerSpam(int threadId, int ticket, String mark) =>
      _methods.invokeMethod<String>('answerSpam', {
        'thread': threadId,
        'ticket': ticket,
        'mark': mark,
      });

  @override
  Future<bool> spamOpen(int threadId) async =>
      await _methods.invokeMethod<bool>('spamOpen', {'thread': threadId}) ??
      false;

  @override
  Future<bool> releaseSpam(int threadId, int ticket) async =>
      await _methods.invokeMethod<bool>('releaseSpam', {
        'thread': threadId,
        'ticket': ticket,
      }) ??
      false;

  @override
  Future<void> logSpam(int threadId, String event) async {
    try {
      await _methods.invokeMethod<void>('logSpam', {
        'thread': threadId,
        'event': event,
      });
    } catch (_) {
      // The history is a help for a bug report, never a reason to stop.
    }
  }

  @override
  Future<void> logError(String where, String type, List<String> places) async {
    try {
      await _methods.invokeMethod<void>('logError', {
        'where': where,
        'type': type,
        'places': places,
      });
    } catch (_) {
      // An error here would be logged again, without end.
    }
  }

  @override
  Future<Map<String, Object?>> debugLog() async =>
      await _methods.invokeMapMethod<String, Object?>('debugLog') ?? const {};

  @override
  Future<bool> shareText(String text) async =>
      await _methods.invokeMethod<bool>('shareText', {'text': text}) ?? false;

  @override
  Future<bool> startRescan(List<RescanChat> chats) async =>
      await _methods.invokeMethod<bool>('startRescan', {
        'ids': [for (final c in chats) c.id],
        'numbers': [for (final c in chats) c.number],
      }) ??
      false;

  @override
  Future<RescanStatus> rescanStatus() async {
    final m = await _methods.invokeMapMethod<String, Object?>('rescanStatus');
    if (m == null) return const RescanStatus();
    int number(Object? v) => v is num ? v.toInt() : 0;
    return RescanStatus(
      running: m['running'] == true,
      stopping: m['stopping'] == true,
      done: number(m['done']),
      all: number(m['all']),
      words: m['words'] as String?,
      finished: number(m['finished']),
    );
  }

  @override
  Future<void> stopRescan() => _methods.invokeMethod<void>('stopRescan');

  @override
  Future<bool> resetSpam(int threadId) async =>
      await _methods.invokeMethod<bool>('resetSpam', {'thread': threadId}) ??
      false;

  @override
  Future<String?> draft(String chatKey) =>
      _methods.invokeMethod<String>('draft', {'chat': chatKey});

  @override
  Future<void> setDraft(String chatKey, String? words) => _methods
      .invokeMethod<void>('setDraft', {'chat': chatKey, 'words': words});

  @override
  Future<List<MemoryChat>> memoryChats() async {
    final raw = await _methods.invokeListMethod<Object?>('memoryChats') ?? [];
    final chats = <MemoryChat>[];
    for (final chat in raw) {
      if (chat is! Map) continue;
      chats.add((
        id: _int(chat['id']),
        mark: '${chat['mark'] ?? ''}',
        addresses: _strings(chat['addresses']),
        names: _strings(chat['names']),
      ));
    }
    return chats;
  }

  @override
  Future<Map<int, String>> spamMarks() async {
    final m = await _methods.invokeMapMethod<String, Object?>('spamMarks');
    final marks = <int, String>{};
    for (final e in (m ?? const {}).entries) {
      final id = int.tryParse(e.key);
      final mark = e.value;
      if (id != null && mark is String) marks[id] = mark;
    }
    return marks;
  }

  @override
  Future<Map<String, int>> archived() async {
    final m = await _methods.invokeMapMethod<String, Object?>('archived');
    return {
      for (final e in (m ?? const {}).entries)
        if (e.value is int) e.key: e.value as int,
    };
  }

  @override
  Future<void> setArchived(String key, int? unread) =>
      _methods.invokeMethod<void>('setArchived', {'key': key, 'date': unread});

  @override
  Future<Map<String, int>> snoozes() async {
    final snoozes = await _methods.invokeMapMethod<String, int>('snoozes');
    return snoozes ?? const {};
  }

  @override
  Future<void> setSnoozed(String key, int? until) =>
      _methods.invokeMethod<void>('setSnoozed', {'key': key, 'until': until});

  @override
  Future<String?> groupName(int threadId) =>
      _methods.invokeMethod<String>('groupName', {'thread': threadId});

  @override
  Future<String?> setGroupName(int threadId, String? name) => _methods
      .invokeMethod<String>('setGroupName', {'thread': threadId, 'name': name});

  @override
  Future<Map<String, String>> chatColors() async =>
      await _methods.invokeMapMethod<String, String>('chatColors') ?? const {};

  @override
  Future<void> setChatColor(String key, String? color) => _methods
      .invokeMethod<void>('setChatColor', {'key': key, 'color': color});

  @override
  Future<List<String>> pins() async =>
      await _methods.invokeListMethod<String>('pins') ?? const [];

  @override
  Future<void> setPinned(String key, bool on) =>
      _methods.invokeMethod<void>('setPinned', {'key': key, 'on': on});

  @override
  Future<void> setPinOrder(List<String> keys) =>
      _methods.invokeMethod<void>('setPinOrder', {'keys': keys});

  @override
  Future<void> deleteMessage(int id, {bool mms = false}) =>
      _methods.invokeMethod<void>('deleteMessage', {'id': id, 'mms': mms});

  @override
  Future<bool> deleteTexts(int threadId, List<TextMessage> texts) async {
    final chatIsGone = await _methods.invokeMethod<bool>('deleteTexts', {
      'thread': threadId,
      'sms': [
        for (final text in texts)
          if (!text.mms) text.id,
      ],
      'mms': [
        for (final text in texts)
          if (text.mms) text.id,
      ],
    });
    return chatIsGone ?? false;
  }

  @override
  Future<Map<String, int>> stars(int threadId) async =>
      await _methods.invokeMapMethod<String, int>('stars', {
        'thread': threadId,
      }) ??
      const {};

  @override
  Future<void> setStar(TextMessage text, bool on) =>
      _methods.invokeMethod<void>('setStar', {
        'thread': text.threadId,
        'text': text.key,
        'date': on ? text.date.millisecondsSinceEpoch : null,
      });

  @override
  Future<List<StarredText>> starredTexts() async {
    final found = await _methods.invokeListMethod<Object?>('starredTexts');
    return [
      for (final starred in found ?? const [])
        if (starred is Map) StarredText.fromMap(starred),
    ];
  }

  @override
  Future<int> saveMedia(List<int> partIds) async =>
      await _methods.invokeMethod<int>('saveMedia', {'ids': partIds}) ?? 0;

  @override
  Future<Launch> forwardMedia({
    required List<int> pictures,
    required List<int> videos,
  }) async {
    final ready = await _methods.invokeMapMethod<Object?, Object?>(
      'forwardMedia',
      {'pictures': pictures, 'videos': videos},
    );
    return _shareFromMap(await _withGifsReady(ready ?? const {}));
  }

  @override
  Future<int> threadFor(List<String> addresses) async =>
      await _methods.invokeMethod<int>('threadFor', {'addresses': addresses}) ??
      -1;

  @override
  Future<Picked?> pickPicture({bool secure = false}) async {
    final m = await _methods.invokeMapMethod<Object?, Object?>('pickPicture', {
      'secure': secure,
    });
    final gif = m?['gif'];
    if (gif is Uint8List) return insertPicture(gif);
    final token = m?['token'], small = m?['small'];
    if (m?['tooLong'] == true) throw VideoTooLong(_int(m?['seconds']));
    if (token is! int || small is! Uint8List) return null;
    return Picked(token, small, video: m?['video'] == true);
  }

  @override
  Future<Picked?> insertPicture(Uint8List bytes) async {
    final limit = await _methods.invokeMethod<int>('pictureLimit') ?? 0;
    final gif = await movingGif(bytes, limit);
    if (gif != null) {
      final token = await _methods.invokeMethod<int>('keepGif', {'bytes': gif});
      return token == null ? null : Picked(token, gif, gif: true);
    }
    final still = await _methods.invokeMapMethod<Object?, Object?>(
      'keepPicture',
      {'bytes': bytes},
    );
    final token = still?['token'], small = still?['small'];
    if (token is! int || small is! Uint8List) return null;
    return Picked(token, small);
  }

  /// A share or a forward from the phone, with its GIF made ready to send.
  Future<Map<Object?, Object?>> _withGifsReady(
    Map<Object?, Object?> share,
  ) async {
    final items = share['pictures'];
    if (items is! List) return share;
    final ready = <Object?>[];
    var failed = _int(share['failed']);
    for (final item in items) {
      final gif = item is Map ? item['gif'] : null;
      if (gif is! Uint8List) {
        ready.add(item);
        continue;
      }
      final picked = await insertPicture(gif).catchError((_) => null);
      if (picked == null) {
        failed++;
        continue;
      }
      ready.add({
        'token': picked.token,
        'small': picked.small,
        'movingGif': picked.gif,
      });
    }
    return {...share, 'pictures': ready, 'failed': failed};
  }

  @override
  Future<void> dropPicture(int token) =>
      _methods.invokeMethod<void>('dropPicture', {'token': token});

  @override
  Future<Uint8List?> part(int id, {int side = 600}) =>
      _methods.invokeMethod<Uint8List>('part', {'id': id, 'side': side});

  @override
  Future<Uint8List?> videoThumb(int id) =>
      _methods.invokeMethod<Uint8List>('videoThumb', {'id': id});

  @override
  Future<void> forgetViewCopies() =>
      _methods.invokeMethod<void>('forgetViewCopies');

  @override
  Future<Uint8List?> smallFile(int id) =>
      _methods.invokeMethod<Uint8List>('smallFile', {'id': id});

  @override
  Future<FileOpened> openFile(int id) async {
    final answer = await _methods.invokeMethod<String>('openFile', {'id': id});
    return FileOpened.values.asNameMap()[answer] ?? FileOpened.failed;
  }

  @override
  Future<Duration?> soundLength(int id) async {
    final length = await _methods.invokeMethod<int>('soundLength', {'id': id});
    return length == null ? null : Duration(milliseconds: length);
  }

  @override
  Future<bool> toggleSound(int id, {bool unsent = false}) async =>
      await _methods.invokeMethod<bool>('toggleSound', {
        'id': id,
        'unsent': unsent,
      }) ??
      false;

  @override
  Future<SoundState?> soundState(int id, {bool unsent = false}) async {
    final sound = await _methods.invokeMapMethod<String, Object?>(
      'soundState',
      {'id': id, 'unsent': unsent},
    );
    if (sound == null) return null;
    return SoundState(
      playing: sound['playing'] == true,
      position: Duration(milliseconds: _int(sound['position'])),
    );
  }

  @override
  Future<void> stopSound() => _methods.invokeMethod<void>('stopSound');

  @override
  Future<Duration?> startRecording() async {
    final answer = await _methods.invokeMapMethod<String, Object?>(
      'startRecording',
    );
    if (answer?['notAllowed'] == true) throw const MicrophoneNotAllowed();
    if (answer?['recording'] != true) return null;
    return Duration(seconds: _int(answer?['longestSeconds']));
  }

  @override
  Future<Picked?> finishRecording() async {
    final recording = await _methods.invokeMapMethod<String, Object?>(
      'finishRecording',
    );
    final token = recording?['token'];
    if (token is! int) return null;
    final length = Duration(milliseconds: _int(recording?['lengthMs']));
    return Picked.voice(token, length);
  }

  @override
  Future<void> cancelRecording() =>
      _methods.invokeMethod<void>('cancelRecording');

  @override
  Future<bool> openVideo(int id) async =>
      await _methods.invokeMethod<bool>('openVideo', {'id': id}) ?? false;

  @override
  Future<void> setOwnNumber(String? number) =>
      _methods.invokeMethod<void>('setOwnNumber', {'number': number});

  @override
  Future<int> waitingPictureTexts() async =>
      await _methods.invokeMethod<int>('waiting') ?? 0;

  @override
  Future<void> fetchWaiting() => _methods.invokeMethod<void>('fetchWaiting');

  @override
  Future<void> setOpenThread(int? threadId) =>
      _methods.invokeMethod<void>('setOpenThread', {'thread': threadId ?? -1});

  @override
  Future<List<Contact>> contacts() async => [
    for (final m
        in await _methods.invokeListMethod<Object?>('contacts') ?? const [])
      if (m is Map && m['name'] is String && m['number'] is String)
        Contact(m['name'] as String, m['number'] as String),
  ];
}
