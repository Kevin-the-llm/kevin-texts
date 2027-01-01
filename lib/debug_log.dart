// "Send debug log": recent errors and the phone's state, for finding bugs.
// It holds no messages, names or phone numbers. The person reads it first and
// sends it themselves, to their Kevin server or with another app, so nothing
// leaves the phone without them.
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'kevin.dart';
import 'kevin_api.dart' show KevinError;
import 'texts.dart';

/// The most lines of code places kept for one error.
const _maxPlaces = 8;

/// A line of a stack trace that names a place in the code, such as
/// "#0  main (package:kevintexts/main.dart:24)".
final _placeLine = RegExp(r'^\s*#\d+\s');

/// Write each error nobody caught in the phone's error history. The usual
/// handling of the error goes on as before.
void recordErrors(TextsApi api) {
  final showFlutterError = FlutterError.onError;
  FlutterError.onError = (details) {
    _record(api, 'screen error', details.exception, details.stack);
    showFlutterError?.call(details);
  };
  final dispatcher = PlatformDispatcher.instance;
  final handleOtherError = dispatcher.onError;
  dispatcher.onError = (error, stack) {
    _record(api, 'error nobody caught', error, stack);
    return handleOtherError?.call(error, stack) ?? false;
  };
}

/// Only the error's type: its message can quote a text or a number.
void _record(TextsApi api, String where, Object error, StackTrace? stack) {
  api.logError(where, '${error.runtimeType}', codePlaces(stack));
}

/// The first places in the code that [stack] names.
List<String> codePlaces(StackTrace? stack) {
  final places = <String>[];
  for (final line in '${stack ?? ''}'.split('\n')) {
    if (places.length == _maxPlaces) break;
    if (_placeLine.hasMatch(line)) places.add(line.trim());
  }
  return places;
}

/// The debug log as the person sees and sends it. [parts] comes from
/// DebugLog.kt. Only the fields named here go in, so a new field on the phone
/// side can't slip into a log by itself.
String debugLogText(Map<String, Object?> parts, DateTime now) {
  final log = StringBuffer()
    ..writeln('Kevin Texts debug log, ${_time(now)}')
    ..writeln('App: ${parts['app'] ?? 'not known'}')
    ..writeln('Phone: ${parts['phone']}, Android API ${parts['android']}')
    ..writeln('Default texting app: ${_value(parts['default'])}')
    ..writeln('Now: ${_stateWords(parts['state'])}');
  _writeSection(log, 'Errors', parts['errors'], _errorLine);
  _writeSection(log, 'Times the app was stopped', parts['stops'], _stopLine);
  _writeSection(log, 'Texts that did not go out', parts['sends'], _sendLine);
  _writeSection(log, 'Spam check steps', parts['spam'], _spamLine);
  return log.toString();
}

/// One part of the log, newest line first.
void _writeSection(
  StringBuffer log,
  String title,
  Object? entries,
  String Function(Map<Object?, Object?> entry) line,
) {
  log
    ..writeln()
    ..writeln(title);
  if (entries is! List || entries.isEmpty) {
    log.writeln('None');
    return;
  }
  for (final entry in entries.reversed) {
    if (entry is Map) log.writeln('${_entryTime(entry)} ${line(entry)}');
  }
}

String _errorLine(Map<Object?, Object?> entry) {
  final line = StringBuffer('${entry['where']}: ${entry['type']}');
  final places = entry['places'];
  if (places is List) {
    for (final place in places) {
      line.write('\n    $place');
    }
  }
  return line.toString();
}

String _stopLine(Map<Object?, Object?> entry) => '${entry['why']}';

String _sendLine(Map<Object?, Object?> entry) {
  final kind = entry['mms'] == true ? 'picture or group text' : 'plain text';
  final start = '$kind ${entry['id']}, code ${entry['code']}, app ${entry['app']}';
  if (entry['late'] == true) return '$start, found at a later app start';
  return '$start, app on for ${entry['appUp']} s, phone on for '
      '${entry['phoneUp']} s, ${_stateWords(entry['state'])}';
}

String _spamLine(Map<Object?, Object?> entry) =>
    'chat ${entry['thread']}: ${entry['event']}';

/// What decides if a text can go out (SendState.kt).
String _stateWords(Object? state) {
  if (state is! Map) return 'phone state not known';
  const names = ['airplane', 'granted', 'op', 'sub', 'sim', 'service'];
  return [for (final name in names) '$name ${_value(state[name])}'].join(', ');
}

/// A yes, no or code. One the phone refused to give shows its error's type.
String _value(Object? value) {
  if (value is bool) return value ? 'yes' : 'no';
  if (value is num) return '$value';
  if (value is Map) return '${value['error']}';
  return 'not known';
}

/// When an entry happened, and how often if it was more than once.
String _entryTime(Map<Object?, Object?> entry) {
  final at = entry['at'];
  final time = at is int
      ? _time(DateTime.fromMillisecondsSinceEpoch(at))
      : 'time not known';
  final times = entry['times'];
  if (times is int && times > 1) return '$time ($times times)';
  return time;
}

/// Such as "2026-12-26 09:05:03".
String _time(DateTime time) => time.toString().split('.').first;

/// Shows the debug log, so the person knows what they send.
class DebugLogScreen extends StatefulWidget {
  const DebugLogScreen({super.key, required this.api, this.kevin});
  final TextsApi api;

  /// Where the log can go. Null: the person is not signed in to a Kevin
  /// server, so they can only share the log.
  final Kevin? kevin;

  @override
  State<DebugLogScreen> createState() => _DebugLogScreenState();
}

class _DebugLogScreenState extends State<DebugLogScreen> {
  String? _log;
  bool _couldNotRead = false;
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    try {
      final log = debugLogText(await widget.api.debugLog(), DateTime.now());
      if (mounted) setState(() => _log = log);
    } catch (_) {
      if (mounted) setState(() => _couldNotRead = true);
    }
  }

  Future<void> _sendToKevin() async {
    setState(() => _isSending = true);
    var result = 'Sent to your Kevin server.';
    try {
      await widget.kevin!.sendDebugLog(_log!);
    } on KevinError catch (e) {
      result = e.message;
    } catch (_) {
      result = 'The debug log could not be sent. Try again.';
    }
    if (!mounted) return;
    setState(() => _isSending = false);
    _say(result);
  }

  Future<void> _share() async {
    var isSharing = false;
    try {
      isSharing = await widget.api.shareText(_log!);
    } catch (_) {}
    if (isSharing || !mounted) return;
    _say('No app could send the debug log.');
  }

  void _say(String words) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(words)));
  }

  Widget _body() {
    if (_couldNotRead) {
      return const Center(child: Text('The debug log could not be read.'));
    }
    final log = _log;
    if (log == null) return const Center(child: CircularProgressIndicator());
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        const Text(
          'This is all that is sent. It has no messages, names or phone '
          'numbers.',
        ),
        if (widget.kevin != null)
          const Text('Your Kevin server also notes which login sent it.'),
        const SizedBox(height: 16),
        SelectableText(
          log,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
      ],
    );
  }

  List<Widget> _buttons() {
    final canShare = _log != null;
    if (widget.kevin == null) {
      return [
        FilledButton(
          onPressed: canShare ? _share : null,
          child: const Text('Share'),
        ),
      ];
    }
    final canSend = canShare && !_isSending;
    return [
      FilledButton(
        onPressed: canSend ? _sendToKevin : null,
        child: Text(_isSending ? 'Sending' : 'Send to your Kevin server'),
      ),
      TextButton(
        onPressed: canShare ? _share : null,
        child: const Text('Share another way'),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Debug log')),
    body: _body(),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _buttons(),
        ),
      ),
    ),
  );
}
