/** An error the client may see: a status, a stable code and a short message. */
export class HttpError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message?: string,
  ) {
    super(message ?? code);
  }
}

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' },
  });
}

export function errorResponse(error: HttpError): Response {
  return json({ error: error.code, message: error.message }, error.status);
}

const maxBodyBytes = 16 * 1024;

export async function readJson(request: Request, maxBytes = maxBodyBytes): Promise<Record<string, unknown>> {
  const text = await request.text();
  if (text.length > maxBytes) throw new HttpError(413, 'body_too_large');
  let body: unknown;
  try {
    body = JSON.parse(text);
  } catch {
    throw new HttpError(400, 'invalid_json');
  }
  if (typeof body !== 'object' || body === null || Array.isArray(body)) throw new HttpError(400, 'invalid_json');
  return body as Record<string, unknown>;
}

export function requireString(body: Record<string, unknown>, key: string, pattern = /^[\w.:-]{1,128}$/): string {
  const value = body[key];
  if (typeof value !== 'string' || !pattern.test(value)) throw new HttpError(400, 'invalid_field', `${key} is invalid`);
  return value;
}

export function optionalString(body: Record<string, unknown>, key: string, maxLength = 128): string | undefined {
  const value = body[key];
  if (value === undefined || value === null) return undefined;
  if (typeof value !== 'string' || value.length > maxLength) throw new HttpError(400, 'invalid_field', `${key} is invalid`);
  return value;
}

export function optionalInteger(body: Record<string, unknown>, key: string): number | undefined {
  const value = body[key];
  if (value === undefined || value === null) return undefined;
  if (typeof value !== 'number' || !Number.isSafeInteger(value)) throw new HttpError(400, 'invalid_field', `${key} is invalid`);
  return value;
}
