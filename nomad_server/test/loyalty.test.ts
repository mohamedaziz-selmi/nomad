// Nomad Rewards, end to end through the Worker's real routes and D1.
// MOCKED: Stripe is the in-memory FakeStripe (no network). Real Stripe Test
// Mode is exercised separately by scripts/stripe-e2e.mjs.
import Stripe from 'stripe';
import { env } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';

import { settleLoyalty } from '../src/loyalty';
import { expireHolds, syncPayment, type PaymentRow } from '../src/payments';
import { stripeWebhookVerifier } from '../src/stripe';
import { seedOffers, setup } from './helpers';

const alice = 'uid:alice';
const bob = 'uid:bob';

beforeEach(async () => {
  await seedOffers();
  await env.DB.batch([
    env.DB.prepare(`UPDATE loyalty_rewards SET active = 1, expires_at = NULL`),
    env.DB.prepare(`UPDATE loyalty_challenges SET active = 0, starts_at = NULL, ends_at = NULL WHERE kind = 'campaign'`),
  ]);
});

/** Points put straight into a wallet (as an earlier bonus would have). */
async function grant(uid: string, points: number, account = '') {
  const now = new Date().toISOString();
  await env.DB.batch([
    env.DB.prepare(
      `INSERT OR IGNORE INTO loyalty_wallets (firebase_uid, account_id, available_points, lifetime_points, reserved_points, created_at, updated_at)
       VALUES (?1, ?2, 0, 0, 0, ?3, ?3)`,
    ).bind(uid, account, now),
    env.DB.prepare(
      `INSERT INTO loyalty_transactions (id, firebase_uid, account_id, type, points, idempotency_key, description, created_at)
       VALUES (?1, ?2, ?3, 'BONUS', ?4, ?1, 'test grant', ?5)`,
    ).bind(`grant-${uid}-${account}-${points}-${Math.random()}`, uid, account, points, now),
    env.DB.prepare(
      `UPDATE loyalty_wallets SET available_points = available_points + ?3, lifetime_points = lifetime_points + ?3
       WHERE firebase_uid = ?1 AND account_id = ?2`,
    ).bind(uid, account, points),
  ]);
}

const pack = (bookingId = 'trip-1', extra: Record<string, unknown> = {}) => ({
  bookingType: 'pack',
  bookingId,
  offerId: 'pack-lisbon',
  travelers: 1,
  ...extra,
});

function rewards() {
  const ctx = setup();
  const wallet = async (token = alice, account = '') =>
    (await ctx.call('GET', `/loyalty/wallet?account=${account}`, { token })).body;
  const history = async (token = alice) => (await ctx.call('GET', '/loyalty/transactions', { token })).body.transactions as any[];
  const pay = async (body: Record<string, unknown>, token = alice) => ctx.call('POST', '/payments', { token, body });
  /** Stripe says the PaymentSheet went through (mocked), and the server re-reads it. */
  const succeed = async (paymentId: string, token = alice) => {
    const p = (await ctx.call('GET', `/payments/${paymentId}`, { token })).body.payment;
    ctx.stripe.set(p.stripeReference, { status: 'succeeded' });
    return (await ctx.call('GET', `/payments/${paymentId}`, { token })).body.payment;
  };
  const row = async (id: string) => (await env.DB.prepare('SELECT * FROM payments WHERE id = ?').bind(id).first<PaymentRow>())!;
  /** A refund as Stripe reports it (mocked), applied the way the webhook does. */
  const refund = async (id: string, amountMinor: number) => {
    const current = await row(id);
    ctx.stripe.set(current.stripe_payment_intent!, { amountRefunded: amountMinor });
    await syncPayment(ctx.deps, current);
  };
  return { ...ctx, wallet, history, pay, succeed, row, refund };
}

describe('Nomad Rewards · wallet and ranks', () => {
  it('a new user starts at zero, Explorer, 1000 points from Adventurer', async () => {
    const { wallet, call } = rewards();
    expect(await wallet()).toMatchObject({
      availablePoints: 0,
      lifetimePoints: 0,
      reservedPoints: 0,
      tier: { id: 'explorer', name: 'Explorer', minLifetimePoints: 0 },
      nextTier: { id: 'adventurer', minLifetimePoints: 1000 },
      pointsToNextTier: 1000,
      progress: 0,
      rewardsAvailable: 0,
    });
    const tiers = (await call('GET', '/loyalty/tiers', { token: alice })).body.tiers;
    expect(tiers.map((t: { name: string }) => t.name)).toEqual(['Explorer', 'Adventurer', 'Globetrotter', 'Nomad Elite']);
    expect((await call('GET', '/loyalty/wallet', {})).status).toBe(401);
  });

  it('wallets belong to the verified install and the local account: nobody reads another’s points', async () => {
    const { wallet } = rewards();
    await grant('alice', 1500, 'amina');
    expect((await wallet(alice, 'amina')).availablePoints).toBe(1500);
    expect((await wallet(alice, 'other-account')).availablePoints).toBe(0);
    // Another install sending the same account label gets its own, empty wallet.
    expect((await wallet(bob, 'amina')).availablePoints).toBe(0);
  });

  it('rank follows lifetime points; spending does not lower it', async () => {
    const { wallet } = rewards();
    await grant('alice', 3200);
    await env.DB.prepare(`UPDATE loyalty_wallets SET available_points = 100 WHERE firebase_uid = 'alice'`).run();
    expect(await wallet()).toMatchObject({
      availablePoints: 100,
      lifetimePoints: 3200,
      tier: { name: 'Globetrotter' },
      nextTier: { name: 'Nomad Elite' },
      pointsToNextTier: 2800,
    });
    expect((await wallet()).progress).toBeCloseTo(200 / 3000);
  });
});

describe('Nomad Rewards · earning (mocked Stripe)', () => {
  it('a travel pack earns once paid: points from what Stripe charged, plus the welcome and first-pack bonuses', async () => {
    const { pay, succeed, wallet, history } = rewards();
    const { payment } = (await pay(pack())).body;
    expect((await wallet()).lifetimePoints).toBe(0);
    await succeed(payment.id);
    // 420.00 USD paid, 2 points per USD = 840, + welcome 100 + first pack 50.
    expect(await wallet()).toMatchObject({ availablePoints: 990, lifetimePoints: 990, tier: { name: 'Explorer' } });
    const types = (await history()).map((t) => [t.type, t.points, t.description]);
    expect(types).toEqual(
      expect.arrayContaining([
        ['EARN', 840, 'Travel pack booking'],
        ['BONUS', 100, 'Welcome to Nomad Rewards'],
        ['BONUS', 50, 'First travel pack'],
      ]),
    );
  });

  it('transport earns only after the journey; a stay only after check-out', async () => {
    const ctx = rewards();
    const transport = (await ctx.pay({ bookingType: 'transport', bookingId: 'tr-booking', offerId: 'tr-1' })).body.payment;
    const stay = (
      await ctx.pay({ bookingType: 'stay', bookingId: 'stay-booking', offerId: 'stay-1', checkIn: '2026-12-10', checkOut: '2026-12-12' })
    ).body.payment;
    await ctx.succeed(transport.id);
    await ctx.succeed(stay.id);
    expect(await settleLoyalty(ctx.deps)).toBe(0);
    expect((await ctx.wallet()).lifetimePoints).toBe(0);

    // Paid but not complete: shown as on the way, not spendable.
    expect(await ctx.wallet()).toMatchObject({ availablePoints: 0, pendingPoints: 47 + 160, pendingBookings: 2 });

    ctx.clock.time = new Date('2026-12-12T09:00:00Z'); // check-out day
    expect(await settleLoyalty(ctx.deps)).toBe(1);
    // 160.00 EUR, 1 point per EUR = 160, + welcome 100 + first stay 50.
    expect((await ctx.wallet()).lifetimePoints).toBe(310);

    ctx.clock.time = new Date('2027-03-15T12:00:00Z'); // after the flight
    expect(await settleLoyalty(ctx.deps)).toBe(1);
    // 95.00 EUR, 1 point per 2 EUR = 47, + first journey 50.
    expect(await ctx.wallet()).toMatchObject({ lifetimePoints: 407, pendingPoints: 0, pendingBookings: 0 });

    // The cron running again changes nothing.
    expect(await settleLoyalty(ctx.deps)).toBe(0);
    expect((await ctx.wallet()).lifetimePoints).toBe(407);
  });

  it('reaching a new rank', async () => {
    const { pay, succeed, wallet } = rewards();
    await grant('alice', 900);
    expect((await wallet()).tier.name).toBe('Explorer');
    await succeed((await pay(pack())).body.payment.id);
    expect(await wallet()).toMatchObject({ lifetimePoints: 1890, tier: { name: 'Adventurer' }, nextTier: { name: 'Globetrotter' } });
  });

  it('a duplicate or retried Stripe webhook never credits twice', async () => {
    const ctx = setup({ webhooks: stripeWebhookVerifier('whsec_test') });
    const signer = new Stripe('sk_test_signature_only');
    const sign = (payload: string) =>
      signer.webhooks.generateTestHeaderStringAsync({ payload, secret: 'whsec_test', cryptoProvider: Stripe.createSubtleCryptoProvider() });
    const { payment } = (await ctx.call('POST', '/payments', { token: alice, body: pack() })).body;
    ctx.stripe.set(payment.stripeReference, { status: 'succeeded' });
    for (const id of ['evt_a', 'evt_a', 'evt_b']) {
      const body = JSON.stringify({
        id,
        object: 'event',
        type: 'payment_intent.succeeded',
        api_version: '2026-01-01',
        created: 1,
        data: { object: { object: 'payment_intent', id: payment.stripeReference } },
      });
      expect((await ctx.call('POST', '/webhooks/stripe', { body, headers: { 'stripe-signature': await sign(body) } })).status).toBe(200);
    }
    await settleLoyalty(ctx.deps);
    const earned = await env.DB.prepare(`SELECT COUNT(*) AS n FROM loyalty_transactions WHERE type = 'EARN'`).first<{ n: number }>();
    expect(earned?.n).toBe(1);
  });

  it('a running double-points campaign doubles; an ended one does not', async () => {
    const { pay, succeed, history } = rewards();
    await env.DB.prepare(
      `UPDATE loyalty_challenges SET active = 1, starts_at = '2026-01-01T00:00:00Z', ends_at = '2026-11-30T00:00:00Z' WHERE id = 'double-points'`,
    ).run();
    await succeed((await pay(pack('ended'))).body.payment.id);
    expect((await history()).find((t) => t.type === 'EARN').points).toBe(840);

    await env.DB.prepare(`UPDATE loyalty_challenges SET ends_at = '2027-01-31T00:00:00Z' WHERE id = 'double-points'`).run();
    await succeed((await pay(pack('running'))).body.payment.id);
    const earns = (await history()).filter((t) => t.type === 'EARN').map((t) => t.points);
    expect(earns).toContain(1680);
  });

  it('booking estimate (display only)', async () => {
    const { call } = rewards();
    const estimate = await call('GET', '/loyalty/booking-estimate?bookingType=stay&amountMinor=16000&currency=EUR', { token: alice });
    expect(estimate.body).toEqual({ points: 160, multiplier: 1 });
    expect((await call('GET', '/loyalty/booking-estimate?bookingType=boat&amountMinor=1&currency=EUR', { token: alice })).status).toBe(400);
  });
});

describe('Nomad Rewards · redeeming at checkout (mocked Stripe)', () => {
  it('the server prices the discount; Stripe is asked for the discounted amount; points are spent on success', async () => {
    const ctx = rewards();
    await grant('alice', 1200);
    const preview = (await ctx.call('POST', '/loyalty/validate-redemption', { token: alice, body: pack('trip-1', { rewardId: 'discount-5' }) })).body;
    expect(preview).toMatchObject({
      currency: 'USD',
      listAmountMinor: 42000,
      discountMinor: 2100,
      payableMinor: 39900,
      pointsCost: 1000,
      pointsEstimate: 798,
      availablePoints: 1200,
      availableAfter: 200,
    });
    expect(preview.rewards.find((r: { id: string }) => r.id === 'discount-10')).toMatchObject({ eligible: false, pointsShort: 800 });

    const created = (await ctx.pay(pack('trip-1', { rewardId: 'discount-5' }))).body.payment;
    expect(created).toMatchObject({ amountMinor: 39900, listAmountMinor: 42000, discountMinor: 2100 });
    expect(ctx.stripe.intents.get(created.stripeReference)!.amount).toBe(39900);
    expect(await ctx.wallet()).toMatchObject({ availablePoints: 200, reservedPoints: 1000 });

    await ctx.succeed(created.id);
    // Spent: 1000. Earned on 399.00 USD = 798, + welcome 100 + first pack 50.
    expect(await ctx.wallet()).toMatchObject({ availablePoints: 200 + 948, reservedPoints: 0, lifetimePoints: 1200 + 948 });
    expect((await ctx.history()).find((t) => t.type === 'REDEEM')).toMatchObject({ points: -1000, paymentId: created.id });
  });

  it('a failed card keeps the points held while it can be retried; they come back when the hold expires', async () => {
    const ctx = rewards();
    await grant('alice', 1000);
    const created = (await ctx.pay(pack('trip-1', { rewardId: 'discount-5' }))).body.payment;
    ctx.stripe.set(created.stripeReference, { status: 'requires_payment_method', lastPaymentError: 'card_declined' });
    expect((await ctx.call('GET', `/payments/${created.id}`, { token: alice })).body.payment.status).toBe('failed');
    expect(await ctx.wallet()).toMatchObject({ availablePoints: 0, reservedPoints: 1000 });

    ctx.clock.advanceMinutes(31);
    await expireHolds(ctx.deps);
    expect(await ctx.wallet()).toMatchObject({ availablePoints: 1000, reservedPoints: 0 });
    expect((await ctx.history()).some((t) => t.type === 'REDEEM')).toBe(false);
  });

  it('cancelling the checkout gives the points back', async () => {
    const ctx = rewards();
    await grant('alice', 1000);
    const created = (await ctx.pay(pack('trip-1', { rewardId: 'discount-5' }))).body.payment;
    await ctx.call('POST', `/payments/${created.id}/cancel`, { token: alice });
    expect(await ctx.wallet()).toMatchObject({ availablePoints: 1000, reservedPoints: 0 });
  });

  it('changing the reward replaces the checkout without losing points', async () => {
    const ctx = rewards();
    await grant('alice', 2500);
    await ctx.pay(pack('trip-1', { rewardId: 'discount-5' }));
    expect((await ctx.wallet()).availablePoints).toBe(1500);
    const again = (await ctx.pay(pack('trip-1', { rewardId: 'discount-10' }))).body.payment;
    expect(again.discountMinor).toBe(4200);
    expect(await ctx.wallet()).toMatchObject({ availablePoints: 500, reservedPoints: 2000 });
    const without = (await ctx.pay(pack('trip-1'))).body.payment;
    expect(without.discountMinor).toBe(0);
    expect(await ctx.wallet()).toMatchObject({ availablePoints: 2500, reservedPoints: 0 });
  });

  it('two simultaneous redemptions of the same points: only one succeeds', async () => {
    const ctx = rewards();
    await grant('alice', 1000);
    const [a, b] = await Promise.all([
      ctx.pay(pack('trip-a', { rewardId: 'discount-5' })),
      ctx.pay(pack('trip-b', { rewardId: 'discount-5' })),
    ]);
    expect([a.status, b.status].sort()).toEqual([201, 409]);
    expect([a, b].find((r) => r.status === 409)!.body.error).toBe('reward_not_enough_points');
    expect(await ctx.wallet()).toMatchObject({ availablePoints: 0, reservedPoints: 1000 });
  });

  it('refuses more points than available, expired rewards, and amounts the app makes up', async () => {
    const ctx = rewards();
    await grant('alice', 500);
    expect((await ctx.pay(pack('trip-1', { rewardId: 'discount-5' }))).body.error).toBe('reward_not_enough_points');
    await grant('alice', 5000);
    await env.DB.prepare(`UPDATE loyalty_rewards SET expires_at = '2026-11-01T00:00:00Z' WHERE id = 'discount-5'`).run();
    const expired = await ctx.pay(pack('trip-1', { rewardId: 'discount-5' }));
    expect(expired).toMatchObject({ status: 409, body: { error: 'reward_expired' } });
    // A price or discount sent by the app is ignored: the catalogue decides.
    const sneaky = (await ctx.pay(pack('trip-2', { rewardId: 'discount-10', amountMinor: 1, discountMinor: 41999 }))).body.payment;
    expect(sneaky).toMatchObject({ listAmountMinor: 42000, discountMinor: 4200, amountMinor: 37800 });
    expect((await ctx.pay(pack('trip-3', { rewardId: 'no-such-reward' }))).status).toBe(404);
  });

  it('a discount never takes the payment below Stripe’s minimum', async () => {
    const ctx = rewards();
    await grant('alice', 1000);
    await env.DB.prepare(
      `INSERT INTO loyalty_rewards (id, name, points_required, discount_type, discount_value) VALUES ('huge', 'Huge', 100, 'fixed', 5000)`,
    ).run();
    const created = (await ctx.pay(pack('trip-1', { rewardId: 'huge' }))).body.payment;
    expect(created).toMatchObject({ amountMinor: 50, discountMinor: 41950 });
  });
});

describe('Nomad Rewards · refunds (mocked Stripe)', () => {
  it('a full refund reverses the points earned and gives back the points spent', async () => {
    const ctx = rewards();
    await grant('alice', 1000);
    const created = (await ctx.pay(pack('trip-1', { rewardId: 'discount-5' }))).body.payment;
    await ctx.succeed(created.id);
    expect((await ctx.wallet()).availablePoints).toBe(948);

    await ctx.refund(created.id, 39900);
    await ctx.refund(created.id, 39900); // the same refund reported twice
    // Earned 798 reversed (bonuses for completing the booking stay), 1000 spent returned.
    expect(await ctx.wallet()).toMatchObject({ availablePoints: 948 - 798 + 1000, lifetimePoints: 1000 + 150, reservedPoints: 0 });
    const types = (await ctx.history()).map((t) => t.type);
    expect(types.filter((t) => t === 'REFUND_REVERSAL')).toHaveLength(1);
    expect(types.filter((t) => t === 'REDEEM_RETURN')).toHaveLength(1);
  });

  it('a partial refund reverses its share; the points spent stay spent', async () => {
    const ctx = rewards();
    const created = (await ctx.pay(pack())).body.payment;
    await ctx.succeed(created.id);
    expect((await ctx.wallet()).lifetimePoints).toBe(990);
    await ctx.refund(created.id, 10500); // a quarter
    expect((await ctx.wallet()).lifetimePoints).toBe(990 - 210);
    await ctx.refund(created.id, 21000); // half in total
    expect((await ctx.wallet()).lifetimePoints).toBe(990 - 420);
    expect((await ctx.history()).filter((t) => t.type === 'REFUND_REVERSAL').map((t) => t.points)).toEqual([-210, -210]);
  });

  it('a booking refunded before it completes never earns', async () => {
    const ctx = rewards();
    const stay = (
      await ctx.pay({ bookingType: 'stay', bookingId: 's', offerId: 'stay-1', checkIn: '2026-12-10', checkOut: '2026-12-12' })
    ).body.payment;
    await ctx.succeed(stay.id);
    await ctx.refund(stay.id, 16000);
    ctx.clock.time = new Date('2026-12-13T09:00:00Z');
    expect(await settleLoyalty(ctx.deps)).toBe(0);
    expect((await ctx.wallet()).lifetimePoints).toBe(0);
  });
});

describe('Nomad Rewards · achievements and challenges', () => {
  it('lists achievements with progress and completion', async () => {
    const { pay, succeed, call } = rewards();
    await succeed((await pay(pack())).body.payment.id);
    const list = (await call('GET', '/loyalty/achievements', { token: alice })).body.achievements;
    expect(list.find((a: { id: string }) => a.id === 'welcome')).toMatchObject({ completed: true, current: 1, target: 1 });
    expect(list.find((a: { id: string }) => a.id === 'three-trips')).toMatchObject({ completed: false, current: 1, target: 3 });
    expect(list.find((a: { id: string }) => a.id === 'all-categories')).toMatchObject({ current: 1, target: 3 });
  });

  it('challenges count only inside their dates; campaigns show while running', async () => {
    const { pay, succeed, call, wallet } = rewards();
    await env.DB.prepare(
      `INSERT INTO loyalty_challenges (id, title, kind, metric, target, reward_points, starts_at, ends_at)
       VALUES ('winter-pack', 'Winter pack', 'challenge', 'pack', 1, 300, '2026-11-15T00:00:00Z', '2027-02-28T00:00:00Z')`,
    ).run();
    await env.DB.prepare(`UPDATE loyalty_challenges SET active = 1, ends_at = '2027-01-31T00:00:00Z' WHERE id = 'double-points'`).run();
    const body = (await call('GET', '/loyalty/challenges', { token: alice })).body;
    expect(body.challenges.map((c: { id: string }) => c.id)).toContain('winter-pack');
    expect(body.campaigns).toEqual([expect.objectContaining({ id: 'double-points', multiplier: 2 })]);

    await succeed((await pay(pack())).body.payment.id);
    // 840 × 2 (campaign) + welcome 100 + first pack 50 + winter challenge 300.
    expect((await wallet()).lifetimePoints).toBe(1680 + 450);
  });
});
