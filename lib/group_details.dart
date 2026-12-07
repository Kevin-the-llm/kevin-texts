// "Group details": a group chat's name and its people.
import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'parts.dart';
import 'texts.dart';

/// The most letters the name box takes.
const groupNameMax = 60;

class GroupDetailsScreen extends StatefulWidget {
  const GroupDetailsScreen({
    super.key,
    required this.api,
    required this.threadId,
    required this.name,
    required this.addresses,
    required this.names,
  });
  final TextsApi api;
  final int threadId;

  /// The name the group has now, if any.
  final String? name;

  /// The other people's numbers, and a name (or the number) for each.
  final List<String> addresses, names;

  @override
  State<GroupDetailsScreen> createState() => _GroupDetailsScreenState();
}

class _GroupDetailsScreenState extends State<GroupDetailsScreen> {
  late String? _name = widget.name;

  String _person(int i) =>
      i < widget.names.length ? widget.names[i] : widget.addresses[i];

  Future<void> _rename() async {
    final typed = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(name: _name ?? ''),
    );
    if (typed == null || !mounted) return;
    final clean = typed.trim();
    try {
      final saved = await widget.api.setGroupName(
        widget.threadId,
        clean.isEmpty ? null : clean,
      );
      if (mounted) setState(() => _name = saved);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('The name was not saved. Try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final people = [
      for (var i = 0; i < widget.addresses.length; i++) _person(i),
    ];
    final title = _name ?? people.join(', ');
    return Scaffold(
      appBar: AppBar(
        backgroundColor: k.bg,
        foregroundColor: k.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        title: const Text('Group details'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 16),
          children: [
            Center(
              child: Avatar(
                name: title,
                seed: widget.addresses.first,
                size: 88,
              ),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: k.ink,
                ),
              ),
            ),
            const SizedBox(height: 12),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: Icon(Icons.edit_outlined, color: k.ink),
              title: Text(_name == null ? 'Add a group name' : 'Rename group'),
              subtitle: Text(
                'Only you see this name.',
                style: TextStyle(color: k.soft),
              ),
              onTap: _rename,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 4),
              child: Text(
                '${people.length} people',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: k.soft,
                ),
              ),
            ),
            for (var i = 0; i < people.length; i++)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: Avatar(
                  name: people[i],
                  seed: widget.addresses[i],
                  size: 40,
                ),
                title: Text(people[i]),
                subtitle: people[i] == widget.addresses[i]
                    ? null
                    : Text(
                        widget.addresses[i],
                        style: TextStyle(color: k.soft),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Gives the typed name, empty to take the name away, or null to keep it.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.name});
  final String name;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _box = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _box.dispose();
    super.dispose();
  }

  void _save() => Navigator.of(context).pop(_box.text);

  @override
  Widget build(BuildContext context) {
    // A phone on its side with the keyboard up has room for the box and the
    // buttons, and no more.
    final media = MediaQuery.of(context);
    final tight = media.size.height - media.viewInsets.bottom < 300;
    return AlertDialog(
      // The full layout, with just enough room for it, may still not fit.
      scrollable: true,
      insetPadding: tight ? const EdgeInsets.symmetric(horizontal: 40) : null,
      contentPadding: tight ? const EdgeInsets.fromLTRB(24, 8, 24, 0) : null,
      actionsPadding: tight ? const EdgeInsets.fromLTRB(24, 0, 24, 4) : null,
      // Never null: the text box would be made again, and the keyboard would
      // close.
      title: tight ? const SizedBox.shrink() : const Text('Group name'),
      titlePadding: tight ? EdgeInsets.zero : null,
      content: TextField(
        controller: _box,
        autofocus: true,
        maxLength: groupNameMax,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _save(),
        decoration: InputDecoration(
          labelText: tight ? 'Group name' : 'Name',
          helperText: tight
              ? null
              : 'Leave it empty to show the people\'s names.',
          helperMaxLines: 2,
          counterText: tight ? '' : null,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
