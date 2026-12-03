import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nomad_app/payments/stripe_payment_gateway.dart';
import 'package:nomad_core/nomad_core.dart';

Map<String, Object?> _payment(String status, {int refunded = 0}) => {
  'id': 'pay_1',
  'status': status,
  'amountMinor': 9500,
  'currency': 'EUR',
  'currencyExponent': 2,
  'amountRefundedMinor': refunded,
  'stripeReference': 'pi_1',
  'paymentMethod': 'card visa •••• 4242',
  'failureMessage': status == 'failed' ? 'Your card was declined.' : null,
  'holdExpiresAt': '2026-12-01T10:30:00Z',
  'paidAt': status == 'paid' ? '2026-12-01T10:05:00Z' : null,
  'emailStatus': status == 'paid' ? 'queued' : null,
};

/// A JSON response encoded as UTF-8, like the payments Worker sends.
http.Response _utf8(String body, int status) =>
    http.Response.bytes(utf8.encode(body), status, headers: {'content-type': 'application/json; charset=utf-8'});

const _request = PaymentRequest(
  kind: PayableKind.transport,
  bookingId: 'transport-1',
  offerId: 'tr-1',
  bookingReference: 'NMD-7KQ2XD',
);

class _Server {
  final requests = <http.Request>[];
  final statuses = <String>[];
  var tokenRefreshes = 0;

  /// Status returned by GET /payments/pay_1, in order (the last one repeats).
  _Server(List<String> statuses) {
    this.statuses.addAll(statuses);
  }

  MockClient get client => MockClient((request) async {
    requests.add(request);
    final path = request.url.path;
    if (request.method == 'POST' && path == '/payments') {
      return _utf8(jsonEncode({'payment': _payment('pending'), 'clientSecret': 'pi_1_secret', 'reused': false}), 201);
    }
    if (request.method == 'GET' && path == '/payments/pay_1') {
      final status = statuses.length > 1 ? statuses.removeAt(0) : statuses.single;
      return _utf8(jsonEncode({'payment': _payment(status)}), 200);
    }
    return _utf8(jsonEncode({'error': 'not_found', 'message': 'Not found'}), 404);
  });
}

StripePaymentGateway _gateway(MockClient client, SheetResult sheet, {IdTokenSource? token}) => StripePaymentGateway(
  serverUrl: 'http://payments.test/',
  enabled: true,
  idToken: token ?? ({bool refresh = false}) async => 'token',
  presentSheet: (secret) async {
    expect(secret, 'pi_1_secret');
    return (sheet, sheet == SheetResult.failed ? 'Card declined' : null);
  },
  client: client,
  settleDelay: Duration.zero,
);

void main() {
  test('pays with the server price: the app sends no amount, only the booking', () async {
    final server = _Server(['paid']);
    final outcome = await _gateway(
      server.client,
      SheetResult.completed,
    ).pay(_request, customerName: 'Amina', localUserId: 'u_1', customerEmail: 'amina@example.com');
    expect(outcome, isA<PaymentSettled>());
    expect(outcome.record!.status, PaymentStatus.paid);
    expect(outcome.record!.amount.amount, 95);

    final create = server.requests.first;
    expect(create.headers['authorization'], 'Bearer token');
    final body = jsonDecode(create.body) as Map<String, Object?>;
    expect(body, {
      'bookingType': 'transport',
      'bookingId': 'transport-1',
      'offerId': 'tr-1',
      'customerName': 'Amina',
      'localUserId': 'u_1',
      'customerEmail': 'amina@example.com',
      'bookingReference': 'NMD-7KQ2XD',
    });
    expect(outcome.record!.emailStatus, EmailDeliveryStatus.queued);
  });

  test('a completed sheet is not success until the server confirms it', () async {
    final server = _Server(['pending', 'pending', 'paid']);
    final outcome = await _gateway(server.client, SheetResult.completed).pay(_request, customerName: 'A');
    expect(outcome, isA<PaymentSettled>());

    final stuck = _Server(['pending']);
    final unconfirmed = await _gateway(stuck.client, SheetResult.completed).pay(_request, customerName: 'A');
    expect(unconfirmed, isA<PaymentFailed>());
    expect(unconfirmed.record!.status, PaymentStatus.pending);

    final declined = _Server(['failed']);
    final failed = await _gateway(declined.client, SheetResult.completed).pay(_request, customerName: 'A');
    expect((failed as PaymentFailed).message, 'Your card was declined.');
  });

  test('a closed sheet is reported as abandoned, with the server status', () async {
    final server = _Server(['pending']);
    final outcome = await _gateway(server.client, SheetResult.cancelled).pay(_request, customerName: 'A');
    expect(outcome, isA<PaymentAbandoned>());
    expect(outcome.record!.status, PaymentStatus.pending);
  });

  test('server refusals become PaymentExceptions with their code', () async {
    final client = MockClient(
      (_) async => _utf8(jsonEncode({'error': 'already_paid', 'message': 'This booking is already paid.'}), 409),
    );
    expect(
      () => _gateway(client, SheetResult.completed).pay(_request, customerName: 'A'),
      throwsA(isA<PaymentException>().having((e) => e.code, 'code', 'already_paid')),
    );
  });

  test('an expired sign-in is refreshed once', () async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      if (request.headers['authorization'] == 'Bearer old') {
        return _utf8(jsonEncode({'error': 'invalid_token', 'message': 'expired'}), 401);
      }
      return _utf8(jsonEncode({'payment': _payment('paid')}), 200);
    });
    final gateway = _gateway(
      client,
      SheetResult.completed,
      token: ({bool refresh = false}) async => refresh ? 'new' : 'old',
    );
    final record = await gateway.latest(PayableKind.transport, 'transport-1');
    expect(record!.status, PaymentStatus.paid);
    expect(calls, 2);
  });

  test('a booking without a payment has no latest record', () async {
    final client = MockClient((_) async => _utf8(jsonEncode({'error': 'payment_not_found', 'message': 'none'}), 404));
    expect(await _gateway(client, SheetResult.completed).latest(PayableKind.stay, 'airbnb-1'), isNull);
  });

  test('stays send their dates; quotes and offers need no sign-in', () async {
    final seen = <http.Request>[];
    final client = MockClient((request) async {
      seen.add(request);
      if (request.url.path == '/quotes') {
        return http.Response(
          jsonEncode({
            'quote': {
              'amountMinor': 24000,
              'currency': 'EUR',
              'currencyExponent': 2,
              'quantity': 3,
              'description': '3 nights',
            },
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'offers': [
            {
              'id': 'stay-1',
              'type': 'stay',
              'title': 'Casa',
              'priceMinor': 8000,
              'currency': 'EUR',
              'currencyExponent': 2,
              'maxGuests': 4,
            },
          ],
        }),
        200,
      );
    });
    final gateway = _gateway(client, SheetResult.completed);
    final quote = await gateway.quote(
      PaymentRequest(
        kind: PayableKind.stay,
        bookingId: 'airbnb-1',
        offerId: 'stay-1',
        checkIn: DateTime(2026, 12, 10),
        checkOut: DateTime(2026, 12, 13),
        guests: 2,
      ),
    );
    expect(quote.total.amount, 240);
    expect(jsonDecode(seen.single.body), {
      'bookingType': 'stay',
      'bookingId': 'airbnb-1',
      'offerId': 'stay-1',
      'checkIn': '2026-12-10',
      'checkOut': '2026-12-13',
      'guests': 2,
    });
    expect(seen.single.headers.containsKey('authorization'), isFalse);

    final offers = await gateway.offers(PayableKind.stay);
    expect(offers.single.maxGuests, 4);
    expect(seen.last.url.query, 'type=stay');
  });

  test('sign-in refusals say what to fix', () {
    expect(signInFailureMessage('admin-restricted-operation'), contains('Sign-in method → Anonymous'));
    expect(signInFailureMessage('network-request-failed'), contains('connection'));
    expect(signInFailureMessage('internal-error'), contains('internal-error'));
  });

  test('budget assistant: sends the trip and reads the server analysis', () async {
    Map<String, Object?>? sent;
    final client = MockClient((request) async {
      sent = jsonDecode(request.body) as Map<String, Object?>;
      expect(request.url.path, '/api/ai/budget-assistant');
      expect(request.headers['authorization'], 'Bearer token');
      return _utf8(
        jsonEncode({
          'currency': 'TND',
          'currencyExponent': 3,
          'budgetMinor': 1500000,
          'totalMinor': 1650000,
          'confirmedMinor': 1150000,
          'estimatedMinor': 500000,
          'remainingMinor': -150000,
          'status': 'exceeded',
          'breakdown': [
            {'kind': 'stay', 'totalMinor': 700000, 'shareOfCost': 42.4, 'shareOfBudget': 46.7},
          ],
          'items': [],
          'excluded': [
            {'kind': 'pack', 'label': 'Lisbon', 'amountMinor': 84000, 'currency': 'USD', 'currencyExponent': 2},
          ],
          'whatIf': {'budgetMinor': 1000000, 'remainingMinor': -650000, 'fits': false},
          'alternatives': [
            {
              'id': 'stay-1',
              'kind': 'stay',
              'title': 'Hostel',
              'detail': 'Istanbul · 5 nights',
              'costMinor': 400000,
              'savingMinor': 300000,
              'replaces': 'Hotel',
              'recommended': true,
            },
          ],
          'advice': {
            'source': 'gemini',
            'summary': 'Over by 150.',
            'answer': 'No.',
            'recommendations': ['Cheaper hotel.'],
          },
          'notice': null,
        }),
        200,
      );
    });
    final analysis = await _gateway(client, SheetResult.completed).analyzeBudget(
      BudgetRequest(
        tripTitle: 'Istanbul',
        destination: 'Istanbul',
        startDate: DateTime(2027, 5, 1),
        endDate: DateTime(2027, 5, 6),
        travelers: 1,
        budget: 1500,
        currency: 'TND',
        question: 'Can I do it with 1,000 TND?',
        items: const [
          BudgetItem(kind: CostKind.stay, label: 'Hotel', amount: 700, currency: 'TND', confirmed: true, nights: 5),
        ],
      ),
    );
    expect(sent!['budget'], {'amount': 1500.0, 'currency': 'TND'});
    expect(sent!['items'], [
      {'kind': 'stay', 'label': 'Hotel', 'amount': 700.0, 'currency': 'TND', 'status': 'confirmed', 'nights': 5},
    ]);
    expect((analysis.total.amount, analysis.exceeded, analysis.aiPowered), (1650.0, true, true));
    expect(analysis.whatIfRemaining!.minor, -650000);
    expect(analysis.excluded.single.$2.currency, 'USD');
    expect(analysis.alternatives.single.recommended, isTrue);
  });

  test('pack recommendations: reads ranked packs and what was understood', () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/api/ai/recommend-travel-packs');
      return _utf8(
        jsonEncode({
          'understood': {
            'destination': 'Tunisia',
            'tripType': 'beach',
            'durationDays': 7,
            'travelers': 2,
            'budgetAmount': 2000,
            'budgetCurrency': 'TND',
            'mustInclude': ['accommodation'],
          },
          'results': [
            {
              'offer': {
                'id': 'pack-hammamet',
                'type': 'pack',
                'title': 'Hammamet Beach Package',
                'priceMinor': 875000,
                'currency': 'TND',
                'currencyExponent': 3,
                'destination': 'Hammamet, Tunisia',
                'durationDays': 7,
                'includesTransport': true,
                'includesAccommodation': true,
              },
              'totalMinor': 1750000,
              'currency': 'TND',
              'currencyExponent': 3,
              'fitsBudget': true,
              'match': 'strong',
              'reason': 'Near the beach.',
            },
          ],
          'note': null,
          'source': 'gemini',
          'notice': null,
        }),
        200,
      );
    });
    final result = await _gateway(client, SheetResult.completed).recommendPacks('beach in Tunisia');
    expect(result.understood, ['Tunisia', 'beach', '7 days', '2 travellers', 'budget 2000 TND', 'with accommodation']);
    final pack = result.results.single;
    expect((pack.match, pack.fitsBudget, pack.total.amount), (PackMatch.strong, true, 1750.0));
    expect((pack.offer.durationDays, pack.offer.includesAccommodation), (7, true));
  });

  test('currency conversion: sends amount and currencies, reads the server result', () async {
    Map<String, Object?>? sent;
    final client = MockClient((request) async {
      expect(request.url.path, '/api/fx/convert');
      expect(request.headers['authorization'], 'Bearer token');
      sent = jsonDecode(request.body) as Map<String, Object?>;
      return _utf8(
        jsonEncode({
          'amount': 95,
          'from': 'EUR',
          'to': 'TND',
          'rate': 3.3812,
          'converted': 321.214,
          'currencyExponent': 3,
          'asOf': '2026-11-03',
          'fetchedAt': '2026-11-03T12:00:00.000Z',
          'cached': false,
          'sources': [
            {'title': 'Rates By Exchange Rate API', 'uri': 'https://www.exchangerate-api.com'},
          ],
          'source': 'Rates By Exchange Rate API',
        }),
        200,
      );
    });
    final result = await _gateway(client, SheetResult.completed).convert(95, from: 'EUR', to: 'TND');
    expect(sent, {'amount': 95.0, 'from': 'EUR', 'to': 'TND'});
    expect((result.converted.minor, result.converted.currency, result.converted.exponent), (321214, 'TND', 3));
    expect(
      (result.rate, result.asOf, result.sources.single.$1),
      (3.3812, DateTime.parse('2026-11-03'), 'Rates By Exchange Rate API'),
    );
  });
}
