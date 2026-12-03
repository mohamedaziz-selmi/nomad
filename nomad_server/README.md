# nomad_server

The payments backend: a Cloudflare Worker with a D1 database. It keeps the
priced offer catalogue, creates Stripe PaymentIntents and records each
payment's status from Stripe. Firebase stays on the Spark plan: the Worker only
checks Firebase Auth ID tokens, with Google's public keys.

The app never sends an amount. It names an offer (plus dates or travellers),
and the server prices it from D1:

| Booking   | Price                                   |
|-----------|-----------------------------------------|
| transport | one seat at the offer's fare            |
| stay      | nights × nightly rate                   |
| pack      | price per traveller × travellers        |

A payment's status (`pending`, `processing`, `paid`, `failed`, `cancelled`,
`refunded`, `partiallyRefunded`) only ever comes from Stripe, through a
signature-checked webhook or a server-side re-read of the PaymentIntent.

## Run locally

```sh
npm install
npm run db:migrate:local
npm run db:seed:local
npm run dev            # http://localhost:8787  (Android emulator: http://10.0.2.2:8787)
npm test               # Stripe and Firebase faked; no keys or network needed
npm run typecheck
```

Without Stripe keys the Worker runs and serves the catalogue and quotes;
`/health` reports `"payments": false` and payment routes answer 503.

## Real Stripe test (Test Mode)

With `.dev.vars` filled in, run in three terminals:

```sh
npm run dev
stripe listen --forward-to localhost:8787/webhooks/stripe
npm run e2e
```

It signs in to Firebase anonymously like the app, pays with Stripe's test
payment methods and checks success, decline, cancel, duplicate prevention,
stay and pack pricing, refund sync and webhook signatures.

## Routes

See the comment at the top of `src/app.ts`.

## Deploy (when ready)

```sh
npx wrangler login
npx wrangler d1 create nomad        # put the printed database_id in wrangler.jsonc
npm run db:migrate:remote
npm run db:seed:remote
npx wrangler deploy
```

Stripe keys are added last; see the project notes for where each key goes.
