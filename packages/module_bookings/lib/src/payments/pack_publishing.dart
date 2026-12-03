import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'booking_payments.dart';

/// Packs made in the app's Pack catalogue are published to the NOMAD server's
/// online catalogue, so trips made from them can be paid. The server decides
/// who may publish (its own list of administrators) and prices every payment.

/// Payment administration when this build can reach the server; null otherwise.
PaymentAdmin? get _admin => BookingPayments.available == null ? null : BookingPayments.admin;

bool get canPublishPacks => _admin != null;

String _problem(Object error) => switch (error) {
  PaymentException(code: 'not_admin') =>
    'This device isn’t a payments administrator on the server, so packs can’t be published online.',
  PaymentException(:final message) => message,
  _ => 'Couldn’t reach NOMAD’s server. The pack is saved on this phone; publish it again later.',
};

/// Publishes [pack] and says how it went. Null when this build can't publish.
Future<String?> publishPackOnline(TravelPack pack) async {
  final admin = _admin;
  if (admin == null) return null;
  try {
    await admin.publishPack(pack);
    return pack.status == TravelPackStatus.published
        ? '“${pack.name}” is in the online catalogue: trips made from it can be paid.'
        : '“${pack.name}” is saved online as ${pack.status.name}, not for sale until it’s published.';
  } catch (error) {
    return 'Saved on this phone, but not published online. ${_problem(error)}';
  }
}

/// Takes a deleted pack off sale online. Null when this build can't publish.
Future<String?> withdrawPackOnline(TravelPack pack) async {
  final admin = _admin;
  if (admin == null) return null;
  try {
    await admin.withdrawPack(pack.id);
    return '“${pack.name}” is no longer for sale online.';
  } catch (error) {
    return 'Deleted on this phone, but still for sale online. ${_problem(error)}';
  }
}

/// Publishes every pack on this phone (packs made before publishing existed).
Future<String?> publishAllPacksOnline(List<TravelPack> packs) async {
  final admin = _admin;
  if (admin == null) return null;
  var published = 0;
  Object? failure;
  for (final pack in packs) {
    try {
      await admin.publishPack(pack);
      published++;
    } catch (error) {
      failure ??= error;
      // Not an administrator: every other pack would fail the same way.
      if (error is PaymentException && error.code == 'not_admin') break;
    }
  }
  if (failure == null) {
    return published == 1 ? '1 pack is up to date online.' : '$published packs are up to date online.';
  }
  return '$published of ${packs.length} packs published online. ${_problem(failure)}';
}

/// "Publish all to the online catalogue" on the Pack catalogue page.
class PublishAllPacksButton extends StatefulWidget {
  const PublishAllPacksButton({super.key, required this.packs});

  final List<TravelPack> packs;

  @override
  State<PublishAllPacksButton> createState() => _PublishAllPacksButtonState();
}

class _PublishAllPacksButtonState extends State<PublishAllPacksButton> {
  bool _busy = false;

  Future<void> _publish() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _busy = true);
    final message = await publishAllPacksOnline(widget.packs);
    if (!mounted) return;
    setState(() => _busy = false);
    if (message != null) messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (!canPublishPacks || widget.packs.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NomadButton.secondary(
          key: const Key('publish-all-packs'),
          label: _busy ? 'Publishing…' : 'Publish all to the online catalogue',
          expand: true,
          onPressed: _busy ? null : _publish,
        ),
        const SizedBox(height: 4),
        NomadText(
          'Packs saved here are also published when you save them. Use this for packs made earlier.',
          spec: NomadTypeTokens.labelMicro,
          color: context.nomadColors.inkTertiary,
        ),
      ],
    );
  }
}
