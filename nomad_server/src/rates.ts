/**
 * Exchange rates from ExchangeRate-API's open access endpoint: free, no key,
 * updated once a day, 160+ currencies (TND included). Its terms ask apps to
 * credit "Rates By Exchange Rate API" with a link, which the app shows.
 */
export interface RateSource {
  /** Every rate from [base]: 1 base = rates[quote] quote. Throws on any failure. */
  latest(base: string): Promise<{ rates: Record<string, number>; asOf: string | null }>;
  readonly attribution: { title: string; uri: string };
}

export function exchangeRateApi(fetcher: typeof fetch = fetch): RateSource {
  return {
    attribution: { title: 'Rates By Exchange Rate API', uri: 'https://www.exchangerate-api.com' },
    async latest(base) {
      const response = await fetcher(`https://open.er-api.com/v6/latest/${encodeURIComponent(base)}`, {
        signal: AbortSignal.timeout(10_000),
      });
      if (!response.ok) throw new Error(`ExchangeRate-API ${response.status}`);
      const body = (await response.json()) as {
        result?: string;
        'error-type'?: string;
        base_code?: string;
        rates?: Record<string, number>;
        time_last_update_unix?: number;
      };
      if (body.result !== 'success' || body.base_code !== base || !body.rates) {
        throw new Error(`ExchangeRate-API: ${body['error-type'] ?? body.result ?? 'unexpected answer'}`);
      }
      const asOf =
        typeof body.time_last_update_unix === 'number'
          ? new Date(body.time_last_update_unix * 1000).toISOString().slice(0, 10)
          : null;
      return { rates: body.rates, asOf };
    },
  };
}
