import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'payment_panel.dart';
import 'payment_receipt.dart';

/// "Review & pay": the booking in a few lines, then the payment card with
/// Pay now. Opened from the Pay now button on a booking's list card.
class BookingPaymentPage extends StatelessWidget {
  const BookingPaymentPage({
    super.key,
    required this.title,
    required this.summary,
    required this.request,
    required this.status,
    required this.onVerified,
    this.onOpenBooking,
    this.receipt,
  });

  /// The booking as its receipt describes it.
  final ReceiptBooking? receipt;

  final String title;

  /// Short lines describing what is being paid for.
  final List<String> summary;
  final PaymentRequest request;
  final PaymentStatus status;
  final void Function(TravelDataStore store, PaymentRecord record) onVerified;

  /// Opens the full booking (to edit it); null hides the link.
  final VoidCallback? onOpenBooking;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final margin = NomadLayout.of(context).screenMargin;
    final store = TravelDataScope.of(context);
    return Material(
      color: c.surfaceGround,
      child: CustomScrollView(
        slivers: [
          NomadSliverAppBar(kicker: 'REVIEW & PAY', title: title, onBack: () => Navigator.of(context).maybePop()),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(margin, 12, margin, 32 + MediaQuery.paddingOf(context).bottom),
            sliver: SliverList.list(
              children: [
                for (final line in summary) ...[
                  NomadText(line, spec: NomadTypeTokens.bodyM, color: c.inkSecondary),
                  const SizedBox(height: 4),
                ],
                const SizedBox(height: 12),
                PaymentPanel(
                  request: request,
                  status: status,
                  receipt: receipt,
                  onVerified: (record) => onVerified(store, record),
                ),
                if (onOpenBooking != null) ...[
                  const SizedBox(height: 12),
                  NomadButton.ghost(label: 'View or edit the booking', onPressed: onOpenBooking),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
