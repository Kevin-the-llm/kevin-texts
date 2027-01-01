// Links on the screen: link words you can tap, the "Open this link?" sheet,
// and the place card under a map link.
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'kevin.dart';
import 'links.dart';
import 'look.dart';
import 'texts.dart';

/// The words of a text with each link underlined. A tap on a link asks
/// first ([askToOpenLink]); a press and hold still goes to the bubble.
class LinkText extends StatefulWidget {
  const LinkText({
    super.key,
    required this.text,
    required this.style,
    required this.linkColor,
    required this.onLink,
    this.selectable = false,
    this.onDetails,
    this.markedWords,
  });
  final String text;
  final TextStyle style;
  final Color linkColor;
  final void Function(String url) onLink;

  /// Words the person can select (secure chats), not only copy.
  final bool selectable;

  /// "Details" in the bar over selected words. Null: no such button.
  final VoidCallback? onDetails;

  /// Searched words to mark with a colour. Null: none.
  final String? markedWords;

  @override
  State<LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<LinkText> {
  final _taps = <TapGestureRecognizer>[];
  late TextSpan _words = _pieces();
  final _area = GlobalKey<SelectionAreaState>();

  /// Some words are selected (the Copy / Select all bar shows).
  bool _selected = false;

  @override
  void didUpdateWidget(LinkText old) {
    super.didUpdateWidget(old);
    final changed =
        old.text != widget.text ||
        old.style != widget.style ||
        old.markedWords != widget.markedWords ||
        old.linkColor != widget.linkColor;
    if (changed) _words = _pieces();
  }

  @override
  void dispose() {
    _dropTaps();
    super.dispose();
  }

  void _dropTaps() {
    for (final tap in _taps) {
      tap.dispose();
    }
    _taps.clear();
  }

  /// The words as pieces: plain words, then a link, then plain words...
  /// A tap reads [widget] when it happens, so a new onLink needs no rebuild.
  TextSpan _pieces() {
    _dropTaps();
    final text = widget.text;
    final pieces = <InlineSpan>[];
    var at = 0;
    for (final link in findLinks(text)) {
      if (link.start > at) {
        pieces.addAll(_plainPieces(text.substring(at, link.start)));
      }
      final words = text.substring(link.start, link.end);
      final tap = TapGestureRecognizer()..onTap = () => widget.onLink(link.url);
      _taps.add(tap);
      pieces.add(
        TextSpan(
          text: words,
          recognizer: tap,
          semanticsLabel: 'Link: $words',
          style: TextStyle(
            color: widget.linkColor,
            decoration: TextDecoration.underline,
            decorationColor: widget.linkColor,
          ),
        ),
      );
      at = link.end;
    }
    if (at < text.length) pieces.addAll(_plainPieces(text.substring(at)));
    return TextSpan(style: widget.style, children: pieces);
  }

  /// Words with no link in them, with the searched words marked.
  List<TextSpan> _plainPieces(String text) {
    final marked = widget.markedWords;
    if (marked == null || marked.isEmpty) return [TextSpan(text: text)];
    final pieces = <TextSpan>[];
    final pattern = RegExp(RegExp.escape(marked), caseSensitive: false);
    var at = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > at) {
        pieces.add(TextSpan(text: text.substring(at, match.start)));
      }
      pieces.add(TextSpan(text: match[0], style: _markedStyle));
      at = match.end;
    }
    if (at < text.length) pieces.add(TextSpan(text: text.substring(at)));
    return pieces;
  }

  /// Dark on yellow, so it is easy to read on each bubble in both themes.
  static const _markedStyle = TextStyle(
    color: Color(0xFF3B2219),
    backgroundColor: Color(0xFFFFE082),
  );

  /// The Copy / Select all bar, with "Details" first so that it does not end
  /// up behind the bar's "more" button.
  Widget _selectionBar(BuildContext context, SelectableRegionState region) {
    final onDetails = widget.onDetails;
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: region.contextMenuAnchors,
      buttonItems: [
        if (onDetails != null)
          ContextMenuButtonItem(
            label: 'Details',
            onPressed: () {
              region.clearSelection();
              onDetails();
            },
          ),
        ...region.contextMenuButtonItems,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.selectable) return Text.rich(_words);
    // SelectionArea, not SelectableText: link taps work in it. While words
    // are selected, BACK clears them and stays: leaving a private chat would
    // ask for the fingerprint or PIN again.
    return PopScope(
      canPop: !_selected,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _area.currentState?.selectableRegion.clearSelection();
      },
      child: SelectionArea(
        key: _area,
        contextMenuBuilder: _selectionBar,
        onSelectionChanged: (content) {
          final selected = content != null && content.plainText.isNotEmpty;
          if (selected != _selected) setState(() => _selected = selected);
        },
        child: Text.rich(_words),
      ),
    );
  }
}

/// "Open this link?": the real address, so a link's words can't hide where
/// it goes. Open asks the phone; Copy puts the address on the clipboard.
Future<void> askToOpenLink(
  BuildContext context,
  TextsApi api,
  String url,
) async {
  final k = KevinColors.of(context);
  final host = Uri.tryParse(url)?.host ?? '';
  final pick = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: k.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Open this link?',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: k.ink,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              host,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: k.ink,
              ),
            ),
            if (hasForeignLetters(host)) ...[
              const SizedBox(height: 4),
              Text(
                'This address uses letters from another alphabet. It can '
                'look like a site it is not.',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: k.coralText,
                ),
              ),
            ],
            const SizedBox(height: 4),
            Text(
              url,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: k.soft),
            ),
            const SizedBox(height: 8),
            Text(
              'Only open links from people you trust.',
              style: TextStyle(fontSize: 13, color: k.soft),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: () => Navigator.of(context).pop('copy'),
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: () => Navigator.of(context).pop('open'),
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Open'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  if (pick == null || !context.mounted) return;
  if (pick == 'copy') {
    await Clipboard.setData(ClipboardData(text: url));
    if (context.mounted) _say(context, 'Link copied.');
    return;
  }
  final opened = await api.openLink(url);
  if (!opened && context.mounted) {
    _say(context, 'No app on this phone can open this link.');
  }
}

void _say(BuildContext context, String words) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(words),
        // Above the chat's text box, so Send stays in reach.
        behavior: SnackBarBehavior.floating,
        margin: chatNoteMargin,
      ),
    );
}

/// Places from short links this app run already looked up, by link. One
/// look-up for each link, however often its text is drawn.
final _places = <String, Future<MapPlace?>>{};

/// The first map link in [text], if any.
String? firstMapLink(String text) {
  for (final link in findLinks(text)) {
    if (readMapLink(link.url).$1 != MapLinkKind.none) return link.url;
  }
  return null;
}

/// The place card under a text with a map link: the place's name and
/// address, "Directions" (any maps app) and "Copy address".
///
/// A short Google Maps link hides the place. It is looked up on the home
/// server only when [mayLookUp] (a saved contact or the person's own text,
/// never a private chat, Kevin on). Otherwise the card says only "Google
/// Maps place".
class MapCard extends StatefulWidget {
  const MapCard({
    super.key,
    required this.api,
    required this.url,
    required this.kevin,
    required this.mayLookUp,
    required this.width,
  });
  final TextsApi api;
  final String url;
  final Kevin? kevin;
  final bool mayLookUp;
  final double width;

  @override
  State<MapCard> createState() => _MapCardState();
}

class _MapCardState extends State<MapCard> {
  MapPlace? _place;
  bool _looking = false;

  @override
  void initState() {
    super.initState();
    final (kind, place) = readMapLink(widget.url);
    _place = place;
    if (kind == MapLinkKind.short) _lookUp();
  }

  Future<void> _lookUp() async {
    final kevin = widget.kevin;
    if (kevin == null || !widget.mayLookUp) return;
    setState(() => _looking = true);
    final ask = _places.putIfAbsent(
      widget.url,
      () => kevin.peekLink(widget.url),
    );
    MapPlace? place;
    try {
      place = await ask;
    } catch (_) {
      // Away from home, or no link-peek: ask again next time.
      _places.remove(widget.url);
    }
    if (!mounted) return;
    setState(() {
      _place = place;
      _looking = false;
    });
  }

  Future<void> _directions() async {
    final place = _place;
    final opened = place != null && await widget.api.openLink(place.geoLink());
    if (!opened && mounted) {
      await askToOpenLink(context, widget.api, widget.url);
    }
  }

  Future<void> _copy() async {
    final place = _place;
    if (place == null) return;
    await Clipboard.setData(ClipboardData(text: place.copyWords()));
    if (mounted) _say(context, 'Address copied.');
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final place = _place;
    final title =
        place?.name ?? (_looking ? 'Finding the place' : 'Google Maps place');
    final under = place == null ? 'Tap to open the link' : place.address;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      constraints: BoxConstraints(maxWidth: widget.width),
      decoration: BoxDecoration(
        color: k.card,
        border: Border.all(color: k.edge),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: place == null
              ? () => askToOpenLink(context, widget.api, widget.url)
              : _directions,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.place, color: k.coralText, size: 28),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: k.ink,
                            ),
                          ),
                          if (under.isNotEmpty)
                            Text(
                              under,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13, color: k.soft),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (place != null)
                  Wrap(
                    spacing: 4,
                    children: [
                      TextButton.icon(
                        onPressed: _directions,
                        icon: const Icon(Icons.directions, size: 18),
                        label: const Text('Directions'),
                      ),
                      TextButton.icon(
                        onPressed: _copy,
                        icon: const Icon(Icons.copy, size: 18),
                        label: const Text('Copy address'),
                      ),
                    ],
                  )
                else
                  const SizedBox(height: 6),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
