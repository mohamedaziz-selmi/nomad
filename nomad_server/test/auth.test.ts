import { SignJWT, createLocalJWKSet, exportJWK, generateKeyPair } from 'jose';
import { describe, expect, it } from 'vitest';

import { firebaseVerifier } from '../src/auth';
import { HttpError } from '../src/http';

const project = 'nomad-6b5ae';

async function keys() {
  const { publicKey, privateKey } = await generateKeyPair('RS256');
  const jwk = { ...(await exportJWK(publicKey)), kid: 'k1', alg: 'RS256' };
  return { privateKey, jwks: createLocalJWKSet({ keys: [jwk] }) };
}

function token(privateKey: CryptoKey, claims: { aud?: string; iss?: string; exp?: string; sub?: string } = {}) {
  return new SignJWT({ firebase: { sign_in_provider: 'anonymous' } })
    .setProtectedHeader({ alg: 'RS256', kid: 'k1' })
    .setSubject(claims.sub ?? 'firebase-uid-1')
    .setAudience(claims.aud ?? project)
    .setIssuer(claims.iss ?? `https://securetoken.google.com/${project}`)
    .setIssuedAt()
    .setExpirationTime(claims.exp ?? '1h')
    .sign(privateKey);
}

async function rejection(promise: Promise<unknown>) {
  try {
    await promise;
    return 'accepted';
  } catch (error) {
    return (error as HttpError).code;
  }
}

describe('Firebase ID tokens', () => {
  it('accepts a valid anonymous token', async () => {
    const { privateKey, jwks } = await keys();
    const verify = firebaseVerifier(project, jwks);
    expect(await verify(await token(privateKey))).toEqual({ uid: 'firebase-uid-1', anonymous: true });
  });

  it('rejects other projects, other issuers, expired tokens and other keys', async () => {
    const { privateKey, jwks } = await keys();
    const verify = firebaseVerifier(project, jwks);
    expect(await rejection(verify(await token(privateKey, { aud: 'someone-else' })))).toBe('invalid_token');
    expect(await rejection(verify(await token(privateKey, { iss: 'https://evil.example' })))).toBe('invalid_token');
    expect(await rejection(verify(await token(privateKey, { exp: '-1m' })))).toBe('invalid_token');
    const other = await keys();
    expect(await rejection(verify(await token(other.privateKey)))).toBe('invalid_token');
    expect(await rejection(verify('not-a-jwt'))).toBe('invalid_token');
  });
});
