import { createApp } from './app';
import { firebaseVerifier } from './auth';
import type { Deps } from './deps';
import { t5Gateway } from './t5_gateway';
import { gmailMailer, retryNotifications } from './email';
import { geminiModel } from './gemini';
import { groqModel } from './groq';
import { exchangeRateApi } from './rates';
import { expireHolds } from './payments';
import { settleLoyalty } from './loyalty';
import { stripeProvider, stripeWebhookVerifier } from './stripe';

export interface Env {
  DB: D1Database;
  FIREBASE_PROJECT_ID: string;
  HOLD_MINUTES: string;
  ALLOW_LIVE_PAYMENTS: string;
  /** Secret: `wrangler secret put STRIPE_SECRET_KEY` (or .dev.vars locally). */
  STRIPE_SECRET_KEY?: string;
  /** Secret: `wrangler secret put STRIPE_WEBHOOK_SECRET` (or .dev.vars locally). */
  STRIPE_WEBHOOK_SECRET?: string;
  /** The Gmail account that sends NOMAD's emails. */
  GMAIL_USER?: string;
  /** Secret: `wrangler secret put GMAIL_APP_PASSWORD` (Google Account → App passwords). */
  GMAIL_APP_PASSWORD?: string;
  /** Secret: `wrangler secret put GEMINI_API_KEY` (Google AI Studio). */
  GEMINI_API_KEY?: string;
  GEMINI_MODEL?: string;
  /** Secret: `wrangler secret put GROQ_API_KEY` (console.groq.com). Feedback & Support AI. */
  GROQ_API_KEY?: string;
  GROQ_MODEL?: string;
  AI_DAILY_LIMIT?: string;
  FX_DAILY_LIMIT?: string;
  /** Private self-hosted T5 service URL; never expose this in Flutter. */
  T5_INFERENCE_URL?: string;
  /** Secret shared only between Worker and the T5 service. */
  T5_INFERENCE_TOKEN?: string;
}

/** Test-mode keys always work; live keys only when ALLOW_LIVE_PAYMENTS is "true". */
export function usableStripeKey(env: Env): string | undefined {
  const key = env.STRIPE_SECRET_KEY?.trim();
  if (!key) return undefined;
  if (/^(sk|rk)_test_/.test(key)) return key;
  if (/^(sk|rk)_live_/.test(key) && env.ALLOW_LIVE_PAYMENTS === 'true') return key;
  console.error('STRIPE_SECRET_KEY ignored: not a test key and live payments are not allowed.');
  return undefined;
}

export function depsFromEnv(env: Env, ctx?: { waitUntil(work: Promise<unknown>): void }): Deps {
  const key = usableStripeKey(env);
  const webhookSecret = env.STRIPE_WEBHOOK_SECRET?.trim();
  return {
    db: env.DB,
    verifyToken: firebaseVerifier(env.FIREBASE_PROJECT_ID),
    provider: key ? stripeProvider(key) : undefined,
    webhooks: webhookSecret ? stripeWebhookVerifier(webhookSecret) : undefined,
    holdMinutes: Number(env.HOLD_MINUTES) > 0 ? Number(env.HOLD_MINUTES) : 30,
    now: () => new Date(),
    mailer:
      env.GMAIL_USER?.trim() && env.GMAIL_APP_PASSWORD?.trim()
        ? gmailMailer(env.GMAIL_USER.trim(), env.GMAIL_APP_PASSWORD)
        : undefined,
    // Emails are sent after the response, so Stripe and the app never wait on Gmail.
    defer: (work) => (ctx ? ctx.waitUntil(work) : void work.catch((e: unknown) => console.error(e))),
    ai: env.GEMINI_API_KEY?.trim()
      ? geminiModel(env.GEMINI_API_KEY.trim(), env.GEMINI_MODEL?.trim() || 'gemini-3.8-flash')
      : undefined,
    feedbackAi: env.GROQ_API_KEY?.trim()
      ? groqModel(env.GROQ_API_KEY.trim(), env.GROQ_MODEL?.trim() || 'openai/gpt-oss-120b')
      : undefined,
    aiDailyLimit: Number(env.AI_DAILY_LIMIT) > 0 ? Number(env.AI_DAILY_LIMIT) : 30,
    rates: exchangeRateApi(),
    fxDailyLimit: Number(env.FX_DAILY_LIMIT) > 0 ? Number(env.FX_DAILY_LIMIT) : 50,
    translation: env.T5_INFERENCE_URL?.trim() && env.T5_INFERENCE_TOKEN?.trim()
      ? t5Gateway(env.T5_INFERENCE_URL.trim(), env.T5_INFERENCE_TOKEN.trim())
      : undefined,
  };
}

export default {
  fetch(request, env, ctx) {
    return createApp(depsFromEnv(env, ctx)).fetch(request);
  },
  scheduled(_controller, env, ctx) {
    const deps = depsFromEnv(env, ctx);
    ctx.waitUntil(
      (async () => {
        const released = await expireHolds(deps);
        if (released > 0) console.log(`Released ${released} expired payment holds.`);
        const retried = await retryNotifications(deps);
        if (retried > 0) console.log(`Retried ${retried} emails.`);
        // Nomad Rewards: points for bookings that just completed, and any catch-up.
        const awarded = await settleLoyalty(deps);
        if (awarded > 0) console.log(`Awarded loyalty points for ${awarded} completed bookings.`);
      })(),
    );
  },
} satisfies ExportedHandler<Env>;
