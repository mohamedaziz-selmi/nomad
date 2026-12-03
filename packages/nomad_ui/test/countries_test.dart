import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:nomad_ui/nomad_ui.dart';
import 'package:phone_numbers_parser/phone_numbers_parser.dart';

void main() {
  test('one entry per phone-metadata region, plus no duplicates', () {
    final isos = Countries.all.map((c) => c.iso).toList();
    expect(isos.toSet().length, isos.length);
    for (final code in IsoCode.values) {
      expect(Countries.byIso(code.name), isNotNull, reason: 'missing ${code.name}');
    }
  });

  test('nationalities: the 193 UN members plus Kosovo, Palestine, Taiwan and Vatican City', () {
    expect(Countries.states.length, 197);
    expect(Countries.byIso('tn')!.nationality, 'Tunisian');
    expect(Countries.byIso('PR')!.state, isFalse);
  });

  test('search by name, nationality, ISO code and dialing code; legacy values are recognised', () {
    expect(Countries.search('tunis').map((c) => c.iso), contains('TN'));
    expect(Countries.search('Tunisian', statesOnly: true).single.iso, 'TN');
    expect(Countries.search('+216').map((c) => c.iso), contains('TN'));
    expect(Countries.lookup('tunisian')?.iso, 'TN');
    expect(Countries.lookup('France')?.iso, 'FR');
    expect(Countries.lookup('fr')?.iso, 'FR');
    expect(Countries.byIso('TN')!.flag, '🇹🇳');
  });

  test('dialing codes come from the phone metadata', () {
    expect(Countries.byIso('TN')!.dialCode, '216');
    expect(Countries.byIso('FR')!.dialCode, '33');
    expect(Countries.byIso('US')!.dialCode, '1');
  });

  test('phone numbers: Tunisian and international, validated and formatted', () {
    final tn = Countries.byIso('TN')!;
    final fr = Countries.byIso('FR')!;
    expect(PhoneNumbers.compose(tn, '20 123 456'), '+21620123456');
    expect(PhoneNumbers.isValid('+21620123456'), isTrue);
    expect(PhoneNumbers.isValid('+2162012'), isFalse);
    // A French number typed with its trunk "0" is normalised.
    expect(PhoneNumbers.compose(fr, '0612345678'), '+33612345678');
    expect(PhoneNumbers.isValid('+33612345678'), isTrue);
    expect(PhoneNumbers.formatNational(tn, '20123456'), '20 123 456');
    final (country, digits) = PhoneNumbers.split('+33612345678', fallback: tn);
    expect(country.iso, 'FR');
    expect(digits, '612345678');
    expect(PhoneNumbers.display('+21620123456'), '+216 20 123 456');
    expect(PhoneNumbers.compose(tn, ''), '');
  });

  testWidgets('phone error clears once the number becomes valid', (tester) async {
    String last = '';
    await tester.pumpWidget(MaterialApp(
      theme: NomadTheme.light(),
      home: Scaffold(body: PhoneNumberField(label: 'Phone', onChanged: (v) => last = v)),
    ));
    final input = find.byType(TextField).last;
    await tester.enterText(input, '123');
    await tester.pump();
    expect(find.textContaining('valid Tunisia'), findsOneWidget);
    await tester.enterText(input, '20123456');
    await tester.pump();
    expect(find.textContaining('valid Tunisia'), findsNothing);
    expect(last, '+21620123456');
  });
}
