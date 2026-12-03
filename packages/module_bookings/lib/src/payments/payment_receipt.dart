import 'package:flutter/services.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'payment_panel.dart';

/// What the receipt says about the booking; each page that shows a payment
/// describes its own booking.
class ReceiptBooking {
  const ReceiptBooking({required this.type, required this.title, required this.details});

  /// "Transport", "Accommodation", "Travel pack".
  final String type;
  final String title;

  /// Label / value rows: reference, dates, route, travelers…
  final List<(String, String)> details;
}

/// Whose payment it is.
class ReceiptCustomer {
  const ReceiptCustomer({required this.name, this.email, this.accountId});

  final String name;
  final String? email;
  final String? accountId;
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _two(int n) => n.toString().padLeft(2, '0');
String receiptDate(DateTime value) {
  final t = value.toLocal();
  return '${t.day} ${_months[t.month - 1]} ${t.year}, ${_two(t.hour)}:${_two(t.minute)}';
}

String receiptStatus(PaymentStatus status) => switch (status) {
  PaymentStatus.paid => 'Paid',
  PaymentStatus.partiallyRefunded => 'Paid · partially refunded',
  PaymentStatus.refunded => 'Refunded',
  PaymentStatus.processing => 'Processing',
  PaymentStatus.pending => 'Pending',
  PaymentStatus.failed => 'Failed',
  PaymentStatus.cancelled => 'Cancelled',
  PaymentStatus.unpaid => 'Not paid',
};

/// Receipts exist once money was taken (also after a refund, as proof of both).
bool hasReceipt(PaymentRecord? record) =>
    record != null &&
    const {PaymentStatus.paid, PaymentStatus.partiallyRefunded, PaymentStatus.refunded}.contains(record.status);

/// The receipt's payment section, in order. Amounts come from the payments
/// server's verified record, never from the booking form.
List<(String, String)> receiptPaymentRows(PaymentRecord record) {
  final refunded = record.refunded;
  final net = Money(record.amount.minor - (refunded?.minor ?? 0), record.amount.currency, record.amount.exponent);
  return [
    ('Amount paid', formatPrice(record.amount)),
    if (refunded != null && refunded.minor > 0) ...[
      ('Refunded', '− ${formatPrice(refunded)}'),
      ('Net paid', formatPrice(net)),
    ],
    ('Currency', record.amount.currency),
    ('Status', receiptStatus(record.status)),
    ('Payment method', record.paymentMethod ?? 'Card'),
    if (record.paidAt case final paid?) ('Paid on', receiptDate(paid)),
    ('Payment ID', record.id),
    if (record.stripeReference case final reference?) ('Stripe reference', reference),
  ];
}

/// The app's own faces: they cover €, → and •, which the built-in PDF fonts don't.
Future<({pw.Font body, pw.Font display})?> _fonts() async {
  try {
    final body = await rootBundle.load('packages/nomad_ui/assets/fonts/AtkinsonHyperlegibleNext-VF.ttf');
    final display = await rootBundle.load('packages/nomad_ui/assets/fonts/BarlowCondensed-Bold.ttf');
    return (body: pw.Font.ttf(body), display: pw.Font.ttf(display));
  } on Object {
    return null;
  }
}

/// Without the app fonts (tests), keep to what the built-in fonts can draw.
String Function(String) _textFor(bool unicode) => unicode
    ? (text) => text
    : (text) => text
          .replaceAll('→', '->')
          .replaceAll('•', '*')
          .replaceAll('·', '-')
          .replaceAll('–', '-')
          .replaceAll('−', '-')
          .replaceAll('€', 'EUR ')
          .replaceAll('’', "'");

/// A one-page A4 receipt for a verified payment.
Future<Uint8List> buildPaymentReceipt({
  required PaymentRecord record,
  required ReceiptBooking booking,
  required ReceiptCustomer customer,
  required DateTime issuedAt,
}) async {
  final fonts = await _fonts();
  final text = _textFor(fonts != null);
  const ink = PdfColor.fromInt(0xFF15161A);
  const muted = PdfColor.fromInt(0xFF5B5E66);
  const line = PdfColor.fromInt(0xFFDADCE0);
  const accent = PdfColor.fromInt(0xFF2E7D5B);

  pw.TextStyle style(double size, {PdfColor color = ink, bool bold = false, bool display = false}) => pw.TextStyle(
    font: display ? fonts?.display : fonts?.body,
    fontSize: size,
    color: color,
    fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
  );

  pw.Widget section(String title, List<(String, String)> rows) => pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Text(text(title.toUpperCase()), style: style(9, color: muted, bold: true)),
      pw.SizedBox(height: 6),
      for (final (label, value) in rows)
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 4),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.SizedBox(
                width: 140,
                child: pw.Text(text(label), style: style(10, color: muted)),
              ),
              pw.Expanded(child: pw.Text(text(value), style: style(10))),
            ],
          ),
        ),
      pw.SizedBox(height: 8),
      pw.Divider(color: line, thickness: 0.5),
      pw.SizedBox(height: 10),
    ],
  );

  final doc = pw.Document(title: 'NOMAD payment receipt ${record.id}', author: 'NOMAD');
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(40),
      build: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text('NOMAD', style: style(22, display: true, bold: true)),
                    pw.Text(text('Payment receipt'), style: style(13, color: muted)),
                  ],
                ),
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(text('Receipt no. ${record.id}'), style: style(9, color: muted)),
                  pw.Text(text('Issued ${receiptDate(issuedAt)}'), style: style(9, color: muted)),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 18),
          pw.Text(text(formatPrice(record.amount)), style: style(30, display: true, bold: true)),
          pw.Text(
            text('${receiptStatus(record.status)} · ${booking.type} · ${booking.title}'),
            style: style(11, color: record.status == PaymentStatus.refunded ? muted : accent, bold: true),
          ),
          pw.SizedBox(height: 22),
          section('Customer', [
            ('Name', customer.name),
            if (customer.email case final email?) ('Email', email),
            if (customer.accountId case final account?) ('NOMAD account', account),
          ]),
          section('Booking', [('Type', booking.type), ('Booking', booking.title), ...booking.details]),
          section('Payment', receiptPaymentRows(record)),
          pw.Spacer(),
          pw.Text(
            text(
              'Payments are processed securely by Stripe. NOMAD never sees or stores your card details. '
              'Keep this receipt for your records; quote the payment ID if you contact NOMAD about this booking.',
            ),
            style: style(9, color: muted),
          ),
        ],
      ),
    ),
  );
  return doc.save();
}

/// Saves into Downloads and opens it in the phone's PDF viewer (the same
/// channel as Care's health report). Answers where it went, or null.
/// Replaceable in tests.
Future<String?> Function(Uint8List pdf, String fileName) saveReceipt = _saveToDownloads;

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

String receiptFileName(PaymentRecord record) => 'NOMAD-receipt-${record.id}.pdf';
