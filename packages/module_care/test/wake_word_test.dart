import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:module_care/src/iroh/iroh_wake_word.dart';

void main() {
  test('a quiet voice is brought up; silence is not boosted into noise', () {
    final l = MicLeveller();
    // A voice at 3 % (a phone held away): after a moment it reaches about the target.
    Float32List out = Float32List(0);
    for (var i = 0; i < 50; i++) {
      out = l.apply(Float32List.fromList(List.generate(320, (j) => (j.isEven ? 0.03 : -0.03))));
    }
    expect(out.first.abs(), closeTo(0.3, 0.01));
    // Near-silence gets at most 10×.
    final hush = MicLeveller().apply(Float32List.fromList(List.filled(320, 0.0005)));
    expect(hush.first, lessThanOrEqualTo(0.0005 * 10 + 1e-9));
    // A loud voice is left as it is.
    final loud = MicLeveller().apply(Float32List.fromList(List.filled(320, 0.8)));
    expect(loud.first, closeTo(0.8, 1e-6));
  });

  test('16-bit little-endian PCM becomes samples; an odd last byte is left out', () {
    final bytes = Uint8List.fromList([0x00, 0x40, 0x00, 0xC0, 0x7F]);
    final s = IrohWakeWord.toSamples(bytes);
    expect(s, hasLength(2));
    expect(s[0], closeTo(0.5, 1e-6));
    expect(s[1], closeTo(-0.5, 1e-6));
  });
}
