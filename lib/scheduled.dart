// Scheduled texts: picking a time, and the texts that wait for theirs.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'texts.dart';
import 'when.dart';

/// A time the person can pick with one tap.
typedef SendTime = ({String label, DateTime at});

/// The times to offer at [now], as in Google Messages. One that is less than
/// an hour away is left out.
List<SendTime> quickSendTimes(DateTime now) {
  final times = [
    (label: 'Later today', at: DateTime(now.year, now.month, now.day, 18)),
    (label: 'Tonight', at: DateTime(now.year, now.month, now.day, 21)),
    (label: 'Tomorrow', at: DateTime(now.year, now.month, now.day + 1, 8)),
  ];
  final soonest = now.add(const Duration(hours: 1));
  return [
    for (final time in times)
      if (!time.at.isBefore(soonest)) time,
  ];
}

/// Ask when to send a text. Null: the person picked no time.
Future<DateTime?> askSendTime(
  BuildContext context,
  TextsApi api,
  DateTime Function() now,
) async {
  final isOnTime = await api.maySendOnTime();
  if (!context.mounted) return null;
  final picked = await showModalBottomSheet<Object>(
    context: context,
    backgroundColor: KevinColors.of(context).card,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => _SendTimeSheet(
      times: quickSendTimes(now()),
      now: now(),
      isOnTime: isOnTime,
    ),
  );
  if (!context.mounted) return null;
  if (picked is DateTime) return picked;
  if (picked == _SheetChoice.allowOnTime) {
    final isOpen = await api.askToSendOnTime();
    if (!isOpen && context.mounted) {
      _say(context, 'This phone has no setting for it.');
    }
    return null;
  }
  if (picked == _SheetChoice.otherTime) return _askDateAndTime(context, now);
  return null;
}

enum _SheetChoice { otherTime, allowOnTime }

Future<DateTime?> _askDateAndTime(
  BuildContext context,
  DateTime Function() now,
) async {
  final start = now();
  final day = await showDatePicker(
    context: context,
    initialDate: start,
    firstDate: start,
    lastDate: DateTime(start.year + 1, start.month, start.day),
  );
  if (day == null || !context.mounted) return null;
  final nextHour = TimeOfDay(hour: (start.hour + 1) % 24, minute: 0);
  final time = await showTimePicker(context: context, initialTime: nextHour);
  if (time == null || !context.mounted) return null;
  final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
  if (at.isAfter(now())) return at;
  _say(context, 'That time has passed. Pick a later one.');
  return null;
}

void _say(BuildContext context, String words) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(words),
      behavior: SnackBarBehavior.floating,
      margin: chatNoteMargin,
    ),
  );
}

class _SendTimeSheet extends StatelessWidget {
  const _SendTimeSheet({
    required this.times,
    required this.now,
    required this.isOnTime,
  });
  final List<SendTime> times;
  final DateTime now;
  final bool isOnTime;

  @override
  Widget build(BuildContext context) {
    final navigator = Navigator.of(context);
    return SafeArea(
      // A phone on its side has no room for all of it at once.
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 20),
            const Text(
              'Send later',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            for (final time in times)
              ListTile(
                leading: const Icon(Icons.schedule),
                title: Text(time.label),
                trailing: Text(sendWhen(time.at, now)),
                onTap: () => navigator.pop(time.at),
              ),
            ListTile(
              leading: const Icon(Icons.edit_calendar_outlined),
              title: const Text('Pick a date and time'),
              onTap: () => navigator.pop(_SheetChoice.otherTime),
            ),
            if (!isOnTime)
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('Texts may go out up to an hour late'),
                subtitle: const Text(
                  'Tap to let Kevin Texts send at the exact time.',
                ),
                onTap: () => navigator.pop(_SheetChoice.allowOnTime),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// The texts that wait for their time, in one chat or (with no [threadId]) in
/// all of them. A tap on one offers what can be done with it.
class ScheduledList extends StatefulWidget {
  const ScheduledList({
    super.key,
    required this.api,
    required this.now,
    this.threadId,
    this.onEdit,
    this.whenEmpty = const SizedBox.shrink(),
  });
  final TextsApi api;
  final DateTime Function() now;
  final int? threadId;

  /// Put the words of a text back in the text box. Null: there is no box.
  final void Function(String words)? onEdit;

  /// Shown when no text waits.
  final Widget whenEmpty;

  @override
  State<ScheduledList> createState() => _ScheduledListState();
}

class _ScheduledListState extends State<ScheduledList> {
  List<ScheduledText> _texts = const [];
  late final StreamSubscription<void> _changes;

  @override
  void initState() {
    super.initState();
    _changes = widget.api.changes.listen((_) => _load(), onError: (_) {});
    _load();
  }

  @override
  void dispose() {
    _changes.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final texts = await widget.api.scheduledTexts(threadId: widget.threadId);
      if (mounted) setState(() => _texts = texts);
    } catch (_) {
      // The list stays as it was.
    }
  }

  Future<void> _tap(ScheduledText text) async {
    final choice = await showModalBottomSheet<_TextChoice>(
      context: context,
      backgroundColor: KevinColors.of(context).card,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => _TextChoices(
        // A picture can't go back to the box, so only words can be edited.
        canEdit: widget.onEdit != null && !text.hasAttachments,
      ),
    );
    if (!mounted || choice == null) return;
    try {
      await _do(choice, text);
    } catch (_) {
      if (mounted) _say(context, 'That did not work. Try again.');
    }
    await _load();
  }

  Future<void> _do(_TextChoice choice, ScheduledText text) async {
    switch (choice) {
      case _TextChoice.sendNow:
        final isSent = await widget.api.sendScheduledText(text.id);
        if (!isSent && mounted) _say(context, 'The text did not go out.');
      case _TextChoice.move:
        final at = await askSendTime(context, widget.api, widget.now);
        if (at == null) return;
        final isMoved = await widget.api.moveScheduledText(text.id, at);
        if (!isMoved) _sayGone();
      case _TextChoice.edit:
        final isTaken = await widget.api.deleteScheduledText(text.id);
        if (!isTaken) return _sayGone();
        if (mounted) widget.onEdit?.call(text.body);
      case _TextChoice.delete:
        final isDeleted = await widget.api.deleteScheduledText(text.id);
        if (!isDeleted) _sayGone();
    }
  }

  void _sayGone() {
    if (mounted) _say(context, 'This text already went out.');
  }

  @override
  Widget build(BuildContext context) {
    if (_texts.isEmpty) return widget.whenEmpty;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      children: [
        for (final text in _texts)
          _ScheduledCard(
            text: text,
            now: widget.now(),
            hasTitle: widget.threadId == null,
            onTap: () => _tap(text),
          ),
      ],
    );
  }
}

enum _TextChoice { sendNow, move, edit, delete }

class _TextChoices extends StatelessWidget {
  const _TextChoices({required this.canEdit});
  final bool canEdit;

  @override
  Widget build(BuildContext context) {
    Widget line(IconData icon, String words, _TextChoice choice) => ListTile(
      leading: Icon(icon),
      title: Text(words),
      onTap: () => Navigator.of(context).pop(choice),
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            line(Icons.arrow_upward, 'Send now', _TextChoice.sendNow),
            line(Icons.schedule, 'Change the time', _TextChoice.move),
            if (canEdit)
              line(Icons.edit_outlined, 'Edit the text', _TextChoice.edit),
            line(Icons.delete_outline, 'Delete', _TextChoice.delete),
          ],
        ),
      ),
    );
  }
}

/// One text that waits: its words and its time.
class _ScheduledCard extends StatelessWidget {
  const _ScheduledCard({
    required this.text,
    required this.now,
    required this.hasTitle,
    required this.onTap,
  });
  final ScheduledText text;
  final DateTime now;

  /// Show which chat it is for.
  final bool hasTitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final failed = text.mayHaveFailed;
    final simWords = text.simName == null ? '' : ', from ${text.simName}';
    final when = failed
        ? 'This may not have gone out. Tap to choose.'
        : 'Scheduled for ${sendWhen(text.sendAt, now)}$simWords';
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      elevation: 0,
      color: k.card,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: failed ? k.coralText : k.edge),
      ),
      child: ListTile(
        leading: Icon(
          failed ? Icons.error_outline : Icons.schedule,
          color: k.chipInk,
        ),
        title: Text(
          hasTitle ? '${text.title}: ${text.preview}' : text.preview,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(when),
        onTap: onTap,
      ),
    );
  }
}

/// Every scheduled text, from Settings. A text to someone new is in no chat
/// on the main page until it goes out, so it is found here.
class ScheduledScreen extends StatelessWidget {
  const ScheduledScreen({super.key, required this.api, this.now});
  final TextsApi api;
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: k.bg,
        foregroundColor: k.ink,
        title: const Text('Scheduled texts'),
      ),
      body: ScheduledList(
        api: api,
        now: now ?? DateTime.now,
        whenEmpty: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              'No text waits to go out. To schedule one, press and hold Send '
              'in a chat.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, color: k.soft),
            ),
          ),
        ),
      ),
    );
  }
}
