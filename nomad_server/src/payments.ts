import type { Caller } from './auth';
import type { Deps } from './deps';
import { isEmailAddress, latestEmailStatus, queueNotification, type NotificationEvent } from './email';
import { linkRedemption, priceDiscount, releaseRedemption, reserveRedemption, syncLoyalty, walletKey } from './loyalty';
import { HttpError, optionalInteger, optionalString, requireString } from './http';
import { bookingTypes, currencyExponent, quote, type BookingType, type Offer, type PriceRequest } from './pricing';
import {
  statusFromIntent,
  type IntentSnapshot,
  type PaymentProvider,
  type PaymentStatus,
  type RefundSnapshot,
} from './stripe';

/** A row of the `payments` table. */
export interface PaymentRow {
  id: string;
  firebase_uid: string;
  local_user_id: string | null;
  customer_name: string | null;
  booking_type: BookingType;
  booking_id: string;
  offer_id: string;
  quantity: number;
  start_date: string | null;
  end_date: string | null;
  amount_minor: number;
  currency: string;
  status: PaymentStatus;
  amount_refunded_minor: number;
  stripe_payment_intent: string | null;
  payment_method: string | null;
  failure_message: string | null;
  hold_expires_at: string | null;
  created_at: string;
  updated_at: string;
  paid_at: string | null;
  /** Where the signed-in user gets emails about this payment (label from the app). */
  notify_email: string | null;
  /** The booking reference the user sees, e.g. NMD-7KQ2XD (label from the app). */
  booking_reference: string | null;
  /** The catalogue price before a points discount; null without one. */
  list_amount_minor: number | null;
  /** The points redemption applied to this payment; null without one. */
  redemption_id: string | null;
}

/** Unpaid and still payable: holds a place until `hold_expires_at`. */
const payable: readonly PaymentStatus[] = ['pending', 'failed'];
/** Money taken (refunds aside). */
const settled: readonly PaymentStatus[] = ['paid', 'partiallyRefunded'];

/** Payments that occupy a seat or nights at time ?N. */
const holding = (nowParam: string) =>
  `(status IN ('processing', 'paid', 'partiallyRefunded') OR (status IN ('pending', 'failed') AND hold_expires_at > ${nowParam}))`;

/** [emailStatus]: the latest email about this payment (queued, sent, failed), when known. */
export function paymentToApi(row: PaymentRow, emailStatus: string | null = null) {
  return {
    emailStatus,
    id: row.id,
    bookingType: row.booking_type,
    bookingId: row.booking_id,
    offerId: row.offer_id,
    quantity: row.quantity,
    startDate: row.start_date,
    endDate: row.end_date,
    amountMinor: row.amount_minor,
    currency: row.currency,
    currencyExponent: currencyExponent(row.currency),
    status: row.status,
    amountRefundedMinor: row.amount_refunded_minor,
    stripeReference: row.stripe_payment_intent,
    paymentMethod: row.payment_method,
    failureMessage: row.failure_message,
    // Points discount (Nomad Rewards): the price before it and the amount taken off.
    listAmountMinor: row.list_amount_minor ?? row.amount_minor,
    discountMinor: row.list_amount_minor === null ? 0 : row.list_amount_minor - row.amount_minor,
    holdExpiresAt: row.hold_expires_at,
    createdAt: row.created_at,
    paidAt: row.paid_at,
  };
}

function requireProvider(deps: Deps): PaymentProvider {
  if (!deps.provider) throw new HttpError(503, 'payments_not_configured', 'Payments are not available yet.');
  return deps.provider;
}

export function parseBookingType(value: unknown): BookingType {
  if (typeof value !== 'string' || !bookingTypes.includes(value as BookingType)) {
    throw new HttpError(400, 'invalid_field', 'bookingType must be transport, stay or pack');
  }
  return value as BookingType;
}

export function parsePriceRequest(body: Record<string, unknown>): PriceRequest {
  return {
    bookingType: parseBookingType(body['bookingType']),
    checkIn: optionalString(body, 'checkIn', 10),
    checkOut: optionalString(body, 'checkOut', 10),
    guests: optionalInteger(body, 'guests'),
    travelers: optionalInteger(body, 'travelers'),
  };
}

export async function loadOffer(db: D1Database, id: string): Promise<Offer> {
  const offer = await db.prepare('SELECT * FROM offers WHERE id = ?').bind(id).first<Offer>();
  if (!offer) throw new HttpError(404, 'offer_not_found', 'This offer does not exist.');
  return offer;
}

function newPaymentId(): string {
  return `pay_${crypto.randomUUID().replaceAll('-', '')}`;
}

async function liveForBooking(deps: Deps, uid: string, type: BookingType, bookingId: string) {
  return deps.db
    .prepare(
      `SELECT * FROM payments WHERE firebase_uid = ? AND booking_type = ? AND booking_id = ?
         AND status IN ('pending', 'processing', 'failed', 'paid', 'partiallyRefunded')`,
    )
    .bind(uid, type, bookingId)
    .first<PaymentRow>();
}

/** Whether another payment already holds the place this one needs. */
async function placeTaken(deps: Deps, row: Pick<PaymentRow, 'id' | 'booking_type' | 'offer_id' | 'quantity' | 'start_date' | 'end_date'>) {
  const now = deps.now().toISOString();
  if (row.booking_type === 'transport') {
    const result = await deps.db
      .prepare(
        `SELECT (SELECT COALESCE(SUM(quantity), 0) FROM payments WHERE offer_id = ?1 AND id != ?2 AND ${holding('?3')}) + ?4
           > (SELECT seats FROM offers WHERE id = ?1) AS taken`,
      )
      .bind(row.offer_id, row.id, now, row.quantity)
      .first<{ taken: number }>();
    return result?.taken === 1;
  }
  if (row.booking_type === 'stay') {
    const result = await deps.db
      .prepare(
        `SELECT EXISTS (SELECT 1 FROM payments WHERE offer_id = ?1 AND id != ?2 AND ${holding('?3')}
           AND start_date < ?5 AND end_date > ?4) AS taken`,
      )
      .bind(row.offer_id, row.id, now, row.start_date, row.end_date)
      .first<{ taken: number }>();
    return result?.taken === 1;
  }
  return false;
}

/**
 * Records Stripe's view of an intent on its payment. A success that arrives
 * after the payment's hold lapsed and its place was taken is refunded in full.
 */
async function applyIntent(
  deps: Deps,
  row: PaymentRow,
  intent: IntentSnapshot,
  { notify = true }: { notify?: boolean } = {},
): Promise<PaymentRow> {
  let status = statusFromIntent(intent);
  let failure = intent.lastPaymentError;
  if (intent.amount !== row.amount_minor || intent.currency !== row.currency) {
    console.error(`Payment ${row.id}: Stripe amount ${intent.amount} ${intent.currency} != ${row.amount_minor} ${row.currency}`);
    status = 'failed';
    failure = 'amount_mismatch';
  }
  const now = deps.now().toISOString();
  const updated = await deps.db
    .prepare(
      `UPDATE payments SET stripe_payment_intent = ?1, status = ?2, amount_refunded_minor = ?3,
         payment_method = COALESCE(?4, payment_method), failure_message = ?5,
         paid_at = CASE WHEN ?2 IN ('paid', 'partiallyRefunded', 'refunded') THEN COALESCE(paid_at, ?6) ELSE paid_at END,
         updated_at = ?6
       WHERE id = ?7 RETURNING *`,
    )
    .bind(intent.id, status, intent.amountRefunded, intent.paymentMethod, failure, now, row.id)
    .first<PaymentRow>();
  if (!updated) throw new HttpError(404, 'payment_not_found');

  const lapsed = row.hold_expires_at !== null && row.hold_expires_at <= now;
  const wasUnpaid = row.status === 'pending' || row.status === 'failed' || row.status === 'cancelled';
  if (status === 'paid' && wasUnpaid && lapsed && deps.provider && (await placeTaken(deps, updated))) {
    console.warn(`Payment ${row.id} succeeded after its hold lapsed and the place was taken; refunding.`);
    await deps.provider.refundIntent(intent.id, `nomad-lapsed-${row.id}`);
    const refunded =
      (await deps.db
        .prepare(`UPDATE payments SET failure_message = 'hold_lapsed_refunded' WHERE id = ? RETURNING *`)
        .bind(row.id)
        .first<PaymentRow>()) ?? updated;
    await followLoyalty(deps, refunded);
    return refunded;
  }
  if (notify && updated.status !== row.status) await notifyStatus(deps, updated);
  await followLoyalty(deps, updated);
  return updated;
}

/** Loyalty points follow the payment; a failure here never fails the payment (the cron catches up). */
async function followLoyalty(deps: Deps, row: PaymentRow) {
  try {
    await syncLoyalty(deps, row);
  } catch (error) {
    console.error(`Payment ${row.id}: loyalty sync failed; the cron will retry`, error);
  }
}

const emailEvents: Partial<Record<PaymentStatus, NotificationEvent>> = {
  paid: 'paid',
  failed: 'failed',
  cancelled: 'cancelled',
};

/** Emails the payer when a payment reaches paid, failed or cancelled (once per event). */
async function notifyStatus(deps: Deps, row: PaymentRow) {
  const event = emailEvents[row.status];
  if (event) await queueNotification(deps, row, event);
}

/** Re-reads the intent from Stripe. Reads keep working (with the last known status) if Stripe is down. */
export async function syncPayment(deps: Deps, row: PaymentRow): Promise<PaymentRow> {
  if (!deps.provider || !row.stripe_payment_intent) return row;
  try {
    return await applyIntent(deps, row, await deps.provider.retrieveIntent(row.stripe_payment_intent));
  } catch (error) {
    if (error instanceof HttpError) throw error;
    console.error(`Payment ${row.id}: could not re-read the intent`, error);
    return row;
  }
}

/** Cancels an unpaid payment at Stripe so it can no longer be charged, and frees its place. */
async function release(deps: Deps, row: PaymentRow, { notify = true }: { notify?: boolean } = {}): Promise<PaymentRow> {
  if (row.stripe_payment_intent && deps.provider) {
    try {
      return await applyIntent(deps, row, await deps.provider.cancelIntent(row.stripe_payment_intent), { notify });
    } catch (error) {
      // Stripe refuses to cancel an intent that is processing or succeeded: take its real state.
      console.warn(`Payment ${row.id}: cancel refused, re-reading`, error);
      return syncPayment(deps, row);
    }
  }
  const now = deps.now().toISOString();
  const cancelled =
    (await deps.db
      .prepare(`UPDATE payments SET status = 'cancelled', updated_at = ? WHERE id = ? RETURNING *`)
      .bind(now, row.id)
      .first<PaymentRow>()) ?? row;
  if (notify && row.status !== 'cancelled') await notifyStatus(deps, cancelled);
  await followLoyalty(deps, cancelled);
  return cancelled;
}

export async function createPayment(deps: Deps, caller: Caller, body: Record<string, unknown>) {
  const provider = requireProvider(deps);
  const request = parsePriceRequest(body);
  const bookingId = requireString(body, 'bookingId');
  const offerId = requireString(body, 'offerId');
  const localUserId = optionalString(body, 'localUserId');
  const customerName = optionalString(body, 'customerName', 80);
  const bookingReference = optionalString(body, 'bookingReference', 64);
  const customerEmail = optionalString(body, 'customerEmail', 254)?.trim();
  if (customerEmail !== undefined && customerEmail !== '' && !isEmailAddress(customerEmail)) {
    throw new HttpError(400, 'invalid_field', 'customerEmail is invalid');
  }
  const notifyEmail = customerEmail || null;
  const now = deps.now();
  const nowIso = now.toISOString();

  const price = quote(await loadOffer(deps.db, offerId), request, now);
  // Nomad Rewards: an optional points discount, priced and checked here, never by the app.
  const wallet = walletKey(caller, localUserId);
  const rewardId = optionalString(body, 'rewardId') ?? null;
  const discount = rewardId
    ? await priceDiscount(deps, wallet, rewardId, price.amountMinor, price.currency, { type: request.bookingType, id: bookingId })
    : null;
  const payableMinor = price.amountMinor - (discount?.discountMinor ?? 0);

  await deps.db
    .prepare(
      `INSERT INTO customers (firebase_uid, local_user_id, display_name, updated_at) VALUES (?1, ?2, ?3, ?4)
       ON CONFLICT (firebase_uid) DO UPDATE SET local_user_id = ?2, display_name = ?3, updated_at = ?4`,
    )
    .bind(caller.uid, localUserId ?? null, customerName ?? null, nowIso)
    .run();

  const existing = await liveForBooking(deps, caller.uid, request.bookingType, bookingId);
  if (existing) {
    const current = await syncPayment(deps, existing);
    if (settled.includes(current.status)) throw new HttpError(409, 'already_paid', 'This booking is already paid.');
    if (current.status === 'processing') throw new HttpError(409, 'payment_processing', 'A payment for this booking is processing.');
    if (payable.includes(current.status)) {
      const currentReward = current.redemption_id
        ? ((await deps.db
            .prepare('SELECT reward_id FROM loyalty_redemptions WHERE id = ?')
            .bind(current.redemption_id)
            .first<{ reward_id: string }>())?.reward_id ?? null)
        : null;
      const unchanged =
        current.offer_id === price.offerId &&
        (current.list_amount_minor ?? current.amount_minor) === price.amountMinor &&
        currentReward === rewardId &&
        current.amount_minor === payableMinor &&
        current.currency === price.currency &&
        current.start_date === price.startDate &&
        current.end_date === price.endDate &&
        current.hold_expires_at !== null &&
        current.hold_expires_at > nowIso &&
        current.stripe_payment_intent !== null;
      if (unchanged) {
        // Pay pressed again: continue the same intent instead of charging twice.
        const intent = await provider.retrieveIntent(current.stripe_payment_intent!);
        await deps.db
          .prepare('UPDATE payments SET notify_email = ?, booking_reference = COALESCE(?, booking_reference) WHERE id = ?')
          .bind(notifyEmail, bookingReference ?? null, current.id)
          .run();
        return { payment: paymentToApi(current), clientSecret: intent.clientSecret, reused: true };
      }
      // The booking changed (dates, travellers…): replace the payment without a cancellation email.
      const released = await release(deps, current, { notify: false });
      if (released.status !== 'cancelled') {
        throw new HttpError(409, 'payment_in_progress', 'The previous payment for this booking is still in progress.');
      }
    }
  }

  const id = newPaymentId();
  const holdUntil = new Date(now.getTime() + deps.holdMinutes * 60_000).toISOString();
  // Hold the reward's points for this checkout (atomic; given back if the payment can't start).
  const redemptionId = discount
    ? await reserveRedemption(
        deps,
        wallet,
        discount.reward,
        { type: request.bookingType, id: bookingId },
        discount.discountMinor,
        price.currency,
      )
    : null;
  const condition =
    request.bookingType === 'transport'
      ? `(SELECT COALESCE(SUM(quantity), 0) FROM payments WHERE offer_id = ?7 AND ${holding('?14')}) + ?8
           <= (SELECT seats FROM offers WHERE id = ?7)`
      : request.bookingType === 'stay'
        ? `NOT EXISTS (SELECT 1 FROM payments WHERE offer_id = ?7 AND ${holding('?14')} AND start_date < ?10 AND end_date > ?9)`
        : '1';
  let inserted: D1Result;
  try {
    // One statement, so the availability check and the hold cannot interleave with another booking.
    inserted = await deps.db
      .prepare(
        `INSERT INTO payments (id, firebase_uid, local_user_id, customer_name, booking_type, booking_id, offer_id,
           quantity, start_date, end_date, amount_minor, currency, status, hold_expires_at, created_at, updated_at,
           notify_email, booking_reference, list_amount_minor, redemption_id)
         SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, 'pending', ?13, ?14, ?14, ?15, ?16, ?17, ?18
         WHERE ${condition}`,
      )
      .bind(
        id,
        caller.uid,
        localUserId ?? null,
        customerName ?? null,
        request.bookingType,
        bookingId,
        price.offerId,
        price.quantity,
        price.startDate,
        price.endDate,
        payableMinor,
        price.currency,
        holdUntil,
        nowIso,
        notifyEmail,
        bookingReference ?? null,
        discount ? price.amountMinor : null,
        redemptionId,
      )
      .run();
  } catch (error) {
    if (redemptionId) await releaseRedemption(deps, redemptionId);
    if (String(error).includes('UNIQUE')) {
      throw new HttpError(409, 'payment_in_progress', 'A payment for this booking was just started.');
    }
    throw error;
  }
  if (inserted.meta.changes === 0) {
    if (redemptionId) await releaseRedemption(deps, redemptionId);
    throw request.bookingType === 'stay'
      ? new HttpError(409, 'dates_unavailable', 'These nights are already booked.')
      : new HttpError(409, 'sold_out', 'There are no seats left on this departure.');
  }

  if (redemptionId) await linkRedemption(deps, redemptionId, id);
  const row = (await deps.db.prepare('SELECT * FROM payments WHERE id = ?').bind(id).first<PaymentRow>())!;
  let intent: IntentSnapshot;
  try {
    intent = await provider.createIntent({
      paymentId: id,
      // What the customer pays: the catalogue price less the points discount.
      amountMinor: payableMinor,
      currency: price.currency,
      description: `NOMAD · ${price.description}`,
      metadata: { paymentId: id, bookingType: request.bookingType, bookingId, offerId, firebaseUid: caller.uid },
    });
  } catch (error) {
    console.error(`Payment ${id}: Stripe refused to create the intent`, error);
    await deps.db
      .prepare(`UPDATE payments SET status = 'cancelled', failure_message = 'stripe_create_failed', updated_at = ? WHERE id = ?`)
      .bind(nowIso, id)
      .run();
    if (redemptionId) await releaseRedemption(deps, redemptionId);
    throw new HttpError(502, 'payment_provider_error', 'The payment could not be started. Please try again.');
  }
  const saved = await applyIntent(deps, row, intent);
  return { payment: paymentToApi(saved), clientSecret: intent.clientSecret, reused: false };
}

async function ownPayment(deps: Deps, caller: Caller, id: string): Promise<PaymentRow> {
  const row = await deps.db
    .prepare('SELECT * FROM payments WHERE id = ? AND firebase_uid = ?')
    .bind(id, caller.uid)
    .first<PaymentRow>();
  // Someone else's payment looks exactly like a missing one.
  if (!row) throw new HttpError(404, 'payment_not_found', 'Payment not found.');
  return row;
}

const unsettledStatuses: readonly PaymentStatus[] = ['pending', 'failed', 'processing'];

export async function getPayment(deps: Deps, caller: Caller, id: string) {
  const row = await ownPayment(deps, caller, id);
  const current = unsettledStatuses.includes(row.status) ? await syncPayment(deps, row) : row;
  return paymentToApi(current, await latestEmailStatus(deps, current.id));
}

/** The latest payment for one of the caller's bookings. */
export async function findPayment(deps: Deps, caller: Caller, bookingType: BookingType, bookingId: string) {
  const row = await deps.db
    .prepare(
      `SELECT * FROM payments WHERE firebase_uid = ? AND booking_type = ? AND booking_id = ?
       ORDER BY created_at DESC, rowid DESC LIMIT 1`,
    )
    .bind(caller.uid, bookingType, bookingId)
    .first<PaymentRow>();
  if (!row) throw new HttpError(404, 'payment_not_found', 'This booking has no payment.');
  const current = unsettledStatuses.includes(row.status) ? await syncPayment(deps, row) : row;
  return paymentToApi(current, await latestEmailStatus(deps, current.id));
}

export async function cancelPayment(deps: Deps, caller: Caller, id: string) {
  const row = await ownPayment(deps, caller, id);
  if (!payable.includes(row.status)) throw new HttpError(409, 'not_cancellable', 'This payment can no longer be cancelled.');
  const cancelled = await release(deps, row);
  return paymentToApi(cancelled, await latestEmailStatus(deps, cancelled.id));
}

/**
 * Stores a refund as Stripe reports it. Keeps who requested it when known;
 * refunds made outside NOMAD (Stripe Dashboard) have no requester.
 */
export async function upsertRefund(deps: Deps, refund: RefundSnapshot, requestedBy: string | null = null) {
  if (!refund.paymentIntentId) return;
  const payment = await deps.db
    .prepare('SELECT id FROM payments WHERE stripe_payment_intent = ?')
    .bind(refund.paymentIntentId)
    .first<{ id: string }>();
  if (!payment) return;
  const now = deps.now().toISOString();
  await deps.db
    .prepare(
      `INSERT INTO refunds (id, payment_id, amount_minor, currency, status, reason, failure_reason, requested_by, created_at, updated_at)
       VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?9)
       ON CONFLICT (id) DO UPDATE SET status = ?5, amount_minor = ?3, failure_reason = ?7,
         requested_by = COALESCE(refunds.requested_by, ?8), updated_at = ?9`,
    )
    .bind(refund.id, payment.id, refund.amount, refund.currency, refund.status, refund.reason, refund.failureReason, requestedBy, now)
    .run();
}

/** Cron: cancels unpaid payments whose hold has run out. */
export async function expireHolds(deps: Deps): Promise<number> {
  const now = deps.now().toISOString();
  const { results } = await deps.db
    .prepare(`SELECT * FROM payments WHERE status IN ('pending', 'failed') AND hold_expires_at <= ? LIMIT 50`)
    .bind(now)
    .all<PaymentRow>();
  for (const row of results) await release(deps, row);
  return results.length;
}

/**
 * Stripe webhook. The signature is checked against the raw body, each event is
 * applied once, and the intent is re-read from Stripe rather than trusting the
 * event's copy (events can arrive out of order).
 */
export async function handleWebhook(deps: Deps, request: Request) {
  if (!deps.webhooks || !deps.provider) throw new HttpError(503, 'payments_not_configured');
  const signature = request.headers.get('stripe-signature');
  if (!signature) throw new HttpError(400, 'missing_signature');
  const rawBody = await request.text();
  let event;
  try {
    event = await deps.webhooks.verify(rawBody, signature);
  } catch {
    throw new HttpError(400, 'invalid_signature');
  }

  const seen = await deps.db.prepare('SELECT 1 FROM processed_events WHERE id = ?').bind(event.id).first();
  if (seen) return { received: true, duplicate: true };

  if (event.paymentIntentId) {
    let row = await deps.db
      .prepare('SELECT * FROM payments WHERE stripe_payment_intent = ?')
      .bind(event.paymentIntentId)
      .first<PaymentRow>();
    // The intent can be created a moment before its id is saved on the payment.
    if (!row && event.paymentId) {
      row = await deps.db
        .prepare('SELECT * FROM payments WHERE id = ? AND stripe_payment_intent IS NULL')
        .bind(event.paymentId)
        .first<PaymentRow>();
    }
    // A failure here returns 500, the event stays unrecorded and Stripe retries it.
    if (row) await applyIntent(deps, row, await deps.provider.retrieveIntent(event.paymentIntentId));
  }
  // Refund history, re-read from Stripe (refund events can arrive out of order).
  if (event.refundId) await upsertRefund(deps, await deps.provider.retrieveRefund(event.refundId));

  await deps.db
    .prepare('INSERT OR IGNORE INTO processed_events (id, type, received_at) VALUES (?, ?, ?)')
    .bind(event.id, event.type, deps.now().toISOString())
    .run();
  return { received: true, duplicate: false };
}
