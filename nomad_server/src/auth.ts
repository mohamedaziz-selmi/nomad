import { createRemoteJWKSet, jwtVerify, type JWTVerifyGetKey } from 'jose';

import { HttpError } from './http';

/** Google's public keys for Firebase Auth ID tokens. */
const firebaseKeysUrl = new URL('https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com');
let firebaseKeys: JWTVerifyGetKey | undefined;

export interface Caller {
  uid: string;
  anonymous: boolean;
}

export type TokenVerifier = (token: string) => Promise<Caller>;

/**
 * Checks a Firebase Auth ID token (signature, expiry, issuer, audience) without
 * any Firebase server code, so the project stays on the Spark plan.
 */
export function firebaseVerifier(projectId: string, keys?: JWTVerifyGetKey): TokenVerifier {
  const getKey = keys ?? (firebaseKeys ??= createRemoteJWKSet(firebaseKeysUrl));
  return async (token) => {
    try {
      const { payload } = await jwtVerify(token, getKey, {
        issuer: `https://securetoken.google.com/${projectId}`,
        audience: projectId,
        algorithms: ['RS256'],
        requiredClaims: ['sub', 'exp', 'iat'],
      });
      const uid = payload.sub;
      if (typeof uid !== 'string' || uid.length === 0 || uid.length > 128) throw new Error('bad subject');
      const firebase = payload['firebase'] as { sign_in_provider?: unknown } | undefined;
      return { uid, anonymous: firebase?.sign_in_provider === 'anonymous' };
    } catch {
      throw new HttpError(401, 'invalid_token', 'Sign-in has expired. Please try again.');
    }
  };
}

export async function authenticate(request: Request, verify: TokenVerifier): Promise<Caller> {
  const header = request.headers.get('authorization') ?? '';
  const match = /^Bearer\s+(\S+)$/i.exec(header);
  if (!match) throw new HttpError(401, 'missing_token', 'Sign-in required.');
  return verify(match[1]!);
}
