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

/// The app and Android versions, for a report. One that can't be read is
/// "not known": a report without it is better than no report.
Future<Map<String, Object?>> _versions() async {
  try {
    return await _methods.invokeMapMethod<String, Object?>('versions') ??
        const {};
  } catch (_) {
    return const {};
  }
}

/// The issue address for a report of something Kevin wrote for [feature]
/// (such as "Sum up"). Kevin's words stay out: they can quote a text, and
/// GitHub issues are public.
Uri reportAddress(String feature, Map<String, Object?> versions) {
  final body = StringBuffer()
    ..writeln('**What was wrong with what Kevin wrote?**')
    ..writeln()
    ..writeln(
      '(Say why it was offensive, harmful or wrong. This page is public, so '
      'leave out names, numbers and anything private.)',
    )
    ..writeln()
    ..writeln('Feature: $feature')
    ..writeln('App: ${versions['app'] ?? 'not known'}')
    ..writeln('Android API: ${versions['android'] ?? 'not known'}');
  return Uri.parse(reportIssuesAddress).replace(
    queryParameters: {
      'title': 'Report: Kevin\'s ${feature.toLowerCase()}',
      'body': body.toString(),
    },
  );
}

/// Asks first, then opens the report in the browser. The person sends it
/// there, or not.
Future<void> reportKevin(BuildContext context, String feature) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Report what Kevin wrote?'),
      content: const Text(
        'This opens a new GitHub issue, where you say what was wrong. Kevin\'s '
        'words and your texts are not in it. GitHub issues are public, so '
        'leave out anything private.',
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
  final opened = await openReport(reportAddress(feature, await _versions()));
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
  const ReportKevinButton({super.key, required this.feature});
  final String feature;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Report this answer',
    constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
    icon: Icon(
      Icons.outlined_flag,
      size: 18,
      color: KevinColors.of(context).chipInk,
    ),
    onPressed: () => reportKevin(context, feature),
  );
}
