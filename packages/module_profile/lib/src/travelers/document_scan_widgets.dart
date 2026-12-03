part of 'travelers_screens.dart';

/// Reads the text of a QR code with the camera, on the phone (set by the
/// app). Null when cancelled. Null hook: "Scan vaccination QR" is hidden and
/// the code's text can be pasted instead.
Future<String?> Function(BuildContext context)? documentQrScanner;

/// Reads all the text of a visa sticker from a photo, on the phone (set by
/// the app). Null hook: the MRZ scanner is used when there is one, and the
/// text can always be typed.
Future<String?> Function(BuildContext context)? documentVisaScanner;

const _signatureNote =
    'The signature of this code was not verified: NOMAD only reads what the code says. '
    'It can’t tell whether the certificate is genuine or whether anyone accepts it.';

/// A dialog with one multi-line field; returns the text or null.
Future<String?> _askText(
  BuildContext context, {
  required String title,
  required String hint,
  required String action,
  int maxLines = 4,
}) => showDialog<String>(
  context: context,
  builder: (dlg) => _DialogFields(
    values: [''],
    builder: (_, fields) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: fields[0],
        maxLines: maxLines,
        style: const TextStyle(fontFamily: 'monospace'),
        decoration: InputDecoration(hintText: hint, hintMaxLines: 4),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dlg), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(dlg, fields[0].text), child: Text(action)),
      ],
    ),
  ),
);

String _doseLine(VaccinationDose d) => [
  d.doseNumber == 0
      ? 'Dose'
      : d.totalDoses == 0
      ? 'Dose ${d.doseNumber}'
      : 'Dose ${d.doseNumber} of ${d.totalDoses}',
  if (d.product.isNotEmpty) d.product,
  if (d.date != null) _day(d.date!),
  if (d.country.isNotEmpty) Countries.byIso(d.country)?.name ?? d.country,
].join(' · ');

/// Shows what a certificate code says and asks before anything is filled in.
Future<bool> _reviewCertificate(
  BuildContext context,
  HealthCertificate c, {
  required VaccinationRecord? existing,
  required String? profileName,
}) async {
  final dose = c.doses.first;
  final otherName =
      existing != null &&
      existing.doses.isNotEmpty &&
      existing.holderName.isNotEmpty &&
      !Consistency.sameName(
        existing.standardName.isEmpty ? existing.holderName : existing.standardName,
        c.standardName,
      );
  final profileDiffers =
      profileName != null &&
      profileName.trim().isNotEmpty &&
      !Consistency.sameName(profileName, c.holderName) &&
      !Consistency.sameName(profileName, c.standardName);
  return await showDialog<bool>(
        context: context,
        builder: (dlg) => AlertDialog(
          title: const Text('Use these details?'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Name: ${c.holderName.isEmpty ? c.standardName : c.holderName}'),
                Text('Date of birth: ${c.birthDate.isEmpty ? 'not given' : c.birthDate}'),
                Text('Vaccine: ${dose.product.isEmpty ? 'not given' : dose.product}'),
                Text(
                  dose.doseNumber == 0
                      ? 'Dose: not given'
                      : 'Dose: ${dose.doseNumber}${dose.totalDoses == 0 ? '' : ' of ${dose.totalDoses}'}',
                ),
                Text('Date of vaccination: ${dose.date == null ? 'not given' : _day(dose.date!)}'),
                Text(
                  'Country: ${Countries.byIso(dose.country)?.name ?? (dose.country.isEmpty ? 'not given' : dose.country)}',
                ),
                Text('Issuer: ${dose.issuer.isEmpty ? 'not given' : dose.issuer}'),
                Text('Certificate identifier: ${dose.certificateId.isEmpty ? 'not given' : dose.certificateId}'),
                if (c.expiresAt != null) Text('The code itself is dated to work until ${_day(c.expiresAt!)}.'),
                const SizedBox(height: 10),
                const Text(_signatureNote),
                if (otherName) ...[
                  const SizedBox(height: 10),
                  Text(
                    'The doses already on this document are in another name (${existing.holderName}). '
                    'Check that this code belongs to the same person.',
                  ),
                ],
                if (profileDiffers) ...[
                  const SizedBox(height: 10),
                  Text('The name in the code differs from the profile ($profileName). Check who this code is for.'),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dlg, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dlg, true), child: const Text('Fill the form')),
          ],
        ),
      ) ??
      false;
}

/// The doses kept with a vaccination document. [onRemove] adds a remove
/// button per dose (in the form); without it the list is read-only.
class _DoseList extends StatelessWidget {
  const _DoseList(this.record, {this.onRemove});
  final VaccinationRecord record;
  final void Function(VaccinationDose dose)? onRemove;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (record.summary.isNotEmpty) NomadText(record.summary, spec: NomadTypeTokens.titleM),
        for (final d in record.doses)
          ListTile(
            contentPadding: EdgeInsets.zero,
            minVerticalPadding: 10,
            leading: const Icon(Icons.vaccines_outlined),
            title: Text(_doseLine(d)),
            subtitle: d.issuer.isEmpty ? null : Text(d.issuer),
            trailing: onRemove == null
                ? null
                : IconButton(
                    tooltip: 'Remove this dose',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => onRemove!(d),
                  ),
          ),
        if (record.holderName.isNotEmpty)
          NomadText(
            'Name in the code: ${record.holderName}${record.birthDate.isEmpty ? '' : ' · born ${record.birthDate}'}',
            spec: NomadTypeTokens.bodyS,
            color: c.inkSecondary,
          ),
      ],
    );
  }
}

/// "Vaccination" on the document screen: the dose list and what it is worth.
class _VaccinationSection extends StatelessWidget {
  const _VaccinationSection(this.record);
  final VaccinationRecord record;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    return NomadSection(
      title: 'Vaccination',
      children: [
        _DoseList(record),
        if (record.codeExpiresOn != null)
          NomadLinkRow(title: 'The scanned code is dated to work until', value: _day(record.codeExpiresOn!)),
        const SizedBox(height: 6),
        NomadText(_signatureNote, spec: NomadTypeTokens.bodyS, color: c.inkTertiary),
        NomadText(
          'NOMAD doesn’t know what any country or carrier asks for: check with them.',
          spec: NomadTypeTokens.bodyS,
          color: c.inkTertiary,
        ),
      ],
    );
  }
}

/// "Starts in 12 days", "Expires in 40 days", "Expired 3 days ago".
String _visaCountdown(TravelDocument d, DateTime today) {
  if (d.visaStatusOn(today) == VisaStatus.notYetValid) {
    final n = d.daysUntilValid(today) ?? 0;
    return n == 1 ? 'Starts in 1 day' : 'Starts in $n days';
  }
  return _countdown(d, today);
}

/// "Visa" on the document screen: status, countdown and the printed details.
class _VisaSection extends StatelessWidget {
  const _VisaSection(this.document);
  final TravelDocument document;

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final today = DateTime.now();
    final v = document.visa ?? const VisaDetails();
    final status = document.visaStatusOn(today);
    return NomadSection(
      title: 'Visa',
      children: [
        if (status != null)
          NomadLinkRow(title: 'Status', value: '${status.label} · ${_visaCountdown(document, today)}'),
        NomadLinkRow(title: 'Visa type', value: v.category?.label ?? 'Not added', missing: v.category == null),
        NomadLinkRow(
          title: 'Valid from',
          value: v.validFrom == null ? 'Not added' : _day(v.validFrom!),
          missing: v.validFrom == null,
        ),
        NomadLinkRow(
          title: 'Valid until',
          value: document.expiresOn == null ? 'Not added' : _day(document.expiresOn!),
          missing: document.expiresOn == null,
        ),
        NomadLinkRow(title: 'Entries', value: v.entries?.label ?? 'Not added', missing: v.entries == null),
        NomadLinkRow(
          title: 'Duration of stay',
          value: v.stayDays == null ? 'Not added' : '${v.stayDays} ${v.stayDays == 1 ? 'day' : 'days'}',
          missing: v.stayDays == null,
        ),
        if (v.remarks.trim().isNotEmpty) NomadLinkRow(title: 'Remarks', value: v.remarks.trim()),
        NomadText(
          'As printed on the visa. NOMAD doesn’t work out how long you may stay or how stays add up: '
          'ask the issuing authority.',
          spec: NomadTypeTokens.bodyS,
          color: c.inkTertiary,
        ),
      ],
    );
  }
}

/// What the person confirmed on the visa review screen.
class _VisaReviewResult {
  const _VisaReviewResult({
    required this.number,
    required this.validUntil,
    required this.validFrom,
    required this.category,
    required this.entries,
    required this.stayDays,
    required this.country,
  });
  final String number;
  final DateTime? validUntil;
  final DateTime? validFrom;
  final VisaCategory? category;
  final VisaEntries? entries;
  final int? stayDays;
  final Country? country;
}

/// Review of a scanned visa: every field can be corrected and says where
/// its value came from. Nothing is saved from here: "Use these details"
/// only fills the document form.
class _VisaReviewSheet extends StatefulWidget {
  const _VisaReviewSheet(this.scan);
  final VisaScan scan;
  @override
  State<_VisaReviewSheet> createState() => _VisaReviewSheetState();
}

class _VisaReviewSheetState extends State<_VisaReviewSheet> {
  late final scan = widget.scan;
  late final number = TextEditingController(text: scan.number.value ?? '');
  late final stay = TextEditingController(text: scan.stayDays.value?.toString() ?? '');
  late DateTime? until = scan.validUntil.value;
  late DateTime? from = scan.validFrom.value;
  late VisaCategory? category = scan.category.value;
  late VisaEntries? entries = scan.entries.value;
  late Country? country = scan.issuingState.found ? Mrz.country(scan.issuingState.value!) : null;
  late final Map<String, ScanSource> sources = {
    'number': scan.number.source,
    'until': scan.validUntil.source,
    'from': scan.validFrom.source,
    'category': scan.category.source,
    'entries': scan.entries.source,
    'stay': scan.stayDays.source,
    'country': country == null ? ScanSource.notFound : ScanSource.mrz,
  };

  @override
  void dispose() {
    number.dispose();
    stay.dispose();
    super.dispose();
  }

  void _edited(String key, VoidCallback change) => setState(() {
    change();
    sources[key] = ScanSource.edited;
  });

  Future<void> _pickDate(String key, DateTime? current, ValueChanged<DateTime> set) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(now.year - 30),
      lastDate: DateTime(now.year + 30),
      initialDate: current ?? now,
    );
    if (picked != null) _edited(key, () => set(picked));
  }

  Widget _field(String key, String label, Widget control) {
    final c = context.nomadColors;
    final source = sources[key]!;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              NomadText(label, spec: NomadTypeTokens.bodyS, color: c.inkSecondary),
              NomadPill(
                source.label,
                strong: source == ScanSource.mrz || source == ScanSource.text,
                warning: source == ScanSource.notFound,
              ),
            ],
          ),
          control,
        ],
      ),
    );
  }

  Widget _dateRow(String key, DateTime? value, ValueChanged<DateTime> set) => ListTile(
    contentPadding: EdgeInsets.zero,
    minVerticalPadding: 12,
    title: Text(value == null ? 'Choose a date' : _day(value)),
    trailing: const Icon(Icons.calendar_today),
    onTap: () => _pickDate(key, value, set),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.nomadColors;
    final m = scan.mrz;
    return _Sheet(
      title: 'Check the visa details',
      children: [
        NomadText(
          'Read on this phone from the photo. Correct anything that is wrong: nothing is saved until you '
          'save the document.',
          spec: NomadTypeTokens.bodyS,
          color: c.inkSecondary,
        ),
        const SizedBox(height: 8),
        if (m == null)
          const NomadNotice(
            'No machine-readable zone was found, so the visa number and holder have to be entered by hand.',
          )
        else ...[
          NomadNotice(
            m.checksOk
                ? 'The check digits of the machine-readable zone match: its text was read correctly. '
                      'That says nothing about whether the visa is genuine.'
                : 'These fields failed their check digits: ${m.failedChecks.join(', ')}. '
                      'The text may have been misread; compare with the visa.',
            problem: !m.checksOk,
          ),
          const SizedBox(height: 8),
          NomadText(
            [
              'Holder (from MRZ): ${scan.holderName.value ?? 'unreadable'}',
              'born ${scan.birthDate.value == null ? 'unreadable' : _day(scan.birthDate.value!)}',
              'nationality ${Mrz.country(scan.nationality.value ?? '')?.name ?? scan.nationality.value ?? 'unreadable'}',
            ].join(' · '),
            spec: NomadTypeTokens.bodyS,
            color: c.inkSecondary,
          ),
        ],
        const SizedBox(height: 14),
        _field(
          'number',
          'Visa number',
          NomadTextField(
            label: 'Visa number',
            controller: number,
            monospace: true,
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => _edited('number', () {}),
          ),
        ),
        _field(
          'category',
          'Visa type',
          DropdownButton<VisaCategory?>(
            value: category,
            isExpanded: true,
            hint: const Text('Choose the type'),
            items: [
              const DropdownMenuItem<VisaCategory?>(value: null, child: Text('Not on the visa')),
              for (final v in VisaCategory.values) DropdownMenuItem<VisaCategory?>(value: v, child: Text(v.label)),
            ],
            onChanged: (v) => _edited('category', () => category = v),
          ),
        ),
        _field('from', 'Valid from', _dateRow('from', from, (d) => from = d)),
        _field('until', 'Valid until (expiry)', _dateRow('until', until, (d) => until = d)),
        _field(
          'entries',
          'Number of entries',
          DropdownButton<VisaEntries?>(
            value: entries,
            isExpanded: true,
            hint: const Text('Choose'),
            items: [
              const DropdownMenuItem<VisaEntries?>(value: null, child: Text('Not on the visa')),
              for (final v in VisaEntries.values) DropdownMenuItem<VisaEntries?>(value: v, child: Text(v.label)),
            ],
            onChanged: (v) => _edited('entries', () => entries = v),
          ),
        ),
        _field(
          'stay',
          'Duration of stay',
          NomadTextField(
            label: 'Days',
            controller: stay,
            keyboardType: TextInputType.number,
            onChanged: (_) => _edited('stay', () {}),
          ),
        ),
        _field(
          'country',
          'Issuing country',
          CountryField(
            label: 'Issuing country',
            value: country,
            hint: 'Choose the country',
            onChanged: (v) => _edited('country', () => country = v),
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            NomadButton(
              label: 'Use these details',
              onPressed: () => Navigator.pop(
                context,
                _VisaReviewResult(
                  number: number.text,
                  validUntil: until,
                  validFrom: from,
                  category: category,
                  entries: entries,
                  stayDays: int.tryParse(stay.text.trim()),
                  country: country,
                ),
              ),
            ),
            NomadButton.ghost(label: 'Cancel', onPressed: () => Navigator.pop(context)),
          ],
        ),
      ],
    );
  }
}
