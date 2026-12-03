// Accounts: sign-up, sign-in, recovery-code reset, profile, deletion.
// Passwords and recovery codes are stored only as scrypt hashes.
import { randomUUID } from 'node:crypto';
import { SignJWT, jwtVerify } from 'jose';
import { hashSecret, newRecoveryCode, normalizeRecoveryCode, verifySecret } from './passwords.js';
import { HttpError } from './http.js';

const EMAIL = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;
const PHONE = /^\+?[0-9][0-9 ().-]{5,19}$/;
const ID = /^[A-Za-z0-9_-]{6,64}$/;
const MAX_ATTEMPTS = 5;
const LOCK_MS = 60_000;
const TOKEN_DAYS = 60;

export const ROLES = ['traveller', 'staff', 'admin'];

export function publicUser(u) {
  return {
    id: u._id,
    email: u.email,
    displayName: u.displayName,
    phone: u.phone ?? null,
    homeCity: u.homeCity ?? null,
    role: u.role,
    createdAt: u.createdAt,
    updatedAt: u.updatedAt,
  };
}

function text(value, max) {
  return typeof value === 'string' ? value.trim().slice(0, max) : '';
}

function emailOf(value) {
  const e = text(value, 254).toLowerCase();
  if (!EMAIL.test(e)) throw new HttpError(400, 'invalid_email', 'Enter a valid email address.');
  return e;
}

export class Accounts {
  constructor(db, secret, { now = () => new Date() } = {}) {
    this.users = db.collection('users');
    this.key = new TextEncoder().encode(secret);
    this.now = now;
  }

  async token(userId) {
    return new SignJWT({})
      .setProtectedHeader({ alg: 'HS256' })
      .setSubject(userId)
      .setIssuedAt()
      .setExpirationTime(`${TOKEN_DAYS}d`)
      .sign(this.key);
  }

  /** The signed-in user for an `Authorization: Bearer` header, or a 401. */
  async caller(header) {
    const match = /^Bearer (.+)$/.exec(header ?? '');
    if (!match) throw new HttpError(401, 'missing_token', 'Sign in again.');
    let sub;
    try {
      ({ payload: { sub } } = await jwtVerify(match[1], this.key, { algorithms: ['HS256'] }));
    } catch {
      throw new HttpError(401, 'invalid_token', 'Sign in again.');
    }
    const user = await this.users.findOne({ _id: sub });
    if (!user) throw new HttpError(401, 'invalid_token', 'This account no longer exists.');
    if (user.disabled) throw new HttpError(403, 'account_disabled', 'This account is turned off.');
    return user;
  }

  async signUp(body) {
    const email = emailOf(body.email);
    const password = typeof body.password === 'string' ? body.password : '';
    if (password.length < 8) throw new HttpError(400, 'weak_password', 'Use at least 8 characters.');
    // A phone's existing account keeps its id, so its local records stay linked.
    const id = body.id == null ? randomUUID() : String(body.id);
    if (!ID.test(id)) throw new HttpError(400, 'invalid_id', 'That account id is not valid.');
    const name = text(body.name, 60) || email.split('@')[0];
    const code = newRecoveryCode();
    const now = this.now();
    const user = {
      _id: id,
      email,
      displayName: name,
      phone: null,
      homeCity: null,
      role: 'traveller',
      disabled: false,
      passwordHash: await hashSecret(password),
      recoveryHash: await hashSecret(normalizeRecoveryCode(code)),
      failedAttempts: 0,
      lockedUntil: null,
      createdAt: now,
      updatedAt: now,
      lastSignInAt: now,
    };
    try {
      await this.users.insertOne(user);
    } catch (error) {
      if (error?.code === 11000) {
        const taken = error.keyPattern?.email ? 'email' : 'id';
        throw taken === 'email'
          ? new HttpError(409, 'email_in_use', 'An account with this email already exists.')
          : new HttpError(409, 'id_in_use', 'Choose another account id.');
      }
      throw error;
    }
    return { user: publicUser(user), token: await this.token(id), recoveryCode: code };
  }

  async #failed(user) {
    const attempts = (user.failedAttempts ?? 0) + 1;
    const lock = attempts >= MAX_ATTEMPTS;
    await this.users.updateOne(
      { _id: user._id },
      {
        $set: {
          failedAttempts: lock ? 0 : attempts,
          lockedUntil: lock ? new Date(this.now().getTime() + LOCK_MS) : user.lockedUntil ?? null,
        },
      },
    );
    return lock;
  }

  #locked(user) {
    return user.lockedUntil && user.lockedUntil.getTime() > this.now().getTime();
  }

  async signIn(body) {
    const email = emailOf(body.email);
    const password = typeof body.password === 'string' ? body.password : '';
    const user = await this.users.findOne({ email });
    if (!user) {
      await hashSecret(password); // same work, so timing doesn't reveal which emails exist
      throw new HttpError(401, 'invalid_credentials', 'Wrong email or password.');
    }
    if (this.#locked(user)) throw new HttpError(429, 'too_many_attempts', 'Too many attempts. Wait a minute.');
    if (!(await verifySecret(password, user.passwordHash))) {
      throw (await this.#failed(user))
        ? new HttpError(429, 'too_many_attempts', 'Too many attempts. Wait a minute.')
        : new HttpError(401, 'invalid_credentials', 'Wrong email or password.');
    }
    if (user.disabled) throw new HttpError(403, 'account_disabled', 'This account is turned off.');
    const now = this.now();
    await this.users.updateOne({ _id: user._id }, { $set: { failedAttempts: 0, lockedUntil: null, lastSignInAt: now } });
    return { user: publicUser(user), token: await this.token(user._id) };
  }

  async resetPassword(body) {
    const email = emailOf(body.email);
    const password = typeof body.newPassword === 'string' ? body.newPassword : '';
    if (password.length < 8) throw new HttpError(400, 'weak_password', 'Use at least 8 characters.');
    const user = await this.users.findOne({ email });
    const typed = normalizeRecoveryCode(body.recoveryCode);
    if (!user) {
      await hashSecret(typed);
      throw new HttpError(401, 'invalid_credentials', 'Wrong email or recovery code.');
    }
    if (this.#locked(user)) throw new HttpError(429, 'too_many_attempts', 'Too many attempts. Wait a minute.');
    if (!(await verifySecret(typed, user.recoveryHash))) {
      throw (await this.#failed(user))
        ? new HttpError(429, 'too_many_attempts', 'Too many attempts. Wait a minute.')
        : new HttpError(401, 'invalid_credentials', 'Wrong email or recovery code.');
    }
    const code = newRecoveryCode();
    await this.users.updateOne(
      { _id: user._id },
      {
        $set: {
          passwordHash: await hashSecret(password),
          recoveryHash: await hashSecret(normalizeRecoveryCode(code)),
          failedAttempts: 0,
          lockedUntil: null,
          updatedAt: this.now(),
        },
      },
    );
    return { recoveryCode: code };
  }

  async updateProfile(user, body) {
    const set = { updatedAt: this.now() };
    if (body.name !== undefined) {
      const name = text(body.name, 60);
      if (!name) throw new HttpError(400, 'invalid_name', 'Enter a name.');
      set.displayName = name;
    }
    if (body.phone !== undefined) {
      const phone = text(body.phone, 32);
      if (phone && !PHONE.test(phone)) throw new HttpError(400, 'invalid_phone', 'Enter a valid phone number.');
      set.phone = phone || null;
    }
    if (body.homeCity !== undefined) set.homeCity = text(body.homeCity, 80) || null;
    await this.users.updateOne({ _id: user._id }, { $set: set });
    return publicUser({ ...user, ...set });
  }

  async changePassword(user, body) {
    if (!(await verifySecret(String(body.currentPassword ?? ''), user.passwordHash))) {
      throw new HttpError(401, 'invalid_credentials', 'The current password is wrong.');
    }
    const password = typeof body.newPassword === 'string' ? body.newPassword : '';
    if (password.length < 8) throw new HttpError(400, 'weak_password', 'Use at least 8 characters.');
    await this.users.updateOne(
      { _id: user._id },
      { $set: { passwordHash: await hashSecret(password), updatedAt: this.now() } },
    );
    return { ok: true };
  }

  /** A new recovery code (the old one stops working), after the password. */
  async renewRecoveryCode(user, body) {
    if (!(await verifySecret(String(body.password ?? ''), user.passwordHash))) {
      throw new HttpError(401, 'invalid_credentials', 'The password is wrong.');
    }
    const code = newRecoveryCode();
    await this.users.updateOne(
      { _id: user._id },
      { $set: { recoveryHash: await hashSecret(normalizeRecoveryCode(code)), updatedAt: this.now() } },
    );
    return { recoveryCode: code };
  }

  async delete(user, body) {
    if (!(await verifySecret(String(body.password ?? ''), user.passwordHash))) {
      throw new HttpError(401, 'invalid_credentials', 'The password is wrong.');
    }
    await this.users.deleteOne({ _id: user._id });
    return { ok: true };
  }
}
