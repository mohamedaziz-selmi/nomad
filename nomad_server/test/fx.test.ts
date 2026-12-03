import { env } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';

import { exchangeRateApi, type RateSource } from '../src/rates';
import { seedOffers, setup } from './helpers';

const alice = 'uid:alice';
const attribution = { title: 'Rates By Exchange Rate API', uri: 'https://www.exchangerate-api.com' };

/** ExchangeRate-API stand-in: one rate table per base, answered in order. */
class FakeRates implements RateSource {
  constructor(private tables: Record<string, number>[]) {}
  readonly attribution = attribution;
  calls: string[] = [];
  fail = false;

  async latest(base: string) {
    this.calls.push(base);
    if (this.fail) throw new Error('ExchangeRate-API 503');
    return { rates: { [base]: 1, ...this.tables.shift()! }, asOf: '2026-11-03' };
  }
}

/** [token] null: an anonymous caller. */
const convert = (ctx: ReturnType<typeof setup>, amount: number, from: string, to: string, token: string | null = alice) =>
  ctx.call('POST', '/api/fx/convert', { token: token ?? undefined, body: { amount, from, to } });

beforeEach(seedOffers);

describe('currency conversion', () => {
  it('converts with the source’s rate; the server does the maths and rounds to the currency', async () => {
    const rates = new FakeRates([{ TND: 3.364273, USD: 1.119485 }]);
    const ctx = setup({ rates });
    const result = (await convert(ctx, 95, 'EUR', 'TND')).body;
    expect(result).toMatchObject({
      amount: 95,
      from: 'EUR',
      to: 'TND',
      rate: 3.364273,
      converted: 319.606,
      currencyExponent: 3,
      asOf: '2026-11-03',
      cached: false,
      sources: [attribution],
      source: 'Rates By Exchange Rate API',
    });
    expect(rates.calls).toEqual(['EUR']);
  });

  it('caches every rate of the base, and works both ways, without fetching again', async () => {
    const rates = new FakeRates([{ TND: 3.4, USD: 1.1 }]);
    const ctx = setup({ rates });
    await convert(ctx, 1, 'EUR', 'TND');
    const usd = (await convert(ctx, 10, 'EUR', 'USD')).body;
    const back = (await convert(ctx, 340, 'TND', 'EUR')).body;
    expect([usd.converted, usd.cached]).toEqual([11, true]);
    expect([back.converted, back.cached]).toEqual([100, true]);
    expect(rates.calls).toEqual(['EUR']);
  });

  it('fetches again after the cache expires', async () => {
    const rates = new FakeRates([{ TND: 3.4 }, { TND: 3.45 }]);
    const ctx = setup({ rates });
    await convert(ctx, 1, 'EUR', 'TND');
    ctx.clock.advanceMinutes(7 * 60);
    const later = (await convert(ctx, 1, 'EUR', 'TND')).body;
    expect([later.rate, later.cached]).toEqual([3.45, false]);
  });

  it('rejects an implausible jump and keeps the last good rate', async () => {
    const rates = new FakeRates([{ TND: 3.4 }, { TND: 34 }]);
    const ctx = setup({ rates });
    await convert(ctx, 1, 'EUR', 'TND');
    ctx.clock.advanceMinutes(7 * 60);
    expect((await convert(ctx, 1, 'EUR', 'TND')).body.rate).toBe(3.4);
  });

  it('when the source is down, uses the last known rate or says so', async () => {
    const rates = new FakeRates([{ TND: 3.4 }]);
    const ctx = setup({ rates });
    await convert(ctx, 1, 'EUR', 'TND');
    ctx.clock.advanceMinutes(7 * 60);
    rates.fail = true;
    const stale = (await convert(ctx, 1, 'EUR', 'TND')).body;
    expect([stale.rate, stale.cached]).toEqual([3.4, true]);

    const none = await convert(ctx, 1, 'GBP', 'TND');
    expect([none.status, none.body.error]).toEqual([503, 'fx_unavailable']);
  });

  it('says when a currency is not offered', async () => {
    const ctx = setup({ rates: new FakeRates([{ TND: 3.4 }]) });
    const result = await convert(ctx, 1, 'EUR', 'XYZ');
    expect([result.status, result.body.error]).toEqual([400, 'fx_unsupported']);
  });

  it('same currency needs no lookup; bad input and anonymous callers are refused', async () => {
    const rates = new FakeRates([]);
    const ctx = setup({ rates });
    expect((await convert(ctx, 12.5, 'TND', 'TND')).body.converted).toBe(12.5);
    expect(rates.calls).toEqual([]);
    expect((await convert(ctx, 1, 'euro', 'TND')).status).toBe(400);
    expect((await convert(ctx, -1, 'EUR', 'TND')).status).toBe(400);
    expect((await convert(ctx, 1, 'EUR', 'TND', null)).status).toBe(401);
  });

  it('stops at the daily limit, but cached rates keep working', async () => {
    const ctx = setup({ rates: new FakeRates([{ TND: 3.4 }]), fxDailyLimit: 1 });
    await convert(ctx, 1, 'EUR', 'TND');
    expect((await convert(ctx, 1, 'EUR', 'TND')).status).toBe(200);
    const limited = await convert(ctx, 1, 'USD', 'TND');
    expect([limited.status, limited.body.error]).toEqual([429, 'fx_limit']);
  });

  it('keeps the rates to the currencies the app offers, plus the one asked for', async () => {
    const ctx = setup({ rates: new FakeRates([{ TND: 3.4, USD: 1.1, GBP: 0.85, XAF: 655.9, ISK: 150 }]) });
    await convert(ctx, 1, 'EUR', 'TND');
    const { results } = await env.DB.prepare(`SELECT quote FROM fx_rates WHERE base = 'EUR' ORDER BY quote`).all();
    expect(results.map((r) => r['quote'])).toEqual(['GBP', 'TND', 'USD']);
  });
});

describe('ExchangeRate-API client', () => {
  const answer = (body: unknown, status = 200) => (async () => new Response(JSON.stringify(body), { status })) as unknown as typeof fetch;

  it('reads the open access format', async () => {
    const source = exchangeRateApi(
      answer({
        result: 'success',
        provider: 'https://www.exchangerate-api.com',
        time_last_update_unix: 1793664151,
        base_code: 'EUR',
        rates: { EUR: 1, TND: 3.364273, USD: 1.119485 },
      }),
    );
    expect(await source.latest('EUR')).toEqual({ rates: { EUR: 1, TND: 3.364273, USD: 1.119485 }, asOf: '2026-11-03' });
    expect(source.attribution.title).toBe('Rates By Exchange Rate API');
  });

  it('refuses errors and answers for another base', async () => {
    await expect(exchangeRateApi(answer({ result: 'error', 'error-type': 'unsupported-code' })).latest('XYZ')).rejects.toThrow(
      /unsupported-code/,
    );
    await expect(exchangeRateApi(answer({ result: 'success', base_code: 'USD', rates: {} })).latest('EUR')).rejects.toThrow();
    await expect(exchangeRateApi(answer({}, 429)).latest('EUR')).rejects.toThrow(/429/);
  });
});
