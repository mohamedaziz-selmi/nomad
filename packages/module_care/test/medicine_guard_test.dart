import 'package:flutter_test/flutter_test.dart';
import 'package:module_care/module_care.dart';
import 'package:module_care/src/data/medicine_guard.dart';

void main() {
  final t0 = DateTime(2026, 11, 10);
  HealthItem allergy(String name, [Severity s = Severity.severe]) =>
      HealthItem(id: name, userId: 'u', kind: HealthItemKind.allergy, name: name, severity: s, createdAt: t0);
  Medication med(String name, [String? ingredient]) =>
      Medication(id: name, userId: 'u', name: name, ingredient: ingredient, createdAt: t0);
  CareRecord card({List<HealthItem> items = const [], List<Medication> meds = const []}) =>
      CareRecord(basics: const MedicalBasics(), items: items, medications: meds, contacts: const [], plans: const []);

  test('an allergy: the same substance, a brand that contains it, or its family', () {
    final c = card(items: [allergy('Penicillin')]);
    expect(checkMedicine(name: 'Penicillin V', card: c).single.allergy, isTrue);
    final family = checkMedicine(name: 'Augmentin', card: c).single;
    expect(family.text, contains('same family (penicillin)'));
    expect(checkMedicine(name: 'Clamoxyl', ingredient: 'amoxicillin', card: c), hasLength(1));
    expect(
      checkMedicine(
        name: 'Advil',
        card: card(items: [allergy('Aspirin', Severity.mild)]),
      ).single.text,
      contains('NSAID'),
    );
    expect(
      checkMedicine(name: 'Doliprane', card: c),
      isEmpty,
      reason: 'paracetamol is not a penicillin',
    );
  });

  test('the same ingredient twice, under two brand names', () {
    final c = card(meds: [med('Doliprane', 'paracetamol')]);
    expect(
      checkMedicine(name: 'Efferalgan', card: c).single.text,
      'You already take paracetamol in Doliprane: together the doses add up.',
    );
    expect(checkMedicine(name: 'Panadol', ingredient: 'Paracetamol', card: c), hasLength(1));
    expect(checkMedicine(name: 'Ventolin', card: c), isEmpty);
    expect(
      checkMedicine(name: 'Doliprane', ingredient: 'paracetamol', card: c, replacingId: 'Doliprane'),
      isEmpty,
      reason: 'editing itself',
    );
  });

  test('nothing known, nothing said', () {
    expect(
      checkMedicine(
        name: 'Zyrtec',
        card: card(items: [allergy('Peanuts')]),
      ),
      isEmpty,
    );
    expect(checkMedicine(name: '', card: card()), isEmpty);
  });
}
