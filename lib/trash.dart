// "Trash": the deleted chats, which the phone keeps for 30 days.
import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'parts.dart';
import 'texts.dart';

class TrashScreen extends StatefulWidget {
  const TrashScreen({super.key, required this.api, this.now});
  final TextsApi api;
  final DateTime Function()? now;

  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  List<TrashedChat>? _chats;
  bool _failed = false;

  /// Something is being restored or deleted: the buttons wait.
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final chats = await widget.api.trashedChats();
      // The one deleted last is at the top.
      chats.sort((a, b) => b.goneAt.compareTo(a.goneAt));
      if (!mounted) return;
      setState(() {
        _chats = chats;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _restore(TrashedChat trashed) async {
    final isRestored = await _changeEach([trashed], widget.api.restoreChat);
    if (isRestored) _say('${trashed.chat.title} is back in your chats.');
  }

  Future<void> _deleteForGood(TrashedChat trashed) async {
    final sure = await _askToDelete(
      'Delete for good?',
      'The chat with ${trashed.chat.title} goes away from this phone. You '
          'can\'t get it back.',
    );
    if (sure) await _changeEach([trashed], widget.api.deleteForGood);
  }

  Future<void> _empty(List<TrashedChat> chats) async {
    final sure = await _askToDelete(
      'Empty the trash?',
      'Everything in the trash goes away from this phone. You can\'t get it '
          'back.',
    );
    if (sure) await _changeEach(chats, widget.api.deleteForGood);
  }

  /// Do [change] to each of [chats] and read the trash again. False if one
  /// failed; the others are still done.
  Future<bool> _changeEach(
    List<TrashedChat> chats,
    Future<void> Function(int threadId) change,
  ) async {
    if (!mounted) return false;
    setState(() => _busy = true);
    var allWorked = true;
    for (final trashed in chats) {
      try {
        await change(trashed.chat.id);
      } catch (_) {
        allWorked = false;
      }
    }
    await _load();
    if (!mounted) return false;
    setState(() => _busy = false);
    if (!allWorked) _say('That did not work. Try again.');
    return allWorked;
  }

  void _say(String words) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(words)));
  }

  Future<bool> _askToDelete(String title, String words) async {
    final answer = await showDialog<bool>(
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
    );
    return answer == true;
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final chats = _chats ?? const <TrashedChat>[];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: k.bg,
        foregroundColor: k.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: const Text(
          'Trash',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        actions: [
          if (chats.isNotEmpty)
            TextButton(
              onPressed: _busy ? null : () => _empty(chats),
              child: const Text('Empty'),
            ),
        ],
      ),
      body: SafeArea(child: _body(k)),
    );
  }

  Widget _body(KevinColors k) {
    final chats = _chats;
    if (_failed) return _note(k, 'The app could not read the trash.');
    if (chats == null) return const Center(child: CircularProgressIndicator());
    if (chats.isEmpty) {
      return _note(
        k,
        'The trash is empty. Chats you delete stay here for 30 days.',
      );
    }
    return ListView(children: [for (final trashed in chats) _row(k, trashed)]);
  }

  Widget _note(KevinColors k, String words) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        words,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 16, color: k.soft),
      ),
    ),
  );

  Widget _row(KevinColors k, TrashedChat trashed) {
    final chat = trashed.chat;
    final texts = trashed.count == 1 ? '1 text' : '${trashed.count} texts';
    return ListTile(
      leading: Avatar(
        name: chat.title,
        seed: chat.addresses.isEmpty ? '' : chat.addresses.first,
        size: 40,
        chatKey: 't:${chat.id}',
      ),
      title: Text(
        chat.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontWeight: FontWeight.w700, color: k.ink),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (trashed.snippet.isNotEmpty)
            Text(
              trashed.snippet,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: k.soft),
            ),
          Text(
            '$texts, ${_timeLeft(trashed)}',
            style: TextStyle(color: k.soft),
          ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Restore ${chat.title}',
            onPressed: _busy ? null : () => _restore(trashed),
            icon: const Icon(Icons.restore),
          ),
          IconButton(
            tooltip: 'Delete ${chat.title} for good',
            onPressed: _busy ? null : () => _deleteForGood(trashed),
            icon: const Icon(Icons.delete_forever_outlined),
          ),
        ],
      ),
    );
  }

  /// "30 days left", "1 day left", or "goes away today".
  String _timeLeft(TrashedChat trashed) {
    final now = (widget.now ?? DateTime.now)();
    final hoursLeft = trashed.goneAt.difference(now).inHours;
    if (hoursLeft < 24) return 'goes away today';
    final daysLeft = (hoursLeft / 24).round();
    return daysLeft == 1 ? '1 day left' : '$daysLeft days left';
  }
}
