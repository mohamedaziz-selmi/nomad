// HTTP routes. Accounts under /auth and /me; text sync under /sync.
import { Accounts, publicUser } from './accounts.js';
import { HttpError, readJson, send } from './http.js';
import { Push } from './push.js';
import { Sync } from './sync.js';

export async function setUp(db, secret, options = {}) {
  await db.collection('users').createIndex({ email: 1 }, { unique: true });
  await Sync.indexes(db);
  await Push.indexes(db);
  return {
    accounts: new Accounts(db, secret, options),
    sync: new Sync(db, options),
    push: new Push(db, options.serviceAccount, { isLive: options.isLive, fetch: options.fetch }),
  };
}

/** Notifies the people concerned (live, then push for closed apps), without slowing the answer. */
function tell(live, sync, touched, push) {
  if (!touched) return;
  if (live) {
    sync
      .audience(touched)
      .then((users) => live.notify(users, { everyone: touched.everyone }))
      .catch((error) => console.error('nomad-sync: live note failed', error?.message ?? error));
  }
  if (push?.enabled && touched.events?.length) {
    push.announce(touched.events).catch((error) => console.error('nomad-sync: push failed', error?.message ?? error));
  }
}

export function handler({ accounts, sync, ping, live, push }) {
  return async (request, response) => {
    const url = new URL(request.url, 'http://localhost');
    const route = `${request.method} ${url.pathname.replace(/\/+$/, '') || '/'}`;
    try {
      switch (route) {
        case 'GET /':
        case 'GET /health':
          return send(response, 200, { ok: true, db: await ping(), live: live?.connected ?? 0, push: Boolean(push?.enabled) });
        case 'POST /auth/signup':
          return send(response, 201, await accounts.signUp(await readJson(request)));
        case 'POST /auth/signin':
          return send(response, 200, await accounts.signIn(await readJson(request)));
        case 'POST /auth/reset':
          return send(response, 200, await accounts.resetPassword(await readJson(request)));
      }
      const user = await accounts.caller(request.headers.authorization);
      switch (route) {
        case 'GET /me':
          return send(response, 200, { user: publicUser(user) });
        case 'PATCH /me':
          return send(response, 200, { user: await accounts.updateProfile(user, await readJson(request)) });
        case 'POST /me/password':
          return send(response, 200, await accounts.changePassword(user, await readJson(request)));
        case 'POST /me/recovery':
          return send(response, 200, await accounts.renewRecoveryCode(user, await readJson(request)));
        case 'DELETE /me': {
          const done = await accounts.delete(user, await readJson(request));
          await push?.forgetUser(user._id);
          return send(response, 200, done);
        }
        case 'POST /me/device':
          return send(response, 200, push ? await push.register(user._id, await readJson(request)) : { ok: false });
        case 'DELETE /me/device':
          return send(response, 200, push ? await push.unregister(user._id, await readJson(request)) : { ok: true });
        case 'GET /sync': {
          const since = Number.parseInt(url.searchParams.get('since') ?? '0', 10);
          const known = (url.searchParams.get('known') ?? '').split(',').filter(Boolean);
          return send(response, 200, await sync.pull(user, Number.isFinite(since) ? since : 0, known));
        }
        case 'POST /sync': {
          const body = await readJson(request);
          const { results, touched } = await sync.push(user, body.changes);
          tell(live, sync, touched, push);
          return send(response, 200, { results });
        }
        case 'POST /groups/join': {
          const { groupId, touched } = await sync.joinWithToken(user, await readJson(request));
          tell(live, sync, touched, push);
          return send(response, 200, { groupId });
        }
        default:
          throw new HttpError(404, 'not_found', 'Not found.');
      }
    } catch (error) {
      if (error instanceof HttpError) return send(response, error.status, { error: error.code, message: error.message });
      console.error('nomad-sync:', route, error?.message ?? error);
      return send(response, 500, { error: 'server_error', message: 'Something went wrong. Try again.' });
    }
  };
}
