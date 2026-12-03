/**
 * Nomad Rewards: loyalty points, ranks, rewards and achievements.
 *
 * Accounting rules
 *   - Every wallet change is one ledger row (loyalty_transactions) and the
 *     wallet update, in one D1 batch (a transaction). The ledger row's unique
 *     idempotency_key makes each award, reversal or redemption happen once:
 *     webhook retries, out-of-order events and repeated cron runs are no-ops.
 *   - Points are earned from what Stripe actually charged, never from what the
 *     app says, and only when the booking is complete: transport after it
 *     arrives, a stay after check-out, a pack once paid.
 *   - Rank follows lifetime points; spending never lowers it.
 *   - A discount is priced here and reserved with the payment; the points are
 *     spent when Stripe confirms the payment, and given back when it is
 *     cancelled, expires or is fully refunded.
 */
import type { Caller } from './auth';
import type { Deps } from './deps';
import { HttpError, optionalString } from './http';
import type { PaymentRow } from './payments';
import { currencyExponent, isoDay, type BookingType } from './pricing';

// ---------------------------------------------------------------- types

export interface WalletKey {
  uid: string;
  account: string;
}

interface WalletRow {
  firebase_uid: string;
  account_id: string;
  available_points: number;
  lifetime_points: number;
  reserved_points: number;
}

interface TierRow {
  id: string;
  name: string;
  min_lifetime_points: number;
  benefits: string;
  badge: string;
  sort: number;
}

export interface RewardRow {
  id: string;
  name: string;
  description: string;
  points_required: number;
  discount_type: 'percent' | 'fixed';
  discount_value: number;
  max_discount: number | null;
  min_booking_amount: number | null;
  eligible_booking_types: string;
  active: number;
  expires_at: string | null;
  sort: number;
}

interface RedemptionRow {
  id: string;
  firebase_uid: string;
  account_id: string;
  reward_id: string;
  payment_id: string | null;
  booking_type: BookingType;
  booking_id: string;
  points: number;
  discount_minor: number;
  currency: string;
  status: 'RESERVED' | 'REDEEMED' | 'RELEASED' | 'RETURNED';
}

interface ChallengeRow {
  id: string;
  title: string;
  description: string;
  kind: 'achievement' | 'welcome' | 'challenge' | 'campaign' | 'referral' | 'birthday';
  metric: 'bookings' | 'transport' | 'stay' | 'pack' | 'categories' | null;
  target: number | null;
  reward_points: number;
  multiplier: number | null;
  booking_type: BookingType | null;
  starts_at: string | null;
  ends_at: string | null;
  active: number;
  badge: string;
  sort: number;
}

const typeLabels: Record<BookingType, string> = { transport: 'Transport', stay: 'Stay', pack: 'Travel pack' };

// ---------------------------------------------------------------- wallet identity

/**
 * The caller's wallet: their verified Firebase identity plus the local NOMAD
 * account on that install (a label the app sends; '' when none). Another
 * install can never reach it, whatever account label it sends.
 */
export function walletKey(caller: Caller, account: unknown): WalletKey {
  if (account !== undefined && account !== null && (typeof account !== 'string' || !/^[\w.:@-]{0,128}$/.test(account))) {
    throw new HttpError(400, 'invalid_field', 'account is invalid');
  }
  return { uid: caller.uid, account: (account as string | undefined | null) ?? '' };
}

export const paymentWallet = (row: Pick<PaymentRow, 'firebase_uid' | 'local_user_id'>): WalletKey => ({
  uid: row.firebase_uid,
  account: row.local_user_id ?? '',
});

const randomId = (prefix: string) => {
  const bytes = crypto.getRandomValues(new Uint8Array(12));
  return `${prefix}_${[...bytes].map((b) => b.toString(16).padStart(2, '0')).join('')}`;
};

function ensureWallet(deps: Deps, key: WalletKey, now: string) {
  return deps.db
    .prepare(
      `INSERT OR IGNORE INTO loyalty_wallets (firebase_uid, account_id, available_points, lifetime_points, reserved_points, created_at, updated_at)
       VALUES (?1, ?2, 0, 0, 0, ?3, ?3)`,
    )
    .bind(key.uid, key.account, now);
}

async function readWallet(deps: Deps, key: WalletKey): Promise<WalletRow> {
  await ensureWallet(deps, key, deps.now().toISOString()).run();
  return (await deps.db
    .prepare('SELECT * FROM loyalty_wallets WHERE firebase_uid = ? AND account_id = ?')
    .bind(key.uid, key.account)
    .first<WalletRow>())!;
}

// ---------------------------------------------------------------- the ledger

interface Posting {
  type: 'EARN' | 'BONUS' | 'REFUND_REVERSAL' | 'EXPIRE';
  points: number;
  /** How lifetime points change (earned points count; reversals take them back). */
  lifetime: number;
  idempotencyKey: string;
  description: string;
  payment?: Pick<PaymentRow, 'id' | 'booking_type' | 'booking_id' | 'booking_reference'>;
  amountMinor?: number | null;
}

/** Records one ledger row and applies it to the wallet, once. True if it was new. */
async function post(deps: Deps, key: WalletKey, posting: Posting): Promise<boolean> {
  const now = deps.now().toISOString();
  const id = randomId('ltx');
  const results = await deps.db.batch([
    ensureWallet(deps, key, now),
    deps.db
      .prepare(
        `INSERT OR IGNORE INTO loyalty_transactions (id, firebase_uid, account_id, type, points, booking_type, booking_id,
           booking_reference, payment_id, amount_minor, idempotency_key, description, created_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)`,
      )
      .bind(
        id,
        key.uid,
        key.account,
        posting.type,
        posting.points,
        posting.payment?.booking_type ?? null,
        posting.payment?.booking_id ?? null,
        posting.payment?.booking_reference ?? null,
        posting.payment?.id ?? null,
        posting.amountMinor ?? null,
        posting.idempotencyKey,
        posting.description,
        now,
      ),
    // Applied only if this exact ledger row was just written.
    deps.db
      .prepare(
        `UPDATE loyalty_wallets SET available_points = available_points + ?1,
           lifetime_points = MAX(0, lifetime_points + ?2), updated_at = ?3
         WHERE firebase_uid = ?4 AND account_id = ?5 AND EXISTS (SELECT 1 FROM loyalty_transactions WHERE id = ?6)`,
      )
      .bind(posting.points, posting.lifetime, now, key.uid, key.account, id),
  ]);
  return results[1]!.meta.changes === 1;
}

// ---------------------------------------------------------------- configuration

async function allTiers(deps: Deps): Promise<TierRow[]> {
  return (await deps.db.prepare('SELECT * FROM loyalty_tiers ORDER BY min_lifetime_points').all<TierRow>()).results;
}

function tierToApi(tier: TierRow) {
  let benefits: string[] = [];
  try {
    benefits = JSON.parse(tier.benefits) as string[];
  } catch {
    benefits = [];
  }
  return { id: tier.id, name: tier.name, minLifetimePoints: tier.min_lifetime_points, badge: tier.badge, benefits };
}

/** Rank from lifetime points, the next one and how far along the way. */
export function rankFor(tiers: TierRow[], lifetime: number) {
  const ordered = [...tiers].sort((a, b) => a.min_lifetime_points - b.min_lifetime_points);
  let index = 0;
  ordered.forEach((tier, i) => {
    if (lifetime >= tier.min_lifetime_points) index = i;
  });
  const current = ordered[index]!;
  const next = ordered[index + 1] ?? null;
  const span = next ? next.min_lifetime_points - current.min_lifetime_points : 0;
  return {
    tier: tierToApi(current),
    nextTier: next ? tierToApi(next) : null,
    pointsToNextTier: next ? Math.max(0, next.min_lifetime_points - lifetime) : 0,
    progress: next ? Math.min(1, Math.max(0, (lifetime - current.min_lifetime_points) / span)) : 1,
  };
}

async function earningRule(deps: Deps, type: BookingType, currency: string) {
  return deps.db
    .prepare('SELECT points, per_minor FROM loyalty_earning_rules WHERE booking_type = ? AND currency = ?')
    .bind(type, currency)
    .first<{ points: number; per_minor: number }>();
}

/** The best active double-points style campaign for a booking type at [at]. */
async function multiplierAt(deps: Deps, type: BookingType, at: string): Promise<number> {
  const row = await deps.db
    .prepare(
      `SELECT MAX(multiplier) AS m FROM loyalty_challenges
       WHERE kind = 'campaign' AND active = 1 AND multiplier IS NOT NULL
         AND (booking_type IS NULL OR booking_type = ?1)
         AND (starts_at IS NULL OR starts_at <= ?2) AND (ends_at IS NULL OR ends_at >= ?2)`,
    )
    .bind(type, at)
    .first<{ m: number | null }>();
  return row?.m ?? 1;
}

/** Points for an eligible amount paid (0 when no rule exists for that currency). */
export async function pointsFor(deps: Deps, type: BookingType, currency: string, paidMinor: number, at: string) {
  const rule = await earningRule(deps, type, currency);
  if (!rule || paidMinor <= 0) return { points: 0, multiplier: 1 };
  const multiplier = await multiplierAt(deps, type, at);
  return { points: Math.floor(Math.floor((paidMinor * rule.points) / rule.per_minor) * multiplier), multiplier };
}

// ---------------------------------------------------------------- discounts

const rewardTypes = (reward: RewardRow) => reward.eligible_booking_types.split(',').map((t) => t.trim());

/** Stripe's smallest charge is about half a major unit. */
const minimumCharge = (currency: string) => Math.round(0.5 * 10 ** currencyExponent(currency));

export type DiscountProblem = 'inactive' | 'expired' | 'not_for_this_booking' | 'below_minimum' | 'too_small';

/** The discount a reward gives on [listMinor]; never leaves less than Stripe's minimum charge. */
export function discountFor(
  reward: RewardRow,
  listMinor: number,
  currency: string,
  type: BookingType,
  now: Date,
): { discountMinor: number } | { problem: DiscountProblem } {
  if (reward.active !== 1) return { problem: 'inactive' };
  if (reward.expires_at !== null && Date.parse(reward.expires_at) <= now.getTime()) return { problem: 'expired' };
  if (!rewardTypes(reward).includes(type)) return { problem: 'not_for_this_booking' };
  const unit = 10 ** currencyExponent(currency);
  if (reward.min_booking_amount !== null && listMinor < Math.round(reward.min_booking_amount * unit)) {
    return { problem: 'below_minimum' };
  }
  let discount =
    reward.discount_type === 'percent'
      ? Math.floor((listMinor * reward.discount_value) / 100)
      : Math.round(reward.discount_value * unit);
  if (reward.max_discount !== null) discount = Math.min(discount, Math.round(reward.max_discount * unit));
  discount = Math.min(discount, listMinor - minimumCharge(currency));
  return discount > 0 ? { discountMinor: discount } : { problem: 'too_small' };
}

const problemText: Record<DiscountProblem | 'not_enough_points', string> = {
  inactive: 'This reward is no longer available.',
  expired: 'This reward has expired.',
  not_for_this_booking: 'This reward can’t be used for this kind of booking.',
  below_minimum: 'This booking is below the reward’s minimum amount.',
  too_small: 'This booking is too small for a discount.',
  not_enough_points: 'You don’t have enough points for this reward.',
};

export async function loadReward(deps: Deps, id: string): Promise<RewardRow> {
  const reward = await deps.db.prepare('SELECT * FROM loyalty_rewards WHERE id = ?').bind(id).first<RewardRow>();
  if (!reward) throw new HttpError(404, 'reward_not_found', 'This reward doesn’t exist.');
  return reward;
}

/**
 * Points a wallet can spend on a booking: what is available, plus what that
 * same booking's current checkout already holds (it is given back when the
 * checkout is replaced, e.g. switching from 5% to 10%).
 */
async function spendable(deps: Deps, key: WalletKey, booking: { type: BookingType; id: string } | null) {
  const wallet = await readWallet(deps, key);
  if (!booking) return { wallet, spendable: wallet.available_points };
  const held = await deps.db
    .prepare(
      `SELECT COALESCE(SUM(points), 0) AS n FROM loyalty_redemptions
       WHERE firebase_uid = ? AND account_id = ? AND booking_type = ? AND booking_id = ? AND status = 'RESERVED'`,
    )
    .bind(key.uid, key.account, booking.type, booking.id)
    .first<{ n: number }>();
  return { wallet, spendable: wallet.available_points + (held?.n ?? 0) };
}

/** Priced discount for a checkout, or a 409 that says why it can't apply. */
export async function priceDiscount(
  deps: Deps,
  key: WalletKey,
  rewardId: string,
  listMinor: number,
  currency: string,
  booking: { type: BookingType; id: string },
) {
  const reward = await loadReward(deps, rewardId);
  const priced = discountFor(reward, listMinor, currency, booking.type, deps.now());
  if ('problem' in priced) throw new HttpError(409, `reward_${priced.problem}`, problemText[priced.problem]);
  if ((await spendable(deps, key, booking)).spendable < reward.points_required) {
    throw new HttpError(409, 'reward_not_enough_points', problemText.not_enough_points);
  }
  return { reward, discountMinor: priced.discountMinor };
}

// ---------------------------------------------------------------- redemptions (with payments)

/**
 * Holds the reward's points for a checkout. Atomic: the wallet is debited only
 * if it still has enough, and the redemption row exists only if it was; two
 * checkouts racing for the same points cannot both win.
 */
export async function reserveRedemption(
  deps: Deps,
  key: WalletKey,
  reward: RewardRow,
  booking: { type: BookingType; id: string },
  discountMinor: number,
  currency: string,
): Promise<string> {
  const now = deps.now().toISOString();
  const id = randomId('lrd');
  const results = await deps.db.batch([
    ensureWallet(deps, key, now),
    deps.db
      .prepare(
        `UPDATE loyalty_wallets SET available_points = available_points - ?1, reserved_points = reserved_points + ?1, updated_at = ?2
         WHERE firebase_uid = ?3 AND account_id = ?4 AND available_points >= ?1`,
      )
      .bind(reward.points_required, now, key.uid, key.account),
    deps.db
      .prepare(
        `INSERT INTO loyalty_redemptions (id, firebase_uid, account_id, reward_id, booking_type, booking_id, points,
           discount_minor, currency, status, created_at, updated_at)
         SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, 'RESERVED', ?10, ?10 WHERE changes() = 1`,
      )
      .bind(id, key.uid, key.account, reward.id, booking.type, booking.id, reward.points_required, discountMinor, currency, now),
  ]);
  if (results[2]!.meta.changes !== 1) {
    throw new HttpError(409, 'reward_not_enough_points', problemText.not_enough_points);
  }
  return id;
}

export async function linkRedemption(deps: Deps, redemptionId: string, paymentId: string) {
  await deps.db.prepare('UPDATE loyalty_redemptions SET payment_id = ? WHERE id = ?').bind(paymentId, redemptionId).run();
}

async function redemption(deps: Deps, id: string) {
  return deps.db.prepare('SELECT * FROM loyalty_redemptions WHERE id = ?').bind(id).first<RedemptionRow>();
}

/** Gives back held points (payment cancelled, expired, or never created). Once. */
export async function releaseRedemption(deps: Deps, id: string) {
  const r = await redemption(deps, id);
  if (!r || r.status !== 'RESERVED') return;
  const now = deps.now().toISOString();
  await deps.db.batch([
    deps.db.prepare(`UPDATE loyalty_redemptions SET status = 'RELEASED', updated_at = ? WHERE id = ? AND status = 'RESERVED'`).bind(now, id),
    deps.db
      .prepare(
        `UPDATE loyalty_wallets SET available_points = available_points + ?1, reserved_points = reserved_points - ?1, updated_at = ?2
         WHERE firebase_uid = ?3 AND account_id = ?4 AND changes() = 1`,
      )
      .bind(r.points, now, r.firebase_uid, r.account_id),
  ]);
}

/** The payment went through: the held points are spent. Once. */
async function finalizeRedemption(deps: Deps, row: PaymentRow, id: string) {
  const r = await redemption(deps, id);
  if (!r || r.status === 'REDEEMED' || r.status === 'RETURNED') return;
  const now = deps.now().toISOString();
  const txId = randomId('ltx');
  const description = `${typeLabels[r.booking_type]} discount${row.booking_reference ? ` · ${row.booking_reference}` : ''}`;
  // Normally RESERVED (points already held). A payment confirmed after its hold
  // was released spends them now.
  const fromReleased = r.status === 'RELEASED';
  await deps.db.batch([
    deps.db.prepare(`UPDATE loyalty_redemptions SET status = 'REDEEMED', updated_at = ? WHERE id = ? AND status = ?`).bind(now, id, r.status),
    deps.db
      .prepare(
        `INSERT OR IGNORE INTO loyalty_transactions (id, firebase_uid, account_id, type, points, booking_type, booking_id,
           booking_reference, payment_id, idempotency_key, description, created_at)
         SELECT ?1, ?2, ?3, 'REDEEM', ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11 WHERE changes() = 1`,
      )
      .bind(txId, r.firebase_uid, r.account_id, -r.points, r.booking_type, r.booking_id, row.booking_reference, row.id, `redeem:${id}`, description, now),
    deps.db
      .prepare(
        fromReleased
          ? `UPDATE loyalty_wallets SET available_points = available_points - ?1, updated_at = ?2
             WHERE firebase_uid = ?3 AND account_id = ?4 AND EXISTS (SELECT 1 FROM loyalty_transactions WHERE id = ?5)`
          : `UPDATE loyalty_wallets SET reserved_points = reserved_points - ?1, updated_at = ?2
             WHERE firebase_uid = ?3 AND account_id = ?4 AND EXISTS (SELECT 1 FROM loyalty_transactions WHERE id = ?5)`,
      )
      .bind(r.points, now, r.firebase_uid, r.account_id, txId),
  ]);
}

/** A fully refunded payment: the points spent on its discount come back. Once. */
async function returnRedemption(deps: Deps, row: PaymentRow, id: string) {
  const r = await redemption(deps, id);
  if (!r || r.status !== 'REDEEMED') return;
  const now = deps.now().toISOString();
  const txId = randomId('ltx');
  await deps.db.batch([
    deps.db.prepare(`UPDATE loyalty_redemptions SET status = 'RETURNED', updated_at = ? WHERE id = ? AND status = 'REDEEMED'`).bind(now, id),
    deps.db
      .prepare(
        `INSERT OR IGNORE INTO loyalty_transactions (id, firebase_uid, account_id, type, points, booking_type, booking_id,
           booking_reference, payment_id, idempotency_key, description, created_at)
         SELECT ?1, ?2, ?3, 'REDEEM_RETURN', ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11 WHERE changes() = 1`,
      )
      .bind(txId, r.firebase_uid, r.account_id, r.points, r.booking_type, r.booking_id, row.booking_reference, row.id, `return:${id}`, 'Points returned: booking refunded', now),
    deps.db
      .prepare(
        `UPDATE loyalty_wallets SET available_points = available_points + ?1, updated_at = ?2
         WHERE firebase_uid = ?3 AND account_id = ?4 AND EXISTS (SELECT 1 FROM loyalty_transactions WHERE id = ?5)`,
      )
      .bind(r.points, now, r.firebase_uid, r.account_id, txId),
  ]);
}

// ---------------------------------------------------------------- earning

/** Awards a completed booking's points from what was actually paid. Once per payment. */
export async function awardEarn(deps: Deps, row: PaymentRow): Promise<boolean> {
  if (row.status !== 'paid' && row.status !== 'partiallyRefunded') return false;
  const eligible = row.amount_minor - row.amount_refunded_minor;
  const { points, multiplier } = await pointsFor(deps, row.booking_type, row.currency, eligible, deps.now().toISOString());
  if (points <= 0) return false;
  const key = paymentWallet(row);
  const applied = await post(deps, key, {
    type: 'EARN',
    points,
    lifetime: points,
    idempotencyKey: `earn:${row.id}`,
    description: `${typeLabels[row.booking_type]} booking${multiplier > 1 ? ` · ×${multiplier} campaign` : ''}`,
    payment: row,
    amountMinor: eligible,
  });
  if (applied) await awardAchievements(deps, key);
  return applied;
}

/**
 * Refunds take back their share of the points earned: what was earned on the
 * amount still kept. Each refund level is applied once.
 */
async function reverseForRefund(deps: Deps, row: PaymentRow) {
  if (row.amount_refunded_minor <= 0) return;
  const earn = await deps.db
    .prepare(`SELECT points, amount_minor FROM loyalty_transactions WHERE idempotency_key = ?`)
    .bind(`earn:${row.id}`)
    .first<{ points: number; amount_minor: number | null }>();
  if (!earn || !earn.amount_minor) return;
  const kept = Math.max(0, row.amount_minor - row.amount_refunded_minor);
  const shouldKeep = Math.floor((earn.points * Math.min(kept, earn.amount_minor)) / earn.amount_minor);
  const reversed = await deps.db
    .prepare(`SELECT COALESCE(-SUM(points), 0) AS n FROM loyalty_transactions WHERE payment_id = ? AND type = 'REFUND_REVERSAL'`)
    .bind(row.id)
    .first<{ n: number }>();
  const delta = earn.points - shouldKeep - (reversed?.n ?? 0);
  if (delta <= 0) return;
  await post(deps, paymentWallet(row), {
    type: 'REFUND_REVERSAL',
    points: -delta,
    lifetime: -delta,
    idempotencyKey: `reverse:${row.id}:${row.amount_refunded_minor}`,
    description: `Points reversed: ${row.status === 'refunded' ? 'booking refunded' : 'partial refund'}`,
    payment: row,
  });
}

/**
 * Keeps a payment's loyalty side in step with its status. Safe to call any
 * number of times; called whenever Stripe's view of a payment is applied, and
 * by the cron for anything missed.
 */
export async function syncLoyalty(deps: Deps, row: PaymentRow) {
  if (row.redemption_id) {
    if (row.status === 'paid' || row.status === 'partiallyRefunded' || row.status === 'refunded') {
      await finalizeRedemption(deps, row, row.redemption_id);
    }
    if (row.status === 'refunded') await returnRedemption(deps, row, row.redemption_id);
    // Failed cards keep their points held while the payment can still be retried.
    if (row.status === 'cancelled') await releaseRedemption(deps, row.redemption_id);
  }
  // A pack is complete once paid.
  if (row.booking_type === 'pack') await awardEarn(deps, row);
  await reverseForRefund(deps, row);
}

/** Cron: awards bookings that have just completed, and catches up on anything missed. */
export async function settleLoyalty(deps: Deps): Promise<number> {
  const now = deps.now();
  const { results: due } = await deps.db
    .prepare(
      `SELECT p.* FROM payments p JOIN offers o ON o.id = p.offer_id
       WHERE p.status IN ('paid', 'partiallyRefunded')
         AND NOT EXISTS (SELECT 1 FROM loyalty_transactions t WHERE t.idempotency_key = 'earn:' || p.id)
         AND (p.booking_type = 'pack'
           OR (p.booking_type = 'transport' AND COALESCE(o.arrives_at, o.departs_at) <= ?1)
           OR (p.booking_type = 'stay' AND p.end_date <= ?2))
       LIMIT 100`,
    )
    .bind(now.toISOString(), isoDay(now))
    .all<PaymentRow>();
  let awarded = 0;
  for (const row of due) if (await awardEarn(deps, row)) awarded++;

  // Redemptions whose payment already reached its end, if a sync was missed.
  const { results: stale } = await deps.db
    .prepare(
      `SELECT p.* FROM payments p JOIN loyalty_redemptions r ON r.id = p.redemption_id
       WHERE (r.status = 'RESERVED' AND p.status IN ('paid', 'partiallyRefunded', 'refunded', 'cancelled'))
          OR (r.status = 'REDEEMED' AND p.status = 'refunded')
       LIMIT 100`,
    )
    .all<PaymentRow>();
  for (const row of stale) await syncLoyalty(deps, row);
  return awarded;
}

// ---------------------------------------------------------------- achievements and challenges

async function metrics(deps: Deps, key: WalletKey, from: string | null, to: string | null) {
  const { results } = await deps.db
    .prepare(
      `SELECT booking_type, COUNT(*) AS n FROM loyalty_transactions
       WHERE firebase_uid = ?1 AND account_id = ?2 AND type = 'EARN'
         AND (?3 IS NULL OR created_at >= ?3) AND (?4 IS NULL OR created_at <= ?4)
       GROUP BY booking_type`,
    )
    .bind(key.uid, key.account, from, to)
    .all<{ booking_type: BookingType; n: number }>();
  const by = Object.fromEntries(results.map((r) => [r.booking_type, r.n])) as Partial<Record<BookingType, number>>;
  return {
    bookings: results.reduce((total, r) => total + r.n, 0),
    transport: by.transport ?? 0,
    stay: by.stay ?? 0,
    pack: by.pack ?? 0,
    categories: results.filter((r) => r.n > 0).length,
  };
}

const bonusKey = (challengeId: string, key: WalletKey) => `bonus:${challengeId}:${key.uid}:${key.account}`;

async function goals(deps: Deps): Promise<ChallengeRow[]> {
  return (
    await deps.db
      .prepare(`SELECT * FROM loyalty_challenges WHERE kind IN ('achievement', 'welcome', 'challenge') ORDER BY sort`)
      .all<ChallengeRow>()
  ).results;
}

/** Progress of every achievement and challenge for a wallet. */
async function progressOf(deps: Deps, key: WalletKey) {
  const list = await goals(deps);
  const allTime = await metrics(deps, key, null, null);
  const { results: bonuses } = await deps.db
    .prepare(`SELECT idempotency_key, created_at FROM loyalty_transactions WHERE firebase_uid = ? AND account_id = ? AND type = 'BONUS'`)
    .bind(key.uid, key.account)
    .all<{ idempotency_key: string; created_at: string }>();
  const earnedAt = new Map(bonuses.map((b) => [b.idempotency_key, b.created_at]));
  const out = [];
  for (const goal of list) {
    const values = goal.kind === 'challenge' ? await metrics(deps, key, goal.starts_at, goal.ends_at) : allTime;
    const current = goal.metric ? values[goal.metric] : 0;
    out.push({ goal, current, completedAt: earnedAt.get(bonusKey(goal.id, key)) ?? null });
  }
  return out;
}

/** Grants every achievement or challenge just reached. Each one once. */
export async function awardAchievements(deps: Deps, key: WalletKey) {
  const now = deps.now().toISOString();
  for (const { goal, current, completedAt } of await progressOf(deps, key)) {
    if (completedAt || goal.active !== 1 || !goal.metric || !goal.target || current < goal.target) continue;
    if (goal.kind === 'challenge' && ((goal.starts_at && now < goal.starts_at) || (goal.ends_at && now > goal.ends_at))) continue;
    await post(deps, key, {
      type: 'BONUS',
      points: goal.reward_points,
      lifetime: goal.reward_points,
      idempotencyKey: bonusKey(goal.id, key),
      description: goal.title,
    });
  }
}

// ---------------------------------------------------------------- API

/**
 * Points on the way: paid bookings that aren't complete yet (a journey still to
 * come, a stay before check-out). Shown, never spendable: they are credited by
 * the cron once the booking completes.
 */
async function pendingPoints(deps: Deps, key: WalletKey) {
  const { results } = await deps.db
    .prepare(
      `SELECT * FROM payments p
       WHERE p.firebase_uid = ?1 AND COALESCE(p.local_user_id, '') = ?2 AND p.status IN ('paid', 'partiallyRefunded')
         AND NOT EXISTS (SELECT 1 FROM loyalty_transactions t WHERE t.idempotency_key = 'earn:' || p.id)
       LIMIT 50`,
    )
    .bind(key.uid, key.account)
    .all<PaymentRow>();
  const now = deps.now().toISOString();
  let points = 0;
  for (const row of results) {
    points += (await pointsFor(deps, row.booking_type, row.currency, row.amount_minor - row.amount_refunded_minor, now)).points;
  }
  return { points, bookings: results.length };
}

export async function walletApi(deps: Deps, caller: Caller, params: URLSearchParams) {
  const key = walletKey(caller, params.get('account'));
  const wallet = await readWallet(deps, key);
  const rewards = await activeRewards(deps);
  const pending = await pendingPoints(deps, key);
  return {
    availablePoints: wallet.available_points,
    lifetimePoints: wallet.lifetime_points,
    reservedPoints: wallet.reserved_points,
    // Paid bookings still to complete (journey ahead, stay before check-out).
    pendingPoints: pending.points,
    pendingBookings: pending.bookings,
    ...rankFor(await allTiers(deps), wallet.lifetime_points),
    // Discounts the points already pay for.
    rewardsAvailable: rewards.filter((r) => r.points_required <= wallet.available_points).length,
  };
}

export async function transactionsApi(deps: Deps, caller: Caller, params: URLSearchParams) {
  const key = walletKey(caller, params.get('account'));
  const limit = Math.min(100, Math.max(1, Number(params.get('limit')) || 50));
  const { results } = await deps.db
    .prepare(
      `SELECT id, type, points, booking_type, booking_id, booking_reference, payment_id, description, created_at
       FROM loyalty_transactions WHERE firebase_uid = ? AND account_id = ? ORDER BY created_at DESC, id DESC LIMIT ?`,
    )
    .bind(key.uid, key.account, limit)
    .all<Record<string, unknown>>();
  return {
    transactions: results.map((t) => ({
      id: t['id'],
      type: t['type'],
      points: t['points'],
      bookingType: t['booking_type'],
      bookingId: t['booking_id'],
      bookingReference: t['booking_reference'],
      paymentId: t['payment_id'],
      description: t['description'],
      createdAt: t['created_at'],
    })),
  };
}

async function activeRewards(deps: Deps): Promise<RewardRow[]> {
  const now = deps.now().toISOString();
  return (
    await deps.db
      .prepare(`SELECT * FROM loyalty_rewards WHERE active = 1 AND (expires_at IS NULL OR expires_at > ?) ORDER BY sort, points_required`)
      .bind(now)
      .all<RewardRow>()
  ).results;
}

function rewardToApi(reward: RewardRow, available: number) {
  return {
    id: reward.id,
    name: reward.name,
    description: reward.description,
    pointsRequired: reward.points_required,
    discountType: reward.discount_type,
    discountValue: reward.discount_value,
    maxDiscount: reward.max_discount,
    minBookingAmount: reward.min_booking_amount,
    eligibleBookingTypes: rewardTypes(reward),
    expiresAt: reward.expires_at,
    affordable: available >= reward.points_required,
    pointsShort: Math.max(0, reward.points_required - available),
  };
}

export async function rewardsApi(deps: Deps, caller: Caller, params: URLSearchParams) {
  const wallet = await readWallet(deps, walletKey(caller, params.get('account')));
  return { rewards: (await activeRewards(deps)).map((r) => rewardToApi(r, wallet.available_points)) };
}

export async function tiersApi(deps: Deps) {
  return { tiers: (await allTiers(deps)).map(tierToApi) };
}

export async function achievementsApi(deps: Deps, caller: Caller, params: URLSearchParams, kinds: ChallengeRow['kind'][]) {
  const key = walletKey(caller, params.get('account'));
  const now = deps.now().toISOString();
  const items = (await progressOf(deps, key))
    .filter(({ goal }) => kinds.includes(goal.kind) && (goal.active === 1 || goal.kind !== 'challenge'))
    .map(({ goal, current, completedAt }) => ({
      id: goal.id,
      title: goal.title,
      description: goal.description,
      kind: goal.kind,
      badge: goal.badge,
      rewardPoints: goal.reward_points,
      current: Math.min(current, goal.target ?? current),
      target: goal.target,
      completed: completedAt !== null,
      completedAt,
      startsAt: goal.starts_at,
      endsAt: goal.ends_at,
      open: goal.active === 1 && (!goal.starts_at || goal.starts_at <= now) && (!goal.ends_at || goal.ends_at >= now),
    }));
  if (!kinds.includes('campaign')) return { achievements: items };
  const { results: campaigns } = await deps.db
    .prepare(
      `SELECT * FROM loyalty_challenges WHERE kind = 'campaign' AND active = 1
         AND (starts_at IS NULL OR starts_at <= ?1) AND (ends_at IS NULL OR ends_at >= ?1) ORDER BY sort`,
    )
    .bind(now)
    .all<ChallengeRow>();
  return {
    challenges: items,
    campaigns: campaigns.map((c) => ({
      id: c.id,
      title: c.title,
      description: c.description,
      multiplier: c.multiplier,
      bookingType: c.booking_type,
      endsAt: c.ends_at,
      badge: c.badge,
    })),
  };
}

/** GET /loyalty/booking-estimate?bookingType=&amountMinor=&currency= — display only; earning uses Stripe's figures. */
export async function estimateApi(deps: Deps, params: URLSearchParams) {
  const type = params.get('bookingType');
  if (type !== 'transport' && type !== 'stay' && type !== 'pack') throw new HttpError(400, 'invalid_field', 'bookingType is invalid');
  const currency = params.get('currency') ?? '';
  if (!/^[A-Z]{3}$/.test(currency)) throw new HttpError(400, 'invalid_field', 'currency is invalid');
  const amount = Number(params.get('amountMinor'));
  if (!Number.isSafeInteger(amount) || amount < 0 || amount > 1e12) throw new HttpError(400, 'invalid_field', 'amountMinor is invalid');
  const { points, multiplier } = await pointsFor(deps, type, currency, amount, deps.now().toISOString());
  return { points, multiplier };
}

/**
 * POST /loyalty/validate-redemption — the checkout breakdown for a booking:
 * price, each reward's eligibility, the discount and what would be earned.
 * Prices come from the catalogue ([listMinor] is computed by the caller from
 * the offer, never sent by the app).
 */
export async function checkoutPreview(
  deps: Deps,
  caller: Caller,
  body: Record<string, unknown>,
  price: { amountMinor: number; currency: string; currencyExponent: number },
  type: BookingType,
) {
  const key = walletKey(caller, optionalString(body, 'localUserId'));
  const bookingId = optionalString(body, 'bookingId');
  const { wallet, spendable: canSpend } = await spendable(deps, key, bookingId ? { type, id: bookingId } : null);
  const rewardId = optionalString(body, 'rewardId');
  const now = deps.now();
  const rewards = (await activeRewards(deps)).map((reward) => {
    const priced = discountFor(reward, price.amountMinor, price.currency, type, now);
    const problem: DiscountProblem | 'not_enough_points' | null =
      'problem' in priced ? priced.problem : canSpend < reward.points_required ? 'not_enough_points' : null;
    return {
      ...rewardToApi(reward, canSpend),
      eligible: problem === null,
      reason: problem ? problemText[problem] : null,
      discountMinor: 'discountMinor' in priced ? priced.discountMinor : 0,
    };
  });
  const chosen = rewardId ? rewards.find((r) => r.id === rewardId) : undefined;
  if (rewardId && !chosen) throw new HttpError(404, 'reward_not_found', 'This reward doesn’t exist.');
  if (chosen && !chosen.eligible) throw new HttpError(409, 'reward_not_eligible', chosen.reason ?? 'This reward can’t be used here.');
  const discountMinor = chosen?.discountMinor ?? 0;
  const payableMinor = price.amountMinor - discountMinor;
  const { points } = await pointsFor(deps, type, price.currency, payableMinor, now.toISOString());
  const rank = rankFor(await allTiers(deps), wallet.lifetime_points);
  return {
    currency: price.currency,
    currencyExponent: price.currencyExponent,
    listAmountMinor: price.amountMinor,
    discountMinor,
    payableMinor,
    rewardId: chosen?.id ?? null,
    pointsCost: chosen?.pointsRequired ?? 0,
    pointsEstimate: points,
    availablePoints: canSpend,
    availableAfter: canSpend - (chosen?.pointsRequired ?? 0),
    // Earned points count towards rank once the booking completes.
    lifetimeAfterCompletion: wallet.lifetime_points + points,
    tier: rank.tier,
    rewards,
  };
}

