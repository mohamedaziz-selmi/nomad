import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';

NomadModule tab(String id, {EmergencyInfoProvider? emergency}) => NomadModule(
  id: id,
  navigation: NavDestination(
    label: (_) => id,
    shortLabel: (_) => id,
    icon: const SizedBox(),
    routePath: '/$id',
    rootBuilder: (_) => const SizedBox(),
    order: 0,
  ),
  emergencyProvider: emergency,
);

class _Throws extends EmergencyInfoProvider {
  @override
  MedicalCard? medicalCard() => throw StateError('db closed');
}

class _Card extends EmergencyInfoProvider {
  @override
  MedicalCard? medicalCard() => const MedicalCard(bloodType: 'O+');
}

void main() {
  test('tabs come out in the fixed order, whatever the registration order', () {
    final r = ModuleRegistry([tab('feedback'), tab('care'), tab('events'), tab('bookings'), tab('groups')]);
    expect(r.tabModules.map((m) => m.id), ['bookings', 'events', 'groups', 'care', 'feedback']);
  });

  test('duplicate ids and unknown tabs are rejected', () {
    expect(() => ModuleRegistry([tab('care'), tab('care')]), throwsArgumentError);
    expect(() => ModuleRegistry([tab('shopping')]), throwsArgumentError);
  });

  test('profile has no tab but still resolves a root', () {
    final me = NomadModule(
      id: 'profile',
      root: ModuleRoot(routePath: '/me', rootBuilder: (_) => const SizedBox()),
    );
    final r = ModuleRegistry([me]);
    expect(r.tabModules, isEmpty);
    expect(r.byId('profile')!.resolvedRoot!.routePath, '/me');
  });

  test('a throwing emergency provider never takes the screen down', () {
    final r = ModuleRegistry([tab('bookings', emergency: _Throws()), tab('care', emergency: _Card())]);
    expect(r.emergencyInfo.medicalCard()?.bloodType, 'O+');
    expect(r.emergencyInfo.emergencyContact(), isNull);
  });

  test('CarryRef round-trips moduleId:localId', () {
    const ref = CarryRef('bookings', 'RM-2231:2');
    expect(CarryRef.parse(ref.encoded), ref);
    expect(() => CarryRef.parse('nocolon'), throwsFormatException);
  });
}
