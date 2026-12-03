// Feedback's sync rules, checked on their own: no database, no network.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { TABLES } from '../src/rules.js';

const complaints = { c1: { id: 'c1', user_id: 'amina', priority: 'medium', assigned_employee_id: null } };
const ctx = (uid, role = 'traveller') => ({
  uid,
  role,
  find: async (table, id) => (table === 'feedback_complaints' ? (complaints[id] ?? null) : null),
});
const refused = (work) => assert.rejects(work, (e) => e.status === 403);

test('reviews: yours to write, staff moderate, everyone reads published ones', async () => {
  const t = TABLES.feedback_reviews;
  const mine = { id: 'r1', user_id: 'amina', rating: 4, status: 'pending' };
  await t.write(ctx('amina'), 'upsert', mine, null);
  await refused(() => t.write(ctx('sami'), 'upsert', mine, null)); // someone else's
  await refused(() => t.write(ctx('amina'), 'upsert', { ...mine, status: 'published' }, mine)); // publishing your own
  await refused(() => t.write(ctx('amina'), 'upsert', { ...mine, rating: 9 }, mine));
  await t.write(ctx('staff1', 'staff'), 'upsert', { ...mine, status: 'published' }, mine);
  assert.deepEqual(await t.scope(mine), { user: 'amina', staff: true, public: false });
  assert.equal((await t.scope({ ...mine, status: 'published' })).public, true);
  assert.equal((await t.scope({ ...mine, status: 'hidden' })).public, true, 'so phones that had it stop showing it');
});

test('complaints: the traveller and staff only; handling is the staff’s part', async () => {
  const t = TABLES.feedback_complaints;
  const mine = complaints.c1;
  await t.write(ctx('amina'), 'upsert', mine, null);
  await refused(() => t.write(ctx('sami'), 'upsert', mine, null));
  await refused(() => t.write(ctx('amina'), 'upsert', { ...mine, priority: 'critical' }, mine));
  await refused(() => t.write(ctx('amina'), 'delete', null, mine));
  await t.write(ctx('staff1', 'staff'), 'upsert', { ...mine, priority: 'high', assigned_employee_id: 'staff1' }, mine);
  assert.deepEqual(await t.scope(mine), { user: 'amina', staff: true });
});

test('messages: public replies reach the traveller, internal notes stay with staff', async () => {
  const t = TABLES.feedback_messages;
  const reply = { id: 'm1', complaint_id: 'c1', author_id: 'amina', message: 'Any news?', message_type: 'publicReply' };
  await t.write(ctx('amina'), 'upsert', reply, null);
  await refused(() => t.write(ctx('sami'), 'upsert', { ...reply, author_id: 'sami' }, null)); // not their complaint
  await refused(() => t.write(ctx('amina'), 'upsert', { ...reply, message_type: 'internalNote' }, null));
  await refused(() => t.write(ctx('staff1', 'staff'), 'upsert', reply, null)); // writing as someone else
  const note = { id: 'm2', complaint_id: 'c1', author_id: 'staff1', message: 'Refund?', message_type: 'internalNote' };
  await t.write(ctx('staff1', 'staff'), 'upsert', note, null);
  assert.deepEqual(await t.scope(reply, ctx('amina')), { user: 'amina', staff: true });
  assert.deepEqual(await t.scope(note, ctx('staff1', 'staff')), { staff: true });
});

test('history: written once, never rewritten; internal-note entries stay with staff', async () => {
  const t = TABLES.feedback_history;
  const made = { id: 'h1', complaint_id: 'c1', actor_id: 'amina', action_type: 'created' };
  await t.write(ctx('amina'), 'upsert', made, null);
  await refused(() => t.write(ctx('amina'), 'upsert', made, made));
  await refused(() => t.write(ctx('staff1', 'staff'), 'delete', null, made));
  await refused(() => t.write(ctx('sami'), 'upsert', { ...made, actor_id: 'sami' }, null));
  assert.deepEqual(await t.scope(made, ctx('amina')), { user: 'amina', staff: true });
  assert.deepEqual(await t.scope({ ...made, action_type: 'internalNoteAdded' }, ctx('staff1', 'staff')), { staff: true });
});
