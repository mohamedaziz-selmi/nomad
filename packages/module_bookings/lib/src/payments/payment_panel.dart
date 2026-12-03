import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../list_query.dart';
import 'booking_payments.dart';
import '../rewards/checkout_rewards.dart';
import '../rewards/rewards_widgets.dart';
import 'payment_receipt.dart';

String formatPrice(Money money) => formatMoney(money.amount, money.currency, decimals: money.exponent);

/// The server's text can carry ISO-8601 instants (a quote's description holds
/// the departure, e.g. `2027-05-10T09:00:00Z`): shown as local `dd/MM/yyyy · HH:mm`.
String readableInstants(String text) => text.replaceAllMapped(_isoInstant, (match) {
  final at = DateTime.tryParse(match[0]!)?.toLocal();
  if (at == null) return match[0]!;
  return '${formatDay(at)} · ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
});

// Only instants with a zone (Z or an offset): a bare date stays as written.
final _isoInstant = RegExp(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}(?::?\d{2})?)');

/// Pay Now for one saved booking: the server's price, the verified payment
/// status and the actions that fit it. Every status shown here comes from the
/// payments server, which reads it from Stripe; [onVerified] stores it locally.
class PaymentPanel extends StatefulWidget {
  const PaymentPanel({super.key, required this.request, required this.status, required this.onVerified, this.receipt});

  final PaymentRequest request;

  /// The booking as the receipt describes it; null hides the receipt button.
  final ReceiptBooking? receipt;

  /// The status this phone last stored for the booking.
  final PaymentStatus status;
  final ValueChanged<PaymentRecord> onVerified;

  @override
  State<PaymentPanel> createState() => _PaymentPanelState();
}

enum _Tone { info, success, problem }

class _PaymentPanelState extends State<PaymentPanel> {
  PaymentQuote? _quote;
  String? _quoteProblem;
  PaymentRecord? _record;
  bool _loading = true;
  bool _busy = false;
  String? _message;
  _Tone _tone = _Tone.info;

  // Nomad Rewards: the chosen discount (only its id is sent) and the server's
  // latest breakdown, for the points shown once paid.
  String? _rewardId;
  CheckoutPreview? _preview;
  int? _pointsEarned;

  PaymentGateway? get _gateway => BookingPayments.available;
  PaymentStatus get _status => _record?.status ?? widget.status;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _verified(PaymentRecord record) {
    final changed = _record?.status != record.status;
    _record = record;
    widget.onVerified(record);
    // Points move with the payment (held, spent, earned, returned): reward screens reload.
    if (changed) BookingPayments.rewardsChanged.value++;
  }

  Future<void> _refresh() async {
    final gateway = _gateway;
    if (gateway == null) {
      setState(() => _loading = false);
      return;
    }
    setState(() => _loading = true);
    try {
      final record = await gateway.latest(widget.request.kind, widget.request.bookingId);
      if (record != null) _verified(record);
    } catch (_) {
      // The quote below still shows; the stored status stands until the server answers.
    }
    try {
      _quote = await gateway.quote(widget.request);
      _quoteProblem = null;
    } on PaymentException catch (error) {
      _quote = null;
      _quoteProblem = error.message;
    } catch (_) {
      _quote = null;
      _quoteProblem = 'Couldn’t reach the payments service. Check your connection.';
    }
    if (mounted) setState(() => _loading = false);
  }

  void _say(String message, _Tone tone) => setState(() {
    _message = message;
    _tone = tone;
  });

  Future<void> _pay() async {
    final gateway = _gateway!;
    final session = BookingPayments.session?.value;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final outcome = await gateway.pay(
        // The chosen reward goes as an id; the server prices the discount.
        widget.request.withReward(_rewardId),
        customerName: session?.displayName ?? 'Traveller',
        localUserId: session?.userId,
        // The signed-in user's address (as on Journey); offline users get no email.
        customerEmail: session?.email,
      );
      if (outcome.record case final record?) _verified(record);
      switch (outcome) {
        case PaymentSettled(:final record?) when record.status == PaymentStatus.processing:
          _say('Your payment is processing. We’ll show the result here once Stripe confirms it.', _Tone.info);
        case PaymentSettled():
          final email = session?.email;
          // Points come from the server once the booking completes; this shows its estimate.
          final estimate = _preview?.pointsEstimate;
          if (estimate != null && estimate > 0) _pointsEarned = estimate;
          _rewardId = null;
          _say(
            email == null
                ? 'Payment confirmed. Your booking is paid.'
                : 'Payment confirmed. Your booking is paid. A confirmation email is on its way to $email.',
            _Tone.success,
          );
        case PaymentAbandoned():
          _say('Payment not completed. Nothing was charged; you can try again.', _Tone.info);
        case PaymentFailed(:final message):
          _say(message, _Tone.problem);
      }
    } on PaymentException catch (error) {
      if (error.code == 'already_paid') {
        await _refresh();
        _say('This booking is already paid.', _Tone.success);
      } else {
        _say(error.message, _Tone.problem);
      }
    } catch (_) {
      _say('Couldn’t reach the payments service. Check your connection and try again.', _Tone.problem);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Re-reads the payment from the server, then builds and opens the PDF receipt.
  Future<void> _downloadReceipt() async {
    final gateway = _gateway!;
    final session = BookingPayments.session?.value;
    setState(() => _busy = true);
    try {
      final record = await gateway.latest(widget.request.kind, widget.request.bookingId) ?? _record;
      if (record != null) _verified(record);
      if (!hasReceipt(record)) {
        _say('A receipt is available once the payment is completed.', _Tone.info);
        return;
      }
      final pdf = await buildPaymentReceipt(
        record: record!,
        booking: widget.receipt!,
        customer: ReceiptCustomer(
          name: session?.displayName ?? 'Traveller',
          email: session?.email,
          accountId: session?.userId,
        ),
        issuedAt: DateTime.now(),
      );
      final saved = await saveReceipt(pdf, receiptFileName(record));
      _say(
        saved == null ? 'Couldn’t save the receipt on this device.' : 'Receipt saved to $saved and opened.',
        saved == null ? _Tone.problem : _Tone.success,
      );
    } on PaymentException catch (error) {
      _say(error.message, _Tone.problem);
    } catch (_) {
      _say('Couldn’t create the receipt. Please try again.', _Tone.problem);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    final record = _record;
    if (record == null) return;
    setState(() => _busy = true);
    try {
      _verified(await _gateway!.cancel(record.id));
      _say('Payment cancelled. Nothing was charged.', _Tone.info);
    } on PaymentException catch (error) {
      _say(error.message, _Tone.problem);
    } catch (_) {
      _say('Couldn’t reach the payments service. Check your connection and try again.', _Tone.problem);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final gateway = _gateway;
    final status = _status;
    final payable = !settledPaymentStatuses.contains(status);
    final record = _record;
    final canCancel = record != null && (status == PaymentStatus.pending || status == PaymentStatus.failed);
    final showReceipt = widget.receipt != null && hasReceipt(record);

    return NomadOutlineCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(child: NomadText('Online payment', spec: NomadTypeTokens.titleM)),
              PaymentStatusPill(status: status),
            ],
          ),
          const SizedBox(height: 8),
          if (gateway == null)
            NomadText(BookingPayments.unavailableMessage, spec: NomadTypeTokens.bodyS, color: c.inkSecondary)
          else if (_loading)
            const NomadSkeleton(lines: 2)
          else ...[
            if (record != null && !payable) ...[
              NomadText(
                '${formatPrice(record.amount)} · ${record.paymentMethod ?? 'card'}',
                spec: NomadTypeTokens.bodyM,
              ),
              if (record.discount case final discount?)
                NomadText(
                  'Nomad Rewards discount −${formatPrice(discount)}',
                  spec: NomadTypeTokens.bodyS,
                  color: c.accentMeadow,
                ),
              if (record.refunded case final refunded? when refunded.minor > 0)
                NomadText('Refunded ${formatPrice(refunded)}', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
              if (record.stripeReference case final reference?)
                NomadText('Stripe reference · $reference', spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
            ] else if (_quote case final quote?) ...[
              NomadText(
                // With Nomad Rewards, the amount to pay is in the breakdown below.
                '${BookingPayments.availableLoyalty == null ? 'Total' : 'Catalogue price'} · ${formatPrice(quote.total)}',
                spec: NomadTypeTokens.titleM,
              ),
              NomadText(readableInstants(quote.description), spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
              const SizedBox(height: 4),
              NomadText(
                'Price set by NOMAD’s catalogue. You pay securely with Stripe; NOMAD never sees your card.',
                spec: NomadTypeTokens.bodyS,
                color: c.inkTertiary,
              ),
              if (BookingPayments.availableLoyalty != null) ...[
                const SizedBox(height: 10),
                CheckoutRewards(
                  request: widget.request,
                  selected: _rewardId,
                  onSelected: (id) => setState(() => _rewardId = id),
                  onPreview: (preview) => _preview = preview,
                ),
              ],
            ] else if (_quoteProblem != null)
              NomadText(_quoteProblem!, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
            if (_pointsEarned case final points?) ...[
              const SizedBox(height: 10),
              PointsEarnedBanner(
                points: points,
                message: switch (widget.request.kind) {
                  PayableKind.pack => 'Added to your Nomad Rewards now that your pack is paid.',
                  PayableKind.transport => 'On the way: added to your points after your journey.',
                  PayableKind.stay => 'On the way: added to your points after your stay.',
                },
              ),
            ],
            if (_message != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: NomadText(
                  _message!,
                  spec: NomadTypeTokens.bodyS,
                  color: switch (_tone) {
                    _Tone.problem => c.signalSos,
                    _Tone.success => c.accentMeadow,
                    _Tone.info => c.inkSecondary,
                  },
                ),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (payable && _quote != null)
                  NomadButton(
                    label: status == PaymentStatus.failed ? 'Try again' : 'Pay now',
                    loading: _busy,
                    onPressed: _busy ? null : _pay,
                  ),
                if (canCancel)
                  NomadButton.secondary(label: 'Cancel payment', compact: true, onPressed: _busy ? null : _cancel),
                if (!showReceipt)
                  NomadButton.ghost(label: 'Refresh status', compact: true, onPressed: _busy ? null : _refresh),
              ],
            ),
            // Paid: Refresh status and the receipt side by side, the receipt on the right.
            if (showReceipt)
              Row(
                children: [
                  Expanded(
                    child: NomadButton.ghost(
                      label: 'Refresh status',
                      compact: true,
                      expand: true,
                      onPressed: _busy ? null : _refresh,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: NomadButton.secondary(
                      label: 'Receipt (PDF)',
                      compact: true,
                      expand: true,
                      semanticLabel: 'Download the payment receipt as a PDF',
                      onPressed: _busy ? null : _downloadReceipt,
                    ),
                  ),
                ],
              ),
          ],
        ],
      ),
    );
  }
}

/// A payment status as an outlined badge, coloured by meaning (with the word, never colour alone).
class PaymentStatusPill extends StatelessWidget {
  const PaymentStatusPill({super.key, required this.status});

  final PaymentStatus status;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final (label, color) = switch (status) {
      PaymentStatus.unpaid => ('Not paid', c.inkTertiary),
      PaymentStatus.pending => ('Pending', c.inkSecondary),
      PaymentStatus.processing => ('Processing', c.inkSecondary),
      PaymentStatus.paid => ('Paid', c.accentMeadow),
      PaymentStatus.failed => ('Failed', c.signalSos),
      PaymentStatus.cancelled => ('Cancelled', c.inkTertiary),
      PaymentStatus.refunded => ('Refunded', c.inkSecondary),
      PaymentStatus.partiallyRefunded => ('Partly refunded', c.inkSecondary),
    };
    return Semantics(
      label: 'Payment status: $label',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          border: Border.all(color: color),
          borderRadius: BorderRadius.circular(12),
        ),
        child: NomadText(label, spec: NomadTypeTokens.bodyS, color: color),
      ),
    );
  }
}
