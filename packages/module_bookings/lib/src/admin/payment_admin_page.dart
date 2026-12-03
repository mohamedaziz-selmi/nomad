import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../list_query.dart';
import '../payments/booking_payments.dart';
import '../payments/payment_panel.dart';
import 'payment_admin_detail_page.dart';

String kindLabel(PayableKind kind) => switch (kind) {
  PayableKind.transport => 'Transport',
  PayableKind.stay => 'Airbnb',
  PayableKind.pack => 'Travel pack',
};

String statusLabel(PaymentStatus status) => switch (status) {
  PaymentStatus.unpaid => 'Not paid',
  PaymentStatus.pending => 'Pending',
  PaymentStatus.processing => 'Processing',
  PaymentStatus.paid => 'Completed',
  PaymentStatus.failed => 'Failed',
  PaymentStatus.cancelled => 'Cancelled',
  PaymentStatus.refunded => 'Refunded',
  PaymentStatus.partiallyRefunded => 'Partially refunded',
};

String dateTimeLabel(DateTime value) {
  final local = value.toLocal();
  return '${formatDay(local)} ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

/// Every Stripe payment across transport, Airbnb and travel packs, for
/// administrators. The payments server decides who is an administrator.
class PaymentAdminPage extends StatefulWidget {
  const PaymentAdminPage({super.key});

  @override
  State<PaymentAdminPage> createState() => _PaymentAdminPageState();
}

class _PaymentAdminPageState extends State<PaymentAdminPage> {
  PaymentAdmin? get _admin => BookingPayments.available == null ? null : BookingPayments.admin;

  late Future<AdminIdentity>? _identity = _admin?.identity();
  AdminPaymentQuery _query = const AdminPaymentQuery();
  PaymentStats? _stats;
  AdminPaymentPage? _page;
  Object? _error;
  bool _loading = false;
  final _search = TextEditingController();
  Timer? _debounce;
  bool _showFilters = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool withStats = true}) async {
    final admin = _admin;
    if (admin == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([admin.payments(_query), if (withStats || _stats == null) admin.stats()]);
      if (!mounted) return;
      setState(() {
        _page = results[0] as AdminPaymentPage;
        if (results.length > 1) _stats = results[1] as PaymentStats;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _apply(AdminPaymentQuery query) {
    setState(() => _query = query);
    _load(withStats: false);
  }

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () => _apply(_query.copyWith(text: text, page: 1)));
  }

  void _clearAll() {
    _search.clear();
    _apply(const AdminPaymentQuery());
  }

  Future<void> _open(AdminPaymentSummary payment) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => PaymentAdminDetailPage(paymentId: payment.id)));
    // A refund changes the row and the statistics.
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final margin = NomadLayout.of(context).screenMargin;
    return Material(
      color: c.surfaceGround,
      child: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            NomadSliverAppBar(
              kicker: 'ADMIN',
              title: 'Payment management',
              onBack: () => Navigator.of(context).maybePop(),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(margin, 12, margin, 32 + MediaQuery.paddingOf(context).bottom),
              sliver: SliverToBoxAdapter(child: _body(context)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final identity = _identity;
    if (_admin == null || identity == null) {
      return NomadEmptyState(title: 'Payments are not available.', message: BookingPayments.unavailableMessage);
    }
    return FutureBuilder<AdminIdentity>(
      future: identity,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) return const NomadSkeleton(lines: 8);
        if (snapshot.hasError) {
          return NomadErrorCard(
            message: _message(snapshot.error!),
            actionLabel: 'Try again',
            onAction: () => setState(() {
              _identity = _admin!.identity();
            }),
          );
        }
        final me = snapshot.data!;
        if (!me.admin) return _NotRegistered(identity: me);
        if (_page == null && _error == null && !_loading) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _load());
        }
        return _dashboard(context);
      },
    );
  }

  Widget _dashboard(BuildContext context) {
    final c = context.nomadColors;
    final page = _page;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NomadText(
          'Every Stripe payment from transport, Airbnb and travel packs. Statuses are verified with Stripe.',
          spec: NomadTypeTokens.bodyM,
          color: c.inkSecondary,
        ),
        const SizedBox(height: 16),
        if (_stats case final stats?) _StatsGrid(stats: stats) else const NomadSkeleton(lines: 4),
        const SizedBox(height: 20),
        NomadTextField(
          label: 'Search payments',
          hint: 'Payment ID, Stripe reference, customer, booking…',
          controller: _search,
          onChanged: _onSearch,
          textInputAction: TextInputAction.search,
          suffix: Icon(Icons.search, color: c.inkTertiary),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (_query.activeFilters == 0)
              NomadButton.secondary(
                label: 'Filters',
                compact: true,
                onPressed: () => setState(() => _showFilters = !_showFilters),
              )
            else
              NomadButton(
                label: 'Filters · ${_query.activeFilters}',
                compact: true,
                onPressed: () => setState(() => _showFilters = !_showFilters),
              ),
            for (final sort in AdminPaymentSort.values)
              if (sort == _query.sort)
                NomadButton(label: _sortLabel(sort), compact: true, onPressed: () {})
              else
                NomadButton.secondary(
                  label: _sortLabel(sort),
                  compact: true,
                  onPressed: () => _apply(_query.copyWith(sort: sort, page: 1)),
                ),
            if (_query.activeFilters > 0 || _query.text.isNotEmpty || _query.sort != AdminPaymentSort.newest)
              NomadButton.ghost(label: 'Clear all', compact: true, onPressed: _clearAll),
          ],
        ),
        if (_showFilters) ...[
          const SizedBox(height: 12),
          _FilterPanel(query: _query, onApply: (query) => _apply(query.copyWith(page: 1))),
        ],
        const SizedBox(height: 16),
        if (_error != null)
          NomadErrorCard(message: _message(_error!), actionLabel: 'Try again', onAction: _load)
        else if (page == null)
          const NomadSkeleton(lines: 6)
        else if (page.items.isEmpty)
          NomadEmptyState(
            title: page.total == 0 && _query.activeFilters == 0 && _query.text.isEmpty
                ? 'No payments yet.'
                : 'No payments match.',
            message: page.total == 0 && _query.activeFilters == 0 && _query.text.isEmpty
                ? 'Payments appear here as soon as travellers pay for catalogue bookings.'
                : 'Try another search, or clear the filters.',
            actions: [
              if (_query.activeFilters > 0 || _query.text.isNotEmpty)
                NomadButton.secondary(label: 'Clear filters', onPressed: _clearAll),
            ],
          )
        else ...[
          NomadText(
            '${page.total} ${page.total == 1 ? 'payment' : 'payments'} · page ${page.page} of ${page.pages}',
            spec: NomadTypeTokens.bodyS,
            color: c.inkTertiary,
          ),
          const SizedBox(height: 8),
          Opacity(
            opacity: _loading ? 0.5 : 1,
            child: _TransactionsTable(items: page.items, onOpen: _open),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              NomadButton.secondary(
                label: 'Previous',
                compact: true,
                onPressed: page.page > 1 && !_loading ? () => _apply(_query.copyWith(page: page.page - 1)) : null,
              ),
              const Spacer(),
              NomadButton.secondary(
                label: 'Next',
                compact: true,
                onPressed: page.page < page.pages && !_loading
                    ? () => _apply(_query.copyWith(page: page.page + 1))
                    : null,
              ),
            ],
          ),
        ],
      ],
    );
  }

  static String _sortLabel(AdminPaymentSort sort) => switch (sort) {
    AdminPaymentSort.newest => 'Newest',
    AdminPaymentSort.oldest => 'Oldest',
    AdminPaymentSort.amountDesc => 'Highest amount',
    AdminPaymentSort.amountAsc => 'Lowest amount',
  };
}

String _message(Object error) => error is PaymentException
    ? error.message
    : 'Couldn’t reach the payments service. Check your connection and try again.';

/// Signed in, but not in the server's admin list: show the uid to register.
class _NotRegistered extends StatelessWidget {
  const _NotRegistered({required this.identity});

  final AdminIdentity identity;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final command =
        "npx wrangler d1 execute nomad --remote --command \"INSERT INTO admins (firebase_uid, note) VALUES ('${identity.uid}', 'NOMAD admin')\"";
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const NomadEmptyState(
          title: 'Not a payments administrator.',
          message:
              'Your account is an admin in this app, but the payments server does not know this device yet. '
              'Payment data is only shown to administrators registered on the server.',
        ),
        const SizedBox(height: 16),
        NomadOutlineCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const NomadText('Payments ID of this device', spec: NomadTypeTokens.bodyS),
              const SizedBox(height: 6),
              SelectableText(
                identity.uid,
                style: TextStyle(fontFamily: 'monospace', color: c.inkPrimary),
              ),
              const SizedBox(height: 10),
              NomadText(
                'The developer registers it once, from nomad_server:',
                spec: NomadTypeTokens.bodyS,
                color: c.inkSecondary,
              ),
              const SizedBox(height: 6),
              SelectableText(
                command,
                style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: c.inkSecondary),
              ),
              const SizedBox(height: 10),
              NomadButton.secondary(
                label: 'Copy command',
                compact: true,
                onPressed: () => Clipboard.setData(ClipboardData(text: command)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatsGrid extends StatelessWidget {
  const _StatsGrid({required this.stats});

  final PaymentStats stats;

  @override
  Widget build(BuildContext context) {
    String money(List<Money> amounts) => amounts.isEmpty ? '—' : amounts.map(formatPrice).join('\n');
    final cards = <(String, String)>[
      ('Total revenue', money([for (final t in stats.currencies) t.revenue])),
      ('Completed', '${stats.count(PaymentStatus.paid)}'),
      ('Pending', '${stats.count(PaymentStatus.pending)}'),
      ('Processing', '${stats.count(PaymentStatus.processing)}'),
      ('Failed', '${stats.count(PaymentStatus.failed)}'),
      ('Cancelled', '${stats.count(PaymentStatus.cancelled)}'),
      ('Refunded', '${stats.count(PaymentStatus.refunded)}'),
      ('Partially refunded', '${stats.count(PaymentStatus.partiallyRefunded)}'),
      (
        'Total refunded',
        money([
          for (final t in stats.currencies)
            if (t.refunded.minor > 0) t.refunded,
        ]),
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 720 ? 4 : (constraints.maxWidth >= 420 ? 3 : 2);
        final width = (constraints.maxWidth - 10 * (columns - 1)) / columns;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final (label, value) in cards)
              SizedBox(
                width: width,
                child: Semantics(
                  label: '$label: $value',
                  excludeSemantics: true,
                  child: NomadCard(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        NomadText(label, spec: NomadTypeTokens.bodyS, color: context.nomadColors.inkSecondary),
                        const SizedBox(height: 6),
                        NomadText(value, spec: NomadTypeTokens.titleM),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _FilterPanel extends StatefulWidget {
  const _FilterPanel({required this.query, required this.onApply});

  final AdminPaymentQuery query;
  final ValueChanged<AdminPaymentQuery> onApply;

  @override
  State<_FilterPanel> createState() => _FilterPanelState();
}

class _FilterPanelState extends State<_FilterPanel> {
  late Set<PaymentStatus> _statuses = {...widget.query.statuses};
  late Set<PayableKind> _kinds = {...widget.query.kinds};
  late DateTime? _from = widget.query.from;
  late DateTime? _to = widget.query.to;
  late final _min = TextEditingController(text: widget.query.minAmount?.toString() ?? '');
  late final _max = TextEditingController(text: widget.query.maxAmount?.toString() ?? '');
  String? _error;

  static const _statusOptions = [
    PaymentStatus.pending,
    PaymentStatus.processing,
    PaymentStatus.paid,
    PaymentStatus.failed,
    PaymentStatus.cancelled,
    PaymentStatus.refunded,
    PaymentStatus.partiallyRefunded,
  ];

  @override
  void dispose() {
    _min.dispose();
    _max.dispose();
    super.dispose();
  }

  Future<void> _pickDates() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2024),
      lastDate: DateTime(2100),
      initialDateRange: _from != null && _to != null ? DateTimeRange(start: _from!, end: _to!) : null,
    );
    if (picked != null) {
      setState(() {
        _from = picked.start;
        _to = picked.end;
      });
    }
  }

  void _apply() {
    double? parse(TextEditingController field) =>
        field.text.trim().isEmpty ? null : double.tryParse(field.text.trim().replaceAll(',', '.')) ?? double.nan;
    final min = parse(_min);
    final max = parse(_max);
    if ((min?.isNaN ?? false) || (max?.isNaN ?? false) || (min ?? 0) < 0 || (max ?? 0) < 0) {
      setState(() => _error = 'Amounts must be positive numbers.');
      return;
    }
    if (min != null && max != null && min > max) {
      setState(() => _error = 'The minimum amount is above the maximum.');
      return;
    }
    setState(() => _error = null);
    widget.onApply(
      widget.query.copyWith(
        statuses: _statuses,
        kinds: _kinds,
        from: () => _from,
        to: () => _to,
        minAmount: () => min,
        maxAmount: () => max,
      ),
    );
  }

  Widget _toggle(String label, bool selected, VoidCallback onPressed) => selected
      ? NomadButton(label: label, icon: NomadGlyphs.check, compact: true, onPressed: onPressed)
      : NomadButton.secondary(label: label, compact: true, onPressed: onPressed);

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return NomadOutlineCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NomadText('Status', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final status in _statusOptions)
                _toggle(statusLabel(status), _statuses.contains(status), () {
                  setState(() => _statuses = {..._statuses}..toggle(status));
                }),
            ],
          ),
          const SizedBox(height: 14),
          NomadText('Booking type', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final kind in PayableKind.values)
                _toggle(kindLabel(kind), _kinds.contains(kind), () {
                  setState(() => _kinds = {..._kinds}..toggle(kind));
                }),
            ],
          ),
          const SizedBox(height: 14),
          NomadText('Payment date', spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              NomadButton.secondary(
                label: _from == null ? 'Any date' : '${formatDay(_from!)} – ${formatDay(_to!)}',
                icon: NomadGlyphs.bookings,
                compact: true,
                onPressed: _pickDates,
              ),
              if (_from != null)
                NomadButton.ghost(
                  label: 'Any date',
                  compact: true,
                  onPressed: () => setState(() {
                    _from = null;
                    _to = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: NomadTextField(
                  label: 'Min amount',
                  controller: _min,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: NomadTextField(
                  label: 'Max amount',
                  controller: _max,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            NomadText(_error!, spec: NomadTypeTokens.bodyS, color: c.signalSos),
          ],
          const SizedBox(height: 14),
          NomadButton(label: 'Apply filters', expand: true, onPressed: _apply),
        ],
      ),
    );
  }
}

extension<T> on Set<T> {
  void toggle(T value) {
    if (!remove(value)) add(value);
  }
}

/// The transactions table. Scrolls sideways on phones; every row opens the details.
class _TransactionsTable extends StatelessWidget {
  const _TransactionsTable({required this.items, required this.onOpen});

  final List<AdminPaymentSummary> items;
  final ValueChanged<AdminPaymentSummary> onOpen;

  String _short(String? value, [int keep = 14]) =>
      value == null ? '—' : (value.length <= keep ? value : '${value.substring(0, keep)}…');

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final cell = TextStyle(fontSize: 13, color: c.inkPrimary);
    final mono = TextStyle(fontSize: 12, fontFamily: 'monospace', color: c.inkSecondary);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        showCheckboxColumn: false,
        headingTextStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.inkSecondary),
        columnSpacing: 20,
        horizontalMargin: 8,
        columns: const [
          DataColumn(label: Text('Payment ID')),
          DataColumn(label: Text('Stripe reference')),
          DataColumn(label: Text('Customer')),
          DataColumn(label: Text('Booking')),
          DataColumn(label: Text('Type')),
          DataColumn(label: Text('Amount'), numeric: true),
          DataColumn(label: Text('Currency')),
          DataColumn(label: Text('Date')),
          DataColumn(label: Text('Method')),
          DataColumn(label: Text('Status')),
          DataColumn(label: Text('Actions')),
        ],
        rows: [
          for (final payment in items)
            DataRow(
              onSelectChanged: (_) => onOpen(payment),
              cells: [
                DataCell(Text(_short(payment.id, 12), style: mono)),
                DataCell(Text(_short(payment.stripeReference), style: mono)),
                DataCell(Text(payment.customerName ?? _short(payment.localUserId), style: cell)),
                DataCell(Text(_short(payment.offerTitle ?? payment.bookingId, 22), style: cell)),
                DataCell(Text(kindLabel(payment.kind), style: cell)),
                DataCell(Text(payment.amount.amount.toStringAsFixed(payment.amount.exponent), style: cell)),
                DataCell(Text(payment.amount.currency, style: cell)),
                DataCell(Text(dateTimeLabel(payment.createdAt), style: cell)),
                DataCell(Text(payment.paymentMethod ?? '—', style: cell)),
                DataCell(PaymentStatusPill(status: payment.status)),
                DataCell(NomadButton.ghost(label: 'View', compact: true, onPressed: () => onOpen(payment))),
              ],
            ),
        ],
      ),
    );
  }
}
