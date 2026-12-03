import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../accounts/user_account.dart';

/// The person's picture, or their initials on a calm disc. The colour follows
/// the role, never a random hue: admins read as the accent, everyone else as
/// ink on a sunken surface.
class Avatar extends StatelessWidget {
  const Avatar({
    super.key,
    required this.initials,
    this.role = UserRole.traveller,
    this.size = 64,
    this.muted = false,
    this.photo,
  });

  /// A JPEG or PNG; null shows the initials.
  final Uint8List? photo;

  final String initials;
  final UserRole role;
  final double size;

  /// Turned-off accounts.
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final strong = role != UserRole.traveller && !muted;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: strong ? c.stateSelectedBg : c.surfaceSunken,
          border: Border.all(color: strong ? c.accentMeadow : c.lineStrong, width: 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: photo == null
            ? NomadText(
                initials,
                spec: NomadTypeTokens.displayS.withSize(size * 0.38),
                color: muted ? c.inkTertiary : (strong ? c.stateSelectedFg : c.inkPrimary),
              )
            : Opacity(
                opacity: muted ? 0.5 : 1,
                child: Image.memory(
                  photo!,
                  width: size,
                  height: size,
                  fit: BoxFit.cover,
                  // Decoded at the size shown, not the camera's.
                  cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
                  gaplessPlayback: true,
                ),
              ),
      ),
    );
  }
}

/// Name, email and tags under a large avatar.
class IdentityHeader extends StatelessWidget {
  const IdentityHeader({super.key, required this.account, this.tags = const [], this.photo, this.onPhoto});

  final Uint8List? photo;

  /// Tapping the picture (change or remove it); null: it can't be changed here.
  final VoidCallback? onPhoto;

  final UserAccount account;
  final List<Widget> tags;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (onPhoto == null)
          Avatar(initials: account.initials, role: account.role, muted: account.disabled, photo: photo)
        else
          Semantics(
            button: true,
            label: photo == null ? 'Add a profile picture' : 'Change your profile picture',
            child: GestureDetector(
              onTap: onPhoto,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Avatar(initials: account.initials, role: account.role, muted: account.disabled, photo: photo),
                  Positioned(
                    right: -4,
                    bottom: -4,
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: c.actionSecondaryBg,
                        border: Border.all(color: c.surfaceGround, width: 2),
                      ),
                      child: Icon(Icons.photo_camera_outlined, size: 14, color: c.inkPrimary),
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NomadText(account.displayName, spec: NomadTypeTokens.titleL),
              const SizedBox(height: 2),
              NomadText(account.email, spec: NomadTypeTokens.bodyM, color: c.inkSecondary),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  NomadPill(account.role.label, strong: account.role != UserRole.traveller),
                  if (account.disabled) const NomadPill('Turned off'),
                  ...tags,
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

abstract final class MeFormat {
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// "30 Oct 2026"
  static String date(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

  /// "Oct 2026"
  static String month(DateTime d) => '${_months[d.month - 1]} ${d.year}';

  /// "30 Oct · 09:12"
  static String moment(DateTime d) =>
      '${d.day} ${_months[d.month - 1]} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// Take, choose or remove a profile picture (Android's camera app and photo
/// picker through `nomad/photos`: an upright JPEG, already scaled down).
/// [save] gets the new bytes, or null to remove the picture.
Future<void> changeProfilePhoto(
  BuildContext context, {
  required bool hasPhoto,
  required Future<void> Function(Uint8List? bytes) save,
}) async {
  final choice = await showNomadSheet<String>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(title: NomadText('Profile picture', spec: NomadTypeTokens.titleL)),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Take a photo'),
            onTap: () => Navigator.pop(sheet, 'take'),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose from your photos'),
            onTap: () => Navigator.pop(sheet, 'choose'),
          ),
          if (hasPhoto)
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('Remove the picture'),
              onTap: () => Navigator.pop(sheet, 'remove'),
            ),
        ],
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == 'remove') return save(null);
  void say(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
  try {
    final bytes = await const MethodChannel('nomad/photos').invokeMethod<Uint8List>(choice);
    if (bytes != null) await save(bytes);
  } on MissingPluginException {
    if (context.mounted) say('Adding photos isn’t available on this device.');
  } on PlatformException catch (e) {
    if (context.mounted) say(e.message ?? 'The camera or gallery could not be opened.');
  }
}
