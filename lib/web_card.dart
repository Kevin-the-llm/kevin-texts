// The website preview under a text with a web link: the page's picture, its
// title, a few words and the address the link goes to.
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'kevin.dart';
import 'link_views.dart';
import 'links.dart';
import 'look.dart';
import 'texts.dart';

/// "off" when the person wants no website previews. They are on at first.
const websitePreviewsSetting = 'website_previews';

/// A preview can hold a picture of 1 MB, so only the newest ones are kept.
const _maxKeptPreviews = 40;

/// Previews this app run already got, by link. Null: the website has none.
final _previews = <String, WebPreview?>{};

/// Look-ups on their way, so that one link is asked about once.
final _lookUps = <String, Future<WebPreview?>>{};

/// Forget every preview, so that none shows after the person turned them off.
void forgetWebsitePreviews() => _previews.clear();

void _keepPreview(String url, WebPreview? preview) {
  _previews[url] = preview;
  if (_previews.length > _maxKeptPreviews) {
    _previews.remove(_previews.keys.first);
  }
}

/// The link in [text] that gets a website preview: the first one.
String? firstWebLink(String text) => findLinks(text).firstOrNull?.url;

/// The preview of the website at [url]. The home server asks the website, so
/// the website never sees the phone.
///
/// Show it only for a link that may go to the home server: see `mayLookUp` of
/// [MapCard]. Until there is a preview, and when there is none, it shows
/// nothing, because the link itself is in the text.
class WebCard extends StatefulWidget {
  const WebCard({
    super.key,
    required this.api,
    required this.url,
    required this.kevin,
    required this.width,
  });
  final TextsApi api;
  final String url;
  final Kevin kevin;
  final double width;

  @override
  State<WebCard> createState() => _WebCardState();
}

class _WebCardState extends State<WebCard> {
  WebPreview? _preview;

  @override
  void initState() {
    super.initState();
    // A kept preview shows at once, so the chat does not jump on scrolling.
    if (_previews.containsKey(widget.url)) {
      _preview = _previews[widget.url];
    } else {
      _lookUp();
    }
  }

  Future<void> _lookUp() async {
    final url = widget.url;
    WebPreview? preview;
    try {
      final choice = await widget.api.setting(websitePreviewsSetting);
      if (choice == 'off') return;
      preview = await _lookUps.putIfAbsent(
        url,
        () => widget.kevin.peekWebsite(url),
      );
      _keepPreview(url, preview);
    } catch (_) {
      // Away from home, or no link-peek: ask again next time.
      return;
    } finally {
      _lookUps.remove(url);
    }
    if (mounted) setState(() => _preview = preview);
  }

  Widget _picture(Uint8List bytes) {
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return Image.memory(
      bytes,
      width: widget.width,
      height: 140,
      fit: BoxFit.cover,
      cacheWidth: (widget.width * pixelRatio).round(),
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
  }

  Widget _words(KevinColors k, WebPreview preview) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          preview.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: k.ink,
          ),
        ),
        if (preview.description.isNotEmpty)
          Text(
            preview.description,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: k.soft),
          ),
        const SizedBox(height: 4),
        // From the link, not from the page: a page can claim any name.
        Text(
          Uri.tryParse(widget.url)?.host ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: k.soft,
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    if (preview == null) return const SizedBox.shrink();
    final k = KevinColors.of(context);
    final picture = preview.picture;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      width: widget.width,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: k.card,
        border: Border.all(color: k.edge),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => askToOpenLink(context, widget.api, widget.url),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (picture != null) _picture(picture),
              _words(k, preview),
            ],
          ),
        ),
      ),
    );
  }
}
