import { env } from 'cloudflare:test';
import Stripe from 'stripe';
import { beforeEach, describe, expect, it } from 'vitest';

import { maxEmailAttempts, retryNotifications } from '../src/email';
import { expireHolds } from '../src/payments';
import { stripeWebhookVerifier } from '../src/stripe';
import { seedOffers, setup } from './helpers';

const alice = 'uid:alice';
const email = 'amina@example.com';
const transport = {
  bookingType: 'transport',
  bookingId: 'transport-1',
  offerId: 'tr-1',
  customerName: 'Amina',
  customerEmail: email,
  bookingReference: 'NMD-7KQ2XD',
};
const stay = {
  bookingType: 'stay',
  bookingId: 'airbnb-1',
  offerId: 'stay-1',
  checkIn: '2026-12-10',
  checkOut: '2026-12-13',
  customerName: 'Amina',
  customerEmail: email,
  bookingReference: 'NMD-STAY01',
};
const pack = {
  bookingType: 'pack',
  bookingId: 'trip-1',
  offerId: 'pack-lisbon',
  travelers: 3,
  customerName: 'Amina',
  customerEmail: email,
};

beforeEach(seedOffers);

async function pay(ctx: ReturnType<typeof setup>, body: Record<string, unknown>) {
  const { payment } = (await ctx.call('POST', '/payments', { token: alice, body })).body;
  ctx.stripe.set(payment.stripeReference, { status: 'succeeded', paymentMethod: 'card visa •••• 4242' });
  const checked = (await ctx.call('GET', `/payments/${payment.id}`, { token: alice })).body.payment;
  await ctx.settle();
  return checked;
}

describe('successful payment emails', () => {
  it('transport: route, departure, amount and references, to the signed-in user', async () => {
    const ctx = setup();
    const payment = await pay(ctx, transport);
    const mail = ctx.mailer.sent[0]!;
    expect(ctx.mailer.sent).toHaveLength(1);
    expect(mail.to).toBe(email);
    expect(mail.toName).toBe('Amina');
    expect(mail.subject).toBe('Payment confirmed – Tunis → Rome');
    for (const fact of ['NMD-7KQ2XD', 'Tunis → Rome', '15 Mar 2027, 08:10 UTC', '95.00 EUR', 'card visa •••• 4242', payment.id, payment.stripeReference]) {
      expect(mail.text).toContain(fact);
    }
    expect(mail.html).toContain('Your transport payment is confirmed');
  });

  it('accommodation: dates and nights', async () => {
    const ctx = setup();
    await pay(ctx, stay);
    const mail = ctx.mailer.sent[0]!;
    expect(mail.subject).toBe('Payment confirmed – Casa do Alecrim, 10 Dec 2026 – 13 Dec 2026');
    expect(mail.text).toContain('Nights: 3');
    expect(mail.text).toContain('Check-in: 10 Dec 2026');
    expect(mail.text).toContain('240.00 EUR');
    expect(mail.html).toContain('Your accommodation payment is confirmed');
  });

  it('travel pack: one email for the combined payment', async () => {
    const ctx = setup();
    await pay(ctx, pack);
    const mail = ctx.mailer.sent[0]!;
    expect(mail.subject).toBe('Payment confirmed – Lisbon city break for 3 travellers');
    expect(mail.text).toContain('Travellers: 3');
    expect(mail.text).toContain('1260.00 USD');
    expect(mail.html).toContain('Your travel pack payment is confirmed');
  });

  it('is sent once, however often Stripe or the app reports the payment', async () => {
    const secret = 'whsec_test_secret';
    const ctx = setup({ webhooks: stripeWebhookVerifier(secret) });
    const payment = await pay(ctx, transport);
    // The same success again: app re-checks and a Stripe webhook (sent twice).
    await ctx.call('GET', `/payments/${payment.id}`, { token: alice });
    const body = JSON.stringify({
      id: 'evt_paid',
      object: 'event',
      type: 'payment_intent.succeeded',
      data: { object: { object: 'payment_intent', id: payment.stripeReference } },
    });
    const signer = new Stripe('sk_test_signature_only');
    const header = await signer.webhooks.generateTestHeaderStringAsync({
      payload: body,
      secret,
      cryptoProvider: Stripe.createSubtleCryptoProvider(),
    });
    await ctx.call('POST', '/webhooks/stripe', { body, headers: { 'stripe-signature': header } });
    await ctx.call('POST', '/webhooks/stripe', { body, headers: { 'stripe-signature': header } });
    await ctx.settle();
    expect(ctx.mailer.sent).toHaveLength(1);
  });
});

describe('failure and cancellation emails', () => {
  it('a declined card emails the reason and how to retry', async () => {
    const ctx = setup();
    const { payment } = (await ctx.call('POST', '/payments', { token: alice, body: transport })).body;
    ctx.stripe.set(payment.stripeReference, { status: 'requires_payment_method', lastPaymentError: 'Your card was declined.' });
    await ctx.call('GET', `/payments/${payment.id}`, { token: alice });
    await ctx.settle();
    const mail = ctx.mailer.sent[0]!;
    expect(mail.subject).toBe('Payment failed – Tunis → Rome');
    expect(mail.text).toContain('Reason: Your card was declined.');
    expect(mail.text).toContain('You have not been charged.');
    expect(mail.text).toContain('tap Pay now');
  });

  it('cancelling a booking’s payment emails a cancellation', async () => {
    const ctx = setup();
    const { payment } = (await ctx.call('POST', '/payments', { token: alice, body: stay })).body;
    await ctx.call('POST', `/payments/${payment.id}/cancel`, { token: alice });
    await ctx.settle();
    expect(ctx.mailer.sent.map((m) => m.subject)).toEqual(['Booking cancelled – Casa do Alecrim, 10 Dec 2026 – 13 Dec 2026']);
  });

  it('an expired unpaid hold emails a cancellation', async () => {
    const ctx = setup();
    await ctx.call('POST', '/payments', { token: alice, body: transport });
    ctx.clock.advanceMinutes(31);
    await expireHolds(ctx.deps);
    await ctx.settle();
    expect(ctx.mailer.sent.map((m) => m.subject)).toEqual(['Booking cancelled – Tunis → Rome']);
  });

  it('changing a booking’s dates replaces its payment silently', async () => {
    const ctx = setup();
    await ctx.call('POST', '/payments', { token: alice, body: stay });
    await ctx.call('POST', '/payments', { token: alice, body: { ...stay, checkOut: '2026-12-12' } });
    await ctx.settle();
    expect(ctx.mailer.sent).toEqual([]);
  });
});

describe('recipients and delivery', () => {
  it('sends nothing to a user without an email (offline account)', async () => {
    const ctx = setup();
    await pay(ctx, { ...transport, customerEmail: undefined });
    expect(ctx.mailer.sent).toEqual([]);
  });

  it('refuses a malformed address', async () => {
    const ctx = setup();
    const result = await ctx.call('POST', '/payments', { token: alice, body: { ...transport, customerEmail: 'not an email' } });
    expect([result.status, result.body.error]).toEqual([400, 'invalid_field']);
  });

  it('escapes what the app sends inside the HTML', async () => {
    const ctx = setup();
    await pay(ctx, { ...transport, customerName: '<script>alert(1)</script>' });
    const mail = ctx.mailer.sent[0]!;
    expect(mail.html).not.toContain('<script>');
    expect(mail.html).toContain('&lt;script&gt;');
  });

  it('a Gmail failure is recorded, retried by the cron and shown to the app', async () => {
    const ctx = setup();
    ctx.mailer.fail = true;
    const payment = await pay(ctx, transport);
    let row = await env.DB.prepare('SELECT status, attempts, last_error FROM notifications').first<Record<string, unknown>>();
    expect(row).toMatchObject({ status: 'failed', attempts: 1 });
    expect(String(row!['last_error'])).toContain('535');
    expect((await ctx.call('GET', `/payments/${payment.id}`, { token: alice })).body.payment.emailStatus).toBe('failed');

    ctx.mailer.fail = false;
    expect(await retryNotifications(ctx.deps)).toBe(1);
    row = await env.DB.prepare('SELECT status, attempts FROM notifications').first<Record<string, unknown>>();
    expect(row).toMatchObject({ status: 'sent', attempts: 2 });
    expect(ctx.mailer.sent).toHaveLength(1);
    expect((await ctx.call('GET', `/payments/${payment.id}`, { token: alice })).body.payment.emailStatus).toBe('sent');
  });

  it('gives up after the last attempt', async () => {
    const ctx = setup();
    ctx.mailer.fail = true;
    await pay(ctx, transport);
    for (let i = 0; i < maxEmailAttempts + 2; i++) await retryNotifications(ctx.deps);
    const row = await env.DB.prepare('SELECT attempts FROM notifications').first<{ attempts: number }>();
    expect(row!.attempts).toBe(maxEmailAttempts);
  });

  it('without the Gmail App Password, payments work and no email is queued', async () => {
    const ctx = setup({ mailer: undefined });
    await pay(ctx, transport);
    expect(await env.DB.prepare('SELECT COUNT(*) AS n FROM notifications').first<{ n: number }>()).toEqual({ n: 0 });
  });
});
