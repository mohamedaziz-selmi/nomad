import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';

import '../list_query.dart';
import 'payment_receipt.dart';

/// What [bookingsModule] was given by the app. Booking pages are pushed as
/// separate routes, so they read these here rather than from a widget above them.
abstract final class BookingPayments {
  /// Null when this build has no online payment.
  static PaymentGateway? gateway;

  /// The signed-in local account, sent with payments as a label for the payer.
  static ValueListenable<NomadSession?>? session;

  /// Payment management for administrators (authorized by the payments server).
  static PaymentAdmin? admin;

  /// AI budget assistant and pack recommendations (on the same NOMAD server).
  static TravelAssistant? assistant;

  /// The assistant when this build can reach the server; null otherwise.
  static TravelAssistant? get availableAssistant => available == null ? null : assistant;

  /// Prices in another currency (on the same NOMAD server).
  static CurrencyConverter? converter;

  static CurrencyConverter? get availableConverter => available == null ? null : converter;

  /// Nomad Rewards: points, ranks and discounts (on the same NOMAD server).
  static LoyaltyService? loyalty;

  /// Rewards when this build can reach the server; null hides them.
  static LoyaltyService? get availableLoyalty => available == null ? null : loyalty;

  /// Ticks when points may have changed (a payment confirmed): reward screens reload.
  static final rewardsChanged = ValueNotifier<int>(0);

  /// The local account whose points are shown and spent (wallets are per account).
  static String? get loyaltyAccount => session?.value?.userId;

  /// The currency the traveller last converted to; the next conversion starts there.
  static String? lastTargetCurrency;

  static PaymentGateway? get available => (gateway?.available ?? false) ? gateway : null;

  /// Why online payment is off in this build.
  static String get unavailableMessage =>
      gateway?.unavailableReason ?? 'This build has no online payment. You can still add bookings by hand.';
}

/// Admin tools are shown to accounts with the admin role. This only decides
/// what the app shows: payment data is authorized again by the payments server.
bool isAdminSession(NomadSession? session) => session?.isAdmin ?? false;

/// Payment statuses that mean money was taken; the booking's priced details are then locked.
const settledPaymentStatuses = {
  PaymentStatus.processing,
  PaymentStatus.paid,
  PaymentStatus.partiallyRefunded,
  PaymentStatus.refunded,
};

/// A catalogue booking that can still be paid.
bool awaitsPayment(PaymentStatus status) => !settledPaymentStatuses.contains(status);

// Each helper stores the server-verified payment on the latest saved booking,
// and writes only when something changed.

void storeTransportPayment(TravelDataStore store, String id, PaymentRecord record) {
  final saved = store.transportReservations.where((r) => r.id == id).firstOrNull;
  if (saved == null) return;
  final reference = record.stripeReference ?? saved.paymentReference;
  final email = record.emailStatus ?? saved.emailStatus;
  if (saved.paymentStatus == record.status &&
      saved.paymentReference == reference &&
      saved.paymentId == record.id &&
      saved.emailStatus == email) {
    return;
  }
  store.saveTransport(
    saved.copyWith(paymentStatus: record.status, paymentReference: reference, paymentId: record.id, emailStatus: email),
  );
}

void storeAirbnbPayment(TravelDataStore store, String id, PaymentRecord record) {
  final saved = store.airbnbReservations.where((r) => r.id == id).firstOrNull;
  if (saved == null) return;
  final reference = record.stripeReference ?? saved.paymentReference;
  final email = record.emailStatus ?? saved.emailStatus;
  if (saved.paymentStatus == record.status &&
      saved.paymentReference == reference &&
      saved.paymentId == record.id &&
      saved.emailStatus == email) {
    return;
  }
  store.saveAirbnb(
    saved.copyWith(paymentStatus: record.status, paymentReference: reference, paymentId: record.id, emailStatus: email),
  );
}

void storeTripPayment(TravelDataStore store, String id, PaymentRecord record) {
  final saved = store.tripPlans.where((t) => t.id == id).firstOrNull;
  if (saved == null) return;
  final reference = record.stripeReference ?? saved.paymentReference;
  if (saved.paymentStatus == record.status && saved.paymentReference == reference && saved.paymentId == record.id) {
    return;
  }
  store.saveTrip(saved.copyWith(paymentStatus: record.status, paymentReference: reference, paymentId: record.id));
}

PaymentRequest transportPaymentRequest(TransportReservation r) => PaymentRequest(
  kind: PayableKind.transport,
  bookingId: r.id,
  offerId: r.transportId,
  bookingReference: r.bookingReference,
);

PaymentRequest airbnbPaymentRequest(AirbnbReservation r) => PaymentRequest(
  kind: PayableKind.stay,
  bookingId: r.id,
  offerId: r.offerId!,
  checkIn: r.checkIn,
  checkOut: r.checkOut,
  guests: r.numberOfGuests,
  bookingReference: r.bookingReference,
);

PaymentRequest tripPaymentRequest(TripPlan t) =>
    PaymentRequest(kind: PayableKind.pack, bookingId: t.id, offerId: t.travelPackId!, travelers: t.numberOfTravelers);

String _at(DateTime value) =>
    '${formatDay(value)} ${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

ReceiptBooking transportReceipt(TransportReservation r) => ReceiptBooking(
  type: 'Transport',
  title: '${r.departure} → ${r.arrival}',
  details: [
    ('Booking reference', r.bookingReference),
    ('Passenger', r.passengerName),
    ('Transport', [r.transportType, r.companyName].where((v) => v.isNotEmpty).join(' · ')),
    ('Departure', _at(r.departureDate)),
    ('Arrival', _at(r.arrivalDate)),
    if (r.seatNumber.isNotEmpty) ('Seat', r.seatNumber),
    if (r.confirmationCode.isNotEmpty) ('Confirmation code', r.confirmationCode),
  ],
);

ReceiptBooking airbnbReceipt(AirbnbReservation r) => ReceiptBooking(
  type: 'Accommodation',
  title: r.propertyName,
  details: [
    ('Booking reference', r.bookingReference),
    ('Location', r.location),
    ('Check-in', formatDay(r.checkIn)),
    ('Check-out', formatDay(r.checkOut)),
    ('Nights', '${r.nights}'),
    ('Guests', '${r.numberOfGuests}'),
    ('Rooms', '${r.numberOfRooms}'),
    if (r.hostName.isNotEmpty) ('Host', r.hostName),
    if (r.confirmationCode.isNotEmpty) ('Confirmation code', r.confirmationCode),
  ],
);

ReceiptBooking tripReceipt(TripPlan t, {String? packName}) => ReceiptBooking(
  type: 'Travel pack',
  title: packName ?? t.title,
  details: [
    ('Trip', t.title),
    ('Route', '${t.departureCity} → ${t.destination}'),
    ('Dates', '${formatDay(t.startDate)} – ${formatDay(t.endDate)}'),
    ('Travelers', '${t.numberOfTravelers}'),
    ('Trip reference', t.id),
  ],
);
