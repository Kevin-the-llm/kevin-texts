// Which chats Kevin's memory counts for: the choice under its switch in
// Settings. Until the person chooses, it is only the chats they pick.
import 'chat_screen.dart' show sameNumber;
import 'reactions.dart' show parseReaction;
import 'texts.dart';

/// The setting that holds a [MemoryRule]. Not set: the chats they pick.
const memoryRuleSetting = 'memory_rule';

enum MemoryChoice {
  picked(
    'Only chats I pick',
    'Pick a chat with "Kevin remembers this chat" in its menu.',
  ),
  contacts(
    'Only people in my contacts',
    'Group chats too, but Kevin skips what people outside your contacts say.',
  ),
  groups('Only group chats', 'Everything said in any group chat.'),
  all('All chats', 'Also texts from shops, banks and unknown numbers.');

  const MemoryChoice(this.title, this.words);

  /// What the person sees in Settings.
  final String title, words;
}

/// The person's choice, and since when it holds.
class MemoryRule {
  const MemoryRule(this.choice, this.since);

  /// The rule when the person chooses [choice] now.
  MemoryRule.startingAt(MemoryChoice choice, DateTime now)
    : this(choice, now.millisecondsSinceEpoch);

  static const atFirst = MemoryRule(MemoryChoice.picked, 0);

  final MemoryChoice choice;

  /// Nothing from before this moment goes to Kevin, in ms.
  final int since;

  /// The rule in a setting. One that can't be read counts as the narrowest.
  static MemoryRule parse(String? saved) {
    final parts = (saved ?? '').split('.');
    if (parts.length != 2) return atFirst;
    final choice = MemoryChoice.values.asNameMap()[parts[0]];
    final since = int.tryParse(parts[1]);
    if (choice == null || since == null) return atFirst;
    return MemoryRule(choice, since);
  }

  String get saved => '${choice.name}.$since';

  /// Whether the chat with these people counts without being picked.
  bool covers(List<String> addresses, List<String> names) {
    switch (choice) {
      case MemoryChoice.picked:
        return false;
      case MemoryChoice.contacts:
        return contactsAmong(addresses, names).isNotEmpty;
      case MemoryChoice.groups:
        return addresses.length > 1;
      case MemoryChoice.all:
        return true;
    }
  }
}

/// The numbers that are in the person's contacts. The phone gives the number
/// itself as the name of anybody else.
List<String> contactsAmong(List<String> addresses, List<String> names) => [
  for (var place = 0; place < addresses.length; place++)
    if (place < names.length && names[place] != addresses[place])
      addresses[place],
];

/// [texts] of a chat without what people outside the contacts said. The
/// person's own texts stay.
List<TextMessage> withoutStrangers(List<TextMessage> texts, MemoryChat chat) {
  final contacts = contactsAmong(chat.addresses, chat.names);
  final hasStranger = contacts.length < chat.addresses.length;
  if (!hasStranger) return texts;
  final kept = <TextMessage>[];
  for (final text in texts) {
    // A reaction like: Liked "..." repeats somebody else's words.
    if (parseReaction(text.body) != null) continue;
    final isFromContact = contacts.any(
      (contact) => sameNumber(contact, text.address),
    );
    if (text.mine || isFromContact) kept.add(text);
  }
  return kept;
}
