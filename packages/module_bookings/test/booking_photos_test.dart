import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_bookings/src/reservation_pages.dart';
import 'package:module_bookings/src/trip_pack_pages.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

// A 1×1 PNG, as the native picker would answer.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

Widget _app(TravelDataStore store, Widget page) => TravelDataScope(
  store: store,
  child: MaterialApp(theme: NomadTheme.light(), home: page),
);

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find.descendant(of: find.byType(CustomScrollView).first, matching: find.byType(Scrollable)).first,
    maxScrolls: 30,
  );
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  late Directory dir;
  late TravelDataStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('nomad_booking_photos_test');
    store = TravelDataStore(photoDirectory: dir.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('nomad/photos'),
      (call) async => _png,
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('nomad/photos'),
      null,
    );
    store.dispose();
    dir.deleteSync(recursive: true);
  });

  testWidgets('a stay keeps the photo chosen in its form', (tester) async {
    final existing = AirbnbReservation(
      id: 'stay-1',
      propertyName: 'Alfama loft',
      location: 'Lisbon',
      checkIn: DateTime(2026, 5, 1),
      checkOut: DateTime(2026, 5, 3),
      numberOfGuests: 2,
      numberOfRooms: 1,
      pricePerNight: 90,
      bookingReference: 'AB12',
    );
    store.saveAirbnb(existing);
    await tester.pumpWidget(_app(store, AirbnbReservationFormPage(existing: existing)));
    await tester.pumpAndSettle();

    await tester.runAsync(() async => _tap(tester, 'Choose photo'));
    await tester.pumpAndSettle();
    expect(find.text('Remove photo'), findsOneWidget);

    await tester.runAsync(() async => _tap(tester, 'Save reservation'));
    final saved = store.airbnbReservations.single.photoPath;
    expect(saved, isNotEmpty);
    expect(File(saved).readAsBytesSync(), _png);
  });

  testWidgets('removing a trip photo clears it on save', (tester) async {
    final path = store.keepPhoto(_png);
    final existing = TripPlan(
      id: 'trip-1',
      title: 'Lisbon weekend',
      departureCity: 'Porto',
      destination: 'Lisbon',
      startDate: DateTime(2026, 5, 1),
      endDate: DateTime(2026, 5, 3),
      numberOfTravelers: 2,
      budget: 500,
      photoPath: path,
    );
    store.saveTrip(existing);
    await tester.pumpWidget(_app(store, TripPlanFormPage(existing: existing)));
    await tester.pumpAndSettle();

    await tester.runAsync(() async => _tap(tester, 'Remove photo'));
    expect(find.text('Choose photo'), findsOneWidget);
    await tester.runAsync(() async => _tap(tester, 'Save trip'));

    expect(store.tripPlans.single.photoPath, isEmpty);
    expect(File(path).existsSync(), isFalse);
  });
}
