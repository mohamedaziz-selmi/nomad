import { env } from 'cloudflare:test';
import Stripe from 'stripe';
import { beforeEach, describe, expect, it } from 'vitest';

import { stripeWebhookVerifier } from '../src/stripe';
import { seedOffers, setup } from './helpers';

const admin = 'uid:boss';
const alice = 'uid:alice';
const bob = 'uid:bob';

beforeEach(async () => {
  await seedOffers();
  await env.DB.prepare(`INSERT INTO admins (firebase_uid, note) VALUES ('boss', 'test admin')`).run();
});

/** Three payments: Alice's paid flight, Bob's pending stay, Alice's paid pack. */
async function sample(ctx: ReturnType<typeof setup>) {
  const flight = (await ctx.call('POST', '/payments', {
    token: alice,
    body: { bookingType: 'transport', bookingId: 'transport-1', offerId: 'tr-1', customerName: 'Amina' },
  })).body.payment;
  ctx.stripe.set(flight.stripeReference, { status: 'succeeded', paymentMethod: 'card visa •••• 4242' });
  await ctx.call('GET', `/payments/${flight.id}`, { token: alice });

  ctx.clock.advanceMinutes(1);
  const stay = (await ctx.call('POST', '/payments', {
    token: bob,
    body: { bookingType: 'stay', bookingId: 'airbnb-1', offerId: 'stay-1', checkIn: '2026-12-10', checkOut: '2026-12-13', customerName: 'Bilel' },
  })).body.payment;

  ctx.clock.advanceMinutes(1);
  const pack = (await ctx.call('POST', '/payments', {
    token: alice,
    body: { bookingType: 'pack', bookingId: 'trip-1', offerId: 'pack-lisbon', travelers: 2, customerName: 'Amina' },
  })).body.payment;
  ctx.stripe.set(pack.stripeReference, { status: 'succeeded' });
  await ctx.call('GET', `/payments/${pack.id}`, { token: alice });
  return { flight, stay, pack };
}

describe('admin access', () => {
  it('is decided by the server’s admins table, not by the app', async () => {
    const ctx = setup();
    expect((await ctx.call('GET', '/admin/payments')).status).toBe(401);
    const denied = await ctx.call('GET', '/admin/payments', { token: alice });
    expect([denied.status, denied.body.error]).toEqual([403, 'not_admin']);
    expect((await ctx.call('GET', '/admin/payments/stats', { token: alice })).status).toBe(403);
    expect((await ctx.call('GET', '/admin/payments', { token: admin })).status).toBe(200);
  });

  it('tells any signed-in caller their uid, so an admin can be registered', async () => {
    const ctx = setup();
    expect((await ctx.call('GET', '/admin/me', { token: alice })).body).toEqual({ uid: 'alice', anonymous: true, admin: false });
    expect((await ctx.call('GET', '/admin/me', { token: admin })).body.admin).toBe(true);
  });

  it('refuses refunds from non-admins', async () => {
    const ctx = setup();
    const { flight } = await sample(ctx);
    const result = await ctx.call('POST', `/admin/payments/${flight.id}/refunds`, { token: alice, body: { requestId: 'req-00001' } });
    expect(result.status).toBe(403);
    expect(ctx.stripe.refunds.size).toBe(0);
  });
});

describe('statistics', () => {
  it('counts every status and nets refunds out of revenue, per currency', async () => {
    const ctx = setup();
    const { flight } = await sample(ctx);
    await ctx.call('POST', `/admin/payments/${flight.id}/refunds`, { token: admin, body: { requestId: 'req-00001', amountMinor: 2000 } });

    const stats = (await ctx.call('GET', '/admin/payments/stats', { token: admin })).body;
    expect(stats.counts).toMatchObject({ paid: 1, partiallyRefunded: 1, pending: 1, failed: 0, refunded: 0 });
    expect(stats.total).toBe(3);
    expect(stats.currencies).toEqual([
      { currency: 'EUR', currencyExponent: 2, revenueMinor: 7500, refundedMinor: 2000 },
      { currency: 'USD', currencyExponent: 2, revenueMinor: 84000, refundedMinor: 0 },
    ]);
  });
});

describe('transactions list', () => {
  it('searches, filters, sorts and paginates real payment rows', async () => {
    const ctx = setup();
    const { flight, stay, pack } = await sample(ctx);
    const ids = async (query: string) =>
      (await ctx.call('GET', `/admin/payments${query}`, { token: admin })).body.items.map((p: { id: string }) => p.id);

    expect(await ids('')).toEqual([pack.id, stay.id, flight.id]);
    expect(await ids('?sort=oldest')).toEqual([flight.id, stay.id, pack.id]);
    expect(await ids('?sort=amount_desc')).toEqual([pack.id, stay.id, flight.id]);
    expect(await ids(`?q=${flight.stripeReference}`)).toEqual([flight.id]);
    expect(await ids('?q=bilel')).toEqual([stay.id]);
    expect(await ids('?q=Lisbon%20city')).toEqual([pack.id]);
    expect(await ids('?q=transport-1')).toEqual([flight.id]);
    expect(await ids('?status=paid&type=transport,pack')).toEqual([pack.id, flight.id]);
    expect(await ids('?status=pending')).toEqual([stay.id]);
    expect(await ids('?min=100&max=300')).toEqual([stay.id]);
    expect(await ids('?from=2026-12-02')).toEqual([]);
    expect(await ids('?from=2026-12-01&to=2026-12-01')).toHaveLength(3);

    const first = (await ctx.call('GET', '/admin/payments?pageSize=2', { token: admin })).body;
    expect([first.total, first.items.length, first.page]).toEqual([3, 2, 1]);
    const second = (await ctx.call('GET', '/admin/payments?pageSize=2&page=2', { token: admin })).body;
    expect(second.items.map((p: { id: string }) => p.id)).toEqual([flight.id]);

    const row = first.items[0];
    expect(row).toMatchObject({ customerName: 'Amina', offerTitle: 'Lisbon city break', bookingType: 'pack', bookingId: 'trip-1' });
  });

  it('rejects malformed filters', async () => {
    const ctx = setup();
    for (const query of ['?status=bogus', '?type=car', '?from=01/12/2026', '?min=-1', '?min=5&max=1', '?sort=random']) {
      expect((await ctx.call('GET', `/admin/payments${query}`, { token: admin })).status).toBe(400);
    }
  });
});

describe('refunds', () => {
  it('partial then full refund: amounts checked, history and audit kept', async () => {
    const ctx = setup();
    const { flight } = await sample(ctx);

    const partial = await ctx.call('POST', `/admin/payments/${flight.id}/refunds`, {
      token: admin,
      body: { requestId: 'req-00001', amountMinor: 2000, note: 'late departure' },
    });
    expect(partial.body.payment).toMatchObject({ status: 'partiallyRefunded', amountRefundedMinor: 2000, refundableMinor: 7500 });

    const tooMuch = await ctx.call('POST', `/admin/payments/${flight.id}/refunds`, {
      token: admin,
      body: { requestId: 'req-00002', amountMinor: 7501 },
    });
    expect([tooMuch.status, tooMuch.body.error]).toEqual([422, 'amount_exceeds_refundable']);

    const rest = await ctx.call('POST', `/admin/payments/${flight.id}/refunds`, { token: admin, body: { requestId: 'req-00003' } });
    const detail = rest.body.payment;
    expect(detail).toMatchObject({ status: 'refunded', amountRefundedMinor: 9500, refundableMinor: 0 });
    expect(detail.refunds.map((r: { amountMinor: number }) => r.amountMinor).sort()).toEqual([2000, 7500]);
    expect(detail.refunds.every((r: { requestedBy: string }) => r.requestedBy === 'boss')).toBe(true);
    expect(detail.history.map((h: { action: string }) => h.action)).toEqual([
      'refund_created',
      'refund_requested',
      'refund_created',
      'refund_requested',
    ]);

    const again = await ctx.call('POST', `/admin/payments/${flight.id}/refunds`, { token: admin, body: { requestId: 'req-00004' } });
    expect([again.status, again.body.error]).toEqual([409, 'not_refundable']);
  });

  it('a retried request reuses the same Stripe refund', async () => {
    const ctx = setup();
    const { flight } = await sample(ctx);
    const body = { requestId: 'req-same-1', amountMinor: 1000 };
    await ctx.call('POST', `/admin/payments/${flight.id}/refunds`, { token: admin, body });
    await ctx.call('POST', `/admin/payments/${flight.id}/refunds`, { token: admin, body });
    expect(ctx.stripe.refunds.size).toBe(1);
    const detail = (await ctx.call('GET', `/admin/payments/${flight.id}`, { token: admin })).body.payment;
    expect(detail.amountRefundedMinor).toBe(1000);
  });

  it('cannot refund an unpaid payment, and records a Stripe refusal', async () => {
    const ctx = setup();
    const { stay, flight } = await sample(ctx);
    const unpaid = await ctx.call('POST', `/admin/payments/${stay.id}/refunds`, { token: admin, body: { requestId: 'req-00001' } });
    expect(unpaid.body.error).toBe('not_refundable');

    ctx.stripe.failRefund = true;
    const refused = await ctx.call('POST', `/admin/payments/${flight.id}/refunds`, { token: admin, body: { requestId: 'req-00002' } });
    expect([refused.status, refused.body.error]).toEqual([502, 'refund_failed']);
    const detail = (await ctx.call('GET', `/admin/payments/${flight.id}`, { token: admin })).body.payment;
    expect(detail.status).toBe('paid');
    expect(detail.history[0].action).toBe('refund_failed');
  });

  it('refunds made in the Stripe Dashboard arrive by webhook, once', async () => {
    const secret = 'whsec_test_secret';
    const ctx = setup({ webhooks: stripeWebhookVerifier(secret) });
    const { pack } = await sample(ctx);
    // Someone refunds in the Stripe Dashboard: no NOMAD admin involved.
    const refund = await ctx.stripe.createRefund({
      intentId: pack.stripeReference,
      amountMinor: 42000,
      reason: 'requested_by_customer',
      idempotencyKey: 'dashboard-1',
    });
    const payload = JSON.stringify({
      id: 'evt_refund_1',
      object: 'event',
      type: 'refund.created',
      data: { object: { object: 'refund', id: refund.id, payment_intent: pack.stripeReference } },
    });
    const signer = new Stripe('sk_test_signature_only');
    const header = await signer.webhooks.generateTestHeaderStringAsync({
      payload,
      secret,
      cryptoProvider: Stripe.createSubtleCryptoProvider(),
    });
    for (let i = 0; i < 2; i++) {
      await ctx.call('POST', '/webhooks/stripe', { body: payload, headers: { 'stripe-signature': header } });
    }
    const detail = (await ctx.call('GET', `/admin/payments/${pack.id}`, { token: admin })).body.payment;
    expect(detail.status).toBe('partiallyRefunded');
    expect(detail.refunds).toEqual([expect.objectContaining({ id: refund.id, amountMinor: 42000, requestedBy: null })]);
  });
});
