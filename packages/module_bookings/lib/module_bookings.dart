/// Traveler reservation and trip-planning screens.
///
/// Bookings live in the phone's SQLite (TravelDataStore). Catalogue bookings can
/// be paid online through a [PaymentGateway] the app provides.
library;

import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';
import 'package:nomad_ui/nomad_ui.dart';

import 'src/bookings_home.dart';
import 'src/bookings_timeline.dart';
import 'src/payments/booking_payments.dart';

/// [payments] adds online payment for catalogue bookings (null: bookings are
/// records only). [session] labels who paid and shows admin tools to local
/// admins; the payments server still authorizes every admin call itself.
/// [paymentAdmin] is the payment management for those admins. [assistant]
/// adds the AI budget assistant and AI pack recommendations;
/// [currencyConverter] shows prices in another currency. [travelData] puts
/// trips, transport and stays on the Journey line.
NomadModule bookingsModule({
  PaymentGateway? payments,
  ValueListenable<NomadSession?>? session,
  PaymentAdmin? paymentAdmin,
  TravelAssistant? assistant,
  CurrencyConverter? currencyConverter,
  LoyaltyService? loyalty,
  TravelDataStore? travelData,
}) {
  BookingPayments.gateway = payments;
  BookingPayments.session = session;
  BookingPayments.admin = paymentAdmin;
  BookingPayments.assistant = assistant;
  BookingPayments.converter = currencyConverter;
  BookingPayments.loyalty = loyalty;
  return NomadModule(
    id: 'bookings',
    navigation: NavDestination(
      label: (l) => l.languageCode == 'fr' ? 'Réservations' : 'Bookings',
      shortLabel: (l) => l.languageCode == 'fr' ? 'Réserv.' : 'Bookings',
      icon: const NomadIcon(NomadGlyphs.bookings),
      routePath: '/bookings',
      rootBuilder: (_) => const BookingsHome(),
      order: 1,
    ),
    timelineSource: travelData == null ? null : BookingsTimeline(travelData, session: session),
    emergencyProvider: const _BookingsEmergencyInfo(),
  );
}

class _BookingsEmergencyInfo extends EmergencyInfoProvider {
  const _BookingsEmergencyInfo();

  // Real implementation: an in-memory index of bookings by date, kept in sync
  // with the local database, so this stays a synchronous field read.
  @override
  StayAddress? stayAddressFor(DateTime date) =>
      NomadDemo.enabled ? const StayAddress(name: 'Casa do Alecrim', address: 'R. do Alecrim 21, Lisboa') : null;
}
