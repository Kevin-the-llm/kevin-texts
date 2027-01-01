// Which SIM a chat's texts go out from, on a phone with more than one.
import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'texts.dart';

/// Ask which SIM to send from. Gives its id, or null if the person chose none.
Future<int?> askSim(BuildContext context, ChatSims chatSims) =>
    showModalBottomSheet<int>(
      context: context,
      backgroundColor: KevinColors.of(context).card,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => _SimSheet(chatSims: chatSims),
    );

class _SimSheet extends StatelessWidget {
  const _SimSheet({required this.chatSims});
  final ChatSims chatSims;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    return SafeArea(
      // A phone on its side has no room for all of it at once.
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 20),
            const Text(
              'Send from',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            for (final sim in chatSims.sims)
              ListTile(
                leading: const Icon(Icons.sim_card_outlined),
                title: Text(sim.name),
                selected: sim == chatSims.current,
                selectedColor: k.coralText,
                trailing: sim == chatSims.current
                    ? const Icon(Icons.check)
                    : null,
                onTap: () => Navigator.of(context).pop(sim.id),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
              child: Text(
                'This is for this chat only. Chats where you choose no SIM use '
                'the one in your phone\'s settings.',
                style: TextStyle(fontSize: 14, color: k.soft),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The line above the text box that names the SIM. A tap changes it.
class SimLine extends StatelessWidget {
  const SimLine({super.key, required this.chatSims, required this.onTap});
  final ChatSims chatSims;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final k = KevinColors.of(context);
    final current = chatSims.current;
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: TextButton.icon(
          onPressed: onTap,
          style: TextButton.styleFrom(foregroundColor: k.ink),
          icon: const Icon(Icons.sim_card_outlined, size: 18),
          label: Text(
            current == null ? 'Choose a SIM' : 'Send from ${current.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}
