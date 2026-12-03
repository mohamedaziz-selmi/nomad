import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../data/care_models.dart';
import '../data/care_store.dart';
import '../data/incidents.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _two(int n) => n.toString().padLeft(2, '0');
String _date(DateTime t) => '${t.day} ${_months[t.month - 1]} ${t.year}';
String _dateTime(DateTime t) => '${_date(t)}, ${_two(t.hour)}:${_two(t.minute)}';

/// The app's faces, for accents and other scripts in the PDF (the built-in
/// PDF fonts only cover Latin-1). Null in tests without the asset bundle.
Future<({pw.Font body, pw.Font display})?> _fonts() async {
  try {
    final body = await rootBundle.load('packages/nomad_ui/assets/fonts/AtkinsonHyperlegibleNext-VF.ttf');
    final display = await rootBundle.load('packages/nomad_ui/assets/fonts/BarlowCondensed-Bold.ttf');
    return (body: pw.Font.ttf(body), display: pw.Font.ttf(display));
  } on Object {
    return null;
  }
}

/// A report for a doctor (cahier FR-31): the medical card, then the health
/// journal entries asked for, with their photos. Written by the person, and
/// says so: not a medical record, not a diagnosis.
Future<Uint8List> buildHealthReport({
  required CareStore store,
  required String userId,
  required List<Incident> incidents,
  required DateTime now,
  String? name,
}) async {
  final card = store.recordFor(userId);
  final fonts = await _fonts();
  const ink = PdfColor.fromInt(0xFF15161A);
  const muted = PdfColor.fromInt(0xFF5B5E66);
  const alarm = PdfColor.fromInt(0xFFB3261E);
  const line = PdfColor.fromInt(0xFFD9D6CE);
  pw.TextStyle text({double size = 10.5, PdfColor color = ink, bool bold = false}) => pw.TextStyle(
    font: fonts?.body,
    fontSize: size,
    color: color,
    fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
    lineSpacing: 1.5,
  );
  pw.TextStyle heading(double size) => pw.TextStyle(font: fonts?.display, fontSize: size, color: ink);

  pw.Widget row(String label, pw.Widget value) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 4),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.SizedBox(
          width: 120,
          child: pw.Text(label.toUpperCase(), style: text(size: 8.5, color: muted, bold: true)),
        ),
        pw.Expanded(child: value),
      ],
    ),
  );
  pw.Widget plain(String s) => pw.Text(s, style: text());

  // Photos are read before the document is laid out (the PDF is built synchronously).
  final photos = <String, List<pw.ImageProvider>>{};
  for (final i in incidents) {
    for (final id in store.photoIds(i.id).take(4)) {
      if (await store.photo(id) case final bytes?) {
        try {
          (photos[i.id] ??= []).add(pw.MemoryImage(bytes));
        } on Object {
          // A photo the PDF can't read is left out, never the report.
        }
      }
    }
  }

  final contact = card.primaryContact;
  final doc = pw.Document(title: 'Health report', author: name ?? 'NOMAD', creator: 'NOMAD');
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(42, 40, 42, 40),
      footer: (context) => pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text('NOMAD · health report · ${_date(now)}', style: text(size: 8, color: muted)),
          pw.Text('${context.pageNumber} / ${context.pagesCount}', style: text(size: 8, color: muted)),
        ],
      ),
      build: (context) => [
        pw.Text('Health report', style: heading(30)),
        if (name != null) pw.Text(name, style: text(size: 15, bold: true)),
        pw.SizedBox(height: 4),
        pw.Text(
          'Written by ${name ?? 'the person'} in NOMAD, on ${_dateTime(now)}. '
          'Not a medical record and not a diagnosis: what they noted, to help a doctor.',
          style: text(size: 9, color: muted),
        ),
        pw.SizedBox(height: 16),
        pw.Text('MEDICAL CARD', style: text(size: 9, color: alarm, bold: true)),
        pw.Divider(color: line, thickness: 0.8),
        row('Blood type', plain(card.basics.bloodType ?? 'Not given')),
        row(
          'Allergies',
          card.allergies.isEmpty
              ? plain('None known')
              : pw.Wrap(
                  children: [
                    for (final (n, a) in card.allergies.indexed)
                      pw.Text(
                        '${n == 0 ? '' : ', '}${a.line}',
                        style: a.severity == Severity.severe ? text(color: alarm, bold: true) : text(),
                      ),
                  ],
                ),
        ),
        row(
          'Conditions',
          plain(card.conditions.isEmpty ? 'None known' : card.conditions.map((c) => c.name).join(', ')),
        ),
        row(
          'Medicines',
          card.medications.isEmpty
              ? plain('None')
              : pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    for (final m in card.medications)
                      plain(
                        [
                          m.ingredient == null ? m.name : '${m.name} (${m.ingredient})',
                          ?m.dose,
                          ?m.whenLine,
                        ].join(' · '),
                      ),
                  ],
                ),
        ),
        if (card.basics.notes case final n?) row('Note', plain(n)),
        if (contact != null)
          row(
            'Emergency contact',
            plain('${contact.name}${contact.relation == null ? '' : ' (${contact.relation})'} · ${contact.phone}'),
          ),
        if (incidents.isNotEmpty) ...[
          pw.SizedBox(height: 18),
          pw.Text(
            incidents.length == 1 ? 'WHAT HAPPENED' : 'HEALTH JOURNAL · ${incidents.length} ENTRIES',
            style: text(size: 9, color: alarm, bold: true),
          ),
          pw.Divider(color: line, thickness: 0.8),
          for (final i in incidents) ...[
            pw.SizedBox(height: 8),
            pw.Text(i.title, style: heading(17)),
            pw.Text(
              [
                _dateTime(i.happenedAt),
                ?i.place,
                if (i.located) '${i.latitude!.toStringAsFixed(5)}, ${i.longitude!.toStringAsFixed(5)}',
                i.severity.label,
                i.status.label,
              ].join(' · '),
              style: text(size: 9, color: muted),
            ),
            pw.SizedBox(height: 4),
            if (i.symptoms case final s?) row('How it felt', plain(s)),
            if (i.treatment case final t?) row('What was done', plain(t)),
            if (i.notes case final n?) row('Notes', plain(n)),
            if (assessIncident(i, card) case RiskReading(risk: IncidentRisk.urgent, :final reasons))
              row('Warning signs', pw.Text(reasons.join(', '), style: text(color: alarm, bold: true))),
            if (photos[i.id] case final ps?)
              pw.Padding(
                padding: const pw.EdgeInsets.only(top: 6),
                child: pw.Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final p in ps)
                      pw.ClipRRect(
                        horizontalRadius: 6,
                        verticalRadius: 6,
                        child: pw.Image(p, height: 120, fit: pw.BoxFit.cover),
                      ),
                  ],
                ),
              ),
            pw.SizedBox(height: 6),
            pw.Divider(color: line, thickness: 0.5),
          ],
        ],
      ],
    ),
  );
  return doc.save();
}

/// Into Downloads, then opened in the phone's PDF viewer. Answers where it
/// went ("Downloads/…"), or null when it couldn't be saved.
Future<String?> saveHealthReport(Uint8List pdf, DateTime now) async {
  final name =
      'NOMAD-health-report-${now.year}-${_two(now.month)}-${_two(now.day)}-${_two(now.hour)}${_two(now.minute)}.pdf';
  try {
    return await const MethodChannel('nomad/files')
        .invokeMethod<String>('saveToDownloads', {'name': name, 'mime': 'application/pdf', 'bytes': pdf, 'open': true});
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}
