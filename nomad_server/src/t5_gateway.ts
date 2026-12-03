import { HttpError } from './http';
import type { TranslationGateway } from './deps';

/** Calls a private, self-hosted Transformers/PyTorch service. */
export function t5Gateway(baseUrl: string, token: string, timeoutMs = 20_000): TranslationGateway {
  const endpoint = baseUrl.replace(/\/+$/, '') + '/v1/translate';
  return {
    async translate(input) {
      const controller = new AbortController();
      const timer = setTimeout(() => controller.abort(), timeoutMs);
      try {
        const response = await fetch(endpoint, {
          method: 'POST',
          headers: { 'content-type': 'application/json', authorization: `Bearer ${token}` },
          body: JSON.stringify(input),
          signal: controller.signal,
        });
        const body = (await response.json().catch(() => null)) as { translations?: unknown; source?: unknown; error?: unknown } | null;
        if (!response.ok) throw new HttpError(502, 'translation_unavailable', typeof body?.error === 'string' ? body.error : 'Translation service unavailable.');
        if (!Array.isArray(body?.translations) || body.translations.length !== input.texts.length || body.translations.some((v) => typeof v !== 'string')) {
          throw new HttpError(502, 'translation_invalid', 'Translation service returned an invalid response.');
        }
        return { translations: body.translations as string[], source: typeof body.source === 'string' ? body.source : null };
      } catch (error) {
        if (error instanceof HttpError) throw error;
        throw new HttpError(502, 'translation_unavailable', 'Translation service unavailable.');
      } finally {
        clearTimeout(timer);
      }
    },
  };
}
