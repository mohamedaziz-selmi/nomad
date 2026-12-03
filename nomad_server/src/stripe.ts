import Stripe from 'stripe';

export type PaymentStatus =
  | 'pending'
  | 'processing'
  | 'paid'
  | 'failed'
  | 'cancelled'
  | 'refunded'
  | 'partiallyRefunded';

/** The parts of a Stripe PaymentIntent the ledger needs. */
export interface IntentSnapshot {
  id: string;
  status: string;
  amount: number;
  currency: string;
  clientSecret: string | null;
  lastPaymentError: string | null;
  amountRefunded: number;
  paymentMethod: string | null;
  metadataPaymentId: string | null;
}

export interface CreateIntent {
  paymentId: string;
  amountMinor: number;
  currency: string;
  description: string;
  metadata: Record<string, string>;
}

/** The parts of a Stripe refund the ledger keeps. */
export interface RefundSnapshot {
  id: string;
  paymentIntentId: string | null;
  amount: number;
  currency: string;
  status: string;
  reason: string | null;
  failureReason: string | null;
}

/** Server-side Stripe calls. Tests swap in a fake; production uses [stripeProvider]. */
export interface PaymentProvider {
  createIntent(input: CreateIntent): Promise<IntentSnapshot>;
  retrieveIntent(id: string): Promise<IntentSnapshot>;
  cancelIntent(id: string): Promise<IntentSnapshot>;
  /** Full refund of a payment that must not stand (its hold had lapsed and the place was taken). */
  refundIntent(id: string, idempotencyKey: string): Promise<void>;
  /** An admin refund. [amountMinor] never exceeds what is still refundable (checked by the caller). */
  createRefund(input: {
    intentId: string;
    amountMinor: number;
    reason: RefundReason;
    idempotencyKey: string;
    metadata: Record<string, string>;
  }): Promise<RefundSnapshot>;
  retrieveRefund(id: string): Promise<RefundSnapshot>;
}

export type RefundReason = 'requested_by_customer' | 'duplicate' | 'fraudulent';
export const refundReasons: readonly RefundReason[] = ['requested_by_customer', 'duplicate', 'fraudulent'];

export interface VerifiedEvent {
  id: string;
  type: string;
  paymentIntentId: string | null;
  paymentId: string | null;
  /** Set for refund events (refund.created / .updated / .failed, charge.refund.updated). */
  refundId: string | null;
}

export interface WebhookVerifier {
  /** Throws when the Stripe-Signature header does not match the raw body. */
  verify(rawBody: string, signature: string): Promise<VerifiedEvent>;
}

/** Stripe's state, never the app's, decides a payment's status. */
export function statusFromIntent(intent: IntentSnapshot): PaymentStatus {
  switch (intent.status) {
    case 'succeeded':
      if (intent.amountRefunded <= 0) return 'paid';
      return intent.amountRefunded >= intent.amount ? 'refunded' : 'partiallyRefunded';
    case 'processing':
      return 'processing';
    case 'canceled':
      return 'cancelled';
    case 'requires_payment_method':
      // Stripe returns here after a declined card; the same intent can be retried.
      return intent.lastPaymentError ? 'failed' : 'pending';
    default:
      // requires_confirmation, requires_action (3-D Secure), requires_capture
      return 'pending';
  }
}

function client(secretKey: string): Stripe {
  return new Stripe(secretKey, { httpClient: Stripe.createFetchHttpClient(), maxNetworkRetries: 2 });
}

function snapshot(intent: Stripe.PaymentIntent): IntentSnapshot {
  const charge = typeof intent.latest_charge === 'object' ? intent.latest_charge : null;
  const details = charge?.payment_method_details;
  const card = details?.card;
  const method = card ? `card ${card.brand ?? ''} •••• ${card.last4 ?? ''}`.trim() : (details?.type ?? null);
  return {
    id: intent.id,
    status: intent.status,
    amount: intent.amount,
    currency: intent.currency.toUpperCase(),
    clientSecret: intent.client_secret,
    lastPaymentError: intent.last_payment_error?.message ?? null,
    amountRefunded: charge?.amount_refunded ?? 0,
    paymentMethod: method,
    metadataPaymentId: intent.metadata?.['paymentId'] ?? null,
  };
}

function refundSnapshot(refund: Stripe.Refund): RefundSnapshot {
  const intent = refund.payment_intent;
  return {
    id: refund.id,
    paymentIntentId: typeof intent === 'string' ? intent : (intent?.id ?? null),
    amount: refund.amount,
    currency: refund.currency.toUpperCase(),
    status: refund.status ?? 'pending',
    reason: refund.reason ?? null,
    failureReason: refund.failure_reason ?? null,
  };
}

export function stripeProvider(secretKey: string): PaymentProvider {
  const stripe = client(secretKey);
  return {
    async createIntent(input) {
      const intent = await stripe.paymentIntents.create(
        {
          amount: input.amountMinor,
          currency: input.currency.toLowerCase(),
          automatic_payment_methods: { enabled: true },
          description: input.description,
          metadata: input.metadata,
        },
        // One intent per payment row, even if this request is retried.
        { idempotencyKey: `nomad-create-${input.paymentId}` },
      );
      return snapshot(intent);
    },
    async retrieveIntent(id) {
      return snapshot(await stripe.paymentIntents.retrieve(id, { expand: ['latest_charge'] }));
    },
    async cancelIntent(id) {
      return snapshot(await stripe.paymentIntents.cancel(id, { cancellation_reason: 'abandoned' }));
    },
    async refundIntent(id, idempotencyKey) {
      await stripe.refunds.create({ payment_intent: id, reason: 'requested_by_customer' }, { idempotencyKey });
    },
    async createRefund(input) {
      return refundSnapshot(
        await stripe.refunds.create(
          { payment_intent: input.intentId, amount: input.amountMinor, reason: input.reason, metadata: input.metadata },
          { idempotencyKey: input.idempotencyKey },
        ),
      );
    },
    async retrieveRefund(id) {
      return refundSnapshot(await stripe.refunds.retrieve(id));
    },
  };
}

function intentReference(object: Record<string, unknown>): { intent: string | null; paymentId: string | null } {
  const metadata = object['metadata'] as Record<string, string> | undefined;
  if (object['object'] === 'payment_intent') {
    return { intent: object['id'] as string, paymentId: metadata?.['paymentId'] ?? null };
  }
  const intent = object['payment_intent'];
  return { intent: typeof intent === 'string' ? intent : null, paymentId: null };
}

export function stripeWebhookVerifier(webhookSecret: string): WebhookVerifier {
  // Signature checks need no API key; any placeholder builds the client.
  const stripe = client('sk_test_signature_only');
  const crypto = Stripe.createSubtleCryptoProvider();
  return {
    async verify(rawBody, signature) {
      const event = await stripe.webhooks.constructEventAsync(rawBody, signature, webhookSecret, undefined, crypto);
      const object = event.data.object as unknown as Record<string, unknown>;
      const { intent, paymentId } = intentReference(object);
      const refundId = object['object'] === 'refund' ? (object['id'] as string) : null;
      return { id: event.id, type: event.type, paymentIntentId: intent, paymentId, refundId };
    },
  };
}
