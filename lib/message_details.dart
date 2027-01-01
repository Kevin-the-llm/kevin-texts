// "Details" of one message: who sent it, when, and what else the phone knows.
import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'reactions.dart';
import 'secure.dart';
import 'texts.dart';
import 'when.dart';

/// One line of the details, such as "From" and "Sam (+1 555 010 0107)".
class MessageDetail {
  const MessageDetail(this.label, this.value);
  final String label, value;
}

/// A person as "Sam (+15550107)", or only the number if it has no name.
String personWithNumber(String name, String number) {
  if (number.isEmpty) return name.isEmpty ? 'Unknown' : name;
  if (name.isEmpty || name == number) return number;
  return '$name ($number)';
}

/// The details of a plain, picture or group text. [people] are the other
/// people in the chat; [personOf] writes one phone number as a person.
List<MessageDetail> textDetails(
  TextMessage text, {
  required List<String> people,
  required String Function(String number) personOf,
  required List<ReactionMark> reactions,
  required DateTime now,
}) {
  final details = [
    MessageDetail('Type', _textType(text, group: people.length > 1)),
    ..._textPeople(text, people, personOf),
    ..._textTimes(text, now),
  ];
  final status = _textStatus(text);
  if (status != null) details.add(MessageDetail('Status', status));
  if (text.parts.isNotEmpty) {
    details.add(MessageDetail('Attached', _attachedWords(text.parts)));
  }
  if (text.size > 0) details.add(MessageDetail('Size', _sizeWords(text.size)));
  if (reactions.isNotEmpty) {
    final lines = [
      for (final reaction in reactions)
        '${reaction.emoji} ${reaction.mine ? 'You' : personOf(reaction.from)}',
    ];
    details.add(MessageDetail('Reactions', lines.join('\n')));
  }
  return details;
}

String _textType(TextMessage text, {required bool group}) {
  if (!text.mms) return 'Text message (SMS)';
  if (group) return 'Group text (MMS)';
  return 'Picture text (MMS)';
}

/// "From", and "To" where it says more than the chat's title does.
List<MessageDetail> _textPeople(
  TextMessage text,
  List<String> people,
  String Function(String number) personOf,
) {
  if (text.mine) {
    return [
      const MessageDetail('From', 'You'),
      MessageDetail('To', people.map(personOf).join('\n')),
    ];
  }
  var sender = text.address;
  if (sender.isEmpty && people.length == 1) sender = people.first;
  return [MessageDetail('From', personOf(sender))];
}

List<MessageDetail> _textTimes(TextMessage text, DateTime now) {
  final sentDate = text.sentDate;
  if (!text.mine) {
    return [
      if (sentDate != null) MessageDetail('Sent', longWhen(sentDate, now)),
      MessageDetail('Received', longWhen(text.date, now)),
    ];
  }
  if (text.state != TextState.done) {
    return [MessageDetail('Written', longWhen(text.date, now))];
  }
  return [MessageDetail('Sent', longWhen(sentDate ?? text.date, now))];
}

/// How the text is doing. Null for one that came in: it is simply here.
String? _textStatus(TextMessage text) {
  if (text.waiting) return 'The phone has not downloaded it yet';
  if (!text.mine) return null;
  if (text.state == TextState.sending) return 'Sending';
  if (text.state == TextState.failed) {
    // "No answer" says it may have gone out, so "Not sent" would be wrong.
    final reason = whyNotSent(text.error);
    if (reason == null) return 'Not sent';
    return text.error == noAnswer ? reason : 'Not sent. $reason';
  }
  return text.delivered ? 'Delivered' : 'Sent';
}

/// "2 pictures", or "1 picture, 1 audio message".
String _attachedWords(List<TextPart> parts) {
  var pictures = 0;
  var videos = 0;
  var audioMessages = 0;
  var contactCards = 0;
  var files = 0;
  for (final part in parts) {
    if (part.isImage) {
      pictures++;
    } else if (part.isVideo) {
      videos++;
    } else if (part.isAudio) {
      audioMessages++;
    } else if (part.isContactCard) {
      contactCards++;
    } else {
      files++;
    }
  }
  return [
    if (pictures > 0) _count(pictures, 'picture'),
    if (videos > 0) _count(videos, 'video'),
    if (audioMessages > 0) _count(audioMessages, 'audio message'),
    if (contactCards > 0) _count(contactCards, 'contact card'),
    if (files > 0) _count(files, 'file'),
  ].join(', ');
}

String _count(int count, String thing) =>
    count == 1 ? '1 $thing' : '$count ${thing}s';

/// "1 KB", "350 KB" or "1.2 MB".
String _sizeWords(int bytes) {
  final kilobytes = (bytes / 1024).ceil();
  if (kilobytes < 1024) return '$kilobytes KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// The details of one message in a secure or private chat. [waiting]: it
/// has not left the phone, because home is not in reach.
List<MessageDetail> secureDetails(
  SecureMessage message, {
  required SecureChat chat,
  required bool waiting,
  required DateTime now,
}) {
  final notSentYet = message.mine && message.state != SecureSend.done;
  return [
    MessageDetail(
      'Type',
      chat.private
          ? 'Private message, end-to-end encrypted'
          : 'Secure message, end-to-end encrypted',
    ),
    if (message.mine) ...[
      const MessageDetail('From', 'You'),
      if (chat.members.isNotEmpty)
        MessageDetail('To', [
          for (final account in chat.members)
            personWithNumber(chat.nameOf(account), account),
        ].join('\n')),
    ] else
      MessageDetail('From', personWithNumber(message.senderName, message.sender)),
    MessageDetail(
      notSentYet ? 'Written' : 'Sent',
      longWhen(message.date, now),
    ),
    if (message.picture != null) const MessageDetail('Attached', '1 picture'),
    if (message.mine)
      MessageDetail('Status', _secureStatus(message.state, waiting)),
  ];
}

String _secureStatus(SecureSend state, bool waiting) {
  if (state == SecureSend.failed) return 'Not sent';
  if (state == SecureSend.done) return 'Sent';
  return waiting ? 'Not sent yet. It waits for home.' : 'Sending';
}

/// Show [details] in a box over the chat.
Future<void> showMessageDetails(
  BuildContext context,
  List<MessageDetail> details,
) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    scrollable: true,
    title: const Text('Message details'),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final detail in details) _DetailRow(detail)],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Close'),
      ),
    ],
  ),
);

class _DetailRow extends StatelessWidget {
  const _DetailRow(this.detail);
  final MessageDetail detail;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            detail.label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: k.soft,
            ),
          ),
          Text(detail.value, style: TextStyle(fontSize: 16, color: k.ink)),
        ],
      ),
    );
  }
}
