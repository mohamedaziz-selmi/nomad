import 'dart:math';

import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../list_query.dart';
import '../payments/booking_payments.dart';
import '../payments/payment_panel.dart';
import 'payment_admin_page.dart';

/// One payment for an administrator: what was bought, by whom, how it was
/// paid, and its refunds. Refunds go through the payments server and Stripe.
class PaymentAdminDetailPage extends StatefulWidget {
  const PaymentAdminDetailPage({super.key, required this.paymentId});

  final String paymentId;

  @override
  State<PaymentAdminDetailPage> createState() => _PaymentAdminDetailPageState();
}

class _PaymentAdminDetailPageState extends State<PaymentAdminDetailPage> {
  late Future<AdminPaymentDetail> _detail = _load();
  String? _notice;
  bool _noticeIsProblem = false;

  Future<AdminPaymentDetail> _load() => BookingPayments.admin!.payment(widget.paymentId);

  Future<void> _refund(AdminPaymentDetail detail) async {
    final request = await showNomadSheet<_RefundRequest>(
      context: context,
      builder: (_) => _RefundSheet(detail: detail),
    );
    if (request == null || !mounted) return;

    final amount = Money(
      request.amountMinor ?? detail.refundable.minor,
      detail.refundable.currency,
      detail.refundable.exponent,
    );
    var confirmed = false;
    await showNomadDialog<void>(
      context: context,
      title: 'Refund ${formatPrice(amount)}?',
      body:
          '${request.amountMinor == null ? 'A full' : 'A partial'} refund of payment ${detail.summary.id} goes back to the '
          'customer’s card through Stripe. It cannot be undone.',
      primaryLabel: 'Refund',
      secondaryLabel: 'Keep payment',
      onPrimary: () => confirmed = true,
    );
    if (!confirmed || !mounted) return;

    final next = BookingPayments.admin!.refund(
      detail.summary.id,
      amountMinor: request.amountMinor,
      reason: request.reason,
      note: request.note,
      requestId: request.requestId,
    );
    setState(() {
      _notice = null;
      _detail = next;
    });
    try {
      final updated = await next;
      if (mounted) {
        setState(() {
          _noticeIsProblem = false;
          _notice =
              'Refund of ${formatPrice(amount)} accepted by Stripe. Status: ${statusLabel(updated.summary.status)}.';
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _noticeIsProblem = true;
        _notice = error is PaymentException
            ? error.message
            : 'Couldn’t reach the payments service. Nothing was refunded.';
        _detail = _load();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final margin = NomadLayout.of(context).screenMargin;
    return Material(
      color: c.surfaceGround,
      child: CustomScrollView(
        slivers: [
          NomadSliverAppBar(
            kicker: 'ADMIN · PAYMENT',
            title: 'Payment details',
            onBack: () => Navigator.of(context).maybePop(),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(margin, 12, margin, 32 + MediaQuery.paddingOf(context).bottom),
            sliver: SliverToBoxAdapter(
              child: FutureBuilder<AdminPaymentDetail>(
                future: _detail,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) return const NomadSkeleton(lines: 10);
                  if (snapshot.hasError) {
                    final error = snapshot.error;
                    return NomadErrorCard(
                      message: error is PaymentException ? error.message : 'Couldn’t load this payment.',
                      actionLabel: 'Try again',
                      onAction: () => setState(() {
                        _detail = _load();
                      }),
                    );
                  }
                  return _content(context, snapshot.data!);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context, AdminPaymentDetail detail) {
    final c = context.nomadColors;
    final p = detail.summary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: NomadText(formatPrice(p.amount), spec: NomadTypeTokens.displayS)),
            PaymentStatusPill(status: p.status),
          ],
        ),
        if (_notice != null) ...[
          const SizedBox(height: 10),
          NomadText(_notice!, spec: NomadTypeTokens.bodyS, color: _noticeIsProblem ? c.signalSos : c.accentMeadow),
        ],
        const SizedBox(height: 16),
        _Section('Payment', [
          ('Payment ID', p.id),
          ('Stripe reference', p.stripeReference ?? '—'),
          ('Status', statusLabel(p.status)),
          ('Amount', '${formatPrice(p.amount)} (${p.amount.currency})'),
          ('Payment method', p.paymentMethod ?? '—'),
          ('Created', dateTimeLabel(p.createdAt)),
          ('Completed', p.paidAt == null ? '—' : dateTimeLabel(p.paidAt!)),
          ('Refunded', p.refunded == null ? '—' : formatPrice(p.refunded!)),
          ('Still refundable', formatPrice(detail.refundable)),
          if (detail.failureMessage != null) ('Last problem', detail.failureMessage!),
        ]),
        _Section('Booking', [
          ('Type', kindLabel(p.kind)),
          ('Offer', p.offerTitle ?? p.offerId),
          ('Booking reference', p.bookingId),
          (
            switch (p.kind) {
              PayableKind.transport => 'Seats',
              PayableKind.stay => 'Nights',
              PayableKind.pack => 'Travellers',
            },
            '${detail.quantity}',
          ),
          if (detail.startDate != null) ('Dates', '${formatDay(detail.startDate!)} – ${formatDay(detail.endDate!)}'),
        ]),
        _Section('Customer', [
          ('Name', p.customerName ?? '—'),
          ('NOMAD account', p.localUserId ?? '—'),
          ('Payments ID', p.firebaseUid),
        ]),
        const SizedBox(height: 4),
        if (detail.refundable.minor > 0)
          NomadButton(label: 'Refund', expand: true, onPressed: () => _refund(detail))
        else
          NomadText(
            p.status == PaymentStatus.refunded
                ? 'Fully refunded.'
                : 'Refunds are available once a payment is completed.',
            spec: NomadTypeTokens.bodyS,
            color: c.inkTertiary,
          ),
        const SizedBox(height: 20),
        const NomadText('Refund history', spec: NomadTypeTokens.titleM),
        const SizedBox(height: 8),
        if (detail.refunds.isEmpty)
          NomadText('No refunds.', spec: NomadTypeTokens.bodyS, color: c.inkTertiary)
        else
          for (final refund in detail.refunds)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: NomadOutlineCard(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    NomadText('${formatPrice(refund.amount)} · ${refund.status}', spec: NomadTypeTokens.bodyM),
                    NomadText(
                      '${dateTimeLabel(refund.createdAt)} · ${refund.requestedBy == null ? 'Stripe Dashboard' : 'admin ${refund.requestedBy}'}'
                      '${refund.reason == null ? '' : ' · ${refund.reason!.replaceAll('_', ' ')}'}',
                      spec: NomadTypeTokens.bodyS,
                      color: c.inkSecondary,
                    ),
                    if (refund.failureReason != null)
                      NomadText(refund.failureReason!, spec: NomadTypeTokens.bodyS, color: c.signalSos),
                    NomadText(refund.id, spec: NomadTypeTokens.labelMicro, color: c.inkTertiary),
                  ],
                ),
              ),
            ),
        const SizedBox(height: 16),
        const NomadText('Admin history', spec: NomadTypeTokens.titleM),
        const SizedBox(height: 8),
        if (detail.history.isEmpty)
          NomadText('No admin actions yet.', spec: NomadTypeTokens.bodyS, color: c.inkTertiary)
        else
          for (final entry in detail.history)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: NomadText(
                '${dateTimeLabel(entry.at)} · ${entry.action.replaceAll('_', ' ')} · ${entry.detail}',
                spec: NomadTypeTokens.bodyS,
                color: c.inkSecondary,
              ),
            ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.rows);

  final String title;
  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: NomadCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NomadText(title, spec: NomadTypeTokens.titleM),
            const SizedBox(height: 8),
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 130,
                      child: NomadText(label, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
                    ),
                    Expanded(
                      child: SelectableText(value, style: TextStyle(fontSize: 14, color: c.inkPrimary)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RefundRequest {
  const _RefundRequest({required this.amountMinor, required this.reason, required this.note, required this.requestId});

  /// Null: everything still refundable.
  final int? amountMinor;
  final RefundReason reason;
  final String note;

  /// Made once per refund form, so a retried request never refunds twice.
  final String requestId;
}

final _random = Random.secure();

class _RefundSheet extends StatefulWidget {
  const _RefundSheet({required this.detail});

  final AdminPaymentDetail detail;

  @override
  State<_RefundSheet> createState() => _RefundSheetState();
}

class _RefundSheetState extends State<_RefundSheet> {
  bool _full = true;
  RefundReason _reason = RefundReason.requestedByCustomer;
  final _amount = TextEditingController();
  final _note = TextEditingController();
  final _requestId = 'rf-${List.generate(16, (_) => _random.nextInt(16).toRadixString(16)).join()}';
  String? _error;

  Money get _refundable => widget.detail.refundable;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _continue() {
    int? minor;
    if (!_full) {
      final value = double.tryParse(_amount.text.trim().replaceAll(',', '.'));
      final scale = [1, 10, 100, 1000][_refundable.exponent.clamp(0, 3)];
      minor = value == null ? null : (value * scale).round();
      if (minor == null || minor <= 0) {
        setState(() => _error = 'Enter an amount above zero.');
        return;
      }
      if (minor > _refundable.minor) {
        setState(() => _error = 'At most ${formatPrice(_refundable)} can still be refunded.');
        return;
      }
    }
    Navigator.of(context)
        .pop(_RefundRequest(amountMinor: minor, reason: _reason, note: _note.text.trim(), requestId: _requestId));
  }

  Widget _choice(String label, bool selected, VoidCallback onPressed) => selected
      ? NomadButton(label: label, icon: NomadGlyphs.check, compact: true, onPressed: onPressed)
      : NomadButton.secondary(label: label, compact: true, onPressed: onPressed);

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const NomadText('Refund', spec: NomadTypeTokens.titleM),
          const SizedBox(height: 4),
          NomadText(
            'Up to ${formatPrice(_refundable)} can still be refunded.',
            spec: NomadTypeTokens.bodyS,
            color: c.inkSecondary,
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            children: [
              _choice('Full refund', _full, () => setState(() => _full = true)),
              _choice('Partial refund', !_full, () => setState(() => _full = false)),
            ],
          ),
          if (!_full) ...[
            const SizedBox(height: 12),
            NomadTextField(
              label: 'Amount (${_refundable.currency})',
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
            ),
          ],
          const SizedBox(height: 14),
          NomadText('Reason', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _choice('Customer request', _reason == RefundReason.requestedByCustomer, () {
                setState(() => _reason = RefundReason.requestedByCustomer);
              }),
              _choice('Duplicate', _reason == RefundReason.duplicate, () {
                setState(() => _reason = RefundReason.duplicate);
              }),
              _choice('Fraudulent', _reason == RefundReason.fraudulent, () {
                setState(() => _reason = RefundReason.fraudulent);
              }),
            ],
          ),
          const SizedBox(height: 12),
          NomadTextField(label: 'Note for the audit log', controller: _note, helper: 'Optional'),
          if (_error != null) ...[
            const SizedBox(height: 8),
            NomadText(_error!, spec: NomadTypeTokens.bodyS, color: c.signalSos),
          ],
          const SizedBox(height: 16),
          NomadButton(label: 'Continue', expand: true, onPressed: _continue),
        ],
      ),
    );
  }
}
