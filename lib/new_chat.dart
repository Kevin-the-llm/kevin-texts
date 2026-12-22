// "New text": pick one or more contacts, or type a number.
import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'parts.dart';
import 'texts.dart';

/// True if [text] can be a phone number or a short code.
bool looksLikeNumber(String text) {
  final t = text.trim();
  return RegExp(r'^\+?[0-9 ().\-]+$').hasMatch(t) &&
      t.replaceAll(RegExp(r'[^0-9]'), '').length >= 3;
}

/// The contacts whose name or number has [query] in it.
List<Contact> filterContacts(List<Contact> all, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return all;
  final digits = q.replaceAll(RegExp(r'[^0-9]'), '');
  return [
    for (final c in all)
      if (c.name.toLowerCase().contains(q) ||
          (digits.isNotEmpty &&
              c.number.replaceAll(RegExp(r'[^0-9]'), '').contains(digits)))
        c,
  ];
}

/// Pops with the picked contacts: one for a chat with one person, more for
/// a group. A typed number comes back as its own name.
class NewChatScreen extends StatefulWidget {
  const NewChatScreen({super.key, required this.api});
  final TextsApi api;

  @override
  State<NewChatScreen> createState() => _NewChatScreenState();
}

class _NewChatScreenState extends State<NewChatScreen> {
  final _box = TextEditingController();
  final _to = <Contact>[];
  List<Contact> _contacts = const [];

  @override
  void initState() {
    super.initState();
    _box.addListener(() => setState(() {}));
    widget.api.contacts().then((c) {
      if (mounted) setState(() => _contacts = c);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _box.dispose();
    super.dispose();
  }

  void _add(Contact c) {
    if (_to.length >= 20) return;
    setState(() {
      if (!_to.any((t) => t.number == c.number)) _to.add(c);
      _box.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final typed = _box.text.trim();
    final shown = [
      for (final c in filterContacts(_contacts, _box.text))
        if (!_to.any((t) => t.number == c.number)) c,
    ];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: k.bg,
        foregroundColor: k.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: const Text(
          'New text',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_to.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final c in _to)
                        InputChip(
                          label: Text(c.name),
                          labelStyle: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: k.chipInk,
                          ),
                          backgroundColor: k.chip,
                          side: BorderSide(color: k.peachEdge),
                          deleteButtonTooltipMessage: 'Take ${c.name} out',
                          onDeleted: () => setState(() => _to.remove(c)),
                        ),
                    ],
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: TextField(
                controller: _box,
                autofocus: true,
                onSubmitted: (v) {
                  if (looksLikeNumber(v)) _add(Contact(v.trim(), v.trim()));
                },
                style: TextStyle(fontSize: 16, color: k.ink),
                decoration: InputDecoration(
                  labelText: _to.isEmpty ? 'To' : 'Add one more person',
                  hintText: 'A name or a phone number',
                  hintStyle: TextStyle(color: k.soft),
                  filled: true,
                  fillColor: k.card,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide(color: k.edge),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide(color: k.coralText, width: 2),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  if (looksLikeNumber(typed))
                    ListTile(
                      leading: Avatar(name: typed, seed: typed, size: 40),
                      title: Text(
                        'Send to $typed',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: k.ink,
                        ),
                      ),
                      onTap: () => _add(Contact(typed, typed)),
                    ),
                  for (final c in shown.take(200))
                    ListTile(
                      leading: Avatar(name: c.name, seed: c.number, size: 40),
                      title: Text(
                        c.name,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: k.ink,
                        ),
                      ),
                      subtitle: Text(c.number, style: TextStyle(color: k.soft)),
                      onTap: () => _add(c),
                    ),
                  if (shown.isEmpty && !looksLikeNumber(typed) && _to.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        _contacts.isEmpty && typed.isEmpty
                            ? 'Type a phone number.'
                            : 'No contact has that name. You can type a phone number.',
                        style: TextStyle(fontSize: 16, color: k.soft),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: SizedBox(
                width: double.infinity,
                height: 56,
                child: FilledButton(
                  onPressed: _to.isEmpty
                      ? null
                      : () => Navigator.of(context).pop(List.of(_to)),
                  style: FilledButton.styleFrom(
                    backgroundColor: k.coralDeep,
                    foregroundColor: Colors.white,
                    textStyle: const TextStyle(
                      fontFamily: 'Nunito',
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  child: Text(
                    _to.length > 1 ? 'Start group chat' : 'Start chat',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
