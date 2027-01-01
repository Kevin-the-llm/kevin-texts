// "Share to": another app shared words, a link or pictures. The person
// picks the chat. Nothing is sent here: the chat opens with a draft.
import 'package:material_ui/material_ui.dart';

import 'chat_list.dart';
import 'look.dart';
import 'parts.dart';
import 'secure.dart';
import 'texts.dart';

/// The person wants a new plain text chat for the share.
class ShareToNew {
  const ShareToNew();
}

/// The chats a share can go to: the chat list without archived chats,
/// filtered by [query].
List<Object> shareRows(
  List<ChatThread> texts,
  List<SecureChat> secure,
  Map<String, int> archive,
  String query,
) {
  final rows = <Object>[];
  for (final chat in chatRows(filterThreads(texts, query), secure, query)) {
    if (!isArchived(archive, chat)) rows.add(chat);
  }
  return rows;
}

/// What the person must know about the parts of a share that were left
/// out. Null when nothing was.
String? shareNote(Launch share) {
  final parts = <String>[];
  final tooLong = share.tooLong;
  if (tooLong != null) parts.add(videoTooLongWords(tooLong));
  if (share.videos > 0) {
    parts.add('A text holds one video. The others were left out.');
  }
  if (share.alone > 0) {
    parts.add('A video goes in a text on its own. The pictures were left out.');
  }
  if (share.more > 0) {
    parts.add('A text holds 5 pictures. The others were left out.');
  }
  if (share.failed == 1) parts.add('One file did not work.');
  if (share.failed > 1) parts.add('${share.failed} files did not work.');
  if (parts.isEmpty) return null;
  return parts.join(' ');
}

/// True if the share has nothing the app can send.
bool shareIsEmpty(Launch share) =>
    (share.body == null || share.body!.trim().isEmpty) &&
    share.pictures.isEmpty;

/// Pops with the chat the person picked: a [ChatThread], a [SecureChat], or
/// [ShareToNew]. Null: they went back.
class ShareScreen extends StatefulWidget {
  const ShareScreen({
    super.key,
    required this.share,
    required this.texts,
    required this.secure,
    required this.archive,
    this.title = 'Share to',
    this.kevinOff = false,
  });
  final String title;

  /// The words may be from a private chat: they can't go to a secure chat
  /// where Kevin can help, because he could read them there.
  final bool kevinOff;
  final Launch share;
  final List<ChatThread> texts;
  final List<SecureChat> secure;
  final Map<String, int> archive;

  @override
  State<ShareScreen> createState() => _ShareScreenState();
}

class _ShareScreenState extends State<ShareScreen> {
  final _box = TextEditingController();

  @override
  void initState() {
    super.initState();
    _box.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _box.dispose();
    super.dispose();
  }

  bool get _hasPictures => widget.share.pictures.isNotEmpty;
  bool get _hasVideo => widget.share.pictures.any((p) => p.video);

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final rows = shareRows(
      widget.texts,
      widget.secure,
      widget.archive,
      _box.text,
    );
    return Scaffold(
      appBar: AppBar(
        backgroundColor: k.bg,
        foregroundColor: k.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: Text(
          widget.title,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            _preview(k),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: TextField(
                controller: _box,
                style: TextStyle(fontSize: 16, color: k.ink),
                decoration: InputDecoration(
                  hintText: 'Find a chat',
                  hintStyle: TextStyle(color: k.soft),
                  prefixIcon: Icon(Icons.search, color: k.soft),
                  filled: true,
                  fillColor: k.card,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide(color: k.edge),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide(color: k.coralText, width: 2),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: k.chip,
                      child: Icon(Icons.add, color: k.chipInk),
                    ),
                    title: Text(
                      'New text',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: k.ink,
                      ),
                    ),
                    onTap: () => Navigator.of(context).pop(const ShareToNew()),
                  ),
                  for (final chat in rows.take(300)) _row(k, chat),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// What will go in the box: the words, and the pictures.
  Widget _preview(KevinColors k) {
    final words = widget.share.body?.trim() ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: k.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: k.edge),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_hasPictures)
              SizedBox(
                height: 64,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final p in widget.share.pictures)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.memory(
                            p.small,
                            width: 64,
                            height: 64,
                            fit: BoxFit.cover,
                            semanticLabel: p.video
                                ? 'Shared video'
                                : 'Shared picture',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            if (_hasPictures && words.isNotEmpty) const SizedBox(height: 8),
            if (words.isNotEmpty)
              Text(
                words,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15, color: k.ink),
              ),
          ],
        ),
      ),
    );
  }

  /// Why the share can't go to this secure chat. Null: it can.
  String? _whyNot(SecureChat chat) {
    if (_hasVideo) return 'Videos can\'t go to secure chats yet';
    if (_hasPictures) return 'Pictures can\'t go to secure chats yet';
    if (widget.kevinOff && chat.kevinOn) {
      return 'Kevin can read this chat. These words may be private.';
    }
    return null;
  }

  Widget _row(KevinColors k, Object chat) {
    if (chat is SecureChat) {
      final problem = _whyNot(chat);
      final blocked = problem != null;
      return ListTile(
        enabled: !blocked,
        leading: Avatar(
          name: chat.people,
          seed: chat.members.isEmpty ? chat.id : chat.members.first,
          size: 40,
          // A private chat has no color of its own.
          chatKey: chat.private ? null : 's:${chat.id}',
        ),
        title: Text(
          chat.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: blocked ? k.soft : k.ink,
          ),
        ),
        subtitle: Text(
          problem ?? (chat.private ? 'Private chat' : 'Secure chat'),
          style: TextStyle(color: k.soft),
        ),
        trailing: Icon(Icons.lock_outline, color: k.soft, size: 18),
        onTap: () => Navigator.of(context).pop(chat),
      );
    }
    final thread = chat as ChatThread;
    final seed = thread.addresses.isEmpty ? '' : thread.addresses.first;
    return ListTile(
      leading: Avatar(
        name: thread.title,
        seed: seed,
        size: 40,
        chatKey: 't:${thread.id}',
      ),
      title: Text(
        thread.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontWeight: FontWeight.w700, color: k.ink),
      ),
      onTap: () => Navigator.of(context).pop(thread),
    );
  }
}
