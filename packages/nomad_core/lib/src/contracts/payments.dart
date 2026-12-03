import 'package:flutter/foundation.dart';

import '../storage/travel_data.dart';

/// What can be paid for online. Matches the payments Worker's `bookingType`.
enum PayableKind { transport, stay, pack }

/// An amount in the currency's smallest unit (cents, millimes…), as priced by
/// the payments server. The app displays these; it never computes them.
@immutable
class Money {
  const Money(this.minor, this.currency, this.exponent);

  final int minor;
  final String currency;

  /// Decimal places: 2 for EUR, 0 for JPY, 3 for TND.
  final int exponent;

  double get amount => minor / _pow10(exponent);

  static int _pow10(int exponent) => [1, 10, 100, 1000][exponent.clamp(0, 3)];
}

/// A bookable item of the server's catalogue.
@immutable
class PaymentOffer {
  const PaymentOffer({
    required this.id,
    required this.kind,
    required this.title,
    required this.price,
    this.description = '',
    this.departure,
    this.arrival,
    this.transportType,
    this.company,
    this.departsAt,
    this.arrivesAt,
    this.location,
    this.maxGuests,
    this.availableFrom,
    this.availableUntil,
    this.destination,
    this.durationDays,
    this.includesTransport = false,
    this.includesAccommodation = false,
  });

  final String id;
  final PayableKind kind;
  final String title;
  final String description;

  /// Per seat, per night or per traveller.
  final Money price;
  final String? departure;
  final String? arrival;
  final String? transportType;
  final String? company;
  final DateTime? departsAt;
  final DateTime? arrivesAt;
  final String? location;
  final int? maxGuests;
  final DateTime? availableFrom;
  final DateTime? availableUntil;

  // Packs
  final String? destination;
  final int? durationDays;
  final bool includesTransport;
  final bool includesAccommodation;
}

/// The booking to price or pay. Carries no amount: the server prices it.
@immutable
class PaymentRequest {
  const PaymentRequest({
    required this.kind,
    required this.bookingId,
    required this.offerId,
    this.checkIn,
    this.checkOut,
    this.guests,
    this.travelers,
    this.bookingReference,
    this.rewardId,
  });

  final PayableKind kind;

  /// The booking's id in this phone's database.
  final String bookingId;
  final String offerId;
  final DateTime? checkIn;
  final DateTime? checkOut;
  final int? guests;
  final int? travelers;

  /// The reference the traveller sees (e.g. NMD-7KQ2XD), quoted in emails.
  final String? bookingReference;

  /// A Nomad Rewards discount to apply. Only the id: the server prices it.
  final String? rewardId;

  /// The same booking with [rewardId] applied (null: no reward).
  PaymentRequest withReward(String? rewardId) => PaymentRequest(
    kind: kind,
    bookingId: bookingId,
    offerId: offerId,
    checkIn: checkIn,
    checkOut: checkOut,
    guests: guests,
    travelers: travelers,
    bookingReference: bookingReference,
    rewardId: rewardId,
  );
}

@immutable
class PaymentQuote {
  const PaymentQuote({required this.total, required this.quantity, required this.description});

  final Money total;

  /// Seats, nights or travellers.
  final int quantity;
  final String description;
}

/// A payment as the server last verified it with Stripe.
@immutable
class PaymentRecord {
  const PaymentRecord({
    required this.id,
    required this.status,
    required this.amount,
    this.refunded,
    this.stripeReference,
    this.paymentMethod,
    this.failureMessage,
    this.holdExpiresAt,
    this.paidAt,
    this.emailStatus,
    this.discount,
  });

  final String id;
  final PaymentStatus status;
  final Money amount;

  /// The Nomad Rewards discount taken off the catalogue price; null without one.
  final Money? discount;
  final Money? refunded;

  /// The Stripe PaymentIntent id.
  final String? stripeReference;
  final String? paymentMethod;
  final String? failureMessage;
  final DateTime? holdExpiresAt;
  final DateTime? paidAt;

  /// The latest email about this payment; null when none was sent.
  final EmailDeliveryStatus? emailStatus;
}

/// How a Pay Now attempt ended. [record] is always the server's verified view
/// when it could be read, never what the payment sheet reported.
sealed class PaymentOutcome {
  const PaymentOutcome(this.record);

  final PaymentRecord? record;
}

/// The server confirmed the money was taken (or is processing).
class PaymentSettled extends PaymentOutcome {
  const PaymentSettled(PaymentRecord super.record);
}

/// The person closed the payment sheet.
class PaymentAbandoned extends PaymentOutcome {
  const PaymentAbandoned(super.record);
}

class PaymentFailed extends PaymentOutcome {
  const PaymentFailed(this.message, [super.record]);

  final String message;
}

/// A refusal from the payments server, with its stable [code] (`already_paid`,
/// `sold_out`, `dates_unavailable`, `payments_not_configured`…).
class PaymentException implements Exception {
  const PaymentException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'PaymentException($code): $message';
}

/// Online payment for bookings: the payments Worker prices and verifies,
/// Stripe takes the card. Implemented in the app (Firebase + Stripe SDK) so
/// modules stay free of those dependencies.
abstract interface class PaymentGateway {
  /// False when this build has no payments server or Stripe publishable key.
  bool get available;

  /// Why [available] is false, in words a tester can act on; null when available.
  String? get unavailableReason;

  Future<List<PaymentOffer>> offers(PayableKind kind);

  Future<PaymentQuote> quote(PaymentRequest request);

  /// Starts (or continues) the booking's payment, shows Stripe's payment sheet
  /// and returns the server-verified result. [customerEmail] is the signed-in
  /// user's address: payment emails go there (none when null).
  Future<PaymentOutcome> pay(
    PaymentRequest request, {
    required String customerName,
    String? localUserId,
    String? customerEmail,
  });

  /// The booking's latest payment, re-checked by the server; null if it has none.
  Future<PaymentRecord?> latest(PayableKind kind, String bookingId);

  Future<PaymentRecord> cancel(String paymentId);
}

// ---------------------------------------------------------------- administration

/// The caller as the payments server knows them. [admin] comes from the
/// server's own list, never from the app's local role.
@immutable
class AdminIdentity {
  const AdminIdentity({required this.uid, required this.anonymous, required this.admin});

  final String uid;
  final bool anonymous;
  final bool admin;
}

@immutable
class CurrencyTotals {
  const CurrencyTotals({required this.revenue, required this.refunded});

  /// Collected minus refunded.
  final Money revenue;
  final Money refunded;
}

@immutable
class PaymentStats {
  const PaymentStats({required this.counts, required this.total, required this.currencies});

  final Map<PaymentStatus, int> counts;
  final int total;
  final List<CurrencyTotals> currencies;

  int count(PaymentStatus status) => counts[status] ?? 0;
}

enum AdminPaymentSort { newest, oldest, amountDesc, amountAsc }

@immutable
class AdminPaymentQuery {
  const AdminPaymentQuery({
    this.text = '',
    this.statuses = const {},
    this.kinds = const {},
    this.from,
    this.to,
    this.minAmount,
    this.maxAmount,
    this.sort = AdminPaymentSort.newest,
    this.page = 1,
    this.pageSize = 20,
  });

  final String text;
  final Set<PaymentStatus> statuses;
  final Set<PayableKind> kinds;

  /// Creation days, inclusive.
  final DateTime? from;
  final DateTime? to;

  /// In major units (95.5 = €95.50).
  final double? minAmount;
  final double? maxAmount;
  final AdminPaymentSort sort;

  /// 1-based.
  final int page;
  final int pageSize;

  int get activeFilters =>
      (statuses.isEmpty ? 0 : 1) +
      (kinds.isEmpty ? 0 : 1) +
      (from == null && to == null ? 0 : 1) +
      (minAmount == null && maxAmount == null ? 0 : 1);

  AdminPaymentQuery copyWith({
    String? text,
    Set<PaymentStatus>? statuses,
    Set<PayableKind>? kinds,
    DateTime? Function()? from,
    DateTime? Function()? to,
    double? Function()? minAmount,
    double? Function()? maxAmount,
    AdminPaymentSort? sort,
    int? page,
  }) => AdminPaymentQuery(
    text: text ?? this.text,
    statuses: statuses ?? this.statuses,
    kinds: kinds ?? this.kinds,
    from: from == null ? this.from : from(),
    to: to == null ? this.to : to(),
    minAmount: minAmount == null ? this.minAmount : minAmount(),
    maxAmount: maxAmount == null ? this.maxAmount : maxAmount(),
    sort: sort ?? this.sort,
    page: page ?? this.page,
    pageSize: pageSize,
  );
}

/// One row of the transactions table.
@immutable
class AdminPaymentSummary {
  const AdminPaymentSummary({
    required this.id,
    required this.kind,
    required this.bookingId,
    required this.offerId,
    required this.amount,
    required this.status,
    required this.createdAt,
    required this.firebaseUid,
    this.stripeReference,
    this.customerName,
    this.localUserId,
    this.offerTitle,
    this.paymentMethod,
    this.refunded,
    this.paidAt,
  });

  final String id;
  final PayableKind kind;
  final String bookingId;
  final String offerId;
  final Money amount;
  final PaymentStatus status;
  final DateTime createdAt;
  final String firebaseUid;
  final String? stripeReference;
  final String? customerName;
  final String? localUserId;
  final String? offerTitle;
  final String? paymentMethod;
  final Money? refunded;
  final DateTime? paidAt;
}

@immutable
class AdminPaymentPage {
  const AdminPaymentPage({required this.items, required this.total, required this.page, required this.pageSize});

  final List<AdminPaymentSummary> items;
  final int total;
  final int page;
  final int pageSize;

  int get pages => total == 0 ? 1 : (total + pageSize - 1) ~/ pageSize;
}

@immutable
class RefundEntry {
  const RefundEntry({
    required this.id,
    required this.amount,
    required this.status,
    required this.createdAt,
    this.reason,
    this.failureReason,
    this.requestedBy,
  });

  /// Stripe refund id (re_…).
  final String id;
  final Money amount;

  /// Stripe's: pending, requires_action, succeeded, failed, canceled.
  final String status;
  final DateTime createdAt;
  final String? reason;
  final String? failureReason;

  /// The admin's uid; null when issued outside NOMAD (Stripe Dashboard).
  final String? requestedBy;
}

@immutable
class AdminHistoryEntry {
  const AdminHistoryEntry({required this.action, required this.adminUid, required this.detail, required this.at});

  final String action;
  final String adminUid;
  final String detail;
  final DateTime at;
}

@immutable
class AdminPaymentDetail {
  const AdminPaymentDetail({
    required this.summary,
    required this.quantity,
    required this.refundable,
    required this.refunds,
    required this.history,
    this.startDate,
    this.endDate,
    this.failureMessage,
    this.holdExpiresAt,
  });

  final AdminPaymentSummary summary;

  /// Seats, nights or travellers.
  final int quantity;
  final DateTime? startDate;
  final DateTime? endDate;
  final Money refundable;
  final String? failureMessage;
  final DateTime? holdExpiresAt;
  final List<RefundEntry> refunds;
  final List<AdminHistoryEntry> history;
}

enum RefundReason { requestedByCustomer, duplicate, fraudulent }

/// Payment management for administrators. Every call is authorized by the
/// payments server, which keeps its own list of admins.
abstract interface class PaymentAdmin {
  Future<AdminIdentity> identity();

  Future<PaymentStats> stats();

  Future<AdminPaymentPage> payments(AdminPaymentQuery query);

  Future<AdminPaymentDetail> payment(String id);

  /// [amountMinor] null refunds everything still refundable. Reuse the same
  /// [requestId] when retrying, so the refund is never made twice.
  Future<AdminPaymentDetail> refund(
    String id, {
    int? amountMinor,
    RefundReason reason = RefundReason.requestedByCustomer,
    String note = '',
    required String requestId,
  });

  /// Puts a pack made on this phone into the online catalogue (or updates it),
  /// so trips made from it can be paid. Only published packs are for sale.
  Future<void> publishPack(TravelPack pack);

  /// Takes a pack off sale online (it stays on record for past payments).
  Future<void> withdrawPack(String id);
}

// ---------------------------------------------------------------- AI assistants

/// What a trip cost is for, in the budget assistant.
enum CostKind { transport, stay, pack, other }

/// One cost of a trip, as the phone knows it. Catalogue bookings carry their
/// [offerId] and are re-priced by the server.
@immutable
class BudgetItem {
  const BudgetItem({
    required this.kind,
    required this.label,
    required this.amount,
    required this.currency,
    required this.confirmed,
    this.offerId,
    this.nights,
  });

  final CostKind kind;
  final String label;

  /// In major units (450.0 = 450 TND).
  final double amount;
  final String currency;

  /// A confirmed or paid booking; otherwise an estimate.
  final bool confirmed;
  final String? offerId;
  final int? nights;
}

@immutable
class BudgetRequest {
  const BudgetRequest({
    required this.tripTitle,
    required this.destination,
    required this.startDate,
    required this.endDate,
    required this.travelers,
    required this.budget,
    required this.currency,
    required this.items,
    this.question,
  });

  final String tripTitle;
  final String destination;
  final DateTime startDate;
  final DateTime endDate;
  final int travelers;

  /// In major units.
  final double budget;
  final String currency;
  final List<BudgetItem> items;

  /// Natural language, e.g. "Can I organize this trip with 1,000 TND?".
  final String? question;
}

@immutable
class BudgetShare {
  const BudgetShare({required this.kind, required this.total, required this.shareOfCost, required this.shareOfBudget});

  final CostKind kind;
  final Money total;

  /// Percent, one decimal.
  final double shareOfCost;
  final double shareOfBudget;
}

/// A cheaper catalogue offer for the same destination.
@immutable
class BudgetAlternative {
  const BudgetAlternative({
    required this.id,
    required this.kind,
    required this.title,
    required this.detail,
    required this.cost,
    required this.saving,
    required this.replaces,
    required this.recommended,
  });

  final String id;
  final PayableKind kind;
  final String title;
  final String detail;
  final Money cost;
  final Money saving;

  /// The trip cost it would replace.
  final String replaces;

  /// Picked by the assistant among the alternatives.
  final bool recommended;
}

/// The server's analysis. Every amount is computed by the server; [summary],
/// [answer] and [recommendations] are explanations (AI-written when [aiPowered]).
@immutable
class BudgetAnalysis {
  const BudgetAnalysis({
    required this.budget,
    required this.total,
    required this.confirmed,
    required this.estimated,
    required this.remaining,
    required this.breakdown,
    required this.excluded,
    required this.alternatives,
    required this.summary,
    required this.recommendations,
    required this.aiPowered,
    this.whatIfBudget,
    this.whatIfRemaining,
    this.answer,
    this.notice,
  });

  final Money budget;
  final Money total;
  final Money confirmed;
  final Money estimated;

  /// Negative when over budget.
  final Money remaining;
  final List<BudgetShare> breakdown;

  /// Costs in another currency: listed, not added (no conversion is guessed).
  final List<(String label, Money amount)> excluded;
  final List<BudgetAlternative> alternatives;
  final Money? whatIfBudget;
  final Money? whatIfRemaining;
  final String summary;
  final String? answer;
  final List<String> recommendations;
  final bool aiPowered;

  /// Why the AI part is missing, when it is.
  final String? notice;

  bool get exceeded => remaining.minor < 0;
}

enum PackMatch { strong, good, partial }

@immutable
class PackRecommendation {
  const PackRecommendation({
    required this.offer,
    required this.total,
    required this.match,
    required this.reason,
    this.fitsBudget,
  });

  final PaymentOffer offer;

  /// For the travelers understood from the request.
  final Money total;
  final PackMatch match;
  final String reason;

  /// Null when no budget was given, or it is in another currency.
  final bool? fitsBudget;
}

@immutable
class PackRecommendations {
  const PackRecommendations({
    required this.results,
    required this.travelers,
    required this.understood,
    required this.aiPowered,
    this.note,
    this.notice,
  });

  final List<PackRecommendation> results;
  final int travelers;

  /// What was understood, as short labels (e.g. "7 days", "budget 2000 TND").
  final List<String> understood;
  final bool aiPowered;
  final String? note;
  final String? notice;
}

/// AI assistants on the NOMAD server: Gemini explains and ranks; the server
/// computes every figure and only offers what is in its catalogue.
abstract interface class TravelAssistant {
  Future<BudgetAnalysis> analyzeBudget(BudgetRequest request);

  Future<PackRecommendations> recommendPacks(String request, {int? travelers});
}

// ---------------------------------------------------------------- currency conversion

/// An amount shown in another currency. For display only: it never changes
/// a saved price or a payment.
@immutable
class CurrencyConversion {
  const CurrencyConversion({
    required this.amount,
    required this.from,
    required this.converted,
    required this.rate,
    required this.fetchedAt,
    this.asOf,
    this.sources = const [],
    this.cached = false,
  });

  final double amount;
  final String from;
  final Money converted;

  /// 1 [from] = [rate] of the converted currency.
  final double rate;

  /// The day the rate is from, as its sources state it.
  final DateTime? asOf;
  final DateTime fetchedAt;

  /// Where the rate comes from, to credit (e.g. "Rates By Exchange Rate API").
  final List<(String title, String uri)> sources;
  final bool cached;
}

/// Converts with the day's rate from the NOMAD server, which fetches and
/// caches rates and does the arithmetic.
abstract interface class CurrencyConverter {
  Future<CurrencyConversion> convert(double amount, {required String from, required String to});
}
