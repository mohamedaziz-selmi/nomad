import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'repository.dart';

/// Join a group with an invitation: type the code or scan its QR code.
/// The typed code comes first, so joining works without camera access and
/// isn't hidden under the shell's bottom corners (Kit tag, Uncle Iroh).
class GroupInvitationScannerPage extends StatefulWidget {
  const GroupInvitationScannerPage({
    super.key,
    required this.repository,
    required this.userId,
    required this.displayName,
  });
  final GroupsRepository repository;
  final String userId;
  final String displayName;
  @override
  State<GroupInvitationScannerPage> createState() => _GroupInvitationScannerPageState();
}

class _GroupInvitationScannerPageState extends State<GroupInvitationScannerPage> {
  final controller = MobileScannerController();
  final code = TextEditingController();
  bool busy = false;

  @override
  void dispose() {
    controller.dispose();
    code.dispose();
    super.dispose();
  }

  Future<void> _join(String token) async {
    if (busy || token.trim().isEmpty) return;
    setState(() => busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      final group = await widget.repository.joinWithToken(
        token.trim(),
        userId: widget.userId,
        displayName: widget.displayName,
      );
      await controller.stop();
      messenger.showSnackBar(SnackBar(content: Text('Joined ${group.name}.')));
      navigator.pop(group);
      return;
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(error is GroupsRepositoryException ? error.message : 'That code could not be used.')),
      );
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.nomadColors.surfaceGround,
    appBar: AppBar(
      backgroundColor: context.nomadColors.surfaceGround,
      title: const Text('Join with code'),
      // The SOS key owns the top-right corner on every screen.
      actions: [SizedBox(width: NomadLayout.of(context).sosReserveWidth)],
    ),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: code,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.go,
                  onSubmitted: _join,
                  decoration: const InputDecoration(labelText: 'Invitation code'),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: busy ? null : () => _join(code.text), child: const Text('Join')),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: NomadText(
            'Or scan the invitation’s QR code below. The camera is used only on this screen.',
            spec: NomadTypeTokens.bodyS,
            color: context.nomadColors.inkSecondary,
          ),
        ),
        Expanded(
          child: MobileScanner(
            controller: controller,
            onDetect: (capture) {
              final value = capture.barcodes.isEmpty ? null : capture.barcodes.first.rawValue;
              if (value != null) _join(value);
            },
          ),
        ),
      ],
    ),
  );
}
