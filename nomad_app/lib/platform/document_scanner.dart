import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';

/// Scans document pages with Google's on-device document scanner (ML Kit):
/// finds the page edges, straightens and crops it, cleans it up, several pages
/// in one go, or imports from the gallery. Works offline once Google Play
/// services has the scanner module (it downloads it the first time).
///
/// Returns the pages as JPEG bytes, or null when the person cancels. The
/// scanner's own copies (in the app's cache) are deleted straight after: the
/// pages are kept only encrypted, by the caller.
Future<List<Uint8List>?> scanDocumentPages(BuildContext context, {required int maxPages}) async {
  if (maxPages < 1) return const [];
  final scanner = DocumentScanner(
    options: DocumentScannerOptions(pageLimit: maxPages, mode: ScannerMode.full, isGalleryImport: true),
  );
  List<String> files = const [];
  try {
    final result = await scanner.scanDocument();
    files = result.images ?? const [];
    return [for (final path in files) await File(path).readAsBytes()];
  } on PlatformException catch (e) {
    if ('${e.message}'.toLowerCase().contains('cancel')) return null;
    if (context.mounted) {
      _say(context, 'The document scanner isn’t available on this phone right now. Use “Take photo” instead.');
    }
    return null;
  } on MissingPluginException {
    if (context.mounted) _say(context, 'The document scanner isn’t available on this device.');
    return null;
  } catch (_) {
    if (context.mounted) _say(context, 'The scanned pages couldn’t be read. Try again.');
    return null;
  } finally {
    await scanner.close();
    for (final path in files) {
      try {
        final file = File(path);
        if (file.existsSync()) await file.delete();
      } catch (_) {}
    }
  }
}

void _say(BuildContext context, String message) =>
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
