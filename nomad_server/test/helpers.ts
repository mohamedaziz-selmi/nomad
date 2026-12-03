import { env } from 'cloudflare:test';

import { createApp } from '../src/app';
import type { Deps } from '../src/deps';
import type { EmailMessage, Mailer } from '../src/email';
import { HttpError } from '../src/http';
import type { IntentSnapshot, PaymentProvider, RefundSnapshot, WebhookVerifier } from '../src/stripe';

/** An in-memory Stripe that records every call. */
export class FakeStripe implements PaymentProvider {
  intents = new Map<string, IntentSnapshot>();
  created: string[] = [];
  cancelled: string[] = [];
  refunded: string[] = [];
  retrievals = 0;
  failCreate = false;
  failRefund = false;
  refunds = new Map<string, RefundSnapshot>();
  refundKeys = new Map<string, string>();
  private next = 1;

  async createIntent(input: { paymentId: string; amountMinor: number; currency: string }): Promise<IntentSnapshot> {
    if (this.failCreate) throw new Error('stripe down');
    const id = `pi_fake_${this.next++}`;
    const intent: IntentSnapshot = {
      id,
      status: 'requires_payment_method',
      amount: input.amountMinor,
      currency: input.currency,
      clientSecret: `${id}_secret_x`,
      lastPaymentError: null,
      amountRefunded: 0,
      paymentMethod: null,
      metadataPaymentId: input.paymentId,
    };
    this.intents.set(id, intent);
    this.created.push(input.paymentId);
    return { ...intent };
  }

  async retrieveIntent(id: string): Promise<IntentSnapshot> {
    this.retrievals++;
    const intent = this.intents.get(id);
    if (!intent) throw new Error(`no intent ${id}`);
    return { ...intent };
  }

  async cancelIntent(id: string): Promise<IntentSnapshot> {
    const intent = this.intents.get(id)!;
    if (intent.status === 'succeeded' || intent.status === 'processing') throw new Error('cannot cancel');
    intent.status = 'canceled';
    this.cancelled.push(id);
    return { ...intent };
  }

  async refundIntent(id: string): Promise<void> {
    const intent = this.intents.get(id)!;
    intent.amountRefunded = intent.amount;
    this.refunded.push(id);
  }

  async createRefund(input: { intentId: string; amountMinor: number; reason: string; idempotencyKey: string }) {
    if (this.failRefund) throw new Error('refund declined by stripe');
    // Same idempotency key, same refund (like Stripe).
    const known = this.refundKeys.get(input.idempotencyKey);
    if (known) return { ...this.refunds.get(known)! };
    const intent = this.intents.get(input.intentId)!;
    const refund: RefundSnapshot = {
      id: `re_fake_${this.refunds.size + 1}`,
      paymentIntentId: input.intentId,
      amount: input.amountMinor,
      currency: intent.currency,
      status: 'succeeded',
      reason: input.reason,
      failureReason: null,
    };
    intent.amountRefunded += input.amountMinor;
    this.refunds.set(refund.id, refund);
    this.refundKeys.set(input.idempotencyKey, refund.id);
    return { ...refund };
  }

  async retrieveRefund(id: string) {
    return { ...this.refunds.get(id)! };
  }

  /** What Stripe would do when the customer completes (or fails) the PaymentSheet. */
  set(id: string, change: Partial<IntentSnapshot>) {
    Object.assign(this.intents.get(id)!, change);
  }
}

/** Tokens look like `uid:alice`. */
export const fakeTokens = async (token: string) => {
  if (!token.startsWith('uid:')) throw new HttpError(401, 'invalid_token');
  return { uid: token.slice(4), anonymous: true };
};

export class Clock {
  constructor(public time = new Date('2026-12-01T10:00:00Z')) {}
  now = () => new Date(this.time);
  advanceMinutes(minutes: number) {
    this.time = new Date(this.time.getTime() + minutes * 60_000);
  }
}

/** An outbox instead of Gmail. */
export class FakeMailer implements Mailer {
  sent: EmailMessage[] = [];
  fail = false;

  async send(message: EmailMessage) {
    if (this.fail) throw new Error('535 5.7.8 Username and Password not accepted');
    this.sent.push(message);
  }
}

export function setup(overrides: Partial<Deps> = {}) {
  const stripe = new FakeStripe();
  const clock = new Clock();
  const mailer = new FakeMailer();
  const deferred: Promise<unknown>[] = [];
  const deps: Deps = {
    db: env.DB,
    verifyToken: fakeTokens,
    provider: stripe,
    webhooks: undefined as WebhookVerifier | undefined,
    holdMinutes: 30,
    now: clock.now,
    mailer,
    defer: (work) => deferred.push(work),
    aiDailyLimit: 30,
    fxDailyLimit: 50,
    ...overrides,
  };
  /** Waits for work sent after responses (emails). */
  async function settle() {
    while (deferred.length) await deferred.shift();
  }
  const app = createApp(deps);
  async function call(method: string, path: string, options: { token?: string; body?: unknown; headers?: Record<string, string> } = {}) {
    const headers: Record<string, string> = { ...options.headers };
    if (options.token) headers['authorization'] = `Bearer ${options.token}`;
    const response = await app.fetch(
      new Request(`https://payments.test${path}`, {
        method,
        headers,
        body: options.body === undefined ? undefined : typeof options.body === 'string' ? options.body : JSON.stringify(options.body),
      }),
    );
    return { status: response.status, body: (await response.json()) as any };
  }
  return { deps, stripe, clock, call, mailer, settle };
}

export async function seedOffers() {
  await env.DB.batch([
    env.DB.prepare(`DELETE FROM processed_events`),
    env.DB.prepare(`DELETE FROM notifications`),
    env.DB.prepare(`DELETE FROM ai_usage`),
    env.DB.prepare(`DELETE FROM fx_rates`),
    env.DB.prepare(`DELETE FROM admin_audit`),
    env.DB.prepare(`DELETE FROM refunds`),
    env.DB.prepare(`DELETE FROM admins`),
    // Nomad Rewards rows point at payments (and back): cleared first, configuration kept.
    env.DB.prepare(`DELETE FROM loyalty_transactions`),
    env.DB.prepare(`UPDATE payments SET redemption_id = NULL`),
    env.DB.prepare(`DELETE FROM loyalty_redemptions`),
    env.DB.prepare(`DELETE FROM loyalty_wallets`),
    env.DB.prepare(`DELETE FROM payments`),
    env.DB.prepare(`DELETE FROM customers`),
    env.DB.prepare(`DELETE FROM offers`),
    env.DB.prepare(
      `INSERT INTO offers (id, kind, title, currency, price_minor, departure, arrival, transport_type, departs_at, seats)
       VALUES ('tr-1', 'transport', 'Tunis → Rome', 'EUR', 9500, 'Tunis', 'Rome', 'Flight', '2027-03-15T08:10:00Z', 1)`,
    ),
    env.DB.prepare(
      `INSERT INTO offers (id, kind, title, currency, price_minor, location, max_guests, available_from, available_until)
       VALUES ('stay-1', 'stay', 'Casa do Alecrim', 'EUR', 8000, 'Lisbon', 4, '2026-11-01', '2027-12-31')`,
    ),
    env.DB.prepare(
      `INSERT INTO offers (id, kind, title, currency, price_minor, destination, valid_from, valid_until)
       VALUES ('pack-lisbon', 'pack', 'Lisbon city break', 'USD', 42000, 'Lisbon, Portugal', '2026-01-01', '2027-06-30')`,
    ),
  ]);
}
