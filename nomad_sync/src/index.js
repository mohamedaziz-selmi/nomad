// Entry point (Render runs `npm start`). Reads MONGODB_URI, MONGODB_DB,
// JWT_SECRET and PORT from the environment; a local .env is read when present.
//
// The port opens at once (Render waits for it); the database connects in the
// background with retries, and requests get a 503 until it is ready.
import { createServer } from 'node:http';
import { existsSync, readFileSync } from 'node:fs';
import { MongoClient } from 'mongodb';
import { handler, setUp } from './app.js';
import { send } from './http.js';
import { Live } from './live.js';

if (existsSync(new URL('../.env', import.meta.url))) {
  for (const line of readFileSync(new URL('../.env', import.meta.url), 'utf8').split(/\r?\n/)) {
    const match = /^\s*([A-Z_][A-Z0-9_]*)\s*=\s*"?(.*?)"?\s*$/.exec(line);
    if (match && process.env[match[1]] === undefined) process.env[match[1]] = match[2];
  }
}

const uri = process.env.MONGODB_URI;
const secret = process.env.JWT_SECRET;
if (!uri || !secret || secret.length < 32) {
  console.error('nomad-sync: set MONGODB_URI and JWT_SECRET (32+ characters).');
  process.exit(1);
}

const client = new MongoClient(uri, { maxPoolSize: 10, appName: 'nomad-sync', serverSelectionTimeoutMS: 15_000 });
const db = client.db(process.env.MONGODB_DB || 'nomad');
let ready = null; // the request handler, once the database answers
let accounts = null; // checks /live tokens, once the database answers
const live = new Live();
const ping = async () => {
  try {
    await db.command({ ping: 1 });
    return true;
  } catch {
    return false;
  }
};

async function connect(attempt = 1) {
  try {
    await client.connect();
    const services = await setUp(db, secret, {
      serviceAccount: process.env.FIREBASE_SERVICE_ACCOUNT,
      isLive: (userId) => live.isConnected(userId),
    });
    console.log(`nomad-sync: push ${services.push.enabled ? 'on' : 'off (no FIREBASE_SERVICE_ACCOUNT)'}`);
    accounts = services.accounts;
    ready = handler({ ...services, ping, live });
    console.log('nomad-sync: database connected');
  } catch (error) {
    const wait = Math.min(60_000, 2_000 * attempt);
    console.error(`nomad-sync: database not reachable (${error?.message ?? error}); retrying in ${wait / 1000} s`);
    setTimeout(() => connect(attempt + 1), wait);
  }
}

const port = Number(process.env.PORT || 8788);
const server = createServer((request, response) => {
  if (ready) return ready(request, response);
  if (request.url === '/health' || request.url === '/') return send(response, 503, { ok: false, db: false });
  return send(response, 503, { error: 'starting', message: 'The server is starting. Try again in a moment.' });
});
live.attach(server, () => accounts);
server.listen(port, () => console.log(`nomad-sync listening on ${port}`));
connect();

for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, async () => {
    live.close();
    await client.close();
    process.exit(0);
  });
}
