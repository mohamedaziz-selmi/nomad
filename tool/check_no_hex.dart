// Enforces handoff §5: "Modules read tokens only through these extensions —
// no hex values in module code." Run from the repo root:
//
//   dart run tool/check_no_hex.dart
//
// Fails on raw colour literals in packages/module_*/lib.
import 'dart:io';

final _patterns = <RegExp>[
  RegExp(r'Color\(\s*0x'),
  RegExp(r'Color\.from(ARGB|RGBO)\('),
  RegExp(r'\bColors\.(?!transparent\b)\w+'),
  RegExp(r"'#[0-9a-fA-F]{6,8}'"),
];

void main() {
  final violations = <String>[];
  final modules = Directory('packages')
      .listSync()
      .whereType<Directory>()
      .where((d) => d.uri.pathSegments.where((s) => s.isNotEmpty).last.startsWith('module_'));
  for (final module in modules) {
    final lib = Directory('${module.path}/lib');
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (_patterns.any((p) => p.hasMatch(lines[i]))) {
          violations.add('${file.path}:${i + 1}: ${lines[i].trim()}');
        }
      }
    }
  }
  if (violations.isEmpty) {
    stdout.writeln('No raw colours in module code.');
    return;
  }
  stderr
    ..writeln('Raw colours in module code (use context.nomadColors instead):')
    ..writeln(violations.join('\n'));
  exitCode = 1;
}
