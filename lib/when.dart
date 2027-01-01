// Short words for a time, the way a texting app shows them.
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// "4:05 PM"
String clock(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  return '$h:$m ${t.hour < 12 ? 'AM' : 'PM'}';
}

// Counted in UTC days: a local day is 23 hours long when the clocks go
// forward, and then "yesterday" would count as today.
int _daysBefore(DateTime t, DateTime now) => DateTime.utc(
  now.year,
  now.month,
  now.day,
).difference(DateTime.utc(t.year, t.month, t.day)).inDays;

String _day(DateTime t, DateTime now) {
  final back = _daysBefore(t, now);
  if (back == 1) return 'Yesterday';
  if (back > 1 && back < 7) return _days[t.weekday - 1];
  final date = '${_months[t.month - 1]} ${t.day}';
  return t.year == now.year ? date : '$date, ${t.year}';
}

/// For the chat list: "4:05 PM", "Yesterday", "Sun", "Nov 3", "Nov 3, 2025".
String listWhen(DateTime t, DateTime now) =>
    _daysBefore(t, now) <= 0 ? clock(t) : _day(t, now);

/// For Kevin, with nothing left to work out: "Today, Wed, Nov 25, 2026,
/// 4:05 PM", "Yesterday, Tue, Nov 24, 2026, 6:20 PM", "Sun, Nov 1, 2026, ...".
String longWhen(DateTime t, DateTime now) {
  final at = t.toLocal();
  final near = switch (_daysBefore(at, now.toLocal())) {
    0 => 'Today, ',
    1 => 'Yesterday, ',
    _ => '',
  };
  return '$near${_days[at.weekday - 1]}, ${_months[at.month - 1]} ${at.day}, '
      '${at.year}, ${clock(at)}';
}

/// For a line between texts: "Today, 9:02 AM", "Yesterday, 6:20 PM".
String chatWhen(DateTime t, DateTime now) =>
    '${_daysBefore(t, now) <= 0 ? 'Today' : _day(t, now)}, ${clock(t)}';

/// For a text that goes out later: "Today, 6:00 PM", "Tomorrow, 8:00 AM",
/// "Sun, Jan 3, 8:00 AM".
String sendWhen(DateTime t, DateTime now) {
  final ahead = -_daysBefore(t, now);
  if (ahead == 0) return 'Today, ${clock(t)}';
  if (ahead == 1) return 'Tomorrow, ${clock(t)}';
  final date = '${_months[t.month - 1]} ${t.day}';
  final year = t.year == now.year ? '' : ', ${t.year}';
  return '${_days[t.weekday - 1]}, $date$year, ${clock(t)}';
}
