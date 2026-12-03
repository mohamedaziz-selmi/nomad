import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:module_profile/module_profile.dart' show Mrz;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'document_scanner.dart';

/// Reads the whole visa sticker from a photo, on the phone (Google ML Kit,
/// Latin script, no network): the printed lines as recognised, then the rows
/// rebuilt for the machine-readable zone at the bottom.
///
/// Returns the text; the document form picks the fields out of it and shows
/// a review screen before anything is filled in. The photo is written to the
/// app's private cache only for the recogniser and deleted straight after.
Future<String?> scanVisaFromPhoto(BuildContext context) async {
  final source = await showModalBottomSheet<String>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(
            title: Text('Read the visa'),
            subtitle: Text(
              'Photograph the whole visa sticker, flat and in focus, with the two lines of letters and “<” '
              'at the bottom. Read on this phone only.',
            ),
          ),
          ListTile(
            leading: const Icon(Icons.document_scanner_outlined),
            title: const Text('Scan the page'),
            subtitle: const Text('Straightened and cropped first: reads best'),
            onTap: () => Navigator.pop(sheet, 'scan'),
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Take a photo'),
            onTap: () => Navigator.pop(sheet, 'take'),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose a photo'),
            onTap: () => Navigator.pop(sheet, 'choose'),
          ),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return null;
  Uint8List? jpeg;
  try {
    jpeg = source == 'scan'
        ? (await scanDocumentPages(context, maxPages: 1))?.firstOrNull
        : await const MethodChannel('nomad/photos').invokeMethod<Uint8List>(source);
  } on PlatformException catch (e) {
    if (context.mounted) _say(context, e.message ?? 'The camera or gallery could not be opened.');
    return null;
  } on MissingPluginException {
    if (context.mounted) _say(context, 'Photos aren’t available on this device.');
    return null;
  }
  if (jpeg == null || jpeg.isEmpty) return null;
  final dir = await getTemporaryDirectory();
  final file = File(p.join(dir.path, 'visa_${DateTime.now().microsecondsSinceEpoch}.jpg'));
  final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
  try {
    await file.writeAsBytes(jpeg, flush: true);
    final result = await recognizer.processImage(InputImage.fromFilePath(file.path));
    // The printed zone reads best line by line as recognised; the MRZ needs
    // its rows rebuilt from the pieces (ML Kit splits them at runs of '<').
    final rows = Mrz.rowsFromPieces([
      for (final block in result.blocks)
        for (final line in block.lines)
          (
            left: line.boundingBox.left,
            top: line.boundingBox.top,
            right: line.boundingBox.right,
            bottom: line.boundingBox.bottom,
            text: line.text,
          ),
    ]);
    final text = '${result.text}\n$rows';
    if (text.trim().isEmpty && context.mounted) {
      _say(context, 'No text was found in the photo. Try again closer, without glare.');
    }
    return text;
  } catch (_) {
    if (context.mounted) _say(context, 'The text couldn’t be read on this phone. You can type the details instead.');
    return null;
  } finally {
    await recognizer.close();
    try {
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }
}

void _say(BuildContext context, String message) =>
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
