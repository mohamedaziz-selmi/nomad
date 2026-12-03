// End-to-end check of the payments Worker against real Stripe (Test Mode).
//
// Needs, in three terminals from nomad_server/:
//   1. npm run dev                                                 (with .dev.vars filled in)
//   2. stripe listen --forward-to localhost:8787/webhooks/stripe    (its whsec_ is in .dev.vars)
//   3. npm run e2e
//
// The script plays the customer: it signs in to Firebase anonymously (like the
// app), asks the Worker for payments, then completes them with Stripe's test
// payment methods (pm_card_visa, pm_card_chargeDeclined) through the Stripe API.
// It reads the secret key from .dev.vars for that; the app never has it.

import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';

const base = process.env.WORKER_URL ?? 'http://localhost:8787';
const vars = Object.fromEntries(
  readFileSync(new URL('../.dev.vars', import.meta.url), 'utf8')
    .split(/\r?\n/)
    .filter((line) => /^\s*[A-Z_]+\s*=/.test(line))
    .map((line) => line.split(/=(.*)/s).map((part) => part.trim())),
);
const secretKey = vars.STRIPE_SECRET_KEY ?? '';
if (!secretKey.startsWith('sk_test_')) throw new Error('.dev.vars needs a Stripe TEST secret key (sk_test_…).');

// The Firebase web API key is public (it ships in every Firebase app).
const options = readFileSync(new URL('../../nomad_app/lib/firebase_options.dart', import.meta.url), 'utf8');
const firebaseApiKey = /apiKey:\s*'([^']+)'/.exec(options)?.[1];
if (!firebaseApiKey) throw new Error('No apiKey found in nomad_app/lib/firebase_options.dart');

let passed = 0;
let failed = 0;
function check(name, ok, detail = '') {
  if (ok) passed++;
  else failed++;
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}${ok || !detail ? '' : `\n      ${detail}`}`);
}
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function anonymousToken() {
  const response = await fetch(`https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=${firebaseApiKey}`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ returnSecureToken: true }),
  });
  const body = await response.json();
  if (!body.idToken) {
    throw new Error(`Firebase anonymous sign-in failed (${body.error?.message}). Enable Anonymous in Firebase Console → Authentication.`);
  }
  return body.idToken;
}

async function worker(method, path, token, body) {
  const response = await fetch(`${base}${path}`, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: response.status, body: await response.json() };
}

async function stripe(method, path, form = {}) {
  const response = await fetch(`https://api.stripe.com/v1${path}`, {
    method,
    headers: { authorization: `Bearer ${secretKey}`, 'content-type': 'application/x-www-form-urlencoded' },
    body: method === 'GET' ? undefined : new URLSearchParams(form),
  });
  return { status: response.status, body: await response.json() };
}

/** Pays as the customer would in the PaymentSheet. */
const confirm = (intent, paymentMethod) =>
  stripe('POST', `/payment_intents/${intent}/confirm`, { payment_method: paymentMethod, return_url: 'https://nomad.invalid/return' });

/** The payment row as the webhook left it (read straight from the local D1, without asking the Worker). */
function storedStatus(paymentId) {
  const out = execFileSync(
    'npx',
    ['wrangler', 'd1', 'execute', 'nomad', '--local', '--json', '--command', `SELECT status, amount_refunded_minor FROM payments WHERE id = '${paymentId}'`],
    { encoding: 'utf8', shell: true },
  );
  return JSON.parse(out)[0].results[0];
}

async function waitForWebhook(paymentId, status) {
  for (let i = 0; i < 20; i++) {
    const row = storedStatus(paymentId);
    if (row?.status === status) return row;
    await sleep(1000);
  }
  return storedStatus(paymentId);
}

const run = Date.now().toString(36);
const health = await worker('GET', '/health');
check('Worker is up with Stripe and webhook secrets', health.body.payments && health.body.webhooks, JSON.stringify(health.body));
if (!health.body.payments || !health.body.webhooks) process.exit(1);

const token = await anonymousToken();
check('Firebase anonymous sign-in works', true);
check('Unsigned requests are refused', (await worker('POST', '/payments', null, {})).status === 401);

// 1. Transport: success, duplicate prevention, webhook sync.
const flight = { bookingType: 'transport', bookingId: `e2e-${run}-flight`, offerId: 'tr-tun-fco-0315', amountMinor: 1 };
const first = await worker('POST', '/payments', token, flight);
check('Transport payment created at the catalogue price (client amount ignored)', first.status === 201 && first.body.payment.amountMinor === 9500, JSON.stringify(first.body));
const again = await worker('POST', '/payments', token, flight);
check('Pressing Pay twice reuses the same PaymentIntent', again.body.payment?.stripeReference === first.body.payment.stripeReference);
const paid = await confirm(first.body.payment.stripeReference, 'pm_card_visa');
check('Stripe accepts the test card', paid.body.status === 'succeeded', JSON.stringify(paid.body.error ?? paid.body.status));
const viaWebhook = await waitForWebhook(first.body.payment.id, 'paid');
check('Webhook marked the payment paid', viaWebhook?.status === 'paid', JSON.stringify(viaWebhook));
const duplicate = await worker('POST', '/payments', token, flight);
check('A paid booking cannot be charged again', duplicate.status === 409 && duplicate.body.error === 'already_paid');
const otherUser = await worker('GET', `/payments/${first.body.payment.id}`, await anonymousToken());
check('Another user cannot read the payment', otherUser.status === 404);

// 2. Declined card.
const declined = await worker('POST', '/payments', token, { ...flight, bookingId: `e2e-${run}-declined` });
await confirm(declined.body.payment.stripeReference, 'pm_card_chargeDeclined');
const declinedState = await worker('GET', `/payments/${declined.body.payment.id}`, token);
check('A declined card shows as failed, with Stripe’s message', declinedState.body.payment?.status === 'failed', JSON.stringify(declinedState.body));

// 3. Cancelled payment.
const cancelled = await worker('POST', '/payments', token, { ...flight, bookingId: `e2e-${run}-cancelled` });
const cancel = await worker('POST', `/payments/${cancelled.body.payment.id}/cancel`, token);
const intent = await stripe('GET', `/payment_intents/${cancelled.body.payment.stripeReference}`);
check('Cancelling stops the PaymentIntent at Stripe', cancel.body.payment?.status === 'cancelled' && intent.body.status === 'canceled');

// 4. Stay: nights × nightly rate.
const day = 1 + Math.floor(Math.random() * 300);
const checkIn = new Date(Date.UTC(2027, 0, day)).toISOString().slice(0, 10);
const checkOut = new Date(Date.UTC(2027, 0, day + 3)).toISOString().slice(0, 10);
const stay = await worker('POST', '/payments', token, {
  bookingType: 'stay', bookingId: `e2e-${run}-stay`, offerId: 'stay-lis-alecrim', checkIn, checkOut, guests: 2,
});
check('Stay priced as 3 nights × €80', stay.body.payment?.amountMinor === 24000, JSON.stringify(stay.body));
if (stay.body.payment) {
  await confirm(stay.body.payment.stripeReference, 'pm_card_visa');
  check('Stay payment confirmed by webhook', (await waitForWebhook(stay.body.payment.id, 'paid'))?.status === 'paid');
}

// 5. Pack: one combined payment, price × travellers.
const pack = await worker('POST', '/payments', token, { bookingType: 'pack', bookingId: `e2e-${run}-trip`, offerId: 'pack-lisbon', travelers: 2 });
check('Pack priced as 2 × $420', pack.body.payment?.amountMinor === 84000 && pack.body.payment?.currency === 'USD');
await confirm(pack.body.payment.stripeReference, 'pm_card_visa');
check('Pack payment confirmed by webhook', (await waitForWebhook(pack.body.payment.id, 'paid'))?.status === 'paid');

// 6. Refund synchronisation (refunds are issued here from the Stripe API; the admin screen comes later).
await stripe('POST', '/refunds', { payment_intent: pack.body.payment.stripeReference, amount: '20000' });
const partial = await waitForWebhook(pack.body.payment.id, 'partiallyRefunded');
check('A partial refund syncs as partially refunded', partial?.status === 'partiallyRefunded' && partial.amount_refunded_minor === 20000, JSON.stringify(partial));

// 7. Forged webhook.
const forged = await fetch(`${base}/webhooks/stripe`, {
  method: 'POST',
  headers: { 'stripe-signature': 't=1,v1=forged' },
  body: JSON.stringify({ id: 'evt_forged', type: 'payment_intent.succeeded', data: { object: {} } }),
});
check('A forged webhook is rejected', forged.status === 400);

console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
