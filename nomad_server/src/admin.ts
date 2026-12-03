import type { Caller } from './auth';
import type { Deps } from './deps';
import { HttpError, optionalInteger, optionalString, requireString } from './http';
import { paymentToApi, syncPayment, upsertRefund, type PaymentRow } from './payments';
import { bookingTypes, currencyExponent, offerToApi, type Offer } from './pricing';
import { refundReasons, type PaymentStatus, type RefundReason } from './stripe';

const statuses: readonly PaymentStatus[] = [
  'pending',
  'processing',
  'paid',
  'failed',
  'cancelled',
  'refunded',
  'partiallyRefunded',
];

/**
 * Server-side administrators only: the caller's Firebase uid must be in the
 * `admins` table, which only the developer can write (`wrangler d1 execute`).
 * The app's local admin role is never trusted here.
 */
export async function isAdmin(deps: Deps, caller: Caller): Promise<boolean> {
  return (await deps.db.prepare('SELECT 1 FROM admins WHERE firebase_uid = ?').bind(caller.uid).first()) !== null;
}

export async function requireAdmin(deps: Deps, caller: Caller) {
  if (!(await isAdmin(deps, caller))) {
    throw new HttpError(403, 'not_admin', 'This account is not a payments administrator.');
  }
}

/** Who the caller is to the payments server; lets the app show the uid an admin must be registered with. */
export async function adminMe(deps: Deps, caller: Caller) {
  return { uid: caller.uid, anonymous: caller.anonymous, admin: await isAdmin(deps, caller) };
}

/** Counts per status and money per currency, from the payments table. */
export async function paymentStats(deps: Deps) {
  const [counts, money] = await deps.db.batch<Record<string, unknown>>([
    deps.db.prepare('SELECT status, COUNT(*) AS n FROM payments GROUP BY status'),
    deps.db.prepare(
      `SELECT currency,
         SUM(CASE WHEN status IN ('paid', 'partiallyRefunded', 'refunded') THEN amount_minor - amount_refunded_minor ELSE 0 END) AS revenue,
         SUM(amount_refunded_minor) AS refunded,
         SUM(CASE WHEN status IN ('paid', 'partiallyRefunded', 'refunded') THEN 1 ELSE 0 END) AS collected
       FROM payments GROUP BY currency ORDER BY currency`,
    ),
  ]);
  const byStatus = Object.fromEntries(statuses.map((status) => [status, 0])) as Record<PaymentStatus, number>;
  for (const row of counts!.results) byStatus[row['status'] as PaymentStatus] = Number(row['n']);
  return {
    counts: byStatus,
    total: Object.values(byStatus).reduce((sum, n) => sum + n, 0),
    currencies: money!.results
      .filter((row) => Number(row['collected']) > 0 || Number(row['refunded']) > 0)
      .map((row) => ({
        currency: row['currency'] as string,
        currencyExponent: currencyExponent(row['currency'] as string),
        revenueMinor: Number(row['revenue']),
        refundedMinor: Number(row['refunded']),
      })),
  };
}

interface AdminRow extends PaymentRow {
  offer_title: string | null;
}

function adminSummary(row: AdminRow) {
  return {
    ...paymentToApi(row),
    customerName: row.customer_name,
    localUserId: row.local_user_id,
    firebaseUid: row.firebase_uid,
    offerTitle: row.offer_title,
  };
}

const dayPattern = /^\d{4}-\d{2}-\d{2}$/;
/** Amount in major units: minor / 10^exponent, per currency. */
const majorAmount = `(p.amount_minor * 1.0 / CASE
  WHEN p.currency IN ('BIF','CLP','DJF','GNF','JPY','KMF','KRW','MGA','PYG','RWF','UGX','VND','VUV','XAF','XOF','XPF') THEN 1
  WHEN p.currency IN ('BHD','JOD','KWD','OMR','TND') THEN 1000
  ELSE 100 END)`;

function list<T extends string>(value: string | null, allowed: readonly T[], field: string): T[] {
  if (!value) return [];
  const items = value.split(',').filter(Boolean);
  for (const item of items) {
    if (!allowed.includes(item as T)) throw new HttpError(400, 'invalid_field', `${field} is invalid`);
  }
  return items as T[];
}

function amount(value: string | null, field: string): number | null {
  if (value === null || value === '') return null;
  const number = Number(value);
  if (!Number.isFinite(number) || number < 0) throw new HttpError(400, 'invalid_field', `${field} is invalid`);
  return number;
}

/**
 * Search, filter, sort and paginate every payment.
 *   q            payment id, Stripe reference, customer, booking reference or offer
 *   status, type comma-separated
 *   from, to     creation day, YYYY-MM-DD, inclusive
 *   min, max     amount in major units (95.5 = €95.50)
 *   sort         newest | oldest | amount_desc | amount_asc
 *   page, pageSize
 */
export async function listPayments(deps: Deps, params: URLSearchParams) {
  const where: string[] = [];
  const binds: unknown[] = [];
  const q = params.get('q')?.trim();
  if (q) {
    if (q.length > 100) throw new HttpError(400, 'invalid_field', 'q is too long');
    const like = `%${q.replace(/[\\%_]/g, (c) => `\\${c}`)}%`;
    where.push(
      `(p.id LIKE ? ESCAPE '\\' OR p.stripe_payment_intent LIKE ? ESCAPE '\\' OR p.customer_name LIKE ? ESCAPE '\\'
        OR p.local_user_id LIKE ? ESCAPE '\\' OR p.firebase_uid LIKE ? ESCAPE '\\' OR p.booking_id LIKE ? ESCAPE '\\'
        OR o.title LIKE ? ESCAPE '\\')`,
    );
    binds.push(like, like, like, like, like, like, like);
  }
  const wanted = list(params.get('status'), statuses, 'status');
  if (wanted.length) {
    where.push(`p.status IN (${wanted.map(() => '?').join(', ')})`);
    binds.push(...wanted);
  }
  const types = list(params.get('type'), bookingTypes, 'type');
  if (types.length) {
    where.push(`p.booking_type IN (${types.map(() => '?').join(', ')})`);
    binds.push(...types);
  }
  for (const [field, op] of [['from', '>='], ['to', '<']] as const) {
    const day = params.get(field);
    if (!day) continue;
    if (!dayPattern.test(day)) throw new HttpError(400, 'invalid_field', `${field} must be YYYY-MM-DD`);
    // `to` is inclusive: everything before the next day.
    const bound = field === 'to' ? new Date(Date.parse(`${day}T00:00:00Z`) + 86_400_000).toISOString() : `${day}T00:00:00.000Z`;
    where.push(`p.created_at ${op} ?`);
    binds.push(bound);
  }
  const min = amount(params.get('min'), 'min');
  const max = amount(params.get('max'), 'max');
  if (min !== null && max !== null && min > max) throw new HttpError(400, 'invalid_field', 'min is above max');
  if (min !== null) {
    where.push(`${majorAmount} >= ?`);
    binds.push(min);
  }
  if (max !== null) {
    where.push(`${majorAmount} <= ?`);
    binds.push(max);
  }

  const order =
    {
      newest: 'p.created_at DESC',
      oldest: 'p.created_at ASC',
      amount_desc: `${majorAmount} DESC, p.created_at DESC`,
      amount_asc: `${majorAmount} ASC, p.created_at DESC`,
    }[params.get('sort') ?? 'newest'] ?? null;
  if (order === null) throw new HttpError(400, 'invalid_field', 'sort is invalid');

  const page = Math.max(1, Number.parseInt(params.get('page') ?? '1', 10) || 1);
  const pageSize = Math.min(100, Math.max(1, Number.parseInt(params.get('pageSize') ?? '20', 10) || 20));
  const filter = where.length ? `WHERE ${where.join(' AND ')}` : '';
  const from = 'FROM payments p LEFT JOIN offers o ON o.id = p.offer_id';

  const [total, rows] = await deps.db.batch<Record<string, unknown>>([
    deps.db.prepare(`SELECT COUNT(*) AS n ${from} ${filter}`).bind(...binds),
    deps.db
      .prepare(`SELECT p.*, o.title AS offer_title ${from} ${filter} ORDER BY ${order}, p.rowid DESC LIMIT ? OFFSET ?`)
      .bind(...binds, pageSize, (page - 1) * pageSize),
  ]);
  return {
    items: (rows!.results as unknown as AdminRow[]).map(adminSummary),
    total: Number(total!.results[0]!['n']),
    page,
    pageSize,
  };
}

async function loadAdminRow(deps: Deps, id: string): Promise<AdminRow> {
  const row = await deps.db
    .prepare('SELECT p.*, o.title AS offer_title FROM payments p LEFT JOIN offers o ON o.id = p.offer_id WHERE p.id = ?')
    .bind(id)
    .first<AdminRow>();
  if (!row) throw new HttpError(404, 'payment_not_found', 'Payment not found.');
  return row;
}

/** One payment with its booking, customer, refunds and admin history, re-checked with Stripe. */
export async function paymentDetail(deps: Deps, id: string) {
  const row = await loadAdminRow(deps, id);
  const synced = await syncPayment(deps, row);
  const fresh = { ...row, ...synced, offer_title: row.offer_title };
  const [refunds, audit, customer] = await deps.db.batch<Record<string, unknown>>([
    deps.db.prepare('SELECT * FROM refunds WHERE payment_id = ? ORDER BY created_at DESC').bind(id),
    deps.db.prepare('SELECT * FROM admin_audit WHERE payment_id = ? ORDER BY id DESC LIMIT 50').bind(id),
    deps.db.prepare('SELECT * FROM customers WHERE firebase_uid = ?').bind(row.firebase_uid),
  ]);
  return {
    ...adminSummary(fresh),
    refundableMinor:
      fresh.status === 'paid' || fresh.status === 'partiallyRefunded' ? fresh.amount_minor - fresh.amount_refunded_minor : 0,
    customer: customer!.results[0]
      ? {
          firebaseUid: row.firebase_uid,
          localUserId: customer!.results[0]['local_user_id'] as string | null,
          displayName: customer!.results[0]['display_name'] as string | null,
        }
      : { firebaseUid: row.firebase_uid, localUserId: row.local_user_id, displayName: row.customer_name },
    refunds: refunds!.results.map((r) => ({
      id: r['id'],
      amountMinor: r['amount_minor'],
      currency: r['currency'],
      status: r['status'],
      reason: r['reason'],
      failureReason: r['failure_reason'],
      requestedBy: r['requested_by'],
      createdAt: r['created_at'],
    })),
    history: audit!.results.map((a) => ({
      action: a['action'],
      adminUid: a['admin_uid'],
      detail: a['detail'],
      at: a['created_at'],
    })),
  };
}

/** [paymentId] is null for catalogue actions (packs). */
async function audit(deps: Deps, admin: Caller, action: string, paymentId: string | null, detail: string) {
  await deps.db
    .prepare('INSERT INTO admin_audit (admin_uid, action, payment_id, detail, created_at) VALUES (?, ?, ?, ?, ?)')
    .bind(admin.uid, action, paymentId, detail, deps.now().toISOString())
    .run();
}

/**
 * Full (no amountMinor) or partial refund. The refundable amount is re-read
 * from Stripe first; the refund only shows as done once Stripe reports it.
 * `requestId` makes a retried request reuse the same Stripe refund.
 */
export async function refundPayment(deps: Deps, admin: Caller, id: string, body: Record<string, unknown>) {
  if (!deps.provider) throw new HttpError(503, 'payments_not_configured', 'Payments are not available yet.');
  const requestId = requireString(body, 'requestId', /^[\w-]{8,64}$/);
  const requested = optionalInteger(body, 'amountMinor');
  const reason = (optionalString(body, 'reason', 40) ?? 'requested_by_customer') as RefundReason;
  if (!refundReasons.includes(reason)) throw new HttpError(400, 'invalid_field', 'reason is invalid');
  const note = optionalString(body, 'note', 200) ?? '';

  const row = await syncPayment(deps, await loadAdminRow(deps, id));
  if (row.status !== 'paid' && row.status !== 'partiallyRefunded') {
    throw new HttpError(409, 'not_refundable', 'Only paid payments can be refunded.');
  }
  const refundable = row.amount_minor - row.amount_refunded_minor;
  const amountMinor = requested ?? refundable;
  if (amountMinor <= 0) throw new HttpError(400, 'invalid_amount', 'The refund amount must be more than zero.');
  if (amountMinor > refundable) {
    throw new HttpError(422, 'amount_exceeds_refundable', 'The refund is more than what can still be refunded.');
  }
  if (currencyExponent(row.currency) === 3 && amountMinor % 10 !== 0) {
    throw new HttpError(400, 'invalid_amount', 'In this currency, refunds must be a multiple of 0.010.');
  }

  const kind = amountMinor === refundable && row.amount_refunded_minor === 0 ? 'full' : 'partial';
  await audit(deps, admin, 'refund_requested', id, `${kind} ${amountMinor} ${row.currency} (${reason})${note ? ` · ${note}` : ''}`);
  try {
    const refund = await deps.provider.createRefund({
      intentId: row.stripe_payment_intent!,
      amountMinor,
      reason,
      idempotencyKey: `nomad-refund-${id}-${requestId}`,
      metadata: { paymentId: id, adminUid: admin.uid, requestId },
    });
    await upsertRefund(deps, refund, admin.uid);
    await audit(deps, admin, 'refund_created', id, `${refund.id} ${refund.amount} ${refund.currency} ${refund.status}`);
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    console.error(`Refund of ${id} failed`, message);
    await audit(deps, admin, 'refund_failed', id, message.slice(0, 200));
    throw new HttpError(502, 'refund_failed', 'Stripe did not accept the refund. Nothing was refunded.');
  }
  return paymentDetail(deps, id);
}

// ---------------------------------------------------------------- pack catalogue

const day = /^\d{4}-\d{2}-\d{2}$/;

function optionalDay(body: Record<string, unknown>, key: string): string | null {
  const value = body[key];
  if (value === undefined || value === null || value === '') return null;
  if (typeof value !== 'string' || !day.test(value) || Number.isNaN(Date.parse(`${value}T00:00:00Z`))) {
    throw new HttpError(400, 'invalid_field', `${key} is invalid`);
  }
  return value;
}

function requiredText(body: Record<string, unknown>, key: string, max: number): string {
  const value = body[key];
  if (typeof value !== 'string' || !value.trim() || value.length > max) throw new HttpError(400, 'invalid_field', `${key} is invalid`);
  return value.trim();
}

/**
 * PUT /admin/offers/packs/:id — publishes a travel pack created in the app to
 * the online catalogue (or updates it), so trips made from it can be paid.
 * The price is given in major units and stored in the currency's minor units;
 * `listed: false` keeps it in the catalogue but not for sale.
 */
export async function publishPack(deps: Deps, admin: Caller, id: string, body: Record<string, unknown>) {
  const title = requiredText(body, 'title', 120);
  const destination = requiredText(body, 'destination', 120);
  const description = (optionalString(body, 'description', 1000) ?? '').trim();
  const currency = body['currency'];
  if (typeof currency !== 'string' || !/^[A-Z]{3}$/.test(currency)) throw new HttpError(400, 'invalid_field', 'currency is invalid');
  const price = body['price'];
  if (typeof price !== 'number' || !Number.isFinite(price) || price < 0 || price > 10_000_000) {
    throw new HttpError(400, 'invalid_field', 'price is invalid');
  }
  const exponent = currencyExponent(currency);
  let priceMinor = Math.round(price * 10 ** exponent);
  // Three-decimal currencies (TND) are charged in steps of 10 (Stripe's rule).
  if (exponent === 3) priceMinor = Math.round(priceMinor / 10) * 10;
  const durationDays = optionalInteger(body, 'durationDays');
  if (durationDays !== undefined && (durationDays < 1 || durationDays > 365)) {
    throw new HttpError(400, 'invalid_field', 'durationDays is invalid');
  }
  const validFrom = optionalDay(body, 'validFrom');
  const validUntil = optionalDay(body, 'validUntil');
  if (validFrom && validUntil && validUntil < validFrom) throw new HttpError(400, 'invalid_field', 'validUntil is before validFrom');
  const listed = body['listed'] !== false;

  const existing = await deps.db.prepare('SELECT kind FROM offers WHERE id = ?').bind(id).first<{ kind: string }>();
  if (existing && existing.kind !== 'pack') throw new HttpError(409, 'offer_id_taken', 'This id is already used by another kind of offer.');

  const now = deps.now().toISOString();
  const offer = await deps.db
    .prepare(
      `INSERT INTO offers (id, kind, title, description, currency, price_minor, active, destination, duration_days,
         valid_from, valid_until, includes_transport, includes_accommodation, updated_at)
       VALUES (?1, 'pack', ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)
       ON CONFLICT (id) DO UPDATE SET title = ?2, description = ?3, currency = ?4, price_minor = ?5, active = ?6,
         destination = ?7, duration_days = ?8, valid_from = ?9, valid_until = ?10, includes_transport = ?11,
         includes_accommodation = ?12, updated_at = ?13
       RETURNING *`,
    )
    .bind(
      id,
      title,
      description,
      currency,
      priceMinor,
      listed ? 1 : 0,
      destination,
      durationDays ?? null,
      validFrom,
      validUntil,
      body['includesTransport'] === true ? 1 : 0,
      body['includesAccommodation'] === true ? 1 : 0,
      now,
    )
    .first<Offer>();
  await audit(deps, admin, listed ? 'pack_published' : 'pack_unlisted', null, `${id} · ${title} · ${priceMinor} ${currency}`);
  return offerToApi(offer!);
}

/** POST /admin/offers/packs/:id/withdraw — takes a pack off sale (kept: past payments point at it). */
export async function withdrawPack(deps: Deps, admin: Caller, id: string) {
  const offer = await deps.db
    .prepare(`UPDATE offers SET active = 0, updated_at = ? WHERE id = ? AND kind = 'pack' RETURNING *`)
    .bind(deps.now().toISOString(), id)
    .first<Offer>();
  // Never published: nothing to withdraw.
  if (!offer) return { offer: null };
  await audit(deps, admin, 'pack_withdrawn', null, id);
  return { offer: offerToApi(offer) };
}
