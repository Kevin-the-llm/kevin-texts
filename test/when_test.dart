import 'package:flutter_test/flutter_test.dart';
import 'package:kevintexts/when.dart';

void main() {
  final now = DateTime(2026, 11, 21, 17, 30); // a Saturday

  test('the clock is 12-hour with AM and PM', () {
    expect(clock(DateTime(2026, 1, 1, 0, 5)), '12:05 AM');
    expect(clock(DateTime(2026, 1, 1, 9, 2)), '9:02 AM');
    expect(clock(DateTime(2026, 1, 1, 12, 0)), '12:00 PM');
    expect(clock(DateTime(2026, 1, 1, 16, 12)), '4:12 PM');
  });

  test('the chat list shows the time, then the day, then the date', () {
    expect(listWhen(DateTime(2026, 11, 21, 16, 12), now), '4:12 PM');
    expect(listWhen(DateTime(2026, 11, 20, 23, 59), now), 'Yesterday');
    expect(listWhen(DateTime(2026, 11, 15, 8, 0), now), 'Sun');
    expect(listWhen(DateTime(2026, 11, 14, 8, 0), now), 'Nov 14');
    expect(listWhen(DateTime(2025, 12, 3, 8, 0), now), 'Dec 3, 2025');
  });

  test('a time a little in the future shows as a time', () {
    expect(listWhen(DateTime(2026, 11, 22, 1, 0), now), '1:00 AM');
  });

  test('the day count does not depend on how long a day is', () {
    // Late evening before, early morning after: one day apart, also on a
    // day with 23 hours (the clocks go forward).
    expect(
      listWhen(DateTime(2026, 3, 7, 23, 30), DateTime(2026, 3, 8, 3, 30)),
      'Yesterday',
    );
  });

  test('the line in a chat has the day and the time', () {
    expect(chatWhen(DateTime(2026, 11, 21, 9, 2), now), 'Today, 9:02 AM');
    expect(chatWhen(DateTime(2026, 11, 20, 18, 20), now), 'Yesterday, 6:20 PM');
    expect(chatWhen(DateTime(2026, 11, 3, 18, 20), now), 'Nov 3, 6:20 PM');
  });
}
