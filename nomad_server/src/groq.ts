/**
 * Groq, server side only: the API key is a Worker secret (GROQ_API_KEY).
 * Used by Feedback & Support (review writing, complaint replies, quality
 * insights). Groq's chat API is OpenAI-compatible; answers are JSON objects.
 */
import { AiError, type AiModel } from './gemini';

/** Groq's "busy" answers, worth one quick retry. */
const retryable = new Set([429, 500, 502, 503]);

interface GroqReply {
  choices?: { message?: { content?: string }; finish_reason?: string }[];
}

export function groqModel(apiKey: string, model: string, fetcher: typeof fetch = fetch): AiModel {
  const url = 'https://api.groq.com/openai/v1/chat/completions';

  async function complete(payload: Record<string, unknown>, deadline: number): Promise<GroqReply> {
    const request = JSON.stringify(payload);
    let response: Response | undefined;
    for (let attempt = 0; attempt < 2; attempt++) {
      const left = deadline - Date.now();
      if (left < 1_500) throw new AiError('Groq: no time left');
      try {
        response = await fetcher(url, {
          method: 'POST',
          headers: { 'content-type': 'application/json', authorization: `Bearer ${apiKey}` },
          body: request,
          signal: AbortSignal.timeout(left),
        });
      } catch (error) {
        throw new AiError(`Groq unreachable or too slow: ${error instanceof Error ? error.message : String(error)}`);
      }
      if (!retryable.has(response.status) || attempt === 1 || deadline - Date.now() < 6_000) break;
      await new Promise((resolve) => setTimeout(resolve, 800));
    }
    if (!response!.ok) {
      // The body explains quota or key problems; it never contains the key.
      throw new AiError(`Groq ${response!.status}: ${(await response!.text()).slice(0, 200)}`);
    }
    return (await response!.json()) as GroqReply;
  }

  return {
    async json<T>({ system, prompt, schema, deadline }: { system: string; prompt: string; schema: Record<string, unknown>; deadline: number }) {
      const body = await complete(
        {
          model,
          temperature: 0.4,
          // gpt-oss models think before answering; a little is enough for drafts and keeps them fast.
          ...(model.startsWith('openai/gpt-oss') ? { reasoning_effort: 'low' } : {}),
          // JSON mode: Groq checks the answer is one JSON object.
          response_format: { type: 'json_object' },
          messages: [
            { role: 'system', content: `${system}\n\nReply with a single JSON object that follows this schema:\n${JSON.stringify(schema)}` },
            { role: 'user', content: prompt },
          ],
        },
        deadline,
      );
      const text = body.choices?.[0]?.message?.content ?? '';
      try {
        const parsed = JSON.parse(text) as unknown;
        if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) throw new Error('not an object');
        return parsed as T;
      } catch {
        throw new AiError(`Groq returned no usable JSON (${body.choices?.[0]?.finish_reason ?? 'no choice'})`);
      }
    },
  };
}
