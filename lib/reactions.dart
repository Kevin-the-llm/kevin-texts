// Emoji reactions on plain texts (SMS and MMS).
//
// SMS has no real reactions. A reaction is a normal text with a set
// pattern, and a texting app that knows the pattern shows it as a small
// emoji on the earlier text. We SEND the iPhone pattern ("Liked “…”"),
// because Google Messages and iPhones both turn it into a reaction. We READ
// that pattern and Google Messages' own one (the emoji, then the quoted
// text).
import 'texts.dart';

/// The emoji on the reaction bar, in order. EmojiPicker has the others.
const reactionEmoji = ['👍', '❤️', '😂', '😮', '😢', '👎', '‼️', '❓'];

// The iPhone words for the six classic reactions.
const _verbs = {
  'Liked': '👍',
  'Loved': '❤️',
  'Laughed at': '😂',
  'Emphasized': '‼️',
  'Questioned': '❓',
  'Disliked': '👎',
};
const _nouns = {
  'a like': '👍',
  'a heart': '❤️',
  'a laugh': '😂',
  'an exclamation': '‼️',
  'a question mark': '❓',
  'a dislike': '👎',
};

/// The longest quote that is sent. A longer text is cut and ends in "…".
const quoteMax = 120;

String _oneLine(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

/// For matching only: no emoji style marks, one kind of quote mark and
/// apostrophe, one space. Different phones write these differently.
String _norm(String s) => _oneLine(
  s
      .replaceAll(RegExp('[\uFE0E\uFE0F\u200B-\u200D\u2060]'), '')
      .replaceAll(RegExp('[“”„«»"]'), '"')
      .replaceAll(RegExp('[‘’`´]'), "'"),
);

String _quote(String body) {
  final one = _oneLine(body);
  return one.length > quoteMax ? '${one.substring(0, quoteMax)}…' : one;
}

/// The text to send to react with [emoji] to a text that says [body].
String reactionText(String emoji, String body) {
  final q = _quote(body);
  for (final e in _verbs.entries) {
    if (e.value == emoji) return '${e.key} “$q”';
  }
  return 'Reacted $emoji to “$q”';
}

class Reaction {
  const Reaction(this.emoji, this.quote, {this.removed = false});
  final String emoji;

  /// The words of the text it is for, as quoted (may end in "…").
  final String quote;

  /// "Removed a like from …": take a reaction away.
  final bool removed;
}

const _q = '["“”]';
final _verbRe = RegExp(
  '^(${_verbs.keys.join('|')}) $_q(.+)$_q\$',
  dotAll: true,
);
final _removeRe = RegExp(
  '^Removed (${_nouns.keys.join('|')}) from $_q(.+)$_q\$',
  dotAll: true,
);
// One emoji. Some are long (a flag, a couple with skin tones), and a few are
// built on a digit or on the letter ℹ.
const _emoji =
    '[0-9]\uFE0F?\u20E3|ℹ\uFE0F?|[^\\p{L}\\p{N}\\s"“”]{1,20}';
// The short run of any signs is for words like "a sticker".
final _reactedRe = RegExp(
  '^Reacted (?:with )?($_emoji|.{1,12}?) to $_q(.+)$_q\$',
  unicode: true,
  dotAll: true,
);
// "Liked an image" and the like: a reaction to the newest picture, video
// or attachment.
final _imageRe = RegExp(
  '^(${_verbs.keys.join('|')}) an? (image|photo|picture|video|attachment)\$',
);

/// The quotes that stand for "the newest picture / video / attachment".
const pictureQuote = '\u0000picture';
const videoQuote = '\u0000video';
const attachmentQuote = '\u0000attachment';
// Google Messages: the emoji, a space, then the text in quotes.
final _emojiRe = RegExp(
  '^($_emoji) (?:to )?$_q(.+)$_q\$',
  unicode: true,
  dotAll: true,
);

/// The reaction in [text], or null if it is a normal text.
Reaction? parseReaction(String text) {
  final t = text.trim();
  var m = _verbRe.firstMatch(t);
  if (m != null) return Reaction(_verbs[m[1]]!, m[2]!);
  m = _imageRe.firstMatch(t);
  if (m != null) {
    return Reaction(_verbs[m[1]]!, switch (m[2]) {
      'video' => videoQuote,
      'attachment' => attachmentQuote,
      _ => pictureQuote,
    });
  }
  m = _removeRe.firstMatch(t);
  if (m != null) return Reaction(_nouns[m[1]]!, m[2]!, removed: true);
  m = _reactedRe.firstMatch(t);
  if (m != null) return Reaction(m[1]!, m[2]!);
  m = _emojiRe.firstMatch(t);
  if (m != null) return Reaction(m[1]!, m[2]!);
  return null;
}

/// True if [quote] (maybe cut, ending in "…") is the words of [body].
bool quoteFits(String quote, String body) {
  final q = _norm(quote);
  final b = _norm(body);
  if (q.isEmpty || b.isEmpty) return false;
  if (q == b) return true;
  for (final end in ['…', '...']) {
    if (q.endsWith(end)) {
      final start = q.substring(0, q.length - end.length).trimRight();
      if (start.length >= 8 && b.startsWith(start)) return true;
    }
  }
  return false;
}

/// A weaker match, used only when no text fits [quoteFits]: some phones cut
/// a long quote with no mark at all.
bool quoteStarts(String quote, String body) {
  final q = _norm(quote);
  return q.length >= 20 && _norm(body).startsWith(q);
}

/// One emoji on a text, and who put it there.
class ReactionMark {
  const ReactionMark(this.emoji, this.from, {required this.mine});
  final String emoji;

  /// The phone number of the person who reacted ("" for me).
  final String from;
  final bool mine;
}

/// A saved link from one text to the text it reacts to (see TextsApi.
/// reactionLinks). [target] is a TextMessage.key.
class ReactionLink {
  const ReactionLink(this.target, this.emoji, [this.at = 0]);
  final String target;
  final String emoji;

  /// When it was made (ms). Orders my sent reactions with the same words.
  final int at;

  String get stored => '$target|$emoji|$at';
  static ReactionLink? parse(String? v) {
    if (v == null) return null;
    final parts = v.split('|');
    if (parts.length < 2 || parts[0].isEmpty || parts[1].isEmpty) return null;
    return ReactionLink(
      parts[0],
      parts[1],
      parts.length > 2 ? int.tryParse(parts[2]) ?? 0 : 0,
    );
  }
}

/// The link key for a reaction I SENT: its words and when (the text's own
/// key is not known when it is sent). Two reactions with the same words to
/// different texts are two links.
String sentLinkKey(String body, int at) => 'b:${_norm(body)}#$at';

String _wordsOfSentKey(String key) {
  final hash = key.lastIndexOf('#');
  return hash < 0 ? key.substring(2) : key.substring(2, hash);
}

/// The link key for a text fixed by hand ("This is a reaction").
String fixedLinkKey(TextMessage t) => 'k:${t.key}';

/// The texts to show, with reaction texts taken out, and the reactions for
/// each shown text (by TextMessage.key). [links]: reactions this phone knows
/// for sure (my own, and ones fixed by hand); they win over reading the
/// words. A reaction text whose text can't be found stays a normal text,
/// so nothing is lost. [onHidden] is told each text that became a reaction,
/// with the key of the text it is for.
(List<TextMessage>, Map<String, List<ReactionMark>>) applyReactions(
  List<TextMessage> texts, [
  Map<String, ReactionLink> links = const {},
  void Function(TextMessage reaction, String targetKey)? onHidden,
]) {
  final shown = <TextMessage>[];
  final shownKeys = <String>{};
  final marks = <String, List<ReactionMark>>{};
  // My sent-reaction links by their words, oldest first: each of my
  // reaction texts with those words takes the next one.
  final sent = <String, List<ReactionLink>>{};
  for (final e in links.entries) {
    if (e.key.startsWith('b:')) {
      sent.putIfAbsent(_wordsOfSentKey(e.key), () => []).add(e.value);
    }
  }
  for (final l in sent.values) {
    l.sort((a, b) => a.at.compareTo(b.at));
  }
  void mark(TextMessage from, String target, Reaction r) {
    onHidden?.call(from, target);
    final who = from.mine ? '' : from.address;
    final list = marks.putIfAbsent(target, () => []);
    // One reaction for each person on a text: a new one takes the place of
    // the old one, as in Google Messages.
    list.removeWhere(
      (m) => m.from == who && (r.removed ? m.emoji == r.emoji : true),
    );
    if (!r.removed) list.add(ReactionMark(r.emoji, who, mine: from.mine));
  }

  for (final t in texts) {
    final done = t.state == TextState.done;
    // 1. A link this phone saved. Its text must be on the screen (not a
    // hidden reaction itself), or the reaction would show nowhere.
    var link = done ? links[fixedLinkKey(t)] : null;
    if (link == null && done && t.mine) {
      final queue = sent[_norm(t.body)];
      if (queue != null && queue.isNotEmpty) link = queue.removeAt(0);
    }
    if (link != null && shownKeys.contains(link.target)) {
      mark(t, link.target, Reaction(link.emoji, ''));
      continue;
    }
    // A reaction that is still going out, or failed, stays a normal text:
    // its "Sending" note and its "Tap to send again" must show.
    final r = t.parts.isEmpty && done ? parseReaction(t.body) : null;
    if (r == null) {
      shown.add(t);
      shownKeys.add(t.key);
      continue;
    }
    // 2. The newest earlier text that the quote fits (or, for "Liked an
    // image", the newest earlier picture). A loose match only if no text
    // fits exactly.
    TextMessage? find(bool Function(TextMessage) fits) {
      for (var i = shown.length - 1; i >= 0; i--) {
        if (fits(shown[i])) return shown[i];
      }
      return null;
    }

    final target = switch (r.quote) {
      pictureQuote => find((c) => c.parts.any((p) => p.isImage)),
      videoQuote => find(
        (c) => c.parts.any((p) => p.mime.startsWith('video/')),
      ),
      attachmentQuote => find((c) => c.parts.isNotEmpty),
      _ =>
        find((c) => quoteFits(r.quote, c.body)) ??
            find((c) => quoteStarts(r.quote, c.body)),
    };
    if (target == null) {
      shown.add(t);
      shownKeys.add(t.key);
      continue;
    }
    mark(t, target.key, r);
  }
  marks.removeWhere((_, v) => v.isEmpty);
  return (shown, marks);
}

/// The reaction texts that show as an emoji on one of the texts [targetKeys].
/// They go when those texts are deleted, or they would show as plain texts.
List<TextMessage> reactionsOnTexts(
  List<TextMessage> texts,
  Map<String, ReactionLink> links,
  Set<String> targetKeys,
) {
  final reactions = <TextMessage>[];
  applyReactions(texts, links, (reaction, targetKey) {
    if (targetKeys.contains(targetKey)) reactions.add(reaction);
  });
  return reactions;
}

/// A text that may be a reaction the app could not read: it has quote
/// marks, or starts with an emoji, or with a reaction word. The hold menu
/// offers "This is a reaction" only on these.
bool looksLikeReaction(String body) {
  final t = body.trim();
  if (t.isEmpty || t.length > 400) return false;
  if (RegExp('["“”]').hasMatch(t)) return true;
  if (RegExp(r'^[^\p{L}\p{N}\s]', unicode: true).hasMatch(t)) return true;
  return RegExp(
    r'^(Liked|Loved|Laughed|Emphasi[sz]ed|Questioned|Disliked|Reacted|Removed)\b',
  ).hasMatch(t);
}

/// The emoji a reaction-like text seems to be about, or null.
String? guessEmoji(String body) {
  final r = parseReaction(body);
  if (r != null) return r.emoji;
  final m = RegExp('^(?:$_emoji)', unicode: true).firstMatch(body.trim());
  return m?[0];
}

/// The SHAPE of a text, with no words in it: every letter is x (X for a
/// capital), every digit is 0. Emoji, quote marks, signs and spaces stay,
/// so the pattern can be read without the words.
String reactionShape(String body) => body.replaceAllMapped(
  RegExp(r'(\p{Lu})|(\p{L})|(\p{N})', unicode: true),
  (m) => m[1] != null
      ? 'X'
      : m[2] != null
      ? 'x'
      : '0',
);

/// One line about the text, with no words: who sent it, group, picture,
/// which quote marks.
String shapeFacts(TextMessage t, {required bool group}) {
  final quotes = t.body.contains('“') || t.body.contains('”')
      ? 'curly'
      : t.body.contains('"')
      ? 'straight'
      : 'none';
  return 'From: ${t.mine ? 'me' : 'them'} · Group text: ${group ? 'yes' : 'no'}'
      ' · Picture text: ${t.mms ? 'yes' : 'no'} · Quote marks: $quotes';
}
