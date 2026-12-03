import Stripe from 'stripe';
import { beforeEach, describe, expect, it } from 'vitest';

import { stripeWebhookVerifier } from '../src/stripe';
import { seedOffers, setup } from './helpers';

const secret = 'whsec_test_secret';
const signer = new Stripe('sk_test_signature_only');
const crypto = Stripe.createSubtleCryptoProvider();

function event(id: string, type: string, object: Record<string, unknown>) {
  return JSON.stringify({ id, object: 'event', type, api_version: '2026-01-01', created: 1, data: { object } });
}

async function signed(payload: string, withSecret = secret) {
  return signer.webhooks.generateTestHeaderStringAsync({ payload, secret: withSecret, cryptoProvider: crypto });
}

beforeEach(seedOffers);

describe('Stripe webhook', () => {
  async function paidFlow() {
    const ctx = setup({ webhooks: stripeWebhookVerifier(secret) });
    const { payment } = (
      await ctx.call('POST', '/payments', {
        token: 'uid:alice',
        body: { bookingType: 'transport', bookingId: 'transport-1', offerId: 'tr-1' },
      })
    ).body;
    return { ...ctx, payment };
  }

  it('rejects unsigned and wrongly signed events', async () => {
    const { call, payment } = await paidFlow();
    const body = event('evt_1', 'payment_intent.succeeded', { object: 'payment_intent', id: payment.stripeReference });
    expect((await call('POST', '/webhooks/stripe', { body })).status).toBe(400);
    const forged = await call('POST', '/webhooks/stripe', { body, headers: { 'stripe-signature': await signed(body, 'whsec_wrong') } });
    expect(forged.status).toBe(400);
    expect(forged.body.error).toBe('invalid_signature');
  });

  it('marks a payment paid from Stripe’s own state, once per event', async () => {
    const { call, stripe, payment } = await paidFlow();
    stripe.set(payment.stripeReference, { status: 'succeeded' });
    const body = event('evt_2', 'payment_intent.succeeded', { object: 'payment_intent', id: payment.stripeReference });
    const headers = { 'stripe-signature': await signed(body) };

    const before = stripe.retrievals;
    expect((await call('POST', '/webhooks/stripe', { body, headers })).body).toEqual({ received: true, duplicate: false });
    expect((await call('POST', '/webhooks/stripe', { body, headers })).body).toEqual({ received: true, duplicate: true });
    expect(stripe.retrievals - before).toBe(1);

    const stored = (await call('GET', `/payments/${payment.id}`, { token: 'uid:alice' })).body.payment;
    expect(stored.status).toBe('paid');
  });

  it('does not trust the event body: a fake "succeeded" for an unpaid intent changes nothing', async () => {
    const { call, payment } = await paidFlow();
    const body = event('evt_3', 'payment_intent.succeeded', { object: 'payment_intent', id: payment.stripeReference, status: 'succeeded' });
    await call('POST', '/webhooks/stripe', { body, headers: { 'stripe-signature': await signed(body) } });
    expect((await call('GET', `/payments/${payment.id}`, { token: 'uid:alice' })).body.payment.status).toBe('pending');
  });

  it('records partial and full refunds from charge events', async () => {
    const { call, stripe, payment } = await paidFlow();
    stripe.set(payment.stripeReference, { status: 'succeeded', amountRefunded: 2000 });
    const partial = event('evt_4', 'charge.refunded', { object: 'charge', id: 'ch_1', payment_intent: payment.stripeReference });
    await call('POST', '/webhooks/stripe', { body: partial, headers: { 'stripe-signature': await signed(partial) } });
    let stored = (await call('GET', `/payments/${payment.id}`, { token: 'uid:alice' })).body.payment;
    expect(stored).toMatchObject({ status: 'partiallyRefunded', amountRefundedMinor: 2000 });

    stripe.set(payment.stripeReference, { amountRefunded: 9500 });
    const full = event('evt_5', 'charge.refunded', { object: 'charge', id: 'ch_1', payment_intent: payment.stripeReference });
    await call('POST', '/webhooks/stripe', { body: full, headers: { 'stripe-signature': await signed(full) } });
    stored = (await call('GET', `/payments/${payment.id}`, { token: 'uid:alice' })).body.payment;
    expect(stored).toMatchObject({ status: 'refunded', amountRefundedMinor: 9500 });
  });

  it('records a cancellation', async () => {
    const { call, stripe, payment } = await paidFlow();
    stripe.set(payment.stripeReference, { status: 'canceled' });
    const body = event('evt_6', 'payment_intent.canceled', { object: 'payment_intent', id: payment.stripeReference });
    await call('POST', '/webhooks/stripe', { body, headers: { 'stripe-signature': await signed(body) } });
    expect((await call('GET', `/payments/${payment.id}`, { token: 'uid:alice' })).body.payment.status).toBe('cancelled');
  });

  it('acknowledges unrelated events', async () => {
    const { call } = await paidFlow();
    const body = event('evt_7', 'customer.created', { object: 'customer', id: 'cus_1' });
    expect((await call('POST', '/webhooks/stripe', { body, headers: { 'stripe-signature': await signed(body) } })).status).toBe(200);
  });
});
