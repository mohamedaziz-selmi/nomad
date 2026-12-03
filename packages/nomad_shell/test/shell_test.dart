// Phase 1 acceptance (handoff §11): SOS reachable in one tap from every screen,
// including with the keyboard open and with a sheet open; emergency in the first
// frame; form state preserved underneath; sheet height leaves SOS clear.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_shell/nomad_shell.dart';
import 'package:nomad_shell/src/services/shell_services.dart';
import 'package:nomad_ui/nomad_ui.dart';

final _now = DateTime(2026, 10, 10, 14, 12);

class FakeDevice implements DeviceBridge {
  final mapSearches = <String>[];
  bool sosPermission = false;
  final texted = <(String, String)>[];
  final called = <String>[];

  @override
  Future<bool> sosAllowed() async => sosPermission;

  @override
  Future<bool> askSos() async => sosPermission = true;

  @override
  Future<({bool ok, String? reason})> sendText(String number, String body) async {
    texted.add((number, body));
    return (ok: true, reason: null);
  }

  @override
  Future<bool> callNow(String number) async {
    called.add(number);
    return true;
  }

  @override
  Future<bool> openMap(String query) async {
    mapSearches.add(query);
    return true;
  }

  FakeDevice({this.country = const PhoneCountry(network: 'PT', sim: 'TN')});

  PhoneCountry country;
  final dialed = <String?>[];
  final drafts = <(String, String)>[];
  bool? screenOn;
  bool pinned = false;

  @override
  Future<bool> pinScreen(bool on) async {
    pinned = on;
    return true;
  }

  @override
  Future<PhoneCountry> phoneCountry() async => country;
  @override
  Future<bool> openDialer(String? number) async {
    dialed.add(number);
    return true;
  }

  @override
  Future<bool> openMessageDraft(String number, String body) async {
    drafts.add((number, body));
    return true;
  }

  @override
  Future<void> keepScreenOn(bool on) async => screenOn = on;
}

class FakeLocation implements LocationReader {
  FakeLocation({this.accessValue = LocationAccess.granted, this.last});

  LocationAccess accessValue;
  LocationFix? last;
  final _fixes = StreamController<LocationFix>.broadcast();

  @override
  Future<LocationAccess> access() async => accessValue;
  @override
  Future<LocationFix?> lastKnown() async => last;
  @override
  Stream<LocationFix> fixes() => _fixes.stream;
  @override
  Future<LocationAccess> requestPermission() async => accessValue;
  @override
  Future<void> openAppSettings() async {}
  @override
  Future<void> openLocationSettings() async {}
}

class _Info extends EmergencyInfoProvider {
  _Info({this.stay, this.throwContact = false});

  final StayAddress? stay;
  final bool throwContact;

  @override
  StayAddress? stayAddressFor(DateTime date) => stay;
  @override
  EmergencyContact? emergencyContact() =>
      throwContact ? throw StateError('boom') : const EmergencyContact(name: 'Sami B.', phone: '+21655000418');
  @override
  MedicalCard? medicalCard() => const MedicalCard(allergies: ['Penicillin'], bloodType: 'O+');
}

class _BookingsRoot extends StatelessWidget {
  const _BookingsRoot();

  @override
  Widget build(BuildContext context) {
    return Material(
      child: CustomScrollView(
        slivers: [
          const NomadSliverAppBar(kicker: 'Reservations', title: 'Bookings'),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  const NomadTextField(key: Key('ref'), label: 'Booking reference'),
                  NomadButton(
                    label: 'Open sheet',
                    onPressed: () => showNomadSheet<void>(
                      context: context,
                      expand: true,
                      builder: (_) => const Center(child: Text('Sheet body')),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

NomadModule _tab(String id, String label, {String? shortLabel, Widget? root, EmergencyInfoProvider? info}) =>
    NomadModule(
      id: id,
      navigation: NavDestination(
        label: (_) => label,
        shortLabel: (_) => shortLabel ?? label,
        icon: const NomadIcon(NomadGlyphs.events),
        routePath: '/$id',
        rootBuilder: (_) => root ?? Material(child: Center(child: Text('$label root'))),
        order: 0,
      ),
      emergencyProvider: info,
    );

List<NomadModule> _modules({EmergencyInfoProvider? info}) => [
  _tab('bookings', 'Bookings', root: const _BookingsRoot()),
  _tab('events', 'Events'),
  _tab('groups', 'Groups'),
  _tab('care', 'Care', info: info),
  _tab(
    'feedback',
    'Feedback & Support',
    shortLabel: 'Feedback',
    root: const Material(child: Center(child: Text('Feedback module root'))),
  ),
  NomadModule(
    id: 'profile',
    root: ModuleRoot(
      routePath: '/me',
      rootBuilder: (_) => const Material(child: Center(child: Text('Me screen'))),
    ),
  ),
];

Future<(FakeDevice, FakeLocation)> pumpNomad(
  WidgetTester tester, {
  FakeDevice? device,
  FakeLocation? location,
  EmergencyInfoProvider? info,
  double textScale = 1,
}) async {
  tester.view
    ..physicalSize = const Size(360 * 3, 760 * 3)
    ..devicePixelRatio = 3
    ..padding = const FakeViewPadding(top: 24 * 3, bottom: 16 * 3);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final d = device ?? FakeDevice();
  final l = location ?? FakeLocation();
  await tester.pumpWidget(
    NomadApp(
      modules: _modules(info: info),
      services: ShellServices(device: d, location: l, clock: () => _now),
      themeMode: ThemeMode.dark,
    ),
  );
  await tester.pumpAndSettle();
  return (d, l);
}

final _sos = find.text('SOS');
final _emergencyHeader = find.text('EMERGENCY · WORKS OFFLINE');
Finder _tabLabel(String l) => find.descendant(of: find.byType(NomadNavBar), matching: find.text(l));

Future<void> _openEmergencyInOneFrame(WidgetTester tester) async {
  await tester.tap(_sos);
  await tester.pump(); // exactly one frame
  expect(_emergencyHeader, findsOneWidget, reason: 'emergency must be up in the first frame');
  expect(_sos, findsNothing, reason: 'the key hides while emergency is open');
}

Future<void> _closeEmergency(WidgetTester tester) async {
  await tester.tap(find.text('Close'));
  await tester.pump();
  await tester.pump();
  expect(_emergencyHeader, findsNothing);
  expect(_sos, findsOneWidget);
}

void main() {
  testWidgets('Feedback & Support is a bottom tab and opens its own page', (tester) async {
    await pumpNomad(tester);
    await tester.tap(_tabLabel('Feedback'));
    await tester.pumpAndSettle();
    expect(find.text('Feedback module root'), findsOneWidget);
    expect(tester.widget<NomadNavBar>(find.byType(NomadNavBar)).selectedIndex, 5);
    expect(find.descendant(of: find.byType(NomadNavBar), matching: find.text('Feedback')), findsOneWidget);

    await tester.tap(_tabLabel('Bookings'));
    await tester.pumpAndSettle();
    expect(find.text('Booking reference'), findsOneWidget);
    expect(find.text('Feedback & Support'), findsNothing);
  });

  testWidgets('SOS opens emergency in one frame from every tab', (tester) async {
    await pumpNomad(tester);
    for (final tab in ['Journey', 'Bookings', 'Events', 'Groups', 'Care', 'Feedback']) {
      await tester.tap(_tabLabel(tab));
      await tester.pumpAndSettle();
      await _openEmergencyInOneFrame(tester);
      await _closeEmergency(tester);
      expect(tester.widget<NomadNavBar>(find.byType(NomadNavBar)).selectedIndex, isNotNull, reason: tab);
    }
  });

  testWidgets('keyboard open: bar and Kit tag hide, SOS stays, the form survives emergency', (tester) async {
    await pumpNomad(tester);
    await tester.tap(_tabLabel('Bookings'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('ref')), 'NMD-48K2');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
    await tester.pumpAndSettle();

    expect(find.byType(NomadNavBar), findsNothing);
    expect(find.byType(KitTag), findsNothing);
    expect(_sos, findsOneWidget);

    // skipOffstage: false — under the opaque emergency route the form is offstage but still mounted.
    EditableText field() => tester.widget<EditableText>(find.byType(EditableText, skipOffstage: false));
    expect(field().focusNode.hasFocus, isTrue);
    await _openEmergencyInOneFrame(tester);
    expect(field().focusNode.hasFocus, isFalse, reason: 'tapping SOS dismisses the keyboard');

    await _closeEmergency(tester);
    expect(find.text('NMD-48K2'), findsOneWidget, reason: 'form state intact, no discard dialog');
    expect(field().focusNode.hasFocus, isTrue, reason: 'focus returns exactly as left');
  });

  testWidgets('module sheet stops below status bar + 64 dp and SOS works above it', (tester) async {
    await pumpNomad(tester);
    await tester.tap(_tabLabel('Bookings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open sheet'));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(find.byType(BottomSheet)).dy, greaterThanOrEqualTo(24 + 64));
    await _openEmergencyInOneFrame(tester);
    await _closeEmergency(tester);
    expect(find.text('Sheet body'), findsOneWidget, reason: 'the sheet stays open underneath');
  });

  testWidgets('Kit sheet opens from the tag, stays clear of SOS, and SOS works above it', (tester) async {
    await pumpNomad(tester);
    await tester.tap(find.byType(KitTag));
    await tester.pumpAndSettle();
    expect(find.text('Close kit'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Nothing carried yet.')).dy, greaterThan(24 + 64));

    await _openEmergencyInOneFrame(tester);
    await _closeEmergency(tester);
    expect(find.text('Close kit'), findsOneWidget, reason: 'Kit still open underneath');

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing carried yet.'), findsNothing);
  });

  testWidgets('Me opens from the avatar chip with no active tab; back returns', (tester) async {
    await pumpNomad(tester);
    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    expect(find.text('Me screen'), findsOneWidget);
    expect(tester.widget<NomadNavBar>(find.byType(NomadNavBar)).selectedIndex, isNull);
    expect(_sos, findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Nothing planned yet.'), findsOneWidget);
  });

  testWidgets('Android back from another tab root goes to Journey', (tester) async {
    await pumpNomad(tester);
    await tester.tap(_tabLabel('Groups'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget<NomadNavBar>(find.byType(NomadNavBar)).selectedIndex, 0);
  });

  testWidgets('back closes emergency first', (tester) async {
    await pumpNomad(tester);
    await tester.tap(_tabLabel('Events'));
    await tester.pumpAndSettle();
    await _openEmergencyInOneFrame(tester);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump();
    expect(_emergencyHeader, findsNothing);
    expect(find.text('Events root'), findsOneWidget);
  });

  testWidgets('known number: Call 112 from the network country opens the dialer pre-filled', (tester) async {
    final (device, _) = await pumpNomad(tester);
    await _openEmergencyInOneFrame(tester);
    expect(find.text('Call 112'), findsOneWidget);
    expect(find.textContaining("Portugal · from your phone's network"), findsOneWidget);
    await tester.tap(find.text('Call 112'));
    await tester.pump();
    expect(device.dialed, ['112']);
    await _closeEmergency(tester);
  });

  testWidgets('SOS turned on in Settings: Text sends by itself after 5 s; Cancel stops a call', (tester) async {
    final device = FakeDevice()..sosPermission = true;
    final (_, _) = await pumpNomad(tester, device: device, info: _Info());
    ShellScope.of(tester.element(find.byType(NomadNavBar))).settings.sosAutomatic = true;
    await _openEmergencyInOneFrame(tester);
    await tester.ensureVisible(find.text('Text'));
    await tester.tap(find.text('Text'));
    await tester.pump();
    expect(find.text('Texting Sami B. in'), findsOneWidget);
    expect(device.texted, isEmpty, reason: 'nothing before the countdown ends');
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(device.texted.single.$1, '+21655000418');
    expect(device.texted.single.$2, startsWith('I need help.'));
    expect(device.drafts, isEmpty, reason: 'no draft: it was sent');

    await tester.tap(find.text('Call'));
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(seconds: 5));
    expect(device.called, isEmpty);
    expect(find.text('Cancelled'), findsOneWidget);
    await tester.drag(find.text('Cancelled'), const Offset(0, 2000));
    await tester.pump();
    await _closeEmergency(tester);
  });

  testWidgets('the nearest hospital and pharmacy open in the maps app (cahier FR-28)', (tester) async {
    final (device, _) = await pumpNomad(tester);
    await _openEmergencyInOneFrame(tester);
    await tester.tap(find.text('Hospitals nearby'));
    await tester.pump();
    await tester.tap(find.text('Pharmacies nearby'));
    await tester.pump();
    expect(device.mapSearches, ['hospital', 'pharmacy']);
    await _closeEmergency(tester);
  });

  testWidgets('unknown number: says so and opens an empty dialer, never guesses', (tester) async {
    final (device, _) = await pumpNomad(tester, device: FakeDevice(country: PhoneCountry.unknown));
    await _openEmergencyInOneFrame(tester);
    expect(find.text('Emergency number not known here'), findsOneWidget);
    expect(find.textContaining('Call '), findsNothing);
    await tester.tap(find.text('Open phone dialer'));
    await tester.pump();
    expect(device.dialed, [null]);
    await _closeEmergency(tester);
  });

  testWidgets('location: Current shows 5 decimals and reported accuracy', (tester) async {
    final fix = LocationFix(
      latitude: 38.71052,
      longitude: -9.14378,
      timestamp: _now.subtract(const Duration(seconds: 9)),
      accuracyMeters: 18,
    );
    await pumpNomad(tester, location: FakeLocation(last: fix));
    await _openEmergencyInOneFrame(tester);
    await tester.pump();
    expect(find.text("CURRENT LOCATION · FROM THIS PHONE'S GPS"), findsOneWidget);
    expect(find.text('38.71052, −9.14378'), findsOneWidget);
    expect(find.text('Accuracy reported by the device: ±18 m · updated 9 s ago'), findsOneWidget);
    await _closeEmergency(tester);
  });

  testWidgets('location: an old fix is Last known, marked not live; no accuracy → no accuracy line', (tester) async {
    final fix = LocationFix(
      latitude: 38.7139,
      longitude: -9.1334,
      timestamp: _now.subtract(const Duration(minutes: 38)),
    );
    await pumpNomad(tester, location: FakeLocation(last: fix));
    await _openEmergencyInOneFrame(tester);
    await tester.pump();
    expect(find.text('LAST KNOWN LOCATION · NOT LIVE'), findsOneWidget);
    expect(find.text('Recorded 13:34 · 38 min ago. You may have moved since.'), findsOneWidget);
    expect(find.textContaining('Accuracy'), findsNothing);
    await _closeEmergency(tester);
  });

  testWidgets('location off with no fix: Unavailable with a settings action', (tester) async {
    await pumpNomad(tester, location: FakeLocation(accessValue: LocationAccess.serviceOff));
    await _openEmergencyInOneFrame(tester);
    await tester.pump();
    expect(find.text('LOCATION UNAVAILABLE'), findsOneWidget);
    expect(find.text('Open location settings'), findsOneWidget);
    await _closeEmergency(tester);
  });

  testWidgets('emergency sections come from providers; a throwing provider is skipped', (tester) async {
    final (device, _) = await pumpNomad(
      tester,
      info: _Info(
        stay: const StayAddress(name: 'Casa do Alecrim', address: 'R. do Alecrim 21'),
        throwContact: true,
      ),
    );
    await _openEmergencyInOneFrame(tester);
    expect(find.text('Casa do Alecrim, R. do Alecrim 21'), findsOneWidget);
    expect(find.text('EMERGENCY CONTACT · SAVED IN CARE'), findsNothing);
    expect(find.text('Medical card'), findsOneWidget);

    await tester.tap(find.text('Show to a responder'));
    await tester.pump();
    expect(find.text('Penicillin'), findsOneWidget);
    expect(device.screenOn, isTrue);
    await tester.tap(find.text('Close').last);
    await tester.pump();
    expect(device.screenOn, isFalse);
    await _closeEmergency(tester);
  });

  testWidgets('text scale 1.3: Kit docks flat into the bar', (tester) async {
    await pumpNomad(tester, textScale: 1.3);
    expect(find.byType(KitTag), findsNothing);
    expect(find.byType(KitDockedSlot), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
