// Row sync between phones (SQLite) and MongoDB.
//
// Every change gets a global sequence number. A phone pushes its changes
// (each checked against rules.js) and pulls every row it may see whose
// sequence is past its cursor. Deletions are kept as tombstones so other
// phones remove the row too. Only text rows: a row is at most 16 KB.
import { randomUUID } from 'node:crypto';
import { HttpError } from './http.js';
import { GROUP_SCOPED, TABLES } from './rules.js';

const MAX_ROW_BYTES = 16 * 1024;
const MAX_CHANGES = 500;
const PAGE = 1000;
// Re-read a few sequence numbers behind the cursor: a change numbered just
// before a pull may be stored just after it. Rows apply idempotently.
const OVERLAP = 50;

const docId = (table, id) => `${table}:${id}`;

function checkRow(row, id) {
  if (row === null || typeof row !== 'object' || Array.isArray(row)) return 'The row must be an object.';
  if (row.id !== id) return 'The row id doesn’t match.';
  for (const [key, value] of Object.entries(row)) {
    if (!/^[a-z][a-z0-9_]{0,63}$/.test(key)) return `Unknown column ${key}.`;
    const t = typeof value;
    if (!(value === null || t === 'string' || t === 'number' || t === 'boolean')) return 'Rows hold text and numbers only.';
  }
  if (Buffer.byteLength(JSON.stringify(row)) > MAX_ROW_BYTES) return 'This row is too large.';
  return null;
}

export class Sync {
  constructor(db, { now = () => new Date() } = {}) {
    this.rows = db.collection('rows');
    this.counters = db.collection('counters');
    this.now = now;
  }

  static async indexes(db) {
    const rows = db.collection('rows');
    await rows.createIndex({ seq: 1 });
    await rows.createIndex({ table: 1, 'row.user_id': 1 });
    await rows.createIndex({ table: 1, 'row.token': 1 });
    await rows.createIndex({ scopeGroup: 1, table: 1 });
    await rows.createIndex({ scopeUser: 1, seq: 1 });
  }

  async #nextSeq() {
    const doc = await this.counters.findOneAndUpdate(
      { _id: 'rows' },
      { $inc: { value: 1 } },
      { upsert: true, returnDocument: 'after' },
    );
    return doc.value; // driver 6: the updated document itself
  }

  #context(user) {
    const rows = this.rows;
    const find = async (table, id) => {
      if (id == null) return null;
      const doc = await rows.findOne({ _id: docId(table, id), deleted: false });
      return doc?.row ?? null;
    };
    const memberOf = async (groupId, userId) => {
      if (groupId == null) return null;
      const doc = await rows.findOne({
        table: 'groups_members',
        deleted: false,
        'row.group_id': groupId,
        'row.user_id': userId,
      });
      return doc?.row ?? null;
    };
    return { uid: user._id, role: user.role, find, memberOf, member: (groupId) => memberOf(groupId, user._id) };
  }

  async #store(table, id, row, deleted, scope, by) {
    const seq = await this.#nextSeq();
    await this.rows.updateOne(
      { _id: docId(table, id) },
      {
        $set: {
          table,
          id,
          row,
          deleted,
          seq,
          scopeGroup: scope.group ?? null,
          scopeUser: scope.user ?? null,
          public: Boolean(scope.public),
          staff: Boolean(scope.staff),
          by,
          updatedAt: this.now(),
        },
      },
      { upsert: true },
    );
    return seq;
  }

  /** Applies a phone's changes in order. Each answer says whether it was kept;
   *  a refused change comes back with the server's copy to put back. */
  async push(user, changes) {
    if (!Array.isArray(changes)) throw new HttpError(400, 'invalid_changes', 'changes must be a list.');
    if (changes.length > MAX_CHANGES) throw new HttpError(413, 'too_many_changes', `At most ${MAX_CHANGES} changes at once.`);
    const ctx = this.#context(user);
    const results = [];
    // Who to tell over /live: the groups and people the kept changes concern.
    const touched = { groups: new Set(), users: new Set(), everyone: false, events: [] };
    for (const change of changes) {
      const { table, id, op } = change ?? {};
      const result = { table, id };
      try {
        const spec = TABLES[table];
        if (!spec) throw new HttpError(400, 'unknown_table', `${table} doesn’t sync.`);
        if (typeof id !== 'string' || id.length === 0 || id.length > 120) throw new HttpError(400, 'invalid_id', 'Bad row id.');
        if (op !== 'upsert' && op !== 'delete') throw new HttpError(400, 'invalid_op', 'op is upsert or delete.');
        const row = op === 'upsert' ? change.row : null;
        if (op === 'upsert') {
          const problem = checkRow(row, id);
          if (problem) throw new HttpError(400, 'invalid_row', problem);
        }
        const existing = await this.rows.findOne({ _id: docId(table, id) });
        const old = existing && !existing.deleted ? existing.row : null;
        if (op === 'delete' && !old) {
          result.ok = true; // already gone
        } else {
          await spec.write(ctx, op, row, old);
          const kept = op === 'delete' ? old : row;
          const scope = await spec.scope(kept, ctx);
          await this.#store(table, id, kept, op === 'delete', scope, user._id);
          if (table === 'groups_groups' && op === 'delete') await this.#cascade(id, user._id);
          if (scope.group) touched.groups.add(scope.group);
          if (scope.user) touched.users.add(scope.user);
          if (kept?.user_id) touched.users.add(kept.user_id);
          if (scope.public) touched.everyone = true;
          // For push: a new chat message, or someone asking to join.
          if (!old && op === 'upsert' && table === 'groups_messages') {
            touched.events.push({ kind: 'message', groupId: row.group_id, authorId: row.author_id, authorName: row.author_name });
          }
          if (op === 'upsert' && table === 'groups_members' && row.status === 'requested' && old?.status !== 'requested') {
            touched.events.push({ kind: 'request', groupId: row.group_id, name: row.display_name });
          }
          result.ok = true;
        }
      } catch (error) {
        if (!(error instanceof HttpError)) throw error;
        result.ok = false;
        result.error = error.code;
        result.message = error.message;
        const current = TABLES[table] && typeof id === 'string' ? await this.rows.findOne({ _id: docId(table, id) }) : null;
        result.current = current ? { deleted: current.deleted, row: current.row } : null;
      }
      results.push(result);
    }
    return { results, touched };
  }

  /** The people to notify for these changes: the people named, plus everyone
   *  who is or just was in the groups (removed members purge too), and owners. */
  async audience(touched) {
    const users = new Set(touched.users);
    const groups = [...touched.groups];
    if (groups.length) {
      const members = await this.rows
        .find({ table: 'groups_members', scopeGroup: { $in: groups } }, { projection: { 'row.user_id': 1 } })
        .toArray();
      for (const m of members) if (m.row?.user_id) users.add(m.row.user_id);
      const owners = await this.rows
        .find({ table: 'groups_groups', id: { $in: groups } }, { projection: { 'row.owner_id': 1 } })
        .toArray();
      for (const g of owners) if (g.row?.owner_id) users.add(g.row.owner_id);
    }
    return [...users];
  }

  /** A deleted group takes its members, meeting points, polls, messages… with it. */
  async #cascade(groupId, by) {
    const docs = await this.rows.find({ scopeGroup: groupId, deleted: false, table: { $ne: 'groups_groups' } }).toArray();
    for (const doc of docs) {
      await this.#store(doc.table, doc.id, doc.row, true, { group: groupId }, by);
    }
  }

  /** Rows this person may see changed after `since`. `known`: the groups the
   *  phone already has in full; content of groups joined since comes complete. */
  async pull(user, since, known) {
    const uid = user._id;
    const memberships = await this.rows.find({ table: 'groups_members', deleted: false, 'row.user_id': uid }).toArray();
    const memberGroups = [...new Set(memberships.map((m) => m.row.group_id))];
    const owned = await this.rows
      .find({ table: 'groups_groups', deleted: false, 'row.owner_id': uid }, { projection: { id: 1 } })
      .toArray();
    const activeGroups = [
      ...new Set([
        ...memberships.filter((m) => m.row.status === 'active').map((m) => m.row.group_id),
        ...owned.map((g) => g.id),
      ]),
    ];
    const publicGroups = (
      await this.rows
        .find({ table: 'groups_groups', deleted: false, public: true }, { projection: { id: 1 } })
        .limit(2000)
        .toArray()
    ).map((g) => g.id);
    const visible = [
      { scopeUser: uid },
      { table: 'groups_groups', $or: [{ public: true }, { scopeGroup: { $in: [...memberGroups, ...activeGroups] } }] },
      { table: 'groups_members', scopeGroup: { $in: [...memberGroups, ...activeGroups, ...publicGroups] } },
      { table: { $in: GROUP_SCOPED.filter((t) => t !== 'groups_members') }, scopeGroup: { $in: activeGroups } },
      { public: true, table: { $ne: 'groups_groups' } },
    ];
    if (user.role === 'admin' || user.role === 'staff') visible.push({ staff: true });
    // Groups left, removed from or deleted since the last pull: their content's
    // deletions still reach this phone, so nothing stale stays on it.
    if (since > 0) {
      const lost = await this.rows
        .find({ table: 'groups_members', deleted: true, 'row.user_id': uid, seq: { $gt: Math.max(0, since - OVERLAP) } })
        .toArray();
      const lostGroups = lost.map((m) => m.row.group_id).filter((g) => !activeGroups.includes(g));
      if (lostGroups.length) visible.push({ deleted: true, scopeGroup: { $in: lostGroups } });
    }
    const query = { seq: { $gt: Math.max(0, since - OVERLAP) }, $or: visible };
    if (since <= 0) query.deleted = false;
    const docs = await this.rows.find(query).sort({ seq: 1 }).limit(PAGE).toArray();
    const more = docs.length === PAGE;
    let rows = docs;
    if (since > 0) {
      const knownSet = new Set(known);
      const newActive = activeGroups.filter((g) => !knownSet.has(g));
      const newMember = memberGroups.filter((g) => !knownSet.has(g));
      if (newActive.length || newMember.length) {
        const backfill = await this.rows
          .find({
            deleted: false,
            $or: [
              { table: { $in: GROUP_SCOPED }, scopeGroup: { $in: newActive } },
              { table: { $in: ['groups_members', 'groups_groups'] }, scopeGroup: { $in: newMember } },
            ],
          })
          .toArray();
        rows = [...docs, ...backfill];
      }
    }
    const cursor = docs.length ? Math.max(since, docs[docs.length - 1].seq) : since;
    return {
      seq: cursor,
      more,
      groups: activeGroups,
      rows: rows.map((d) => ({ table: d.table, id: d.id, row: d.row, deleted: d.deleted })),
    };
  }

  /** Joins a group with an invitation code from its QR code. */
  async joinWithToken(user, body) {
    const token = typeof body.token === 'string' ? body.token.trim() : '';
    if (!token) throw new HttpError(400, 'invalid_token', 'Enter the invitation code.');
    const invitation = await this.rows.findOne({ table: 'groups_invitations', deleted: false, 'row.token': token });
    const inv = invitation?.row;
    const nowMicros = this.now().getTime() * 1000;
    if (!inv || inv.revoked_at != null || inv.expires_at <= nowMicros) {
      throw new HttpError(404, 'invitation_invalid', 'This invitation is not valid any more.');
    }
    const group = await this.rows.findOne({ _id: docId('groups_groups', inv.group_id), deleted: false });
    if (!group) throw new HttpError(404, 'group_gone', 'This group no longer exists.');
    const ctx = this.#context(user);
    const mine = await ctx.member(inv.group_id);
    if (mine?.status !== 'active') {
      const members = await this.rows.countDocuments({
        table: 'groups_members',
        deleted: false,
        'row.group_id': inv.group_id,
        'row.status': 'active',
      });
      if (members >= (group.row.max_members ?? 20)) throw new HttpError(409, 'group_full', 'This group is full.');
      const name = typeof body.displayName === 'string' && body.displayName.trim() ? body.displayName.trim().slice(0, 60) : user.displayName;
      const row = mine
        ? { ...mine, status: 'active' }
        : {
            id: `member-${randomUUID()}`,
            group_id: inv.group_id,
            user_id: user._id,
            display_name: name,
            role: 'member',
            status: 'active',
            joined_at: nowMicros,
          };
      await this.#store('groups_members', row.id, row, false, { group: inv.group_id }, user._id);
    }
    return { groupId: inv.group_id, touched: { groups: new Set([inv.group_id]), users: new Set([user._id]), everyone: false } };
  }
}
