import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phone_numbers_parser/phone_numbers_parser.dart';

import '../icons/nomad_icon.dart';
import '../text/nomad_text.dart';
import '../theme/nomad_theme.dart';
import '../tokens/nomad_tokens.g.dart';
import 'countries.dart';

/// A searchable list of countries in a sheet. [statesOnly] limits it to
/// countries with their own nationality; [showDialCode] shows "+216".
Future<Country?> showCountryPicker(
  BuildContext context, {
  String title = 'Choose a country',
  bool statesOnly = false,
  bool showDialCode = false,
  bool showNationality = false,
  Country? selected,
}) => showModalBottomSheet<Country>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _CountrySheet(
    title: title,
    statesOnly: statesOnly,
    showDialCode: showDialCode,
    showNationality: showNationality,
    selected: selected,
  ),
);

class _CountrySheet extends StatefulWidget {
  const _CountrySheet({
    required this.title,
    required this.statesOnly,
    required this.showDialCode,
    required this.showNationality,
    this.selected,
  });

  final String title;
  final bool statesOnly;
  final bool showDialCode;
  final bool showNationality;
  final Country? selected;

  @override
  State<_CountrySheet> createState() => _CountrySheetState();
}

class _CountrySheetState extends State<_CountrySheet> {
  String query = '';

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final results = Countries.search(query, statesOnly: widget.statesOnly);
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.85,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: NomadText(widget.title, spec: NomadTypeTokens.titleL),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                autofocus: true,
                textInputAction: TextInputAction.search,
                onChanged: (v) => setState(() => query = v),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: widget.showDialCode ? 'Country or code (+216)' : 'Country or nationality',
                  filled: true,
                  fillColor: c.surfaceSunken,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(NomadRadiusTokens.input),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: results.isEmpty
                  ? Center(child: NomadText('No country matches “$query”.', spec: NomadTypeTokens.bodyM, color: c.inkSecondary))
                  : ListView.builder(
                      itemCount: results.length,
                      itemBuilder: (context, i) {
                        final country = results[i];
                        final subtitle = [
                          if (widget.showNationality) country.nationality,
                          if (widget.showDialCode && country.dialCode.isNotEmpty) '+${country.dialCode}',
                        ].join(' · ');
                        return ListTile(
                          leading: Text(country.flag, style: const TextStyle(fontSize: 24)),
                          title: Text(country.name),
                          subtitle: subtitle.isEmpty ? null : Text(subtitle),
                          trailing: country == widget.selected ? const Icon(Icons.check) : null,
                          onTap: () => Navigator.pop(context, country),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A form field that opens [showCountryPicker]. Shows the flag and the name,
/// or the nationality when [nationality] is true.
class CountryField extends StatelessWidget {
  const CountryField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.nationality = false,
    this.statesOnly = false,
    this.hint = 'Choose',
    this.error,
    this.clearable = true,
  });

  final String label;
  final Country? value;
  final ValueChanged<Country?> onChanged;

  /// Shows "Tunisian" instead of "Tunisia", and lists countries with a nationality.
  final bool nationality;
  final bool statesOnly;
  final String hint;
  final String? error;
  final bool clearable;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final v = value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        NomadText(label, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
        const SizedBox(height: 8),
        Semantics(
          button: true,
          label: '$label: ${v == null ? hint : (nationality ? v.nationality : v.name)}',
          child: Material(
            color: c.surfaceSunken,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(NomadRadiusTokens.input),
              side: error == null ? BorderSide.none : BorderSide(color: c.signalSos, width: 1.5),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(NomadRadiusTokens.input),
              onTap: () async {
                final picked = await showCountryPicker(
                  context,
                  title: label,
                  statesOnly: statesOnly || nationality,
                  showNationality: nationality,
                  selected: v,
                );
                if (picked != null) onChanged(picked);
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: NomadSizeTokens.inputHeight),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      if (v != null) ...[Text(v.flag, style: const TextStyle(fontSize: 22)), const SizedBox(width: 10)],
                      Expanded(
                        child: NomadText(
                          v == null ? hint : (nationality ? '${v.nationality} · ${v.name}' : v.name),
                          spec: NomadTypeTokens.bodyM,
                          color: v == null ? c.inkTertiary : c.inkPrimary,
                          maxLines: 1,
                        ),
                      ),
                      if (v != null && clearable)
                        IconButton(tooltip: 'Clear', icon: const Icon(Icons.close, size: 18), onPressed: () => onChanged(null))
                      else
                        const Icon(Icons.arrow_drop_down),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              NomadIcon(NomadGlyphs.alert, size: 16, color: c.signalSos),
              const SizedBox(width: 6),
              Expanded(child: NomadText(error!, spec: NomadTypeTokens.bodyS, color: c.signalSos)),
            ],
          ),
        ],
      ],
    );
  }
}

/// A phone number as stored by NOMAD: international E.164 form ("+21620123456").
/// Parsing, validation and formatting use libphonenumber's rules.
abstract final class PhoneNumbers {
  static IsoCode? _iso(Country c) => IsoCode.values.where((i) => i.name == c.iso).firstOrNull;

  /// The country and national digits of a stored number; [fallback] when the
  /// value is empty or can't be read.
  static (Country, String) split(String? stored, {required Country fallback}) {
    final v = stored?.trim() ?? '';
    if (v.isEmpty) return (fallback, '');
    try {
      // An international number carries its own country; only a local one uses [fallback].
      final parsed = v.startsWith('+') ? PhoneNumber.parse(v) : PhoneNumber.parse(v, destinationCountry: _iso(fallback));
      final country = Countries.byIso(parsed.isoCode.name) ?? fallback;
      return (country, parsed.nsn);
    } catch (_) {
      return (fallback, v.replaceAll(RegExp(r'[^0-9]'), ''));
    }
  }

  /// "+216" + national digits in E.164, normalising a typed trunk prefix
  /// (e.g. a French "06…" becomes "+336…"). Empty digits: empty string.
  static String compose(Country country, String digits) {
    final d = digits.replaceAll(RegExp(r'[^0-9]'), '');
    if (d.isEmpty) return '';
    final iso = _iso(country);
    if (iso == null) return '+${country.dialCode}$d';
    try {
      return PhoneNumber.parse(d, destinationCountry: iso).international;
    } catch (_) {
      return '+${country.dialCode}$d';
    }
  }

  /// True when the number is a valid number for its country.
  static bool isValid(String e164) {
    if (e164.trim().isEmpty) return false;
    try {
      return PhoneNumber.parse(e164).isValid();
    } catch (_) {
      return false;
    }
  }

  /// National digits grouped the way the country writes them.
  static String formatNational(Country country, String digits) {
    final iso = _iso(country);
    final d = digits.replaceAll(RegExp(r'[^0-9]'), '');
    if (iso == null || d.isEmpty) return d;
    try {
      return PhoneNumber(isoCode: iso, nsn: d).formatNsn();
    } catch (_) {
      return d;
    }
  }

  /// "+216 20 123 456" for display; the raw value if it can't be read.
  static String display(String? e164) {
    final v = e164?.trim() ?? '';
    if (v.isEmpty) return '';
    try {
      final p = PhoneNumber.parse(v);
      return '+${p.countryCode} ${p.formatNsn()}';
    } catch (_) {
      return v;
    }
  }
}

/// `🇹🇳 +216 | 20 123 456`: the dialing code comes from the country button,
/// the person only types their number (numeric keyboard, grouped as typed).
/// Reports the E.164 value through [onChanged] ('' when empty).
class PhoneNumberField extends StatefulWidget {
  const PhoneNumberField({
    super.key,
    required this.label,
    required this.onChanged,
    this.initialValue,
    this.defaultCountry = 'TN',
    this.helper,
    this.error,
  });

  final String label;

  /// A stored E.164 value (older free-text values are read as well as possible).
  final String? initialValue;

  /// ISO code used when there is no stored number.
  final String defaultCountry;
  final ValueChanged<String> onChanged;
  final String? helper;

  /// A problem from the form (e.g. "required"); validity is checked here too.
  final String? error;

  @override
  State<PhoneNumberField> createState() => _PhoneNumberFieldState();
}

class _PhoneNumberFieldState extends State<PhoneNumberField> {
  late Country country;
  late final TextEditingController digits;
  bool touched = false;

  @override
  void initState() {
    super.initState();
    final fallback = Countries.byIso(widget.defaultCountry) ?? Countries.byIso('TN')!;
    final (c, nsn) = PhoneNumbers.split(widget.initialValue, fallback: fallback);
    country = c;
    digits = TextEditingController(text: PhoneNumbers.formatNational(c, nsn));
  }

  @override
  void dispose() {
    digits.dispose();
    super.dispose();
  }

  String get value => PhoneNumbers.compose(country, digits.text);

  void _report() => widget.onChanged(value);

  String? get _problem {
    if (widget.error != null) return widget.error;
    final v = value;
    if (!touched || v.isEmpty) return null;
    return PhoneNumbers.isValid(v) ? null : 'This isn’t a valid ${country.name} number.';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final problem = _problem;
    final radius = BorderRadius.circular(NomadRadiusTokens.input);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        NomadText(widget.label, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
        const SizedBox(height: 8),
        Row(
          children: [
            Semantics(
              button: true,
              label: 'Country code: ${country.name}, plus ${country.dialCode}',
              child: Material(
                color: c.surfaceSunken,
                borderRadius: radius,
                child: InkWell(
                  borderRadius: radius,
                  onTap: () async {
                    final picked = await showCountryPicker(
                      context,
                      title: 'Country code',
                      showDialCode: true,
                      selected: country,
                    );
                    if (picked == null || !mounted) return;
                    setState(() {
                      country = picked;
                      digits.text = PhoneNumbers.formatNational(picked, digits.text);
                    });
                    _report();
                  },
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: NomadSizeTokens.inputHeight),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(country.flag, style: const TextStyle(fontSize: 22)),
                          const SizedBox(width: 6),
                          NomadText('+${country.dialCode}', spec: NomadTypeTokens.bodyM),
                          const Icon(Icons.arrow_drop_down, size: 20),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: digits,
                keyboardType: TextInputType.phone,
                autofillHints: const [AutofillHints.telephoneNumberNational],
                inputFormatters: [_NationalFormatter(() => country)],
                // Rebuild on every keystroke so the message follows the number.
                onChanged: (_) {
                  setState(() => touched = true);
                  _report();
                },
                onEditingComplete: () => setState(() => touched = true),
                style: TextStyle(color: c.inkPrimary),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: c.surfaceSunken,
                  hintText: PhoneNumbers.formatNational(country, _example(country)),
                  hintStyle: TextStyle(color: c.inkTertiary),
                  isDense: true,
                  constraints: const BoxConstraints(minHeight: NomadSizeTokens.inputHeight),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
                  border: OutlineInputBorder(borderRadius: radius, borderSide: BorderSide.none),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: radius,
                    borderSide: problem == null ? BorderSide.none : BorderSide(color: c.signalSos, width: 1.5),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: radius,
                    borderSide: BorderSide(color: problem == null ? c.stateFocusRing : c.signalSos, width: 2),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (problem != null) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              NomadIcon(NomadGlyphs.alert, size: 16, color: c.signalSos),
              const SizedBox(width: 6),
              Expanded(child: NomadText(problem, spec: NomadTypeTokens.bodyS, color: c.signalSos)),
            ],
          ),
        ] else if (widget.helper != null) ...[
          const SizedBox(height: 6),
          NomadText(widget.helper!, spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
        ],
      ],
    );
  }

  /// A plausible-length placeholder of zeros-free digits for the hint.
  static String _example(Country c) => switch (c.iso) {
    'TN' => '20123456',
    'FR' => '612345678',
    'US' || 'CA' => '2015550123',
    'GB' => '7400123456',
    'DE' => '15123456789',
    _ => '',
  };
}

/// Keeps digits only and groups them as the country writes numbers.
class _NationalFormatter extends TextInputFormatter {
  _NationalFormatter(this.country);
  final Country Function() country;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final d = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    final clipped = d.length > 17 ? d.substring(0, 17) : d;
    final formatted = PhoneNumbers.formatNational(country(), clipped);
    return TextEditingValue(text: formatted, selection: TextSelection.collapsed(offset: formatted.length));
  }
}
