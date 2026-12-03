import type { Deps } from './deps';
import type { PaymentRow } from './payments';
import { currencyExponent, type Offer } from './pricing';

export interface EmailMessage {
  to: string;
  toName: string | null;
  subject: string;
  text: string;
  html: string;
}

/** Sends one email. Tests use a fake; production uses [gmailMailer]. */
export interface Mailer {
  send(message: EmailMessage): Promise<void>;
}

export type NotificationEvent = 'paid' | 'failed' | 'cancelled';

/**
 * Gmail SMTP (smtp.gmail.com:465, TLS) with an App Password. The password is a
 * Worker secret; it is never logged or sent anywhere but Gmail.
 */
export function gmailMailer(user: string, appPassword: string, fromName = 'NOMAD'): Mailer {
  // Google shows App Passwords in groups of four; the spaces are not part of it.
  const password = appPassword.replace(/\s+/g, '');
  return {
    async send(message) {
      // Imported here so tests (which fake the mailer) never open a socket.
      const { WorkerMailer } = await import('worker-mailer');
      await WorkerMailer.send(
        {
          host: 'smtp.gmail.com',
          port: 465,
          secure: true,
          credentials: { username: user, password },
          authType: 'plain',
          socketTimeoutMs: 15_000,
          responseTimeoutMs: 15_000,
        },
        {
          from: { name: fromName, email: user },
          to: message.toName ? { name: message.toName, email: message.to } : message.to,
          subject: message.subject,
          text: message.text,
          html: message.html,
        },
      );
    },
  };
}

const emailPattern = /^[^\s@<>()",;:]{1,64}@[^\s@<>()",;:]{1,190}\.[A-Za-z]{2,}$/;

export function isEmailAddress(value: string): boolean {
  return value.length <= 254 && emailPattern.test(value);
}

// ---------------------------------------------------------------- rendering

function escape(value: string): string {
  return value.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);
}

export function money(minor: number, currency: string): string {
  const exponent = currencyExponent(currency);
  return `${(minor / 10 ** exponent).toFixed(exponent)} ${currency}`;
}

const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/** "15 Mar 2027" for a day, "15 Mar 2027, 08:10 UTC" for a moment. */
export function when(value: string | null, withTime = false): string {
  if (!value) return '—';
  const date = new Date(value.length === 10 ? `${value}T00:00:00Z` : value);
  if (Number.isNaN(date.getTime())) return value;
  const day = `${date.getUTCDate()} ${months[date.getUTCMonth()]} ${date.getUTCFullYear()}`;
  if (!withTime) return day;
  return `${day}, ${String(date.getUTCHours()).padStart(2, '0')}:${String(date.getUTCMinutes()).padStart(2, '0')} UTC`;
}

const kindLabel = { transport: 'Transport', stay: 'Accommodation', pack: 'Travel pack' } as const;

/** What the booking is, in one line: used in subjects and headings. */
function bookingTitle(payment: PaymentRow, offer: Offer | null): string {
  const title = offer?.title ?? payment.offer_id;
  switch (payment.booking_type) {
    case 'transport':
      return title;
    case 'stay':
      return `${title}, ${when(payment.start_date)} – ${when(payment.end_date)}`;
    case 'pack':
      return `${title} for ${payment.quantity} traveller${payment.quantity === 1 ? '' : 's'}`;
  }
}

/** The booking's own details, by type. */
function bookingRows(payment: PaymentRow, offer: Offer | null): [string, string][] {
  const rows: [string, string][] = [
    ['Booking reference', payment.booking_reference ?? payment.booking_id],
    ['Booking type', kindLabel[payment.booking_type]],
  ];
  switch (payment.booking_type) {
    case 'transport':
      rows.push(
        ['Route', offer ? `${offer.departure} → ${offer.arrival}` : payment.offer_id],
        ['Transport', [offer?.transport_type, offer?.company].filter(Boolean).join(' · ') || '—'],
        ['Departure', when(offer?.departs_at ?? null, true)],
        ['Arrival', when(offer?.arrives_at ?? null, true)],
        ['Seats', String(payment.quantity)],
      );
      break;
    case 'stay':
      rows.push(
        ['Accommodation', offer?.title ?? payment.offer_id],
        ['Location', offer?.location ?? '—'],
        ['Check-in', when(payment.start_date)],
        ['Check-out', when(payment.end_date)],
        ['Nights', String(payment.quantity)],
      );
      break;
    case 'pack':
      rows.push(
        ['Travel pack', offer?.title ?? payment.offer_id],
        ['Destination', offer?.destination ?? '—'],
        ['Duration', offer?.duration_days ? `${offer.duration_days} days` : '—'],
        ['Travellers', String(payment.quantity)],
      );
      break;
  }
  return rows;
}

const accent = { paid: '#2E7D5B', failed: '#B3261E', cancelled: '#5F6368' } as const;

export function renderEmail(event: NotificationEvent, payment: PaymentRow, offer: Offer | null): EmailMessage {
  const title = bookingTitle(payment, offer);
  const name = payment.customer_name?.trim() || 'traveller';
  const amount = money(payment.amount_minor, payment.currency);
  const type = kindLabel[payment.booking_type].toLowerCase();

  const copy = {
    paid: {
      subject: `Payment confirmed – ${title}`,
      heading: `Your ${type} payment is confirmed`,
      intro: `We received your payment of ${amount}. Your booking is paid and confirmed.`,
      next: 'Keep this email for your records. Your booking and its payment status are in NOMAD under Bookings.',
    },
    failed: {
      subject: `Payment failed – ${title}`,
      heading: 'Your payment did not go through',
      intro: `Your payment of ${amount} was not completed. You have not been charged.`,
      next: 'You can try again with another card: open NOMAD, go to Bookings and tap Pay now on this booking.',
    },
    cancelled: {
      subject: `Booking cancelled – ${title}`,
      heading: 'Your booking was cancelled',
      intro: `The payment of ${amount} for this booking was cancelled. You have not been charged.`,
      next: 'If you still want to travel, book it again in NOMAD under Bookings → Book & pay online.',
    },
  }[event];

  const rows: [string, string][] = [
    ...bookingRows(payment, offer),
    ['Amount', amount],
    ['Payment status', { paid: 'Paid', failed: 'Failed', cancelled: 'Cancelled' }[event]],
    ...(event === 'paid'
      ? ([
          ['Payment method', payment.payment_method ?? 'Card'],
          ['Paid on', when(payment.paid_at, true)],
        ] as [string, string][])
      : []),
    ...(event === 'failed' && payment.failure_message ? ([['Reason', payment.failure_message]] as [string, string][]) : []),
    ['Payment ID', payment.id],
    ['Stripe reference', payment.stripe_payment_intent ?? '—'],
  ];

  const text = [
    `Hello ${name},`,
    '',
    copy.intro,
    '',
    ...rows.map(([label, value]) => `${label}: ${value}`),
    '',
    copy.next,
    '',
    '— NOMAD',
    'Payments are processed securely by Stripe. NOMAD never sees your card details.',
  ].join('\n');

  const tableRows = rows
    .map(
      ([label, value]) =>
        `<tr><td style="padding:6px 12px 6px 0;color:#5F6368;white-space:nowrap;vertical-align:top">${escape(label)}</td>` +
        `<td style="padding:6px 0;color:#202124">${escape(value)}</td></tr>`,
    )
    .join('');
  const html = `<!doctype html><html><body style="margin:0;background:#F4F1EA;font-family:Arial,Helvetica,sans-serif">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="padding:24px 12px"><tr><td align="center">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;background:#FFFFFF;border-radius:12px;overflow:hidden">
<tr><td style="background:${accent[event]};padding:20px 24px;color:#FFFFFF">
<div style="font-size:12px;letter-spacing:2px">NOMAD</div>
<div style="font-size:22px;font-weight:bold;margin-top:6px">${escape(copy.heading)}</div></td></tr>
<tr><td style="padding:24px">
<p style="margin:0 0 12px;color:#202124;font-size:15px">Hello ${escape(name)},</p>
<p style="margin:0 0 18px;color:#202124;font-size:15px">${escape(copy.intro)}</p>
<p style="margin:0 0 8px;color:#202124;font-size:16px;font-weight:bold">${escape(title)}</p>
<table role="presentation" cellpadding="0" cellspacing="0" style="font-size:14px;border-collapse:collapse">${tableRows}</table>
<p style="margin:18px 0 0;color:#202124;font-size:14px">${escape(copy.next)}</p>
</td></tr>
<tr><td style="padding:16px 24px;background:#FAFAF7;color:#80868B;font-size:12px">
Payments are processed securely by Stripe. NOMAD never sees your card details.</td></tr>
</table></td></tr></table></body></html>`;

  return { to: payment.notify_email!, toName: payment.customer_name, subject: copy.subject, text, html };
}

// ---------------------------------------------------------------- queue

/**
 * Queues the email for a payment that just reached [event]. Each (payment,
 * event) emails at most once: the UNIQUE row is the guard against Stripe
 * retries, repeated status checks and concurrent requests.
 */
export async function queueNotification(deps: Deps, payment: PaymentRow, event: NotificationEvent) {
  if (!deps.mailer || !payment.notify_email) return;
  const now = deps.now().toISOString();
  const inserted = await deps.db
    .prepare(
      `INSERT OR IGNORE INTO notifications (payment_id, event, recipient, status, created_at, updated_at)
       VALUES (?1, ?2, ?3, 'queued', ?4, ?4) RETURNING id`,
    )
    .bind(payment.id, event, payment.notify_email, now)
    .first<{ id: number }>();
  if (inserted) deps.defer(deliver(deps, inserted.id));
}

/** Sends one queued email and records the outcome; failures are retried by the cron. */
export async function deliver(deps: Deps, notificationId: number) {
  if (!deps.mailer) return;
  const row = await deps.db
    .prepare('SELECT n.event, p.* FROM notifications n JOIN payments p ON p.id = n.payment_id WHERE n.id = ?')
    .bind(notificationId)
    .first<PaymentRow & { event: NotificationEvent }>();
  if (!row) return;
  const offer = await deps.db.prepare('SELECT * FROM offers WHERE id = ?').bind(row.offer_id).first<Offer>();
  let status: 'sent' | 'failed' = 'sent';
  let error: string | null = null;
  try {
    await deps.mailer.send(renderEmail(row.event, row, offer));
  } catch (cause) {
    status = 'failed';
    // SMTP errors carry the server's reply, never our password; keep it short anyway.
    error = (cause instanceof Error ? cause.message : String(cause)).slice(0, 200);
    console.error(`Email ${notificationId} (${row.event} for ${row.id}) failed: ${error}`);
  }
  await deps.db
    .prepare('UPDATE notifications SET status = ?, attempts = attempts + 1, last_error = ?, updated_at = ? WHERE id = ?')
    .bind(status, error, deps.now().toISOString(), notificationId)
    .run();
}

export const maxEmailAttempts = 3;

/** Cron: retries failed emails, and queued ones whose first attempt never finished. */
export async function retryNotifications(deps: Deps): Promise<number> {
  if (!deps.mailer) return 0;
  const stale = new Date(deps.now().getTime() - 5 * 60_000).toISOString();
  const { results } = await deps.db
    .prepare(
      `SELECT id FROM notifications
       WHERE attempts < ? AND ((status = 'failed') OR (status = 'queued' AND updated_at <= ?))
       ORDER BY id LIMIT 20`,
    )
    .bind(maxEmailAttempts, stale)
    .all<{ id: number }>();
  for (const { id } of results) await deliver(deps, id);
  return results.length;
}

/** The latest email about a payment, for the app's "Confirmation email" line. */
export async function latestEmailStatus(deps: Deps, paymentId: string): Promise<string | null> {
  const row = await deps.db
    .prepare('SELECT status FROM notifications WHERE payment_id = ? ORDER BY id DESC LIMIT 1')
    .bind(paymentId)
    .first<{ status: string }>();
  return row?.status ?? null;
}
