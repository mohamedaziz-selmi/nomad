import 'dart:io';

import 'package:flutter/services.dart';

/// flutter_test doesn't load package fonts; register the bundled files under
/// the names TextStyle(package: 'nomad_ui') resolves to.
Future<void> loadNomadFonts({String root = '.'}) async {
  const files = {
    'BarlowCondensed': ['BarlowCondensed-SemiBold.ttf', 'BarlowCondensed-Bold.ttf'],
    'AtkinsonHyperlegibleNext': ['AtkinsonHyperlegibleNext-VF.ttf'],
    'AtkinsonHyperlegibleMono': ['AtkinsonHyperlegibleMono-VF.ttf'],
  };
  for (final MapEntry(key: family, value: names) in files.entries) {
    final loader = FontLoader('packages/nomad_ui/$family');
    for (final file in names) {
      loader.addFont(Future.value(ByteData.sublistView(File('$root/assets/fonts/$file').readAsBytesSync())));
    }
    await loader.load();
  }
}
