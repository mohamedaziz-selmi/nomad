import { describe, expect, it } from 'vitest';

import { AiError, geminiModel } from '../src/gemini';

const answer = (json: unknown) =>
  new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: JSON.stringify(json) }] } }] }), { status: 200 });
const busy = () =>
  new Response(JSON.stringify({ error: { code: 503, message: 'This model is currently experiencing high demand.' } }), {
    status: 503,
  });
const ask = { system: 's', prompt: 'p', schema: { type: 'OBJECT' } };

describe('Gemini client', () => {
  it('retries once when Gemini is busy', async () => {
    const replies = [busy(), answer({ ok: true })];
    let calls = 0;
    const model = geminiModel('key', 'model', (async () => {
      calls++;
      return replies.shift()!;
    }) as typeof fetch);
    expect(await model.json({ ...ask, deadline: Date.now() + 20_000 })).toEqual({ ok: true });
    expect(calls).toBe(2);
  });

  it('gives up after a second busy answer', async () => {
    let calls = 0;
    const model = geminiModel('key', 'model', (async () => {
      calls++;
      return busy();
    }) as typeof fetch);
    await expect(model.json({ ...ask, deadline: Date.now() + 20_000 })).rejects.toThrow(/Gemini 503/);
    expect(calls).toBe(2);
  });

  it('does not retry when too little time is left', async () => {
    let calls = 0;
    const model = geminiModel('key', 'model', (async () => {
      calls++;
      return busy();
    }) as typeof fetch);
    await expect(model.json({ ...ask, deadline: Date.now() + 4_000 })).rejects.toBeInstanceOf(AiError);
    expect(calls).toBe(1);
  });

  it('stops waiting at the deadline', async () => {
    const model = geminiModel('key', 'model', ((_url: string, init: RequestInit) =>
      new Promise((_, reject) => init.signal!.addEventListener('abort', () => reject(new Error('aborted'))))) as unknown as typeof fetch);
    const started = Date.now();
    await expect(model.json({ ...ask, deadline: Date.now() + 2_000 })).rejects.toThrow(/too slow/);
    expect(Date.now() - started).toBeLessThan(4_000);
  });
});
