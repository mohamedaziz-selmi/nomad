import type { TokenVerifier } from './auth';
import type { Mailer } from './email';
import type { AiModel } from './gemini';
import type { RateSource } from './rates';
import type { PaymentProvider, WebhookVerifier } from './stripe';

/** Authenticated gateway to the self-hosted T5 translation service. */
export interface TranslationGateway {
  translate(input: { texts: string[]; target: string; source?: string }): Promise<{ translations: string[]; source?: string | null }>;
}

/** Everything the handlers use, so tests can swap Stripe and Firebase for fakes. */
export interface Deps {
  db: D1Database;
  verifyToken: TokenVerifier;
  /** Undefined until a Stripe secret key is configured. */
  provider?: PaymentProvider;
  /** Undefined until a webhook signing secret is configured. */
  webhooks?: WebhookVerifier;
  holdMinutes: number;
  now: () => Date;
  /** Undefined until the Gmail App Password is configured: no emails are sent. */
  mailer?: Mailer;
  /** Work that may finish after the response (emails); the Worker keeps it alive. */
  defer: (work: Promise<unknown>) => void;
  /** Undefined until GEMINI_API_KEY is configured: the assistants answer with rules only. */
  ai?: AiModel;
  /** Undefined until GROQ_API_KEY is configured: Feedback's AI help answers 503. */
  feedbackAi?: AiModel;
  /** AI requests per user, per assistant, per day. */
  aiDailyLimit: number;
  /** Exchange rates for the currency converter. */
  rates?: RateSource;
  /** Exchange-rate lookups per user per day (cached rates are free). */
  fxDailyLimit: number;
  /** Undefined until the self-hosted T5 service is configured. */
  translation?: TranslationGateway;
}
