import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Finds the widget that shows [message] as its tooltip.
///
/// flutter_test's find.byTooltip only knows the framework's own Tooltip, so
/// it misses material_ui's Tooltip when it is kept out of semantics (RoundButton).
Finder findTooltip(String message) {
  return find.byWidgetPredicate((widget) {
    return widget is Tooltip && widget.message == message;
  }, description: 'tooltip "$message"');
}
