// A picture in a secure chat. It is opened on this phone only, and it is not
// kept in memory after it leaves the screen: a private chat must leave nothing.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'secure.dart';

/// The picture of one message. A tap shows it large.
class SecurePictureView extends StatefulWidget {
  const SecurePictureView({
    super.key,
    required this.api,
    required this.chatId,
    required this.message,
    required this.width,
    required this.away,
    required this.onDetails,
  });
  final SecureApi api;
  final String chatId;
  final SecureMessage message;
  final double width;

  /// Home is not in reach, so a waiting picture can't come yet.
  final bool away;
  final VoidCallback onDetails;

  @override
  State<SecurePictureView> createState() => _SecurePictureViewState();
}

class _SecurePictureViewState extends State<SecurePictureView> {
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(SecurePictureView old) {
    super.didUpdateWidget(old);
    if (old.message.picture != widget.message.picture) _read();
  }

  Future<void> _read() async {
    if (widget.message.picture != SecurePicture.here || _bytes != null) return;
    Uint8List? bytes;
    try {
      bytes = await widget.api.picture(widget.chatId, widget.message.id);
    } catch (_) {
      bytes = null;
    }
    if (!mounted) return;
    setState(() {
      _bytes = bytes;
      _failed = bytes == null;
    });
  }

  /// What to say in place of the picture. Null while it is on its way.
  String? get _note {
    if (_failed) return 'This picture can\'t be shown.';
    if (widget.message.picture == SecurePicture.gone) {
      return 'This picture can\'t be fetched any more.';
    }
    if (widget.message.picture == SecurePicture.waiting && widget.away) {
      return 'The picture comes when you are home.';
    }
    return null;
  }

  void _openLarge(Uint8List bytes) => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => _LargeSecurePicture(bytes)),
  );

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: GestureDetector(
        onLongPress: widget.onDetails,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: bytes == null ? _placeholder(context) : _picture(bytes),
        ),
      ),
    );
  }

  Widget _placeholder(BuildContext context) {
    final colors = KevinColors.of(context);
    final note = _note;
    return Container(
      width: widget.width,
      height: 120,
      color: colors.chip,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(12),
      child: note == null
          ? const CircularProgressIndicator(
              semanticsLabel: 'Fetching the picture',
            )
          : Text(
              note,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: colors.chipInk,
              ),
            ),
    );
  }

  Widget _picture(Uint8List bytes) {
    final pixelsWide = widget.width * MediaQuery.devicePixelRatioOf(context);
    return Semantics(
      button: true,
      label: 'A picture. Tap to see it large.',
      child: GestureDetector(
        onTap: () => _openLarge(bytes),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: widget.width, maxHeight: 360),
          child: Image.memory(
            bytes,
            fit: BoxFit.cover,
            cacheWidth: pixelsWide.round(),
            gaplessPlayback: true,
            errorBuilder: (context, _, _) => _unreadable(context),
          ),
        ),
      ),
    );
  }

  /// Another phone sent bytes that are not a picture.
  Widget _unreadable(BuildContext context) => Container(
    color: KevinColors.of(context).chip,
    padding: const EdgeInsets.all(24),
    child: const Text('This picture can\'t be shown.'),
  );
}

/// One picture on the whole screen. Pinch to zoom.
class _LargeSecurePicture extends StatelessWidget {
  const _LargeSecurePicture(this.bytes);
  final Uint8List bytes;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
    ),
    body: InteractiveViewer(
      maxScale: 5,
      child: Center(
        child: Image.memory(bytes, semanticLabel: 'A picture'),
      ),
    ),
  );
}
