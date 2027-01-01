// Snoozing a chat: it makes no notification for a while. Its texts still
// come in and count as unread.
import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'texts.dart';
import 'when.dart';

/// The end of a snooze that lasts until the person turns it off. The same
/// as Snoozes.ALWAYS on the Android side.
const snoozedAlways = -1;

/// The choices, the same as in Google Messages. Null: always.
const _snoozeChoices = <(String, Duration?)>[
  ('For 1 hour', Duration(hours: 1)),
  ('For 8 hours', Duration(hours: 8)),
  ('For 24 hours', Duration(hours: 24)),
  ('Always', null),
];

/// [until]: a snooze's end, in milliseconds, or null for no snooze.
bool isSnoozed(int? until, DateTime now) {
  if (until == null) return false;
  if (until == snoozedAlways) return true;
  return until > now.millisecondsSinceEpoch;
}

/// "Snoozed until 5:00 PM", "Snoozed until tomorrow, 8:00 AM", "Snoozed".
String snoozeWords(int until, DateTime now) {
  if (until == snoozedAlways) return 'Snoozed';
  final end = DateTime.fromMillisecondsSinceEpoch(until);
  final isToday =
      end.year == now.year && end.month == now.month && end.day == now.day;
  if (isToday) return 'Snoozed until ${clock(end)}';
  final when = sendWhen(end, now).replaceFirst('Tomorrow', 'tomorrow');
  return 'Snoozed until $when';
}

/// Ask how long to snooze. Gives the end of the snooze, or null if the
/// person closed the sheet.
Future<int?> _askSnoozeEnd(BuildContext context, DateTime Function() now) {
  int endOf(Duration? length) {
    if (length == null) return snoozedAlways;
    return now().add(length).millisecondsSinceEpoch;
  }

  final k = KevinColors.of(context);
  return showModalBottomSheet<int>(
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
                'Snooze notifications',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: k.ink,
                ),
              ),
            ),
            for (final (words, length) in _snoozeChoices)
              ListTile(
                leading: Icon(Icons.snooze, color: k.ink),
                title: Text(words),
                onTap: () => Navigator.of(context).pop(endOf(length)),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Snooze the chat [key] (see archiveKey) for a time the person picks, or
/// end its snooze if [until] is still to come. Tells the person how it went
/// with [say], and gives the chat's snooze after that.
Future<int?> changeSnooze(
  BuildContext context,
  TextsApi api, {
  required String key,
  required int? until,
  required DateTime Function() now,
  required void Function(String words) say,
}) async {
  int? newEnd;
  if (!isSnoozed(until, now())) {
    newEnd = await _askSnoozeEnd(context, now);
    if (newEnd == null) return until;
  }
  try {
    await api.setSnoozed(key, newEnd);
  } catch (_) {
    say('That did not work. Try again.');
    return until;
  }
  if (newEnd == null) {
    say('Notifications are back on for this chat');
  } else {
    say(snoozeWords(newEnd, now()));
  }
  return newEnd;
}

/// "Snooze" or "Unsnooze", with the snooze's end, in a chat's menu.
class SnoozeTile extends StatelessWidget {
  const SnoozeTile({
    super.key,
    required this.until,
    required this.now,
    this.onTap,
    this.contentPadding,
  });
  final int? until;
  final DateTime now;
  final VoidCallback? onTap;
  final EdgeInsets? contentPadding;

  @override
  Widget build(BuildContext context) {
    final snoozed = isSnoozed(until, now);
    return ListTile(
      contentPadding: contentPadding,
      leading: Icon(
        snoozed ? Icons.notifications_active_outlined : Icons.snooze,
        color: KevinColors.of(context).ink,
      ),
      title: Text(snoozed ? 'Unsnooze chat' : 'Snooze chat'),
      subtitle: snoozed ? Text(snoozeWords(until!, now)) : null,
      onTap: onTap,
    );
  }
}

/// The small clock next to a snoozed chat's name.
class SnoozeMark extends StatelessWidget {
  const SnoozeMark({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 6),
    child: Icon(Icons.snooze, size: 18, color: KevinColors.of(context).soft),
  );
}
