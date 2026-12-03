import 'dart:async';

import 'package:module_bookings/src/maps/booking_maps.dart';

/// Every bookings test: maps draw without OpenStreetMap tiles (no network).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  BookingMaps.showTiles = false;
  await testMain();
}
