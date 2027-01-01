// What the person can do with one text or several picked texts of a chat:
// the bar for picked texts, the questions, and the words of each action.
import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'texts.dart';

/// The words of [texts], one text under the other.
String wordsOfTexts(List<TextMessage> texts) {
  final bodies = <String>[];
  for (final text in texts) {
    final body = text.body.trim();
    if (body.isNotEmpty) bodies.add(body);
  }
  return bodies.join('\n');
}

/// The pictures and videos of [texts].
List<TextPart> mediaOfTexts(List<TextMessage> texts) {
  final media = <TextPart>[];
  for (final text in texts) {
    for (final part in text.parts) {
      if (part.isImage || part.isVideo) media.add(part);
    }
  }
  return media;
}

/// "Save picture", "Save 2 videos", or "Save 3 files" for a mix.
String saveLabel(List<TextPart> media) => 'Save ${_mediaWords(media)}';

String _mediaWords(List<TextPart> media) {
  var thing = 'file';
  if (media.every((part) => part.isImage)) thing = 'picture';
  if (media.every((part) => part.isVideo)) thing = 'video';
  return media.length == 1 ? thing : '${media.length} ${thing}s';
}

/// What to tell the person when [savedCount] of [media] were saved.
String savedNote(List<TextPart> media, int savedCount) {
  if (savedCount == 0) return 'That was not saved. Try again.';
  if (savedCount < media.length) {
    return '$savedCount of ${media.length} were saved to your gallery.';
  }
  return media.length == 1
      ? 'Saved to your gallery.'
      : 'All ${media.length} were saved to your gallery.';
}

/// Save [media] to the phone's gallery. Gives the words that say how it went.
Future<String> saveToGallery(TextsApi api, List<TextPart> media) async {
  var savedCount = 0;
  try {
    savedCount = await api.saveMedia([for (final part in media) part.id]);
  } catch (_) {
    // Nothing was saved; the note says so.
  }
  return savedNote(media, savedCount);
}

/// Ask before [count] texts are deleted: there is no way back.
Future<bool> askToDeleteTexts(BuildContext context, int count) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(count == 1 ? 'Delete this text?' : 'Delete $count texts?'),
      content: Text(
        'You can\'t get ${count == 1 ? 'it' : 'them'} back. This deletes only '
        'your copy. The other people in the chat keep theirs.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );
  return yes == true;
}

/// The top bar while texts are picked. A null action is not offered.
class PickedTextsBar extends StatelessWidget implements PreferredSizeWidget {
  const PickedTextsBar({
    super.key,
    required this.count,
    required this.allStarred,
    required this.onClose,
    required this.onStar,
    required this.onDelete,
    this.onCopy,
    this.onSave,
    this.onForward,
  });
  final int count;

  /// Every picked text has a star, so the star button takes the stars away.
  final bool allStarred;
  final VoidCallback onClose, onStar, onDelete;
  final VoidCallback? onCopy, onSave, onForward;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final copy = onCopy;
    final save = onSave;
    final forward = onForward;
    return AppBar(
      backgroundColor: k.chip,
      foregroundColor: k.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleSpacing: 0,
      leading: IconButton(
        tooltip: 'Stop selecting',
        onPressed: onClose,
        icon: const Icon(Icons.close),
      ),
      // Only the number: five buttons leave no room for more words.
      title: Text(
        '$count',
        semanticsLabel: '$count selected',
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
      ),
      actions: [
        IconButton(
          tooltip: allStarred ? 'Remove star' : 'Star',
          onPressed: onStar,
          icon: Icon(allStarred ? Icons.star : Icons.star_border),
        ),
        if (copy != null)
          IconButton(
            tooltip: 'Copy text',
            onPressed: copy,
            icon: const Icon(Icons.copy),
          ),
        if (save != null)
          IconButton(
            tooltip: 'Save to gallery',
            onPressed: save,
            icon: const Icon(Icons.download_outlined),
          ),
        if (forward != null)
          IconButton(
            tooltip: 'Forward',
            onPressed: forward,
            icon: const Icon(Icons.forward_outlined),
          ),
        IconButton(
          tooltip: 'Delete',
          onPressed: onDelete,
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    );
  }
}

/// One text of the chat while texts are being picked: a tap anywhere on its
/// line picks it or lets it go.
class PickableText extends StatelessWidget {
  const PickableText({
    super.key,
    required this.isPicked,
    required this.onTap,
    required this.child,
  });
  final bool isPicked;

  /// Null: no texts are being picked now.
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return Semantics(
      selected: onTap == null ? null : isPicked,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: isPicked ? k.coralText.withValues(alpha: 0.25) : null,
            borderRadius: BorderRadius.circular(8),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Shows while pictures or a video are made ready to forward. Pops with the
/// result, or with null when the person goes back first.
class GettingReadyDialog extends StatefulWidget {
  const GettingReadyDialog({super.key, required this.api, required this.work});
  final TextsApi api;
  final Future<Launch> work;

  @override
  State<GettingReadyDialog> createState() => _GettingReadyDialogState();
}

class _GettingReadyDialogState extends State<GettingReadyDialog> {
  @override
  void initState() {
    super.initState();
    _wait();
  }

  Future<void> _wait() async {
    Launch ready;
    try {
      ready = await widget.work;
    } catch (_) {
      ready = const Launch(share: true, failed: 1);
    }
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.of(context).pop(ready);
      return;
    }
    // The person went back meanwhile: no one sends these.
    for (final picture in ready.pictures) {
      widget.api.dropPicture(picture.token).catchError((_) {});
    }
  }

  @override
  Widget build(BuildContext context) => const AlertDialog(
    content: Row(
      children: [
        CircularProgressIndicator(),
        SizedBox(width: 20),
        Expanded(child: Text('Getting it ready')),
      ],
    ),
  );
}
