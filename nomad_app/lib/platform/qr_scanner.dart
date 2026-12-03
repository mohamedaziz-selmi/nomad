import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Reads one QR code with the camera, on the phone (ML Kit barcode scanning
/// through `mobile_scanner`: no network, no API key), and returns its text.
/// Null when the person goes back without scanning.
///
/// Used for "Scan vaccination QR" in the document form: the form decodes the
/// text and asks the person to confirm before filling anything. Nothing is
/// stored here and no picture is kept.
Future<String?> scanQrCode(BuildContext context) =>
    Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const _QrScanPage()));

class _QrScanPage extends StatefulWidget {
  const _QrScanPage();
  @override
  State<_QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<_QrScanPage> {
  final controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool done = false;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan the QR code')),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Text(
            'Point the camera at the code on the certificate. It is read on this phone only; '
            'the camera is used only on this screen.',
          ),
        ),
        Expanded(
          child: MobileScanner(
            controller: controller,
            onDetect: (capture) {
              if (done) return;
              final value = capture.barcodes.map((b) => b.rawValue).whereType<String>().firstOrNull;
              if (value == null || value.isEmpty) return;
              done = true;
              Navigator.of(context).pop(value);
            },
            errorBuilder: (context, error) => const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'The camera can’t be used here. Go back and paste the code’s text instead.',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
