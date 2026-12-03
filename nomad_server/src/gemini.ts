/**
 * Gemini, server side only: the API key is a Worker secret (GEMINI_API_KEY).
 * Used for language (understanding requests, ranking, explanations), never
 * for prices or totals: the Worker computes those and checks every answer.
 */
export interface AiModel {
  /**
   * Asks for JSON matching [schema] (Gemini's OpenAPI subset). Gives up at
   * [deadline] (epoch ms) so the caller can still answer in time. Throws on any failure.
   */
  json<T>(input: { system: string; prompt: string; schema: Record<string, unknown>; deadline: number }): Promise<T>;
}

/** Gemini's "busy" answers, worth one quick retry. */
const retryable = new Set([429, 500, 503]);

export class AiError extends Error {}

interface GeminiReply {
  candidates?: { content?: { parts?: { text?: string }[] }; finishReason?: string }[];
}

export function geminiModel(apiKey: string, model: string, fetcher: typeof fetch = fetch): AiModel {
  const url = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent`;

  async function generate(payload: Record<string, unknown>, deadline: number): Promise<GeminiReply> {
    const request = JSON.stringify(payload);
    let response: Response | undefined;
    for (let attempt = 0; attempt < 2; attempt++) {
      const left = deadline - Date.now();
      if (left < 1_500) throw new AiError('Gemini: no time left');
      try {
        response = await fetcher(url, {
          method: 'POST',
          headers: { 'content-type': 'application/json', 'x-goog-api-key': apiKey },
          body: request,
          signal: AbortSignal.timeout(left),
        });
      } catch (error) {
        throw new AiError(`Gemini unreachable or too slow: ${error instanceof Error ? error.message : String(error)}`);
      }
      // Busy: one more try if there is time for it.
      if (!retryable.has(response.status) || attempt === 1 || deadline - Date.now() < 6_000) break;
      await new Promise((resolve) => setTimeout(resolve, 800));
    }
    if (!response!.ok) {
      // The body explains quota or key problems; it never contains the key.
      throw new AiError(`Gemini ${response!.status}: ${(await response!.text()).slice(0, 200)}`);
    }
    return (await response!.json()) as GeminiReply;
  }

  return {
    async json<T>({ system, prompt, schema, deadline }: { system: string; prompt: string; schema: Record<string, unknown>; deadline: number }) {
      const body = await generate(
        {
          systemInstruction: { parts: [{ text: system }] },
          contents: [{ role: 'user', parts: [{ text: prompt }] }],
          generationConfig: { temperature: 0.2, responseMimeType: 'application/json', responseSchema: schema },
        },
        deadline,
      );
      const text = body.candidates?.[0]?.content?.parts?.map((part) => part.text ?? '').join('') ?? '';
      try {
        return JSON.parse(text) as T;
      } catch {
        throw new AiError(`Gemini returned no usable JSON (${body.candidates?.[0]?.finishReason ?? 'no candidate'})`);
      }
    },
  };
}

/** Trims model text for display; models are not trusted to keep within limits. */
export function clean(value: unknown, max: number): string {
  return typeof value === 'string' ? value.replace(/\s+/g, ' ').trim().slice(0, max) : '';
}
