// Phone numbers in the words of a text. No network and no phone here.
import 'links.dart';

/// One phone number in a text: its place in the words and what to call.
class FoundPhoneNumber {
  const FoundPhoneNumber(this.start, this.end, this.number);

  /// Where the number's words start and end in the text.
  final int start, end;

  /// Only digits, with a "+" in front if the words have one.
  final String number;
}

// Not a piece of an amount, an address, a link or a longer number.
const _notAfter = r'(?<![\w+#$€£@/=.-])(?<!\d )';
const _notBefore = r'(?![\w@]|[-./ ]\d)';

// "(312) 555-0142", "312.555.0142", "+1 312 555 0142" or "3125550142".
const _american =
    r'(?:\+?1[ .-]?)?(?:\([2-9]\d\d\) ?|[2-9]\d\d[ .-]?)'
    r'[2-9]\d\d[ .-]?\d{4}';

// "+44 20 7946 0958": a "+", then 8 to 15 digits in groups.
const _international = r'\+[2-9](?:(?:[ .-]|\) ?| ?\()?\d){7,14}';

final _phoneNumber = RegExp(
  '$_notAfter(?:$_american|$_international)$_notBefore',
);

final _notInNumber = RegExp(r'[^0-9+]');

/// At most this many numbers in one text can be tapped, as for links.
const maxPhoneNumbersInText = 100;

/// The phone numbers in [text], in order, without those inside [links].
/// A number from outside North America needs its "+", or an order number or
/// a date would look like one too.
List<FoundPhoneNumber> findPhoneNumbers(String text, List<FoundLink> links) {
  final phoneNumbers = <FoundPhoneNumber>[];
  for (final match
      in _phoneNumber.allMatches(text).take(maxPhoneNumbersInText)) {
    if (_isInLink(match, links)) continue;
    // The "(0)" in "+44 (0)20 7946 0958" is not dialed after a country code.
    final words = match[0]!.replaceAll('(0)', '');
    final number = words.replaceAll(_notInNumber, '');
    phoneNumbers.add(FoundPhoneNumber(match.start, match.end, number));
  }
  return phoneNumbers;
}

bool _isInLink(Match match, List<FoundLink> links) {
  for (final link in links) {
    if (match.start < link.end && match.end > link.start) return true;
  }
  return false;
}
