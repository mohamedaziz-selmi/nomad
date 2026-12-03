import { env } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';

import { depsFromEnv, usableStripeKey } from '../src/index';
import { createApp } from '../src/app';
import { expireHolds } from '../src/payments';
import { seedOffers, setup } from './helpers';

const alice = 'uid:alice';
const bob = 'uid:bob';
const transport = { bookingType: 'transport', bookingId: 'transport-1', offerId: 'tr-1' };

beforeEach(seedOffers);

describe('starting a payment', () => {
  it('needs a signed-in caller', async () => {
    const { call } = setup();
    expect((await call('POST', '/payments', { body: transport })).status).toBe(401);
    expect((await call('POST', '/payments', { token: 'forged', body: transport })).status).toBe(401);
  });

  it('charges the catalogue price and ignores any amount sent by the app', async () => {
    const { call, stripe } = setup();
    const result = await call('POST', '/payments', {
      token: alice,
      body: { ...transport, amountMinor: 1, amount: 0.01, currency: 'USD', localUserId: 'u_1', customerName: 'Amina' },
    });
    expect(result.status).toBe(201);
    expect(result.body.payment).toMatchObject({ status: 'pending', amountMinor: 9500, currency: 'EUR', bookingId: 'transport-1' });
    expect(result.body.clientSecret).toMatch(/^pi_fake_\d+_secret/);
    expect(stripe.intents.get(result.body.payment.stripeReference)!.amount).toBe(9500);
    const customer = await env.DB.prepare('SELECT * FROM customers WHERE firebase_uid = ?').bind('alice').first();
    expect(customer).toMatchObject({ local_user_id: 'u_1', display_name: 'Amina' });
  });

  it('reuses the same Stripe intent when Pay is pressed twice', async () => {
    const { call, stripe } = setup();
    const first = await call('POST', '/payments', { token: alice, body: transport });
    const second = await call('POST', '/payments', { token: alice, body: transport });
    expect(second.status).toBe(200);
    expect(second.body.reused).toBe(true);
    expect(second.body.payment.id).toBe(first.body.payment.id);
    expect(stripe.created).toHaveLength(1);
  });

  it('refuses to charge a booking that is already paid', async () => {
    const { call, stripe } = setup();
    const first = await call('POST', '/payments', { token: alice, body: transport });
    stripe.set(first.body.payment.stripeReference, { status: 'succeeded' });
    const again = await call('POST', '/payments', { token: alice, body: transport });
    expect(again.status).toBe(409);
    expect(again.body.error).toBe('already_paid');
  });

  it('holds the last seat for the first payer and frees it when they cancel', async () => {
    const { call } = setup();
    const first = await call('POST', '/payments', { token: alice, body: transport });
    const second = await call('POST', '/payments', { token: bob, body: { ...transport, bookingId: 'transport-9' } });
    expect(second.status).toBe(409);
    expect(second.body.error).toBe('sold_out');

    expect((await call('POST', `/payments/${first.body.payment.id}/cancel`, { token: alice })).body.payment.status).toBe('cancelled');
    expect((await call('POST', '/payments', { token: bob, body: { ...transport, bookingId: 'transport-9' } })).status).toBe(201);
  });

  it('prices stays by night and refuses overlapping dates', async () => {
    const { call } = setup();
    const stay = { bookingType: 'stay', offerId: 'stay-1', checkIn: '2026-12-10', checkOut: '2026-12-13', guests: 2 };
    const first = await call('POST', '/payments', { token: alice, body: { ...stay, bookingId: 'airbnb-1' } });
    expect(first.body.payment).toMatchObject({ amountMinor: 24000, quantity: 3 });

    const overlap = await call('POST', '/payments', { token: bob, body: { ...stay, bookingId: 'airbnb-2', checkIn: '2026-12-12', checkOut: '2026-12-14' } });
    expect(overlap.body.error).toBe('dates_unavailable');
    const after = await call('POST', '/payments', { token: bob, body: { ...stay, bookingId: 'airbnb-3', checkIn: '2026-12-13', checkOut: '2026-12-15' } });
    expect(after.status).toBe(201);
  });

  it('charges one combined payment for a pack: price × travellers', async () => {
    const { call } = setup();
    const result = await call('POST', '/payments', {
      token: alice,
      body: { bookingType: 'pack', bookingId: 'trip-1', offerId: 'pack-lisbon', travelers: 3 },
    });
    expect(result.body.payment).toMatchObject({ amountMinor: 126000, currency: 'USD', quantity: 3 });
  });

  it('starts a new intent when the booking details change', async () => {
    const { call, stripe } = setup();
    const stay = { bookingType: 'stay', bookingId: 'airbnb-1', offerId: 'stay-1', checkIn: '2026-12-10', checkOut: '2026-12-13' };
    const first = await call('POST', '/payments', { token: alice, body: stay });
    const changed = await call('POST', '/payments', { token: alice, body: { ...stay, checkOut: '2026-12-11' } });
    expect(changed.status).toBe(201);
    expect(changed.body.payment.amountMinor).toBe(8000);
    expect(stripe.cancelled).toEqual([first.body.payment.stripeReference]);
  });

  it('releases the hold when Stripe cannot create the intent', async () => {
    const { call, stripe } = setup();
    stripe.failCreate = true;
    expect((await call('POST', '/payments', { token: alice, body: transport })).status).toBe(502);
    stripe.failCreate = false;
    expect((await call('POST', '/payments', { token: bob, body: { ...transport, bookingId: 'transport-9' } })).status).toBe(201);
  });

  it('says payments are unavailable until a Stripe key is configured', async () => {
    const { call } = setup({ provider: undefined });
    const result = await call('POST', '/payments', { token: alice, body: transport });
    expect(result.status).toBe(503);
    expect(result.body.error).toBe('payments_not_configured');
  });
});

describe('payment status', () => {
  it('comes from Stripe, re-read on every look while unsettled', async () => {
    const { call, stripe } = setup();
    const { payment } = (await call('POST', '/payments', { token: alice, body: transport })).body;
    stripe.set(payment.stripeReference, { status: 'requires_payment_method', lastPaymentError: 'Your card was declined.' });
    expect((await call('GET', `/payments/${payment.id}`, { token: alice })).body.payment).toMatchObject({
      status: 'failed',
      failureMessage: 'Your card was declined.',
    });
    stripe.set(payment.stripeReference, { status: 'processing', lastPaymentError: null });
    expect((await call('GET', `/payments/${payment.id}`, { token: alice })).body.payment.status).toBe('processing');
    stripe.set(payment.stripeReference, { status: 'succeeded', paymentMethod: 'card visa •••• 4242' });
    const paid = (await call('GET', `/payments?bookingType=transport&bookingId=transport-1`, { token: alice })).body.payment;
    expect(paid).toMatchObject({ status: 'paid', paymentMethod: 'card visa •••• 4242' });
    expect(paid.paidAt).not.toBeNull();
  });

  it('is private to the payer', async () => {
    const { call } = setup();
    const { payment } = (await call('POST', '/payments', { token: alice, body: transport })).body;
    expect((await call('GET', `/payments/${payment.id}`, { token: bob })).status).toBe(404);
    expect((await call('POST', `/payments/${payment.id}/cancel`, { token: bob })).status).toBe(404);
    expect((await call('GET', `/payments?bookingType=transport&bookingId=transport-1`, { token: bob })).status).toBe(404);
  });

  it('cannot be cancelled once paid', async () => {
    const { call, stripe } = setup();
    const { payment } = (await call('POST', '/payments', { token: alice, body: transport })).body;
    stripe.set(payment.stripeReference, { status: 'succeeded' });
    await call('GET', `/payments/${payment.id}`, { token: alice });
    expect((await call('POST', `/payments/${payment.id}/cancel`, { token: alice })).body.error).toBe('not_cancellable');
  });
});

describe('holds', () => {
  it('expire on the cron: the intent is cancelled and the seat freed', async () => {
    const { call, deps, clock, stripe } = setup();
    const { payment } = (await call('POST', '/payments', { token: alice, body: transport })).body;
    clock.advanceMinutes(31);
    expect(await expireHolds(deps)).toBe(1);
    expect(stripe.cancelled).toEqual([payment.stripeReference]);
    expect((await call('GET', `/payments/${payment.id}`, { token: alice })).body.payment.status).toBe('cancelled');
    expect((await call('POST', '/payments', { token: bob, body: { ...transport, bookingId: 'transport-9' } })).status).toBe(201);
  });

  it('refund a success that arrives after the lapsed seat went to someone else', async () => {
    const { call, clock, stripe } = setup();
    const late = (await call('POST', '/payments', { token: alice, body: transport })).body.payment;
    clock.advanceMinutes(31);
    // Bob takes the seat while Alice's hold has lapsed but before the cron ran.
    expect((await call('POST', '/payments', { token: bob, body: { ...transport, bookingId: 'transport-9' } })).status).toBe(201);
    stripe.set(late.stripeReference, { status: 'succeeded' });
    const result = (await call('GET', `/payments/${late.id}`, { token: alice })).body.payment;
    expect(stripe.refunded).toEqual([late.stripeReference]);
    expect(result.failureMessage).toBe('hold_lapsed_refunded');
  });
});

describe('catalogue and configuration', () => {
  it('lists offers and quotes without signing in', async () => {
    const { call } = setup();
    const offers = (await call('GET', '/offers?type=stay')).body.offers;
    expect(offers.map((o: { id: string }) => o.id)).toEqual(['stay-1']);
    const quoted = await call('POST', '/quotes', { body: { bookingType: 'pack', offerId: 'pack-lisbon', travelers: 2 } });
    expect(quoted.body.quote.amountMinor).toBe(84000);
  });

  it('only accepts live Stripe keys when live payments are switched on', () => {
    const base = { ...env, STRIPE_SECRET_KEY: 'sk_live_abc', ALLOW_LIVE_PAYMENTS: 'false' };
    expect(usableStripeKey(base)).toBeUndefined();
    expect(usableStripeKey({ ...base, ALLOW_LIVE_PAYMENTS: 'true' })).toBe('sk_live_abc');
    expect(usableStripeKey({ ...base, STRIPE_SECRET_KEY: 'sk_test_abc' })).toBe('sk_test_abc');
  });

  it('runs with no Stripe secrets and reports it', async () => {
    const app = createApp(depsFromEnv({ ...env, STRIPE_SECRET_KEY: undefined, STRIPE_WEBHOOK_SECRET: undefined }));
    const health = await (await app.fetch(new Request('https://payments.test/health'))).json();
    expect(health).toEqual({ ok: true, payments: false, webhooks: false, emails: false, ai: false, feedbackAi: false });
  });
});
