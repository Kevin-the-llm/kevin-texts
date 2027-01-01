// Links on the screen: link words and phone numbers you can tap, the "Open
// this link?" sheet, the place card under a map link, and the button that
// copies a sign-in code.
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'kevin.dart';
import 'links.dart';
import 'look.dart';
import 'phone_numbers.dart';
import 'texts.dart';

/// The words of a text with each link and phone number underlined. A tap on
/// a link asks first ([askToOpenLink]), a tap on a number opens the call app
/// ([callPhoneNumber]), and a press and hold still goes to the bubble.
class LinkText extends StatefulWidget {
  const LinkText({
    super.key,
    required this.text,
    required this.style,
    required this.linkColor,
    required this.onLink,
    required this.onPhoneNumber,
    this.selectable = false,
    this.onDetails,
    this.markedWords,
  });
  final String text;
  final TextStyle style;
  final Color linkColor;
  final void Function(String url) onLink;
  final void Function(String number) onPhoneNumber;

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

  /// The links and phone numbers in [text], in order. A tap reads [widget]
  /// when it happens, so a new onLink needs no rebuild.
  List<_TapWords> _tapWords(String text) {
    final links = findLinks(text);
    final tapWords = [
      for (final link in links)
        _TapWords(link.start, link.end, 'Link', () => widget.onLink(link.url)),
      for (final phone in findPhoneNumbers(text, links))
        _TapWords(
          phone.start,
          phone.end,
          'Call',
          () => widget.onPhoneNumber(phone.number),
        ),
    ];
    tapWords.sort((a, b) => a.start.compareTo(b.start));
    return tapWords;
  }

  /// The words as pieces: plain words, then a link, then plain words...
  TextSpan _pieces() {
    _dropTaps();
    final text = widget.text;
    final pieces = <InlineSpan>[];
    var at = 0;
    for (final tapWords in _tapWords(text)) {
      if (tapWords.start > at) {
        pieces.addAll(_plainPieces(text.substring(at, tapWords.start)));
      }
      final words = text.substring(tapWords.start, tapWords.end);
      final tap = TapGestureRecognizer()..onTap = tapWords.onTap;
      _taps.add(tap);
      pieces.add(
        TextSpan(
          text: words,
          recognizer: tap,
          semanticsLabel: '${tapWords.label}: $words',
          style: TextStyle(
            color: widget.linkColor,
            decoration: TextDecoration.underline,
            decorationColor: widget.linkColor,
          ),
        ),
      );
      at = tapWords.end;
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

/// Words in a text that do something when tapped.
class _TapWords {
  const _TapWords(this.start, this.end, this.label, this.onTap);

  /// Where they start and end in the text.
  final int start, end;

  /// What a screen reader says before them.
  final String label;
  final VoidCallback onTap;
}

/// Opens the phone's own call app with [number] filled in. It does not ask
/// first: the call only starts when the person taps call there.
Future<void> callPhoneNumber(
  BuildContext context,
  TextsApi api,
  String number,
) async {
  final opened = await api.openCallApp(number);
  if (!opened && context.mounted) {
    _say(context, 'No app on this phone can make a call.');
  }
}

/// The button under a text with a sign-in code. One tap copies the code. It
/// shows the code, so the person sees what will be copied.
class CopyCodeButton extends StatelessWidget {
  const CopyCodeButton({super.key, required this.code});
  final String code;

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (context.mounted) _say(context, 'Code copied.');
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: OutlinedButton.icon(
        onPressed: () => _copy(context),
        style: OutlinedButton.styleFrom(
          foregroundColor: k.chipInk,
          side: BorderSide(color: k.peachEdge),
          minimumSize: const Size(48, 44),
        ),
        icon: const Icon(Icons.copy, size: 18),
        label: Text('Copy $code'),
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
