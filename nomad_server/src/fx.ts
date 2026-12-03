import type { Caller } from './auth';
import type { Deps } from './deps';
import { HttpError, requireString } from './http';
import { currencyExponent, isoDay } from './pricing';

/** How long a rate is reused before it is fetched again (the source updates daily). */
export const fxCacheHours = 6;
/** A new rate further than this from the last known one is treated as a mistake. */
const maxJump = 0.3;

interface Source {
  title: string;
  uri: string;
}

interface RateRow {
  base: string;
  quote: string;
  rate: number;
  as_of: string | null;
  sources: string;
  fetched_at: string;
}

interface Rate {
  rate: number;
  asOf: string | null;
  sources: Source[];
  fetchedAt: string;
  cached: boolean;
}

const code = /^[A-Z]{3}$/;

/** Currencies kept for each base: those the app offers to convert to. */
const cachedQuotes = new Set(['TND', 'EUR', 'USD', 'GBP', 'CHF', 'CAD', 'AED', 'SAR', 'MAD', 'DZD', 'EGP', 'TRY', 'JPY', 'CNY']);

async function storedRate(deps: Deps, base: string, quote: string): Promise<(Rate & { fresh: boolean }) | null> {
  const freshAfter = new Date(deps.now().getTime() - fxCacheHours * 3_600_000).toISOString();
  // The pair either way round: 1 EUR = 3.36 TND also gives 1 TND = 0.297 EUR.
  const { results } = await deps.db
    .prepare('SELECT * FROM fx_rates WHERE (base = ?1 AND quote = ?2) OR (base = ?2 AND quote = ?1) ORDER BY fetched_at DESC LIMIT 1')
    .bind(base, quote)
    .all<RateRow>();
  const row = results[0];
  if (!row) return null;
  return {
    rate: row.base === base ? row.rate : 1 / row.rate,
    asOf: row.as_of,
    sources: JSON.parse(row.sources) as Source[],
    fetchedAt: row.fetched_at,
    cached: true,
    fresh: row.fetched_at > freshAfter,
  };
}

/**
 * The current rate, 1 [base] = rate [quote]: from the cache when fresh, otherwise
 * fetched from the rate source (all of [base]'s rates are cached at once) and
 * checked before it is used.
 */
async function currentRate(deps: Deps, caller: Caller, base: string, quote: string): Promise<Rate> {
  const known = await storedRate(deps, base, quote);
  if (known?.fresh) return known;

  if (!deps.rates) throw new HttpError(503, 'fx_not_configured', 'Currency conversion is not available right now.');
  const usage = await deps.db
    .prepare(
      `INSERT INTO ai_usage (firebase_uid, day, feature, count) VALUES (?, ?, 'fx', 1)
       ON CONFLICT (firebase_uid, day, feature) DO UPDATE SET count = count + 1 RETURNING count`,
    )
    .bind(caller.uid, isoDay(deps.now()))
    .first<{ count: number }>();
  if ((usage?.count ?? 0) > deps.fxDailyLimit) {
    if (known) return known;
    throw new HttpError(429, 'fx_limit', 'You have reached today’s currency conversions. Try again tomorrow.');
  }

  let latest: { rates: Record<string, number>; asOf: string | null };
  try {
    latest = await deps.rates.latest(base);
  } catch (error) {
    console.error(`FX ${base}: rate source failed`, error instanceof Error ? error.message : error);
    if (known) return known; // an older rate is better than none; its date says how old
    throw new HttpError(503, 'fx_unavailable', 'Couldn’t get an exchange rate right now. Please try again.');
  }

  const rate = latest.rates[quote];
  const plausible =
    typeof rate === 'number' && Number.isFinite(rate) && rate > 0 && (!known || Math.abs(rate / known.rate - 1) <= maxJump);
  if (!plausible) {
    console.error(`FX ${base}/${quote}: rejected rate ${String(rate)} (last known ${known?.rate ?? 'none'})`);
    if (known) return known;
    throw new HttpError(
      rate === undefined ? 400 : 503,
      rate === undefined ? 'fx_unsupported' : 'fx_unavailable',
      rate === undefined ? `${quote} can’t be converted from ${base}.` : 'Couldn’t get a reliable exchange rate right now.',
    );
  }

  // Keep this base's rates to the currencies the app offers, so the next conversion
  // from it is free (a short list: Workers' free plan allows 50 queries per request).
  const fetchedAt = deps.now().toISOString();
  const sources = JSON.stringify([deps.rates.attribution]);
  const upsert = deps.db.prepare(
    `INSERT INTO fx_rates (base, quote, rate, as_of, sources, fetched_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
     ON CONFLICT (base, quote) DO UPDATE SET rate = ?3, as_of = ?4, sources = ?5, fetched_at = ?6`,
  );
  const rows = Object.entries(latest.rates).filter(
    ([to, value]) =>
      (to === quote || cachedQuotes.has(to)) &&
      to !== base &&
      typeof value === 'number' &&
      Number.isFinite(value) &&
      value > 0,
  );
  await deps.db.batch(rows.map(([to, value]) => upsert.bind(base, to, value, latest.asOf, sources, fetchedAt)));
  return { rate, asOf: latest.asOf, sources: [deps.rates.attribution], fetchedAt, cached: false };
}

/**
 * POST /api/fx/convert  { amount, from, to }
 * For display only: a converted amount never changes a saved price or a payment.
 */
export async function convertCurrency(deps: Deps, caller: Caller, body: Record<string, unknown>) {
  const from = requireString(body, 'from', code);
  const to = requireString(body, 'to', code);
  const amount = body['amount'];
  if (typeof amount !== 'number' || !Number.isFinite(amount) || amount < 0 || amount > 1e12) {
    throw new HttpError(400, 'invalid_field', 'amount is invalid');
  }
  const rate: Rate =
    from === to
      ? { rate: 1, asOf: null, sources: [], fetchedAt: deps.now().toISOString(), cached: true }
      : await currentRate(deps, caller, from, to);
  const exponent = currencyExponent(to);
  const converted = Math.round(amount * rate.rate * 10 ** exponent) / 10 ** exponent;
  return {
    amount,
    from,
    to,
    rate: Number(rate.rate.toPrecision(8)),
    converted,
    currencyExponent: exponent,
    asOf: rate.asOf,
    fetchedAt: rate.fetchedAt,
    cached: rate.cached,
    sources: rate.sources,
    source: rate.sources[0]?.title ?? 'same currency',
  };
}
