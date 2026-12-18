// "Report this answer": a person flags something Kevin wrote as offensive or
// wrong. Google Play asks every app with AI-made text for this. The report is
// a GitHub issue that the person sees, can change, and sends themselves, so
// nothing leaves the phone without them.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'look.dart';

const _methods = MethodChannel('io.github.kevin_the_llm.kevintexts/texts');

/// Where reports go: a new issue in this app's repository.
const reportIssuesAddress =
    'https://github.com/kevin-the-llm/kevin-texts/issues/new';

/// The most room Kevin's words may take in the address once encoded. GitHub
/// refuses an address much over 8000 characters, and a letter outside
/// English can take 6 to 12 characters there.
const reportEncodedLimit = 6000;

/// Opens [address] in the browser. True when it opened. Tests put a fake
/// here.
Future<bool> Function(Uri address) openReport = _openReport;

Future<bool> _openReport(Uri address) async {
  try {
    final opened = await _methods.invokeMethod<bool>('openLink', {
      'url': address.toString(),
    });
    return opened ?? false;
  } on PlatformException {
    return false;
  }
}

/// [words], cut so they stay under [reportEncodedLimit] once encoded into
/// the address. Counted per whole character, so an emoji is never split.
String shortenForReport(String words) {
  final kept = StringBuffer();
  var encodedLength = 0;
  for (final rune in words.runes) {
    final character = String.fromCharCode(rune);
    encodedLength += Uri.encodeQueryComponent(character).length;
    if (encodedLength > reportEncodedLimit) return '$kept…';
    kept.write(character);
  }
  return kept.toString();
}

/// The issue address for a report of [kevinWords], which Kevin wrote for
/// [feature] (such as "Sum up"). Only Kevin's words go in.
Uri reportAddress(String feature, String kevinWords) {
  // Quoted first, so the "> " on each line counts toward the limit too.
  final quoted = '> ${kevinWords.trim().replaceAll('\n', '\n> ')}';
  final body = StringBuffer()
    ..writeln('**What was wrong with this?**')
    ..writeln()
    ..writeln('(Say why it was offensive, harmful or wrong.)')
    ..writeln()
    ..writeln('**What Kevin wrote ($feature)**')
    ..writeln()
    ..writeln(shortenForReport(quoted));
  return Uri.parse(reportIssuesAddress).replace(
    queryParameters: {
      'title': 'Report: Kevin\'s ${feature.toLowerCase()}',
      'body': body.toString(),
    },
  );
}

/// Asks first, then opens the report in the browser. The person sends it
/// there, or not.
Future<void> reportKevin(
  BuildContext context,
  String feature,
  String kevinWords,
) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Report what Kevin wrote?'),
      content: const Text(
        'This opens a new GitHub issue with Kevin\'s words filled in. They '
        'can quote your texts, so take out anything private before you send '
        'it. GitHub issues are public.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Open GitHub'),
        ),
      ],
    ),
  );
  if (yes != true) return;
  final opened = await openReport(reportAddress(feature, kevinWords));
  if (opened || !context.mounted) return;
  // A dialog, not a snackbar: two flags are in sheets, which would cover it.
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      content: const Text('No browser could open the report.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

/// The small flag beside something Kevin wrote.
class ReportKevinButton extends StatelessWidget {
  const ReportKevinButton({
    super.key,
    required this.feature,
    required this.kevinWords,
  });
  final String feature;
  final String kevinWords;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Report this answer',
    constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
    icon: Icon(
      Icons.outlined_flag,
      size: 18,
      color: KevinColors.of(context).chipInk,
    ),
    onPressed: () => reportKevin(context, feature, kevinWords),
  );
}
