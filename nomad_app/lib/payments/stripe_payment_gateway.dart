import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:http/http.dart' as http;
import 'package:module_feedback/module_feedback.dart';
import 'package:nomad_core/nomad_core.dart';

/// How the Stripe payment sheet closed. Never trusted on its own: the
/// gateway always asks the payments server afterwards.
enum SheetResult { completed, cancelled, failed }

typedef IdTokenSource = Future<String> Function({bool refresh});
typedef SheetPresenter = Future<(SheetResult, String?)> Function(String clientSecret);

/// [PaymentGateway] over the payments Worker (nomad_server) and Stripe's
/// PaymentSheet. The app holds only the publishable key; the Worker holds the
/// secret key, prices every booking and verifies every result with Stripe.
///
/// Identity: a Firebase anonymous user per install, created on the first
/// payment. The local NOMAD account is sent only as a label (who paid).
class StripePaymentGateway
    implements PaymentGateway, PaymentAdmin, TravelAssistant, CurrencyConverter, FeedbackAssistant, LoyaltyService {
  StripePaymentGateway({
    required String serverUrl,
    required this.enabled,
    required this.idToken,
    required this.presentSheet,
    this.unavailableReason,
    this.serverReady = false,
    http.Client? client,
    this.settleDelay = const Duration(milliseconds: 1500),
  }) : _base = serverUrl.endsWith('/') ? serverUrl.substring(0, serverUrl.length - 1) : serverUrl,
       _client = client ?? http.Client();

  /// Build-time configuration (`--dart-define-from-file=stripe_keys.json`):
  ///   NOMAD_PAYMENTS_URL      the Worker, e.g. http://10.0.2.2:8787 (emulator → wrangler dev)
  ///   STRIPE_PUBLISHABLE_KEY  pk_test_… (pk_live_ only with NOMAD_LIVE_PAYMENTS=true)
  static Future<StripePaymentGateway> fromEnvironment({required bool firebaseReady}) async {
    const url = String.fromEnvironment('NOMAD_PAYMENTS_URL');
    const key = String.fromEnvironment('STRIPE_PUBLISHABLE_KEY');
    const live = bool.fromEnvironment('NOMAD_LIVE_PAYMENTS');
    final keyAllowed = key.startsWith('pk_test_') || (live && key.startsWith('pk_live_'));
    final platform = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    // The first missing requirement, so a tester knows what to fix.
    String? reason = !platform
        ? 'Online payment works on Android only.'
        : url.isEmpty || key.isEmpty
        ? 'This build was started without stripe_keys.json. Run it with --dart-define-from-file=stripe_keys.json.'
        : !keyAllowed
        ? 'The Stripe key in stripe_keys.json is not a test publishable key (pk_test_…).'
        : !firebaseReady
        ? 'Firebase did not start, so online payment sign-in is unavailable.'
        : null;
    if (reason == null) {
      try {
        Stripe.publishableKey = key;
        await Stripe.instance.applySettings();
      } catch (error) {
        debugPrint('NOMAD payments: Stripe could not start, online payment is off: $error');
        reason = 'Stripe could not start on this device.';
      }
    }
    if (reason != null) debugPrint('NOMAD payments are off: $reason');
    return StripePaymentGateway(
      serverUrl: url,
      enabled: reason == null,
      // The AI helpers need the server and a Firebase sign-in, not Stripe.
      serverReady: platform && url.isNotEmpty && firebaseReady,
      unavailableReason: reason,
      idToken: _firebaseIdToken,
      presentSheet: _presentStripeSheet,
    );
  }

  final String _base;
  final http.Client _client;
  final bool enabled;

  /// The NOMAD server can be reached with a signed-in request (Feedback's AI help uses it).
  final bool serverReady;
  final IdTokenSource idToken;
  final SheetPresenter presentSheet;

  /// Wait between re-checks right after the sheet reports success.
  final Duration settleDelay;

  @override
  bool get available => enabled;

  @override
  final String? unavailableReason;

  // ---------------------------------------------------------------- catalogue

  @override
  Future<List<PaymentOffer>> offers(PayableKind kind) async {
    final body = await _send('GET', '/offers', query: {'type': kind.name}, signedIn: false);
    return [for (final offer in body['offers']! as List<Object?>) _offer(offer! as Map<String, Object?>)];
  }

  @override
  Future<PaymentQuote> quote(PaymentRequest request) async {
    final body = await _send('POST', '/quotes', body: _requestBody(request), signedIn: false);
    final quote = body['quote']! as Map<String, Object?>;
    return PaymentQuote(
      total: Money(quote['amountMinor']! as int, quote['currency']! as String, quote['currencyExponent']! as int),
      quantity: quote['quantity']! as int,
      description: quote['description']! as String,
    );
  }

  // ---------------------------------------------------------------- payments

  @override
  Future<PaymentOutcome> pay(
    PaymentRequest request, {
    required String customerName,
    String? localUserId,
    String? customerEmail,
  }) async {
    final created = await _send(
      'POST',
      '/payments',
      body: {
        ..._requestBody(request),
        'customerName': customerName,
        'localUserId': ?localUserId,
        'customerEmail': ?customerEmail,
        'bookingReference': ?request.bookingReference,
      },
    );
    final started = _record(created['payment']! as Map<String, Object?>);
    final secret = created['clientSecret'] as String?;
    if (secret == null) return PaymentFailed('The payment could not be started. Please try again.', started);

    final (result, message) = await presentSheet(secret);
    switch (result) {
      case SheetResult.cancelled:
        return PaymentAbandoned(await _verified(started.id, wait: false));
      case SheetResult.failed:
        return PaymentFailed(message ?? 'The payment did not go through.', await _verified(started.id, wait: false));
      case SheetResult.completed:
        // The sheet says yes; only the server's reading of Stripe counts.
        final verified = await _verified(started.id, wait: true);
        return switch (verified.status) {
          PaymentStatus.paid || PaymentStatus.processing => PaymentSettled(verified),
          PaymentStatus.failed => PaymentFailed(verified.failureMessage ?? 'The payment did not go through.', verified),
          _ => PaymentFailed('We couldn’t confirm your payment yet. Refresh the status in a moment.', verified),
        };
    }
  }

  /// The server's view of a payment. With [wait], a still-pending payment is
  /// re-checked a few times, since Stripe can take a moment to confirm.
  Future<PaymentRecord> _verified(String paymentId, {required bool wait}) async {
    var record = await _get(paymentId);
    for (var attempt = 0; wait && attempt < 4 && record.status == PaymentStatus.pending; attempt++) {
      await Future<void>.delayed(settleDelay);
      record = await _get(paymentId);
    }
    return record;
  }

  Future<PaymentRecord> _get(String paymentId) async =>
      _record((await _send('GET', '/payments/$paymentId'))['payment']! as Map<String, Object?>);

  @override
  Future<PaymentRecord?> latest(PayableKind kind, String bookingId) async {
    try {
      final body = await _send('GET', '/payments', query: {'bookingType': kind.name, 'bookingId': bookingId});
      return _record(body['payment']! as Map<String, Object?>);
    } on PaymentException catch (error) {
      if (error.code == 'payment_not_found') return null;
      rethrow;
    }
  }

  @override
  Future<PaymentRecord> cancel(String paymentId) async =>
      _record((await _send('POST', '/payments/$paymentId/cancel'))['payment']! as Map<String, Object?>);

  // ---------------------------------------------------------------- administration

  @override
  Future<AdminIdentity> identity() async {
    final body = await _send('GET', '/admin/me');
    return AdminIdentity(
      uid: body['uid']! as String,
      anonymous: body['anonymous'] == true,
      admin: body['admin'] == true,
    );
  }

  @override
  Future<PaymentStats> stats() async {
    final body = await _send('GET', '/admin/payments/stats');
    final counts = body['counts']! as Map<String, Object?>;
    return PaymentStats(
      counts: {for (final status in PaymentStatus.values) status: (counts[status.name] as int?) ?? 0},
      total: body['total']! as int,
      currencies: [
        for (final row in body['currencies']! as List<Object?>)
          if (row case final Map<String, Object?> totals)
            CurrencyTotals(
              revenue: Money(
                totals['revenueMinor']! as int,
                totals['currency']! as String,
                totals['currencyExponent']! as int,
              ),
              refunded: Money(
                totals['refundedMinor']! as int,
                totals['currency']! as String,
                totals['currencyExponent']! as int,
              ),
            ),
      ],
    );
  }

  @override
  Future<AdminPaymentPage> payments(AdminPaymentQuery query) async {
    final body = await _send(
      'GET',
      '/admin/payments',
      query: {
        if (query.text.trim().isNotEmpty) 'q': query.text.trim(),
        if (query.statuses.isNotEmpty) 'status': query.statuses.map((s) => s.name).join(','),
        if (query.kinds.isNotEmpty) 'type': query.kinds.map((k) => k.name).join(','),
        if (query.from case final day?) 'from': _day(day),
        if (query.to case final day?) 'to': _day(day),
        if (query.minAmount case final min?) 'min': '$min',
        if (query.maxAmount case final max?) 'max': '$max',
        'sort': switch (query.sort) {
          AdminPaymentSort.newest => 'newest',
          AdminPaymentSort.oldest => 'oldest',
          AdminPaymentSort.amountDesc => 'amount_desc',
          AdminPaymentSort.amountAsc => 'amount_asc',
        },
        'page': '${query.page}',
        'pageSize': '${query.pageSize}',
      },
    );
    return AdminPaymentPage(
      items: [for (final row in body['items']! as List<Object?>) _summary(row! as Map<String, Object?>)],
      total: body['total']! as int,
      page: body['page']! as int,
      pageSize: body['pageSize']! as int,
    );
  }

  @override
  Future<AdminPaymentDetail> payment(String id) async =>
      _detail((await _send('GET', '/admin/payments/$id'))['payment']! as Map<String, Object?>);

  @override
  Future<AdminPaymentDetail> refund(
    String id, {
    int? amountMinor,
    RefundReason reason = RefundReason.requestedByCustomer,
    String note = '',
    required String requestId,
  }) async {
    final body = await _send(
      'POST',
      '/admin/payments/$id/refunds',
      body: {
        'requestId': requestId,
        'amountMinor': ?amountMinor,
        'reason': switch (reason) {
          RefundReason.requestedByCustomer => 'requested_by_customer',
          RefundReason.duplicate => 'duplicate',
          RefundReason.fraudulent => 'fraudulent',
        },
        if (note.isNotEmpty) 'note': note,
      },
    );
    return _detail(body['payment']! as Map<String, Object?>);
  }

  // ---------------------------------------------------------------- pack catalogue

  @override
  Future<void> publishPack(TravelPack pack) async {
    await _send(
      'PUT',
      '/admin/offers/packs/${Uri.encodeComponent(pack.id)}',
      body: {
        'title': pack.name,
        'description': pack.description,
        'destination': pack.destination,
        'currency': pack.currency,
        // Major units: the server converts to the currency's minor units.
        'price': pack.basePrice,
        'durationDays': pack.durationDays,
        if (pack.validFrom case final day?) 'validFrom': _day(day),
        if (pack.validUntil case final day?) 'validUntil': _day(day),
        'includesTransport': pack.includesTransport,
        'includesAccommodation': pack.includesAccommodation,
        // Drafts and archived packs are kept online but not for sale.
        'listed': pack.status == TravelPackStatus.published,
      },
    );
  }

  @override
  Future<void> withdrawPack(String id) async {
    await _send('POST', '/admin/offers/packs/${Uri.encodeComponent(id)}/withdraw');
  }

  // ---------------------------------------------------------------- AI assistants

  @override
  Future<BudgetAnalysis> analyzeBudget(BudgetRequest request) async {
    final body = await _send(
      'POST',
      '/api/ai/budget-assistant',
      // The assistant may wait on Gemini (the server stops at about 25 s).
      timeout: const Duration(seconds: 45),
      body: {
        'trip': {
          'title': request.tripTitle,
          'destination': request.destination,
          'startDate': _day(request.startDate),
          'endDate': _day(request.endDate),
          'travelers': request.travelers,
        },
        'budget': {'amount': request.budget, 'currency': request.currency},
        if (request.question case final question? when question.trim().isNotEmpty) 'question': question.trim(),
        'items': [
          for (final item in request.items)
            {
              'kind': item.kind.name,
              'label': item.label,
              'amount': item.amount,
              'currency': item.currency,
              'status': item.confirmed ? 'confirmed' : 'estimated',
              'offerId': ?item.offerId,
              'nights': ?item.nights,
            },
        ],
      },
    );
    final currency = body['currency']! as String;
    final exponent = body['currencyExponent']! as int;
    Money money(Object? minor) => Money(minor! as int, currency, exponent);
    final advice = body['advice']! as Map<String, Object?>;
    final whatIf = body['whatIf'] as Map<String, Object?>?;
    return BudgetAnalysis(
      budget: money(body['budgetMinor']),
      total: money(body['totalMinor']),
      confirmed: money(body['confirmedMinor']),
      estimated: money(body['estimatedMinor']),
      remaining: money(body['remainingMinor']),
      breakdown: [
        for (final row in body['breakdown']! as List<Object?>)
          if (row case final Map<String, Object?> share)
            BudgetShare(
              kind: CostKind.values.byName(share['kind']! as String),
              total: money(share['totalMinor']),
              shareOfCost: (share['shareOfCost']! as num).toDouble(),
              shareOfBudget: (share['shareOfBudget']! as num).toDouble(),
            ),
      ],
      excluded: [
        for (final row in body['excluded']! as List<Object?>)
          if (row case final Map<String, Object?> item)
            (
              item['label']! as String,
              Money(item['amountMinor']! as int, item['currency']! as String, item['currencyExponent']! as int),
            ),
      ],
      alternatives: [
        for (final row in body['alternatives']! as List<Object?>)
          if (row case final Map<String, Object?> alt)
            BudgetAlternative(
              id: alt['id']! as String,
              kind: PayableKind.values.byName(alt['kind']! as String),
              title: alt['title']! as String,
              detail: alt['detail']! as String,
              cost: money(alt['costMinor']),
              saving: money(alt['savingMinor']),
              replaces: alt['replaces']! as String,
              recommended: alt['recommended'] == true,
            ),
      ],
      whatIfBudget: whatIf == null ? null : money(whatIf['budgetMinor']),
      whatIfRemaining: whatIf == null ? null : money(whatIf['remainingMinor']),
      summary: advice['summary']! as String,
      answer: advice['answer'] as String?,
      recommendations: [for (final r in advice['recommendations']! as List<Object?>) r! as String],
      aiPowered: advice['source'] == 'gemini',
      notice: body['notice'] as String?,
    );
  }

  @override
  Future<PackRecommendations> recommendPacks(String request, {int? travelers}) async {
    final body = await _send(
      'POST',
      '/api/ai/recommend-travel-packs',
      timeout: const Duration(seconds: 45),
      body: {'request': request, 'travelers': ?travelers},
    );
    final understood = body['understood']! as Map<String, Object?>;
    final count = understood['travelers']! as int;
    return PackRecommendations(
      travelers: count,
      understood: [
        if (understood['destination'] case final String destination) destination,
        if (understood['tripType'] case final String type) type,
        if (understood['durationDays'] case final int days) '$days days',
        '$count ${count == 1 ? 'traveller' : 'travellers'}',
        if (understood['budgetAmount'] case final num budget)
          'budget ${budget.toStringAsFixed(budget == budget.roundToDouble() ? 0 : 2)} ${understood['budgetCurrency'] ?? ''}'
              .trim(),
        for (final need in (understood['mustInclude'] as List<Object?>? ?? const [])) 'with $need',
      ],
      results: [
        for (final row in body['results']! as List<Object?>)
          if (row case final Map<String, Object?> result)
            PackRecommendation(
              offer: _offer(result['offer']! as Map<String, Object?>),
              total: Money(
                result['totalMinor']! as int,
                result['currency']! as String,
                result['currencyExponent']! as int,
              ),
              match: PackMatch.values.byName(result['match']! as String),
              reason: result['reason']! as String,
              fitsBudget: result['fitsBudget'] as bool?,
            ),
      ],
      aiPowered: body['source'] == 'gemini',
      note: body['note'] as String?,
      notice: body['notice'] as String?,
    );
  }

  // ---------------------------------------------------------------- currency conversion

  @override
  Future<CurrencyConversion> convert(double amount, {required String from, required String to}) async {
    final body = await _send(
      'POST',
      '/api/fx/convert',
      // A first lookup fetches the day's rates (the server gives up after 10 s).
      timeout: const Duration(seconds: 20),
      body: {'amount': amount, 'from': from, 'to': to},
    );
    return CurrencyConversion(
      amount: (body['amount']! as num).toDouble(),
      from: body['from']! as String,
      converted: Money(
        ((body['converted']! as num) * [1, 10, 100, 1000][body['currencyExponent']! as int]).round(),
        body['to']! as String,
        body['currencyExponent']! as int,
      ),
      rate: (body['rate']! as num).toDouble(),
      asOf: _date(body['asOf']),
      fetchedAt: _date(body['fetchedAt']) ?? DateTime.now(),
      cached: body['cached'] == true,
      sources: [
        for (final row in body['sources'] as List<Object?>? ?? const [])
          if (row case final Map<String, Object?> source) (source['title'] as String? ?? '', source['uri']! as String),
      ],
    );
  }

  // ---------------------------------------------------------------- Nomad Rewards

  Map<String, String> _account(String? account) => {'account': ?account};

  @override
  Future<LoyaltyWallet> wallet({String? account}) async =>
      _wallet(await _send('GET', '/loyalty/wallet', query: _account(account)));

  @override
  Future<List<LoyaltyTransaction>> history({String? account}) async {
    final body = await _send('GET', '/loyalty/transactions', query: _account(account));
    return [
      for (final raw in body['transactions'] as List<Object?>? ?? const [])
        if (raw case final Map<String, Object?> t)
          LoyaltyTransaction(
            id: t['id']! as String,
            type: switch (t['type']) {
              'EARN' => LoyaltyTransactionType.earn,
              'REDEEM' => LoyaltyTransactionType.redeem,
              'REDEEM_RETURN' => LoyaltyTransactionType.redeemReturn,
              'REFUND_REVERSAL' => LoyaltyTransactionType.refundReversal,
              'EXPIRE' => LoyaltyTransactionType.expire,
              _ => LoyaltyTransactionType.bonus,
            },
            points: t['points']! as int,
            description: t['description'] as String? ?? '',
            createdAt: _date(t['createdAt'])?.toLocal() ?? DateTime.now(),
            bookingKind: _kind(t['bookingType']),
            bookingReference: t['bookingReference'] as String?,
          ),
    ];
  }

  @override
  Future<List<LoyaltyReward>> rewards({String? account}) async {
    final body = await _send('GET', '/loyalty/rewards', query: _account(account));
    return [
      for (final raw in body['rewards'] as List<Object?>? ?? const [])
        if (raw case final Map<String, Object?> r) _reward(r, null, null),
    ];
  }

  @override
  Future<List<LoyaltyTier>> tiers() async {
    final body = await _send('GET', '/loyalty/tiers');
    return [
      for (final raw in body['tiers'] as List<Object?>? ?? const [])
        if (raw case final Map<String, Object?> t) _tier(t),
    ];
  }

  @override
  Future<List<LoyaltyGoal>> achievements({String? account}) async {
    final body = await _send('GET', '/loyalty/achievements', query: _account(account));
    return [for (final raw in body['achievements'] as List<Object?>? ?? const []) _goal(raw! as Map<String, Object?>)];
  }

  @override
  Future<LoyaltyChallenges> challenges({String? account}) async {
    final body = await _send('GET', '/loyalty/challenges', query: _account(account));
    return LoyaltyChallenges(
      challenges: [
        for (final raw in body['challenges'] as List<Object?>? ?? const []) _goal(raw! as Map<String, Object?>),
      ],
      campaigns: [
        for (final raw in body['campaigns'] as List<Object?>? ?? const [])
          if (raw case final Map<String, Object?> c)
            LoyaltyCampaign(
              id: c['id']! as String,
              title: c['title'] as String? ?? '',
              description: c['description'] as String? ?? '',
              multiplier: (c['multiplier'] as num?)?.toDouble() ?? 1,
              endsAt: _date(c['endsAt']),
            ),
      ],
    );
  }

  @override
  Future<CheckoutPreview> preview(PaymentRequest request, {String? account, String? rewardId}) async {
    final body = await _send(
      'POST',
      '/loyalty/validate-redemption',
      body: {..._requestBody(request), 'localUserId': ?account, 'rewardId': ?rewardId},
    );
    final currency = body['currency']! as String;
    final exponent = body['currencyExponent']! as int;
    Money money(String key) => Money(body[key] as int? ?? 0, currency, exponent);
    return CheckoutPreview(
      listPrice: money('listAmountMinor'),
      discount: money('discountMinor'),
      payable: money('payableMinor'),
      rewardId: body['rewardId'] as String?,
      pointsCost: body['pointsCost'] as int? ?? 0,
      pointsEstimate: body['pointsEstimate'] as int? ?? 0,
      availablePoints: body['availablePoints'] as int? ?? 0,
      availableAfter: body['availableAfter'] as int? ?? 0,
      lifetimeAfterCompletion: body['lifetimeAfterCompletion'] as int? ?? 0,
      rewards: [
        for (final raw in body['rewards'] as List<Object?>? ?? const [])
          if (raw case final Map<String, Object?> r) _reward(r, currency, exponent),
      ],
    );
  }

  // ---------------------------------------------------------------- Feedback & Support AI (Groq)

  /// Records sent for insights: the newest first, text shortened (the server caps them too).
  static const _insightRecords = 60;
  static const _insightChars = 280;

  Future<Map<String, Object?>> _feedbackAi(String path, Map<String, Object?> body) async {
    try {
      // Groq answers within the server's 25 s budget.
      return await _send('POST', path, body: body, timeout: const Duration(seconds: 45));
    } on PaymentException catch (error) {
      throw FeedbackAiException(error.message);
    } catch (_) {
      throw const FeedbackAiException('Couldn’t reach NOMAD’s server. Check your connection and try again.');
    }
  }

  @override
  Future<ReviewDraft> writeReview(ReviewDraftRequest request) async {
    final body = await _feedbackAi('/api/ai/review-writer', {
      'notes': request.notes,
      'rating': request.rating,
      'serviceType': request.serviceType.name,
      'serviceName': request.serviceName,
      'language': request.language.englishName,
      'style': request.style.description,
      'length': request.length.apiName,
    });
    return ReviewDraft(title: body['title'] as String? ?? '', review: body['review'] as String? ?? '');
  }

  @override
  Future<String> draftComplaintResponse(ComplaintResponseRequest request) async {
    final complaint = request.complaint;
    final body = await _feedbackAi('/api/ai/complaint-response', {
      'complaint': {
        'title': complaint.title,
        'description': complaint.description,
        'category': complaint.category,
        'priority': complaint.priority.name,
        'status': complaint.status.name,
        'serviceType': complaint.serviceType.name,
        'serviceName': complaint.serviceName,
        'resolution': ?complaint.resolution,
      },
      'conversation': [
        for (final message in request.conversation)
          {'from': message.authorId == complaint.userId ? 'traveler' : 'staff', 'message': message.message},
      ],
      'internalNotes': [for (final note in request.internalNotes) note.message],
      'language': request.language.englishName,
      'tone': request.tone.name,
    });
    return body['response'] as String? ?? '';
  }

  @override
  Future<QualityInsights> qualityInsights(QualityInsightsRequest request) async {
    String short(String text) => text.length <= _insightChars ? text : '${text.substring(0, _insightChars)}…';
    final reviews = [...request.reviews]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final complaints = [...request.complaints]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final body = await _feedbackAi('/api/ai/quality-insights', {
      'period': request.periodLabel,
      'language': request.language.englishName,
      'reviews': [
        for (final review in reviews.take(_insightRecords))
          {
            'id': review.id,
            'rating': review.rating,
            'serviceType': review.serviceType.name,
            'service': review.serviceName,
            'title': review.title,
            'comment': short(review.comment),
            'status': review.status.name,
            'date': _day(review.createdAt),
          },
      ],
      'complaints': [
        for (final complaint in complaints.take(_insightRecords))
          {
            'id': complaint.id,
            'title': complaint.title,
            'description': short(complaint.description),
            'category': complaint.category,
            'priority': complaint.priority.name,
            'status': complaint.status.name,
            'serviceType': complaint.serviceType.name,
            'service': complaint.serviceName,
            'date': _day(complaint.createdAt),
          },
      ],
    });
    List<InsightItem> items(Object? list) => [
      for (final raw in (list as List<Object?>? ?? const []))
        if (raw case final Map<String, Object?> item)
          InsightItem(
            title: item['title'] as String? ?? '',
            detail: item['detail'] as String? ?? '',
            evidence: item['evidence'] as int? ?? 0,
            priority: InsightPriority.values.where((p) => p.name == item['priority']).firstOrNull,
          ),
    ];
    return QualityInsights(
      summary: body['summary'] as String? ?? '',
      strengths: items(body['strengths']),
      issues: items(body['issues']),
      servicesToWatch: items(body['servicesToWatch']),
      recommendations: items(body['recommendations']),
      generatedAt: _date(body['generatedAt'])?.toLocal() ?? DateTime.now(),
      reviewsAnalyzed: body['reviewsAnalyzed'] as int? ?? 0,
      complaintsAnalyzed: body['complaintsAnalyzed'] as int? ?? 0,
    );
  }

  @override
  Future<Translation> translate(List<String> texts, FeedbackLanguage target) async {
    final body = await _feedbackAi('/api/ai/translate', {'texts': texts, 'target': target.englishName});
    return Translation(
      texts: [for (final text in body['translations'] as List<Object?>? ?? const []) text as String? ?? ''],
      source: body['source'] as String?,
    );
  }

  // ---------------------------------------------------------------- transport

  Map<String, Object?> _requestBody(PaymentRequest request) => {
    'bookingType': request.kind.name,
    'bookingId': request.bookingId,
    'offerId': request.offerId,
    if (request.checkIn case final day?) 'checkIn': _day(day),
    if (request.checkOut case final day?) 'checkOut': _day(day),
    'guests': ?request.guests,
    'travelers': ?request.travelers,
    'rewardId': ?request.rewardId,
  };

  Future<Map<String, Object?>> _send(
    String method,
    String path, {
    Map<String, Object?>? body,
    Map<String, String>? query,
    bool signedIn = true,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final uri = Uri.parse('$_base$path').replace(queryParameters: query);
    Future<http.Response> attempt({required bool refreshToken}) async {
      final request = http.Request(method, uri)..headers['content-type'] = 'application/json';
      if (signedIn) request.headers['authorization'] = 'Bearer ${await idToken(refresh: refreshToken)}';
      if (body != null) request.body = jsonEncode(body);
      return http.Response.fromStream(await _client.send(request).timeout(timeout));
    }

    http.Response response;
    try {
      response = await attempt(refreshToken: false);
      // An ID token lasts an hour; get a fresh one once if the server says it expired.
      if (signedIn && response.statusCode == 401) response = await attempt(refreshToken: true);
    } on TimeoutException {
      throw const PaymentException(
        'timeout',
        'NOMAD’s server is taking too long to answer. Please try again in a moment.',
      );
    } on SocketException {
      throw const PaymentException('network', 'Couldn’t reach NOMAD’s server. Check your connection and try again.');
    } on http.ClientException {
      throw const PaymentException('network', 'Couldn’t reach NOMAD’s server. Check your connection and try again.');
    }

    Map<String, Object?> decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, Object?>;
    } catch (_) {
      throw PaymentException('bad_response', 'The payments service answered unexpectedly (${response.statusCode}).');
    }
    if (response.statusCode >= 400) {
      throw PaymentException(
        decoded['error'] as String? ?? 'error',
        decoded['message'] as String? ?? 'The payment could not be completed.',
      );
    }
    return decoded;
  }
}

String _day(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

DateTime? _date(Object? value) => value is String ? DateTime.tryParse(value) : null;

PaymentStatus _status(Object? name) =>
    PaymentStatus.values.where((status) => status.name == name).firstOrNull ?? PaymentStatus.pending;

PaymentRecord _record(Map<String, Object?> json) {
  final currency = json['currency']! as String;
  final exponent = json['currencyExponent']! as int;
  final refunded = json['amountRefundedMinor'] as int? ?? 0;
  final discount = json['discountMinor'] as int? ?? 0;
  return PaymentRecord(
    discount: discount > 0 ? Money(discount, currency, exponent) : null,
    id: json['id']! as String,
    status: _status(json['status']),
    amount: Money(json['amountMinor']! as int, currency, exponent),
    refunded: refunded > 0 ? Money(refunded, currency, exponent) : null,
    stripeReference: json['stripeReference'] as String?,
    paymentMethod: json['paymentMethod'] as String?,
    failureMessage: json['failureMessage'] as String?,
    holdExpiresAt: _date(json['holdExpiresAt']),
    paidAt: _date(json['paidAt']),
    emailStatus: switch (json['emailStatus']) {
      'queued' => EmailDeliveryStatus.queued,
      'sent' => EmailDeliveryStatus.sent,
      'failed' => EmailDeliveryStatus.failed,
      _ => null,
    },
  );
}

AdminPaymentSummary _summary(Map<String, Object?> json) {
  final record = _record(json);
  return AdminPaymentSummary(
    id: record.id,
    kind: PayableKind.values.byName(json['bookingType']! as String),
    bookingId: json['bookingId']! as String,
    offerId: json['offerId']! as String,
    amount: record.amount,
    status: record.status,
    createdAt: _date(json['createdAt'])!,
    firebaseUid: json['firebaseUid']! as String,
    stripeReference: record.stripeReference,
    customerName: json['customerName'] as String?,
    localUserId: json['localUserId'] as String?,
    offerTitle: json['offerTitle'] as String?,
    paymentMethod: record.paymentMethod,
    refunded: record.refunded,
    paidAt: record.paidAt,
  );
}

AdminPaymentDetail _detail(Map<String, Object?> json) {
  final summary = _summary(json);
  Money money(int minor) => Money(minor, summary.amount.currency, summary.amount.exponent);
  return AdminPaymentDetail(
    summary: summary,
    quantity: json['quantity']! as int,
    startDate: _date(json['startDate']),
    endDate: _date(json['endDate']),
    refundable: money(json['refundableMinor']! as int),
    failureMessage: json['failureMessage'] as String?,
    holdExpiresAt: _date(json['holdExpiresAt']),
    refunds: [
      for (final row in json['refunds']! as List<Object?>)
        if (row case final Map<String, Object?> refund)
          RefundEntry(
            id: refund['id']! as String,
            amount: Money(refund['amountMinor']! as int, refund['currency']! as String, summary.amount.exponent),
            status: refund['status']! as String,
            createdAt: _date(refund['createdAt'])!,
            reason: refund['reason'] as String?,
            failureReason: refund['failureReason'] as String?,
            requestedBy: refund['requestedBy'] as String?,
          ),
    ],
    history: [
      for (final row in json['history']! as List<Object?>)
        if (row case final Map<String, Object?> entry)
          AdminHistoryEntry(
            action: entry['action']! as String,
            adminUid: entry['adminUid']! as String,
            detail: entry['detail']! as String,
            at: _date(entry['at'])!,
          ),
    ],
  );
}

PaymentOffer _offer(Map<String, Object?> json) => PaymentOffer(
  id: json['id']! as String,
  kind: PayableKind.values.byName(json['type']! as String),
  title: json['title']! as String,
  description: json['description'] as String? ?? '',
  price: Money(json['priceMinor']! as int, json['currency']! as String, json['currencyExponent']! as int),
  departure: json['departure'] as String?,
  arrival: json['arrival'] as String?,
  transportType: json['transportType'] as String?,
  company: json['company'] as String?,
  departsAt: _date(json['departsAt']),
  arrivesAt: _date(json['arrivesAt']),
  location: json['location'] as String?,
  maxGuests: json['maxGuests'] as int?,
  availableFrom: _date(json['availableFrom']),
  availableUntil: _date(json['availableUntil']),
  destination: json['destination'] as String?,
  durationDays: json['durationDays'] as int?,
  includesTransport: json['includesTransport'] == true,
  includesAccommodation: json['includesAccommodation'] == true,
);

/// What to tell the person when Firebase refuses the anonymous sign-in, by its error code.
@visibleForTesting
String signInFailureMessage(String code) => switch (code) {
  'admin-restricted-operation' || 'operation-not-allowed' =>
    'Online payment sign-in is turned off for this app. In the Firebase Console, enable '
        'Authentication → Sign-in method → Anonymous (sign-up allowed).',
  'network-request-failed' => 'Online payment sign-in needs a connection. Check your connection and try again.',
  'too-many-requests' => 'Too many sign-in attempts from this device. Wait a moment and try again.',
  _ => 'Online payment sign-in failed ($code). Try again.',
};

/// The install's Firebase identity: anonymous, created once, kept by Firebase Auth.
Future<String> _firebaseIdToken({bool refresh = false}) async {
  try {
    final auth = FirebaseAuth.instance;
    final user = auth.currentUser ?? (await auth.signInAnonymously()).user;
    final token = await user?.getIdToken(refresh);
    if (token == null) throw const PaymentException('sign_in_failed', 'Online payment sign-in failed. Try again.');
    return token;
  } on FirebaseAuthException catch (error) {
    debugPrint('NOMAD payments: Firebase sign-in failed: ${error.code} ${error.message}');
    throw PaymentException('sign_in_failed', signInFailureMessage(error.code));
  }
}

Future<(SheetResult, String?)> _presentStripeSheet(String clientSecret) async {
  try {
    await Stripe.instance.initPaymentSheet(
      paymentSheetParameters: SetupPaymentSheetParameters(
        paymentIntentClientSecret: clientSecret,
        merchantDisplayName: 'NOMAD',
        style: ThemeMode.system,
      ),
    );
    await Stripe.instance.presentPaymentSheet();
    return (SheetResult.completed, null);
  } on StripeException catch (error) {
    if (error.error.code == FailureCode.Canceled) return (SheetResult.cancelled, null);
    return (SheetResult.failed, error.error.localizedMessage ?? error.error.message);
  }
}

PayableKind? _kind(Object? name) => PayableKind.values.where((k) => k.name == name).firstOrNull;

LoyaltyTier _tier(Map<String, Object?> t) => LoyaltyTier(
  id: t['id']! as String,
  name: t['name']! as String,
  minLifetimePoints: t['minLifetimePoints'] as int? ?? 0,
  badge: t['badge'] as String? ?? 'compass',
  benefits: [for (final b in t['benefits'] as List<Object?>? ?? const []) '$b'],
);

LoyaltyWallet _wallet(Map<String, Object?> w) => LoyaltyWallet(
  availablePoints: w['availablePoints'] as int? ?? 0,
  lifetimePoints: w['lifetimePoints'] as int? ?? 0,
  reservedPoints: w['reservedPoints'] as int? ?? 0,
  tier: _tier(w['tier']! as Map<String, Object?>),
  nextTier: w['nextTier'] == null ? null : _tier(w['nextTier']! as Map<String, Object?>),
  pointsToNextTier: w['pointsToNextTier'] as int? ?? 0,
  progress: (w['progress'] as num?)?.toDouble() ?? 0,
  rewardsAvailable: w['rewardsAvailable'] as int? ?? 0,
  pendingPoints: w['pendingPoints'] as int? ?? 0,
  pendingBookings: w['pendingBookings'] as int? ?? 0,
);

LoyaltyReward _reward(Map<String, Object?> r, String? currency, int? exponent) => LoyaltyReward(
  id: r['id']! as String,
  name: r['name'] as String? ?? '',
  description: r['description'] as String? ?? '',
  pointsRequired: r['pointsRequired'] as int? ?? 0,
  isPercent: r['discountType'] == 'percent',
  discountValue: (r['discountValue'] as num?)?.toDouble() ?? 0,
  eligibleKinds: {for (final k in r['eligibleBookingTypes'] as List<Object?>? ?? const []) ?_kind(k)},
  expiresAt: _date(r['expiresAt']),
  affordable: r['affordable'] == true,
  pointsShort: r['pointsShort'] as int? ?? 0,
  eligible: r['eligible'] as bool?,
  reason: r['reason'] as String?,
  discount: currency == null || r['discountMinor'] == null
      ? null
      : Money(r['discountMinor']! as int, currency, exponent!),
);

LoyaltyGoal _goal(Map<String, Object?> g) => LoyaltyGoal(
  id: g['id']! as String,
  title: g['title'] as String? ?? '',
  description: g['description'] as String? ?? '',
  badge: g['badge'] as String? ?? 'star',
  rewardPoints: g['rewardPoints'] as int? ?? 0,
  current: g['current'] as int? ?? 0,
  target: g['target'] as int?,
  completed: g['completed'] == true,
  completedAt: _date(g['completedAt']),
  endsAt: _date(g['endsAt']),
);
