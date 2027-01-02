// "Starred": the texts the person gave a star, from every chat.
import 'package:material_ui/material_ui.dart';

import 'chat_screen.dart' show sameNumber;
import 'look.dart';
import 'parts.dart';
import 'texts.dart';
import 'when.dart';

/// Pops with the [StarredText] the person tapped, to open its chat.
class StarredScreen extends StatefulWidget {
  const StarredScreen({super.key, required this.api, this.now});
  final TextsApi api;
  final DateTime Function()? now;

  @override
  State<StarredScreen> createState() => _StarredScreenState();
}

class _StarredScreenState extends State<StarredScreen> {
  List<StarredText>? _starred;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final starred = await widget.api.starredTexts();
      starred.sort((a, b) => b.text.date.compareTo(a.text.date));
      if (mounted) setState(() => _starred = starred);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _removeStar(StarredText starred) async {
    try {
      await widget.api.setStar(starred.text, false);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That did not save. Try again.')),
      );
      return;
    }
    if (mounted) setState(() => _starred?.remove(starred));
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: k.bg,
        foregroundColor: k.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: const Text(
          'Starred',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(child: _body(k)),
    );
  }

  Widget _body(KevinColors k) {
    final starred = _starred;
    if (_failed) return _note(k, 'The app could not read your starred texts.');
    if (starred == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (starred.isEmpty) {
      return _note(
        k,
        'No starred texts. Press and hold a text in a chat to give it a star.',
      );
    }
    return ListView(children: [for (final one in starred) _row(k, one)]);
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

  Widget _row(KevinColors k, StarredText starred) {
    final chat = starred.chat;
    final now = (widget.now ?? DateTime.now)();
    return ListTile(
      leading: Avatar(
        name: chat.title,
        seed: chat.addresses.isEmpty ? '' : chat.addresses.first,
        size: 40,
        chatKey: 't:${chat.id}',
      ),
      title: Text(
        _from(starred),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontWeight: FontWeight.w700, color: k.ink),
      ),
      subtitle: Text(
        '${_wordsOf(starred.text)}\n${chatWhen(starred.text.date, now)}',
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: k.soft),
      ),
      trailing: IconButton(
        tooltip: 'Remove star',
        onPressed: () => _removeStar(starred),
        icon: Icon(Icons.star, color: k.coralText),
      ),
      onTap: () => Navigator.of(context).pop(starred),
    );
  }

  /// "Sam", "You to Sam", or "Ann in Family".
  String _from(StarredText starred) {
    final chat = starred.chat;
    if (starred.text.mine) return 'You to ${chat.title}';
    if (chat.addresses.length < 2) return chat.title;
    return '${_writer(starred)} in ${chat.title}';
  }

  String _writer(StarredText starred) {
    final chat = starred.chat;
    final number = starred.text.address;
    for (var i = 0; i < chat.names.length; i++) {
      if (sameNumber(chat.addresses[i], number)) return chat.names[i];
    }
    return number;
  }

  String _wordsOf(TextMessage text) {
    if (text.body.trim().isNotEmpty) return text.body.trim();
    if (text.parts.any((part) => part.isImage)) return 'Picture';
    if (text.parts.any((part) => part.isVideo)) return 'Video';
    return 'File';
  }
}
