import 'package:flutter/material.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import '../list_query.dart';
import 'booking_payments.dart';
import 'payment_panel.dart';

/// Currencies offered for conversion: the region's and the most common ones.
const conversionCurrencies = <(String, String)>[
  ('TND', 'Tunisian dinar'),
  ('EUR', 'Euro'),
  ('USD', 'US dollar'),
  ('GBP', 'British pound'),
  ('CHF', 'Swiss franc'),
  ('CAD', 'Canadian dollar'),
  ('AED', 'UAE dirham'),
  ('SAR', 'Saudi riyal'),
  ('MAD', 'Moroccan dirham'),
  ('DZD', 'Algerian dinar'),
  ('EGP', 'Egyptian pound'),
  ('TRY', 'Turkish lira'),
  ('JPY', 'Japanese yen'),
  ('CNY', 'Chinese yuan'),
];

/// "Convert to …" under a price: the amount in another currency, with the
/// rate's date and source. Display only; the saved price never changes.
/// [amount] and [currency] are read when tapped, so they follow the form.
class ConvertedAmount extends StatefulWidget {
  const ConvertedAmount({super.key, required this.amount, required this.currency});

  final double? Function() amount;
  final String Function() currency;

  @override
  State<ConvertedAmount> createState() => _ConvertedAmountState();
}

class _ConvertedAmountState extends State<ConvertedAmount> {
  late String _target = BookingPayments.lastTargetCurrency ?? _defaultTarget();
  CurrencyConversion? _result;
  String? _error;
  bool _busy = false;

  String _defaultTarget() => widget.currency().trim().toUpperCase() == 'TND' ? 'EUR' : 'TND';

  Future<void> _convert() async {
    final converter = BookingPayments.availableConverter;
    final amount = widget.amount();
    final from = widget.currency().trim().toUpperCase();
    if (converter == null) {
      setState(() => _error = BookingPayments.unavailableMessage);
      return;
    }
    if (amount == null || amount < 0) {
      setState(() => _error = 'Enter a price first.');
      return;
    }
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(from)) {
      setState(() => _error = 'Enter a three-letter currency code first.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await converter.convert(amount, from: from, to: _target);
      BookingPayments.lastTargetCurrency = _target;
      if (mounted) setState(() => _result = result);
    } on PaymentException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Couldn’t convert right now. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseTarget() async {
    final chosen = await showNomadSheet<String>(
      context: context,
      builder: (context) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const NomadText('Convert to', spec: NomadTypeTokens.titleM),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (code, name) in conversionCurrencies)
                  if (code == _target)
                    NomadButton(label: '$code · $name', compact: true, onPressed: () => Navigator.of(context).pop(code))
                  else
                    NomadButton.secondary(
                      label: '$code · $name',
                      compact: true,
                      onPressed: () => Navigator.of(context).pop(code),
                    ),
              ],
            ),
          ],
        ),
      ),
    );
    if (chosen != null && chosen != _target) {
      setState(() {
        _target = chosen;
        _result = null;
      });
      await _convert();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final result = _result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            NomadButton.ghost(
              label: 'Convert to $_target',
              compact: true,
              loading: _busy,
              semanticLabel: 'Convert this price to $_target',
              onPressed: _busy ? null : _convert,
            ),
            NomadButton.ghost(label: 'Change currency', compact: true, onPressed: _busy ? null : _chooseTarget),
          ],
        ),
        if (result != null)
          Semantics(
            liveRegion: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                NomadText(
                  '${formatMoney(result.amount, result.from)} ≈ ${formatPrice(result.converted)}',
                  spec: NomadTypeTokens.bodyM,
                ),
                NomadText(
                  '1 ${result.from} = ${result.rate} ${result.converted.currency}'
                  ' · rate of ${formatDay(result.asOf ?? result.fetchedAt.toLocal())}'
                  // The rate provider's credit (its terms ask for it).
                  '${result.sources.isEmpty ? '' : ' · ${result.sources.first.$1}'}',
                  spec: NomadTypeTokens.bodyS,
                  color: c.inkTertiary,
                ),
              ],
            ),
          ),
        if (_error != null) NomadText(_error!, spec: NomadTypeTokens.bodyS, color: c.signalSos),
      ],
    );
  }
}
