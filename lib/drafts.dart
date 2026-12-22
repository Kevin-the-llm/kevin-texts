// The words typed in a chat and not sent yet: they stay on this phone, so they
// are there when the chat, or the app, opens again.
import 'dart:async';

import 'package:flutter/widgets.dart';

import 'texts.dart';

/// Keeps the words of one chat's text box on the phone until they are sent.
/// Words only: a picked picture is not kept.
class DraftKeeper {
  DraftKeeper(this._api, this._chatKey, this._box);

  final TextsApi _api;
  final String _chatKey;
  final TextEditingController _box;

  /// A save waits for this long a stop in the typing.
  static const _typingStop = Duration(milliseconds: 400);
  Timer? _waiting;

  /// The words as the phone has them. Null: not read yet, so nothing is
  /// saved over them.
  String? _saved;
  bool _started = false, _ended = false;

  /// Put the kept words in the box, before words that are there already (a
  /// share), and keep the box from now on.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    String kept;
    try {
      kept = await _api.draft(_chatKey) ?? '';
    } catch (_) {
      return;
    }
    if (_ended) return;
    _saved = kept;
    final old = UnsentDraft(kept, const []);
    final words = mergeDraft(old, _box.text, const []).words ?? '';
    if (words != _box.text) {
      _box.value = TextEditingValue(
        text: words,
        selection: TextSelection.collapsed(offset: words.length),
      );
    }
    _box.addListener(_changed);
    _changed();
  }

  void _changed() {
    _waiting?.cancel();
    // Sent words must not come back: forget them at once.
    if (_box.text.trim().isEmpty) return save();
    _waiting = Timer(_typingStop, save);
  }

  /// Save now, for example because the app leaves the front.
  void save() {
    _waiting?.cancel();
    final words = _box.text.trim().isEmpty ? '' : _box.text;
    if (_ended || _saved == null || words == _saved) return;
    _saved = words;
    _api.setDraft(_chatKey, words.isEmpty ? null : words).catchError((_) {});
  }

  /// The chat closes. Call it before the box is disposed.
  void close() {
    save();
    _end();
  }

  /// A newer screen of this chat takes the words over, so the phone must
  /// not give it the same words again.
  void handOver() {
    final wasRead = _saved != null;
    _end();
    if (wasRead) _api.setDraft(_chatKey, null).catchError((_) {});
  }

  void _end() {
    if (_ended) return;
    _ended = true;
    _waiting?.cancel();
    _box.removeListener(_changed);
  }
}
