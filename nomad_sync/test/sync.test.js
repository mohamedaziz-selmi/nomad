// End-to-end tests against a throwaway database on the configured cluster
// (MONGODB_URI from .env); the database is dropped afterwards.
import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { existsSync, readFileSync } from 'node:fs';
import { generateKeyPairSync } from 'node:crypto';
import { MongoClient } from 'mongodb';
import { WebSocket } from 'ws';
import { handler, setUp } from '../src/app.js';
import { Live } from '../src/live.js';

const env = existsSync(new URL('../.env', import.meta.url))
  ? Object.fromEntries(
      readFileSync(new URL('../.env', import.meta.url), 'utf8')
        .split(/\r?\n/)
        .map((l) => /^([A-Z_]+)=(.*)$/.exec(l))
        .filter(Boolean)
        .map((m) => [m[1], m[2]]),
    )
  : process.env;

let client;
let db;
let server;
let base;
let live;
// A fake Google: records what would be sent to FCM.
const fcm = [];
async function fakeGoogle(url, init) {
  const json = (status, body) => ({ ok: status < 300, status, json: async () => body });
  if (url.startsWith('https://oauth2.googleapis.com/')) return json(200, { access_token: 'fake', expires_in: 3600 });
  fcm.push({ url, body: JSON.parse(init.body) });
  return json(200, {});
}
const serviceAccount = JSON.stringify({
  project_id: 'nomad-test',
  client_email: 'push@nomad-test.iam.gserviceaccount.com',
  private_key: generateKeyPairSync('rsa', { modulusLength: 2048 }).privateKey.export({ type: 'pkcs8', format: 'pem' }),
});
const dbName = `nomad_test_${Date.now()}`;

before(async () => {
  client = new MongoClient(env.MONGODB_URI);
  await client.connect();
  db = client.db(dbName);
  live = new Live();
  const services = await setUp(db, 'test-secret-that-is-long-enough-1234567890', {
    serviceAccount,
    fetch: fakeGoogle,
    isLive: (userId) => live.isConnected(userId),
  });
  server = createServer(handler({ ...services, ping: async () => true, live }));
  live.attach(server, () => services.accounts);
  await new Promise((resolve) => server.listen(0, resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  live?.close();
  server?.close();
  await db?.dropDatabase();
  await client?.close();
});

async function call(method, path, body, token) {
  const response = await fetch(base + path, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return { status: response.status, body: await response.json() };
}

const micros = () => Date.now() * 1000;
let n = 0;
const uid = () => `t${Date.now()}${n++}`;

async function account(name) {
  const email = `${name.toLowerCase()}.${uid()}@nomad.test`;
  const r = await call('POST', '/auth/signup', { name, email, password: 'synthetic-pass-1' });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  return { ...r.body, email };
}

const push = (token, changes) => call('POST', '/sync', { changes }, token);
const pull = (token, since = 0, known = []) => call('GET', `/sync?since=${since}&known=${known.join(',')}`, undefined, token);

function group(id, ownerId, visibility = 'public') {
  return {
    id, owner_id: ownerId, name: 'QA Group', description: '', destination: 'Tunis', start_at: null, end_at: null,
    max_members: 20, visibility, status: 'planning', cover_image: null, created_at: micros(),
  };
}
const member = (id, groupId, userId, role, status) => ({
  id, group_id: groupId, user_id: userId, display_name: 'QA', role, status, joined_at: micros(),
});

test('accounts: sign up, sign in, profile, reset with the recovery code, lockout', async () => {
  const a = await account('Amira');
  assert.match(a.recoveryCode, /^[0-9A-Z]{4}-[0-9A-Z]{4}-[0-9A-Z]{4}$/);
  assert.equal((await call('POST', '/auth/signup', { email: a.email, password: 'another-pass' })).body.error, 'email_in_use');
  assert.equal((await call('POST', '/auth/signin', { email: a.email, password: 'synthetic-pass-1' })).status, 200);
  assert.equal((await call('POST', '/auth/signin', { email: a.email, password: 'wrong-pass' })).body.error, 'invalid_credentials');
  const me = await call('PATCH', '/me', { name: 'Amira B', homeCity: 'Tunis' }, a.token);
  assert.equal(me.body.user.displayName, 'Amira B');
  // Typed in lower case without dashes still works.
  const typed = a.recoveryCode.toLowerCase().replace(/-/g, ' ');
  const reset = await call('POST', '/auth/reset', { email: a.email, recoveryCode: typed, newPassword: 'new-synthetic-2' });
  assert.equal(reset.status, 200);
  assert.notEqual(reset.body.recoveryCode, a.recoveryCode);
  assert.equal((await call('POST', '/auth/signin', { email: a.email, password: 'new-synthetic-2' })).status, 200);
  const renewed = await call('POST', '/me/recovery', { password: 'new-synthetic-2' }, a.token);
  assert.match(renewed.body.recoveryCode, /^[0-9A-Z]{4}-[0-9A-Z]{4}-[0-9A-Z]{4}$/);
  for (let i = 0; i < 4; i++) await call('POST', '/auth/signin', { email: a.email, password: 'wrong' });
  assert.equal((await call('POST', '/auth/signin', { email: a.email, password: 'wrong' })).status, 429);
  assert.equal((await call('GET', '/me', undefined, 'not-a-token')).status, 401);
  // A phone's existing account keeps its id when it registers.
  const kept = await call('POST', '/auth/signup', { id: 'local-account-123', email: `k.${uid()}@nomad.test`, password: 'synthetic-pass-1' });
  assert.equal(kept.body.user.id, 'local-account-123');
});

test('groups: public join, content backfill, messages both ways, private requests, cascade delete', async () => {
  const a = await account('Owner');
  const b = await account('Guest');
  const g = uid();
  const point = { id: uid(), group_id: g, creator_id: a.user.id, name: 'Bab Bhar', description: '', latitude: 36.8, longitude: 10.18, address: '', at: null, status: 'active' };
  let r = await push(a.token, [
    { table: 'groups_groups', id: g, op: 'upsert', row: group(g, a.user.id) },
    { table: 'groups_members', id: `m-${g}-a`, op: 'upsert', row: member(`m-${g}-a`, g, a.user.id, 'owner', 'active') },
    { table: 'groups_meeting_points', id: point.id, op: 'upsert', row: point },
  ]);
  assert.deepEqual(r.body.results.map((x) => x.ok), [true, true, true], JSON.stringify(r.body));

  // B sees the public group and its members, not its content yet.
  r = await pull(b.token);
  const tables = (rows) => rows.map((x) => x.table);
  assert.ok(tables(r.body.rows).includes('groups_groups'));
  assert.ok(!tables(r.body.rows).includes('groups_meeting_points'));
  const cursor = r.body.seq;

  // B can't join as admin, but can join a public group as a member.
  r = await push(b.token, [{ table: 'groups_members', id: `m-${g}-b`, op: 'upsert', row: member(`m-${g}-b`, g, b.user.id, 'admin', 'active') }]);
  assert.equal(r.body.results[0].ok, false);
  r = await push(b.token, [{ table: 'groups_members', id: `m-${g}-b`, op: 'upsert', row: member(`m-${g}-b`, g, b.user.id, 'member', 'active') }]);
  assert.equal(r.body.results[0].ok, true);

  // Joined since the last pull: the group's existing content comes in full.
  r = await pull(b.token, cursor, []);
  assert.ok(r.body.rows.some((x) => x.table === 'groups_meeting_points' && x.id === point.id));
  assert.ok(r.body.groups.includes(g));

  // B can't add a meeting point (admins only) but can write in the chat.
  const msg = { id: uid(), group_id: g, author_id: b.user.id, author_name: 'Guest', body: 'Meet at 9', translation: null, created_at: micros(), synced: 1 };
  r = await push(b.token, [
    { table: 'groups_meeting_points', id: uid(), op: 'upsert', row: { ...point, id: 'x', creator_id: b.user.id } },
    { table: 'groups_messages', id: msg.id, op: 'upsert', row: msg },
    { table: 'groups_messages', id: uid(), op: 'upsert', row: { ...msg, id: 'y', author_id: a.user.id } },
  ]);
  assert.deepEqual(r.body.results.map((x) => x.ok), [false, true, false]);
  r = await pull(a.token, 0);
  assert.ok(r.body.rows.some((x) => x.table === 'groups_messages' && x.row.body === 'Meet at 9'));

  // Private group: B may only ask to join; the owner lets B in.
  const p = uid();
  await push(a.token, [
    { table: 'groups_groups', id: p, op: 'upsert', row: group(p, a.user.id, 'private') },
    { table: 'groups_members', id: `m-${p}-a`, op: 'upsert', row: member(`m-${p}-a`, p, a.user.id, 'owner', 'active') },
  ]);
  r = await push(b.token, [{ table: 'groups_members', id: `m-${p}-b`, op: 'upsert', row: member(`m-${p}-b`, p, b.user.id, 'member', 'active') }]);
  assert.equal(r.body.results[0].ok, false);
  r = await push(b.token, [{ table: 'groups_members', id: `m-${p}-b`, op: 'upsert', row: member(`m-${p}-b`, p, b.user.id, 'member', 'requested') }]);
  assert.equal(r.body.results[0].ok, true);
  r = await pull(b.token, 0);
  assert.ok(!r.body.rows.some((x) => x.table === 'groups_meeting_points' && x.row.group_id === p));
  r = await push(a.token, [{ table: 'groups_members', id: `m-${p}-b`, op: 'upsert', row: member(`m-${p}-b`, p, b.user.id, 'member', 'active') }]);
  assert.equal(r.body.results[0].ok, true);

  // The owner deletes the public group: everything in it goes for B too.
  const before = (await pull(b.token, 0)).body.seq;
  r = await push(a.token, [{ table: 'groups_groups', id: g, op: 'delete' }]);
  assert.equal(r.body.results[0].ok, true);
  r = await pull(b.token, before, [g, p]);
  const gone = r.body.rows.filter((x) => x.deleted).map((x) => x.table);
  assert.ok(gone.includes('groups_groups') && gone.includes('groups_messages') && gone.includes('groups_meeting_points'));
});

test('invitations: a code from the QR joins the group', async () => {
  const a = await account('Inviter');
  const b = await account('Invitee');
  const g = uid();
  const token = `QA${uid()}`;
  await push(a.token, [
    { table: 'groups_groups', id: g, op: 'upsert', row: group(g, a.user.id, 'private') },
    { table: 'groups_members', id: `m-${g}-a`, op: 'upsert', row: member(`m-${g}-a`, g, a.user.id, 'owner', 'active') },
    { table: 'groups_invitations', id: 'inv1' + g, op: 'upsert', row: { id: 'inv1' + g, group_id: g, creator_id: a.user.id, token, expires_at: micros() + 3.6e9, revoked_at: null } },
  ]);
  assert.equal((await call('POST', '/groups/join', { token: 'nope' }, b.token)).status, 404);
  const r = await call('POST', '/groups/join', { token }, b.token);
  assert.equal(r.body.groupId, g);
  assert.ok((await pull(b.token)).body.groups.includes(g));
});

test('events stay private; rows must be flat text', async () => {
  const a = await account('Planner');
  const b = await account('Other');
  const event = { id: uid(), user_id: a.user.id, title: 'Medina walk', description: '', type: 'touristActivity', starts_at: micros(), ends_at: micros() + 3.6e9, location: '', latitude: null, longitude: null, category: '', status: 'planned', trip_plan_id: null, estimated_cost: 0, actual_cost: null, currency: 'TND', notes: '', time_zone: 'UTC', provider_id: null, source: null, website: null };
  assert.equal((await push(a.token, [{ table: 'events_records', id: event.id, op: 'upsert', row: event }])).body.results[0].ok, true);
  assert.ok(!(await pull(b.token)).body.rows.some((x) => x.id === event.id));
  assert.ok((await pull(a.token)).body.rows.some((x) => x.id === event.id));
  let r = await push(b.token, [{ table: 'events_records', id: event.id, op: 'upsert', row: { ...event, title: 'hijack' } }]);
  assert.equal(r.body.results[0].ok, false);
  assert.equal(r.body.results[0].current.row.title, 'Medina walk', 'the refused change comes back with the real row');
  r = await push(a.token, [{ table: 'events_records', id: 'e2', op: 'upsert', row: { ...event, id: 'e2', notes: { nested: true } } }]);
  assert.equal(r.body.results[0].error, 'invalid_row');
  r = await push(a.token, [{ table: 'travel_documents', id: 'd1', op: 'upsert', row: { id: 'd1' } }]);
  assert.equal(r.body.results[0].error, 'unknown_table', 'documents never sync');
});

test('live: members are told at once when the group changes; others are not', async () => {
  const a = await account('Speaker');
  const b = await account('Listener');
  const c = await account('Outsider');
  const g = uid();
  await push(a.token, [
    { table: 'groups_groups', id: g, op: 'upsert', row: group(g, a.user.id, 'private') },
    { table: 'groups_members', id: `m-${g}-a`, op: 'upsert', row: member(`m-${g}-a`, g, a.user.id, 'owner', 'active') },
    { table: 'groups_members', id: `m-${g}-b`, op: 'upsert', row: member(`m-${g}-b`, g, b.user.id, 'member', 'active') },
  ]);
  const open = (token) =>
    new Promise((resolve, reject) => {
      const ws = new WebSocket(`${base.replace('http', 'ws')}/live?token=${token}`);
      const notes = [];
      ws.on('message', (m) => notes.push(JSON.parse(m).type));
      ws.on('open', () => resolve({ ws, notes }));
      ws.on('error', reject);
    });
  const listener = await open(b.token);
  const outsider = await open(c.token);
  await assert.rejects(open('not-a-token'), 'a bad token is refused');
  const msg = { id: uid(), group_id: g, author_id: a.user.id, author_name: 'Speaker', body: 'Live hello', translation: null, created_at: micros(), synced: 1 };
  await push(a.token, [{ table: 'groups_messages', id: msg.id, op: 'upsert', row: msg }]);
  await new Promise((r) => setTimeout(r, 1500));
  assert.ok(listener.notes.includes('changed'), JSON.stringify(listener.notes));
  assert.ok(!outsider.notes.includes('changed'), 'not a member: no note');
  listener.ws.close();
  outsider.ws.close();
});

test('push: a phone with the app closed gets a short note, never the message text', async () => {
  const a = await account('Writer');
  const b = await account('Reader');
  const g = uid();
  await push(a.token, [
    { table: 'groups_groups', id: g, op: 'upsert', row: group(g, a.user.id, 'private') },
    { table: 'groups_members', id: `m-${g}-a`, op: 'upsert', row: member(`m-${g}-a`, g, a.user.id, 'owner', 'active') },
    { table: 'groups_members', id: `m-${g}-b`, op: 'upsert', row: member(`m-${g}-b`, g, b.user.id, 'member', 'active') },
  ]);
  assert.equal((await call('POST', '/me/device', { token: 'device-b' }, b.token)).body.push, true);
  assert.equal((await call('POST', '/me/device', { token: 'device-a' }, a.token)).body.ok, true);
  fcm.length = 0;
  const msg = { id: uid(), group_id: g, author_id: a.user.id, author_name: 'Writer', body: 'Secret plan', translation: null, created_at: micros(), synced: 1 };
  await push(a.token, [{ table: 'groups_messages', id: msg.id, op: 'upsert', row: msg }]);
  await new Promise((r) => setTimeout(r, 800));
  assert.equal(fcm.length, 1, 'only the other member, not the author');
  const sent = fcm[0].body.message;
  assert.equal(sent.token, 'device-b');
  assert.deepEqual(sent.notification, { title: 'QA Group', body: 'New message from Writer' });
  assert.ok(!JSON.stringify(fcm[0].body).includes('Secret plan'));
  assert.ok(fcm[0].url.includes('/projects/nomad-test/'));

  // An app that is open (live) gets no push.
  const ws = new WebSocket(`${base.replace('http', 'ws')}/live?token=${b.token}`);
  await new Promise((r) => ws.on('message', r));
  fcm.length = 0;
  const again = { ...msg, id: uid(), body: 'Second' };
  await push(a.token, [{ table: 'groups_messages', id: again.id, op: 'upsert', row: again }]);
  await new Promise((r) => setTimeout(r, 800));
  assert.equal(fcm.length, 0);
  ws.close();

  // Signing out removes the phone.
  await call('DELETE', '/me/device', { token: 'device-b' }, b.token);
  assert.equal(await db.collection('devices').countDocuments({ userId: b.user.id }), 0);
});
