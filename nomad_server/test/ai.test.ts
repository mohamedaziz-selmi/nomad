import { env } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';

import { amountInText, parsePreferences } from '../src/ai';
import type { AiModel } from '../src/gemini';
import { seedOffers, setup } from './helpers';

const alice = 'uid:alice';

/** Gemini stand-in: answers in order and keeps what it was asked. */
class FakeAi implements AiModel {
  constructor(private answers: unknown[] = []) {}
  prompts: { system: string; prompt: string }[] = [];
  fail = false;

  async json<T>(input: { system: string; prompt: string; deadline: number }): Promise<T> {
    this.prompts.push(input);
    if (input.deadline - Date.now() > 25_000) throw new Error('AI call without a deadline');
    if (this.fail) throw new Error('Gemini 429: quota');
    return (this.answers.shift() ?? {}) as T;
  }
}

beforeEach(async () => {
  await seedOffers();
  await env.DB.prepare(
    `INSERT INTO offers (id, kind, title, description, currency, price_minor, destination, duration_days, includes_transport, includes_accommodation)
     VALUES ('pack-hammamet', 'pack', 'Hammamet Beach Package', 'Seaside hotel near the beach', 'TND', 875000, 'Hammamet, Tunisia', 7, 1, 1)`,
  ).run();
});

const istanbul = {
  trip: { title: 'Istanbul', destination: 'Istanbul', startDate: '2027-05-01', endDate: '2027-05-06', travelers: 1 },
  budget: { amount: 1500, currency: 'TND' },
  items: [
    { kind: 'transport', label: 'Tunis → Istanbul', amount: 450, currency: 'TND', status: 'confirmed' },
    { kind: 'stay', label: 'Hotel in Sultanahmet', amount: 700, currency: 'TND', status: 'confirmed' },
    { kind: 'other', label: 'Food & visits', amount: 500, currency: 'TND', status: 'estimated' },
  ],
};

describe('AI Budget Assistant', () => {
  it('computes the Istanbul example on the server and lets Gemini explain it', async () => {
    const ai = new FakeAi([
      { summary: 'Your trip exceeds your budget by 150.000 TND.', recommendations: ['Choose a cheaper hotel.'], alternativeIds: [] },
    ]);
    const { call } = setup({ ai });
    const result = (await call('POST', '/api/ai/budget-assistant', { token: alice, body: istanbul })).body;

    expect(result).toMatchObject({
      currency: 'TND',
      currencyExponent: 3,
      budgetMinor: 1_500_000,
      totalMinor: 1_650_000,
      confirmedMinor: 1_150_000,
      estimatedMinor: 500_000,
      remainingMinor: -150_000,
      status: 'exceeded',
    });
    expect(result.breakdown).toEqual([
      { kind: 'transport', totalMinor: 450_000, shareOfCost: 27.3, shareOfBudget: 30 },
      { kind: 'stay', totalMinor: 700_000, shareOfCost: 42.4, shareOfBudget: 46.7 },
      { kind: 'other', totalMinor: 500_000, shareOfCost: 30.3, shareOfBudget: 33.3 },
    ]);
    expect(result.advice).toEqual({
      source: 'gemini',
      summary: 'Your trip exceeds your budget by 150.000 TND.',
      answer: null,
      recommendations: ['Choose a cheaper hotel.'],
    });
    // Gemini got NOMAD's figures, already computed.
    const facts = JSON.parse(ai.prompts[0]!.prompt);
    expect(facts.totalCost).toBe('1650.000 TND');
    expect(facts.overBudgetBy).toBe('150.000 TND');
  });

  it('answers “Can I organize this trip with 1,000 TND?” with server maths', async () => {
    const ai = new FakeAi([{ summary: 's', answer: 'No, it is 650.000 TND short.', recommendations: ['r'] }]);
    const { call } = setup({ ai });
    const result = (
      await call('POST', '/api/ai/budget-assistant', {
        token: alice,
        body: { ...istanbul, question: 'Can I organize this trip with 1,000 TND?' },
      })
    ).body;
    expect(result.whatIf).toEqual({ budgetMinor: 1_000_000, remainingMinor: -650_000, fits: false });
    expect(JSON.parse(ai.prompts[0]!.prompt).questionBudgetCheck).toEqual({
      askedBudget: '1000.000 TND',
      fits: false,
      difference: '650.000 TND',
    });
    expect(result.advice.answer).toBe('No, it is 650.000 TND short.');
  });

  it('prices catalogue bookings from the catalogue and keeps other currencies apart', async () => {
    const { call } = setup({ ai: undefined });
    const result = (
      await call('POST', '/api/ai/budget-assistant', {
        token: alice,
        body: {
          trip: { destination: 'Lisbon', startDate: '2026-12-10', endDate: '2026-12-13', travelers: 2 },
          budget: { amount: 1000, currency: 'EUR' },
          items: [
            { kind: 'stay', label: 'Casa', amount: 1, currency: 'EUR', status: 'confirmed', offerId: 'stay-1', nights: 3 },
            { kind: 'pack', label: 'Lisbon pack', amount: 1, currency: 'USD', status: 'estimated', offerId: 'pack-lisbon' },
          ],
        },
      })
    ).body;
    expect(result.items).toEqual([
      { kind: 'stay', label: 'Casa', amountMinor: 24000, status: 'confirmed', priceSource: 'catalogue' },
    ]);
    expect(result.excluded).toEqual([
      { kind: 'pack', label: 'Lisbon pack', amountMinor: 84000, currency: 'USD', currencyExponent: 2 },
    ]);
    expect(result.totalMinor).toBe(24000);
    expect(result.advice.source).toBe('rules');
    expect(result.notice).toContain('not set up');
  });

  it('suggests cheaper catalogue options for the destination, never invented ones', async () => {
    const ai = new FakeAi([
      { summary: 's', recommendations: ['Switch to the cheaper flight.'], alternativeIds: ['tr-1', 'made-up-offer'] },
    ]);
    const { call } = setup({ ai });
    const result = (
      await call('POST', '/api/ai/budget-assistant', {
        token: alice,
        body: {
          trip: { destination: 'Rome, Italy', startDate: '2027-03-15', endDate: '2027-03-18', travelers: 1 },
          budget: { amount: 300, currency: 'EUR' },
          items: [{ kind: 'transport', label: 'Expensive flight', amount: 300, currency: 'EUR', status: 'estimated' }],
        },
      })
    ).body;
    expect(result.alternatives).toEqual([
      expect.objectContaining({ id: 'tr-1', kind: 'transport', costMinor: 9500, savingMinor: 20500, replaces: 'Expensive flight', recommended: true }),
    ]);
  });

  it('falls back to NOMAD’s own advice when Gemini fails or the daily limit is reached', async () => {
    const ai = new FakeAi();
    ai.fail = true;
    const failing = setup({ ai });
    const result = (await failing.call('POST', '/api/ai/budget-assistant', { token: alice, body: istanbul })).body;
    expect(result.status).toBe('exceeded');
    expect(result.advice.source).toBe('rules');
    expect(result.advice.summary).toContain('exceed your budget');
    expect(result.notice).toContain('unavailable');

    const limited = setup({ ai: new FakeAi([{ summary: 'ok', recommendations: ['r'] }]), aiDailyLimit: 1 });
    // A fresh user: the failed request above already counted against Alice's allowance.
    const bob = 'uid:bob';
    expect((await limited.call('POST', '/api/ai/budget-assistant', { token: bob, body: istanbul })).body.advice.source).toBe('gemini');
    const second = (await limited.call('POST', '/api/ai/budget-assistant', { token: bob, body: istanbul })).body;
    expect(second.advice.source).toBe('rules');
    expect(second.notice).toContain('today');
  });

  it('needs sign-in and valid figures', async () => {
    const { call } = setup();
    expect((await call('POST', '/api/ai/budget-assistant', { body: istanbul })).status).toBe(401);
    const bad = await call('POST', '/api/ai/budget-assistant', { token: alice, body: { ...istanbul, budget: { amount: -5, currency: 'TND' } } });
    expect(bad.status).toBe(400);
  });
});

describe('AI Travel Pack Recommendations', () => {
  const request = 'I want a 7-day beach vacation in Tunisia for two people, with a budget of 2,000 TND. I prefer accommodation near the beach.';

  it('ranks only real, bookable packs; totals and budget fit come from the server', async () => {
    const ai = new FakeAi([
      { destination: 'Tunisia', tripType: 'beach', durationDays: 7, travelers: 2, budgetAmount: 2000, budgetCurrency: 'TND', mustInclude: ['accommodation'] },
      {
        ranking: [
          { id: 'pack-hammamet', match: 'strong', reason: 'Beach hotel, 7 days, within budget.' },
          { id: 'pack-sousse-invented', match: 'good', reason: 'Not a real pack.' },
          { id: 'pack-lisbon', match: 'partial', reason: 'A city alternative.' },
        ],
        note: null,
      },
    ]);
    const { call } = setup({ ai });
    const result = (await call('POST', '/api/ai/recommend-travel-packs', { token: alice, body: { request } })).body;

    expect(result.source).toBe('gemini');
    expect(result.understood).toMatchObject({ travelers: 2, budgetAmount: 2000, budgetCurrency: 'TND', durationDays: 7 });
    expect(result.results.map((r: { offer: { id: string } }) => r.offer.id)).toEqual(['pack-hammamet', 'pack-lisbon']);
    expect(result.results[0]).toMatchObject({
      totalMinor: 1_750_000,
      currency: 'TND',
      fitsBudget: true,
      includesRequired: true,
      match: 'strong',
      reason: 'Beach hotel, 7 days, within budget.',
    });
    // Different currency from the budget: no fit claimed.
    expect(result.results[1]).toMatchObject({ totalMinor: 84000, currency: 'USD', fitsBudget: null });

    const sent = JSON.parse(ai.prompts[1]!.prompt);
    expect(sent.packs.map((p: { id: string }) => p.id).sort()).toEqual(['pack-hammamet', 'pack-lisbon']);
    expect(sent.packs.find((p: { id: string }) => p.id === 'pack-hammamet').totalForTravelers).toBe('1750.000 TND');
  });

  it('without Gemini, matches with NOMAD’s own scoring', async () => {
    const { call } = setup({ ai: undefined });
    const result = (await call('POST', '/api/ai/recommend-travel-packs', { token: alice, body: { request } })).body;
    expect(result.source).toBe('rules');
    expect(result.results[0]).toMatchObject({ offer: expect.objectContaining({ id: 'pack-hammamet' }), fitsBudget: true });
    expect(result.results[0].match).toBe('strong');
  });

  it('leaves out packs that are not bookable today', async () => {
    await env.DB.prepare(`UPDATE offers SET valid_until = '2026-11-30' WHERE id = 'pack-hammamet'`).run();
    const { call } = setup({ ai: undefined });
    const result = (await call('POST', '/api/ai/recommend-travel-packs', { token: alice, body: { request } })).body;
    expect(result.results.map((r: { offer: { id: string } }) => r.offer.id)).not.toContain('pack-hammamet');
  });

  it('needs sign-in and a request', async () => {
    const { call } = setup();
    expect((await call('POST', '/api/ai/recommend-travel-packs', { body: { request } })).status).toBe(401);
    expect((await call('POST', '/api/ai/recommend-travel-packs', { token: alice, body: { request: '' } })).status).toBe(400);
  });
});

describe('text parsing', () => {
  it('reads amounts and currencies', () => {
    expect(amountInText('Can I organize this trip with 1,000 TND?')).toEqual({ amount: 1000, currency: 'TND' });
    expect(amountInText('with €1.500')).toEqual({ amount: 1500, currency: 'EUR' });
    expect(amountInText('about 750 dinars')).toEqual({ amount: 750, currency: 'TND' });
    expect(amountInText('no numbers here')).toBeNull();
  });

  it('reads simple preferences without AI', () => {
    expect(parsePreferences('7-day beach trip for two people, budget 2,000 TND, hotel please')).toMatchObject({
      tripType: 'beach',
      durationDays: 7,
      travelers: 2,
      budgetAmount: 2000,
      budgetCurrency: 'TND',
      mustInclude: ['accommodation'],
    });
  });
});
