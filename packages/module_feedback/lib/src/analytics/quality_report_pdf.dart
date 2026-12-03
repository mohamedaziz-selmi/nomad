import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../feedback_models.dart';
import 'quality_analytics.dart';

/// The quality report as a PDF: indicators, rating trend, complaint
/// breakdowns, ratings per service and the urgent open complaints.
Future<Uint8List> buildQualityReport(QualityAnalytics a) async {
  final fonts = await _fonts();
  final text = _textFor(fonts != null);

  const ink = PdfColor.fromInt(0xFF15161A);
  const muted = PdfColor.fromInt(0xFF5B5E66);
  const line = PdfColor.fromInt(0xFFDADCE0);
  const track = PdfColor.fromInt(0xFFF0EFEC);
  const better = PdfColor.fromInt(0xFF006300);
  const worse = PdfColor.fromInt(0xFFD03B3B);
  // The same validated slots as the in-app charts (light theme).
  const series = [
    PdfColor.fromInt(0xFF2A78D6),
    PdfColor.fromInt(0xFFEB6834),
    PdfColor.fromInt(0xFF1BAF7A),
    PdfColor.fromInt(0xFFEDA100),
  ];

  pw.TextStyle style(double size, {PdfColor color = ink, bool bold = false, bool display = false}) => pw.TextStyle(
    font: display ? fonts?.display : fonts?.body,
    fontSize: size,
    color: color,
    fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
  );

  pw.Widget heading(String title, [String? subtitle]) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 18, bottom: 8),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(text(title), style: style(13, bold: true)),
        if (subtitle != null) pw.Text(text(subtitle), style: style(9, color: muted)),
      ],
    ),
  );

  /// One ranked bar row: label, bar on a shared baseline, value printed.
  pw.Widget bar(String label, double fraction, String value, PdfColor color) => pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 5),
    child: pw.Row(
      children: [
        pw.SizedBox(width: 150, child: pw.Text(text(label), style: style(9.5))),
        pw.Expanded(
          child: pw.Stack(
            children: [
              pw.Container(
                height: 9,
                decoration: pw.BoxDecoration(color: track, borderRadius: pw.BorderRadius.circular(2)),
              ),
              pw.LayoutBuilder(
                builder: (context, constraints) => pw.Container(
                  height: 9,
                  width: (constraints!.maxWidth * fraction).clamp(fraction > 0 ? 2 : 0, constraints.maxWidth),
                  decoration: pw.BoxDecoration(color: color, borderRadius: pw.BorderRadius.circular(2)),
                ),
              ),
            ],
          ),
        ),
        pw.SizedBox(
          width: 70,
          child: pw.Text(
            text(value),
            style: style(9.5, color: muted),
            textAlign: pw.TextAlign.right,
          ),
        ),
      ],
    ),
  );

  pw.Widget table(List<String> headers, List<List<String>> rows, {Map<int, pw.TableColumnWidth>? widths}) => pw.Table(
    columnWidths: widths,
    border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: line, width: 0.5)),
    children: [
      pw.TableRow(
        decoration: const pw.BoxDecoration(
          border: pw.Border(bottom: pw.BorderSide(color: ink, width: 0.7)),
        ),
        children: [
          for (final h in headers)
            pw.Padding(
              padding: const pw.EdgeInsets.fromLTRB(0, 4, 8, 4),
              child: pw.Text(text(h), style: style(9, color: muted, bold: true)),
            ),
        ],
      ),
      for (final row in rows)
        pw.TableRow(
          children: [
            for (final cell in row)
              pw.Padding(
                padding: const pw.EdgeInsets.fromLTRB(0, 4, 8, 4),
                child: pw.Text(text(cell), style: style(9.5)),
              ),
          ],
        ),
    ],
  );

  final compared = a.period.days == null ? null : 'previous ${a.period.days} days';
  final totalComplaints = a.complaints.length;
  final maxCategory = a.categories.isEmpty ? 1 : a.categories.first.$2;
  final trend = a.ratingTrend.where((p) => p.count > 0).toList();
  String share(int n) => totalComplaints == 0 ? '0%' : '${(n * 100 / totalComplaints).round()}%';

  final doc = pw.Document(title: 'NOMAD quality report · ${a.selectionLabel}', author: 'NOMAD');
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(40, 36, 40, 36),
      footer: (context) => pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(text('NOMAD · Quality report · ${a.selectionLabel}'), style: style(8, color: muted)),
          pw.Text('${context.pageNumber} / ${context.pagesCount}', style: style(8, color: muted)),
        ],
      ),
      build: (context) => [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('NOMAD', style: style(22, display: true, bold: true)),
                  pw.Text(text('Customer experience quality report'), style: style(13, color: muted)),
                ],
              ),
            ),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text(text(a.selectionLabel), style: style(10, bold: true)),
                pw.Text(
                  text(a.from == null ? 'All records' : '${reportDate(a.from!)} – ${reportDate(a.generatedAt)}'),
                  style: style(9, color: muted),
                ),
                pw.Text(text('Generated ${reportDateTime(a.generatedAt)}'), style: style(9, color: muted)),
              ],
            ),
          ],
        ),
        pw.SizedBox(height: 6),
        pw.Divider(color: line, thickness: 0.5),

        heading('Key performance indicators', compared == null ? null : 'Change compared with the $compared'),
        table(
          ['Indicator', 'Value', if (compared != null) 'Previous', if (compared != null) 'Change'],
          [
            for (final k in a.indicators)
              [
                k.note == null ? k.label : '${k.label} (${k.note})',
                k.display,
                if (compared != null) k.previous == null ? '—' : k.formatValue(k.previous!),
                if (compared != null)
                  k.changeLabel == null
                      ? '—'
                      : '${k.changeLabel}${k.improved == null ? '' : (k.improved! ? ' (better)' : ' (worse)')}',
              ],
          ],
          widths: {
            0: const pw.FlexColumnWidth(),
            1: const pw.FixedColumnWidth(62),
            if (compared != null) 2: const pw.FixedColumnWidth(62),
            if (compared != null) 3: const pw.FixedColumnWidth(84),
          },
        ),

        heading('Ratings over time', 'Average star rating per ${a.trendUnit.name}'),
        if (trend.isEmpty)
          pw.Text(text('No reviews in this selection.'), style: style(9.5, color: muted))
        else
          for (final p in trend)
            bar(
              a.trendUnit.longLabel(p.start),
              (p.average! - 0) / 5,
              '${p.average!.toStringAsFixed(1)} / 5 (${p.count})',
              series[0],
            ),

        heading('Complaints by status', '$totalComplaints complaint${totalComplaints == 1 ? '' : 's'}'),
        if (totalComplaints == 0)
          pw.Text(text('No complaints in this selection.'), style: style(9.5, color: muted))
        else
          for (final (status, count) in a.statuses)
            bar(status.label, count / totalComplaints, '$count · ${share(count)}', series[status.index]),

        heading('Complaints by category', 'Most frequent first'),
        if (a.categories.isEmpty)
          pw.Text(text('No complaints in this selection.'), style: style(9.5, color: muted))
        else
          for (final (category, count) in a.categories)
            bar(category, count / maxCategory, '$count · ${share(count)}', series[0]),

        heading('Average rating by service'),
        table(
          ['Service', 'Average rating', 'Reviews'],
          [
            for (final type in FeedbackServiceType.values)
              if (a.service == null || a.service == type)
                [
                  type.label,
                  a.serviceRatings[type]!.count == 0
                      ? '—'
                      : '${a.serviceRatings[type]!.average.toStringAsFixed(1)} / 5',
                  '${a.serviceRatings[type]!.count}',
                ],
          ],
        ),

        heading('Urgent open complaints', 'High or critical priority, still pending or in progress'),
        if (a.urgentOpen.isEmpty)
          pw.Text(
            text('None. Every high or critical complaint is resolved or closed.'),
            style: style(9.5, color: better),
          )
        else
          table(
            ['Complaint', 'Service', 'Priority', 'Status', 'Submitted'],
            [
              for (final c in a.urgentOpen.take(15))
                [c.title, c.serviceName, c.priority.label, c.status.label, reportDate(c.createdAt)],
            ],
            widths: {0: const pw.FlexColumnWidth(2.2), 1: const pw.FlexColumnWidth(1.6)},
          ),
        if (a.urgentOpen.length > 15)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 4),
            child: pw.Text(text('…and ${a.urgentOpen.length - 15} more.'), style: style(9, color: worse)),
          ),

        pw.SizedBox(height: 20),
        pw.Text(
          text(
            'Figures are calculated by NOMAD from the reviews and complaints recorded in the app for this selection. '
            'Ratings include published reviews and reviews still pending moderation; reviews hidden by moderators are excluded.',
          ),
          style: style(8.5, color: muted),
        ),
      ],
    ),
  );
  return doc.save();
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _two(int n) => n.toString().padLeft(2, '0');
String reportDate(DateTime t) => '${t.day} ${_months[t.month - 1]} ${t.year}';
String reportDateTime(DateTime t) => '${reportDate(t)}, ${_two(t.hour)}:${_two(t.minute)}';

/// "NOMAD-quality-report-2026-11-03-last-30-days.pdf"
String qualityReportFileName(QualityAnalytics a) {
  final t = a.generatedAt;
  final slug = a.selectionLabel.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '');
  return 'NOMAD-quality-report-${t.year}-${_two(t.month)}-${_two(t.day)}-$slug.pdf';
}

/// Builds the report, saves it to Downloads and opens it. Answers where it went, or null.
Future<String?> downloadQualityReport(QualityAnalytics analytics) async =>
    saveQualityReport(await buildQualityReport(analytics), qualityReportFileName(analytics));

/// Saves into Downloads and opens it in the phone's PDF viewer (the app's
/// `nomad/files` channel, like receipts). Replaceable in tests.
Future<String?> Function(Uint8List pdf, String fileName) saveQualityReport = _saveToDownloads;

Future<String?> _saveToDownloads(Uint8List pdf, String fileName) async {
  try {
    return await const MethodChannel('nomad/files').invokeMethod<String>('saveToDownloads', {
      'name': fileName,
      'mime': 'application/pdf',
      'bytes': pdf,
      'open': true,
    });
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}

/// The app's own faces: they cover ★, →, · and –, which the built-in PDF fonts don't.
Future<({pw.Font body, pw.Font display})?> _fonts() async {
  try {
    final body = await rootBundle.load('packages/nomad_ui/assets/fonts/AtkinsonHyperlegibleNext-VF.ttf');
    final display = await rootBundle.load('packages/nomad_ui/assets/fonts/BarlowCondensed-Bold.ttf');
    return (body: pw.Font.ttf(body), display: pw.Font.ttf(display));
  } on Object {
    return null;
  }
}

/// Without the app fonts, keep to what the built-in fonts can draw.
String Function(String) _textFor(bool unicode) => unicode
    ? (text) => text
    : (text) => text
          .replaceAll('★', '*')
          .replaceAll('→', '->')
          .replaceAll('•', '*')
          .replaceAll('·', '-')
          .replaceAll('–', '-')
          .replaceAll('—', '-')
          .replaceAll('−', '-')
          .replaceAll('…', '...')
          .replaceAll('’', "'");
