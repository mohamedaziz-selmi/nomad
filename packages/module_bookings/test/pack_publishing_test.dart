import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:module_bookings/src/payments/booking_payments.dart';
import 'package:module_bookings/src/trip_pack_pages.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'payment_admin_test.dart' show FakeAdmin;

const _admin = NomadSession(userId: 'a', displayName: 'Admin', role: UserRole.admin);

/// A pack made in the app's Pack catalogue (its id exists only on this phone).
const _tunis = TravelPack(
  id: 'pack-1793456789-0',
  name: 'Tunis discovery',
  description: 'Medina, Carthage and Sidi Bou Said',
  destination: 'Tunis, Tunisia',
  durationDays: 4,
  basePrice: 350,
  travelStyle: 'Culture',
  currency: 'EUR',
  status: TravelPackStatus.published,
  imageAsset: 'landscape',
);

void main() {
  late FakeAdmin server;
  late TravelDataStore store;
  late ValueNotifier<NomadSession?> session;

  setUp(() {
    server = FakeAdmin();
    store = TravelDataStore()..savePack(_tunis);
    session = ValueNotifier(_admin);
    BookingPayments.gateway = server;
    BookingPayments.admin = server;
    BookingPayments.session = session;
  });

  tearDown(() {
    BookingPayments.gateway = null;
    BookingPayments.admin = null;
    BookingPayments.session = null;
    store.dispose();
    session.dispose();
  });

  Future<void> open(WidgetTester tester, Widget page) async {
    tester.view
      ..physicalSize = const Size(1080, 3600)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TravelDataScope(
        store: store,
        child: MaterialApp(
          theme: NomadTheme.light(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    // Long forms build lazily: scroll until the button exists.
    if (find.text(text).evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        find.text(text),
        300,
        // The page's own scroll view (text fields have scrollables inside too).
        scrollable: find.descendant(of: find.byType(CustomScrollView).last, matching: find.byType(Scrollable)).first,
      );
    }
    await tester.ensureVisible(find.text(text).last);
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  testWidgets('saving a pack publishes it online, so trips made from it can be paid', (tester) async {
    await open(tester, const PackFormPage(existing: _tunis));
    await tapText(tester, 'Save pack');

    final sent = server.publishedPacks.single;
    expect(sent.id, 'pack-1793456789-0', reason: 'the same id the trip uses as its offer');
    expect(sent.basePrice, 350);
    expect(find.text('“Tunis discovery” is in the online catalogue: trips made from it can be paid.'), findsOneWidget);
  });

  testWidgets('deleting a pack takes it off sale online', (tester) async {
    await open(tester, const PackFormPage(existing: _tunis));
    await tapText(tester, 'Delete');
    await tapText(tester, 'Delete'); // confirm
    expect(server.withdrawnPacks, ['pack-1793456789-0']);
    expect(store.travelPacks.where((p) => p.id == _tunis.id), isEmpty);
    expect(find.text('“Tunis discovery” is no longer for sale online.'), findsOneWidget);
  });

  testWidgets('“Publish all” puts the packs made earlier online', (tester) async {
    await open(tester, const AdminTravelPacksPage());
    await tapText(tester, 'Publish all to the online catalogue');
    // The two built-in packs and the one made in the app.
    expect(server.publishedPacks.map((p) => p.id), containsAll(['pack-lisbon', 'pack-porto', 'pack-1793456789-0']));
    expect(find.text('3 packs are up to date online.'), findsOneWidget);
  });

  testWidgets('a device that isn’t a server admin keeps the pack and is told why it isn’t online', (tester) async {
    server = FakeAdmin(registered: false);
    BookingPayments.gateway = server;
    BookingPayments.admin = server;
    await open(tester, const PackFormPage(existing: _tunis));
    await tapText(tester, 'Save pack');
    expect(store.travelPacks.where((p) => p.id == _tunis.id), hasLength(1));
    expect(find.textContaining('This device isn’t a payments administrator on the server'), findsOneWidget);
  });

  testWidgets('without online payment, packs save as before and nothing is published', (tester) async {
    BookingPayments.gateway = null;
    BookingPayments.admin = null;
    await open(tester, const AdminTravelPacksPage());
    expect(find.text('Publish all to the online catalogue'), findsNothing);
  });
}
