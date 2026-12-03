// Which text tables sync, what each row is scoped to (a group, a person, or
// everyone) and who may write it. Rows use the phone's SQLite column names.
// Files (documents, photos, OCR) never come here: only these tables do.
import { HttpError } from './http.js';

const forbid = (message = 'You can’t change this.') => {
  throw new HttpError(403, 'forbidden', message);
};

const isStaff = (ctx) => ctx.role === 'admin' || ctx.role === 'staff';
const isAdmin = (ctx) => ctx.role === 'admin';

async function activeMember(ctx, groupId) {
  const m = await ctx.member(groupId);
  return m?.status === 'active' ? m : null;
}

async function manager(ctx, groupId) {
  const m = await activeMember(ctx, groupId);
  if (m && (m.role === 'owner' || m.role === 'admin')) return true;
  const g = await ctx.find('groups_groups', groupId);
  return g?.owner_id === ctx.uid;
}

async function pollGroup(ctx, pollId) {
  const poll = await ctx.find('groups_polls', pollId);
  return poll?.group_id ?? null;
}

/** Member of a group in any state (asked, invited, active) or its owner. */
async function related(ctx, groupId, userId) {
  const g = await ctx.find('groups_groups', groupId);
  if (g?.owner_id === userId) return true;
  return (await ctx.memberOf(groupId, userId)) != null;
}

/** Group content every active member reads; writes need `allow`. */
function groupContent(allow) {
  return {
    scope: async (row) => ({ group: row.group_id }),
    write: async (ctx, op, row, old) => {
      const r = row ?? old;
      if (old && row && old.group_id !== row.group_id) forbid('A row can’t move to another group.');
      if (!(await activeMember(ctx, r.group_id)) && !(await manager(ctx, r.group_id))) {
        forbid('Join this group first.');
      }
      await allow(ctx, op, row, old);
    },
  };
}

/** A person's own rows (the column holding their id is `column`). */
function own(column = 'user_id') {
  return {
    scope: async (row) => ({ user: row[column] }),
    write: async (ctx, op, row, old) => {
      if ((row ?? old)[column] !== ctx.uid || (old && old[column] !== ctx.uid)) forbid();
    },
  };
}

export const TABLES = {
  // Groups ---------------------------------------------------------------
  groups_groups: {
    scope: async (row) => ({ group: row.id, public: row.visibility === 'public' }),
    write: async (ctx, op, row, old) => {
      if (!old) {
        if (op === 'delete') return;
        if (row.owner_id !== ctx.uid) forbid('A new group must be yours.');
        return;
      }
      if (op === 'delete' || row.owner_id !== old.owner_id) {
        if (old.owner_id !== ctx.uid) forbid('Only the owner can do this.');
        return;
      }
      if (!(await manager(ctx, old.id))) forbid('Only the group’s admins can edit it.');
    },
  },
  groups_members: {
    scope: async (row) => ({ group: row.group_id }),
    write: async (ctx, op, row, old) => {
      const r = row ?? old;
      if (old && row && (old.group_id !== row.group_id || old.user_id !== row.user_id)) forbid();
      const group = await ctx.find('groups_groups', r.group_id);
      if (await manager(ctx, r.group_id)) {
        if (r.role === 'owner' && group?.owner_id !== ctx.uid && r.user_id !== group?.owner_id) forbid();
        return;
      }
      if (r.user_id !== ctx.uid) forbid('Only the group’s admins can change other members.');
      if (op === 'delete') return; // leaving
      if (group?.owner_id === ctx.uid) return; // the owner's own row, made with the group
      if (row.role !== 'member') forbid('Only admins give roles.');
      const before = old?.status ?? null;
      if (row.status === before) return;
      if (row.status === 'requested') return;
      if (row.status === 'active' && (group?.visibility === 'public' || before === 'invited')) return;
      if (row.status === 'declined' && before === 'invited') return;
      forbid('Ask to join: an admin lets you in.');
    },
  },
  groups_meeting_points: groupContent(async (ctx, op, row, old) => {
    const r = row ?? old;
    if (await manager(ctx, r.group_id)) return;
    if (old?.creator_id === ctx.uid || (!old && row?.creator_id === ctx.uid)) return;
    forbid('Only the group’s admins add meeting points.');
  }),
  groups_polls: groupContent(async (ctx, op, row, old) => {
    const r = row ?? old;
    if (await manager(ctx, r.group_id)) return;
    if (old ? old.creator_id === ctx.uid : row.creator_id === ctx.uid) return;
    forbid();
  }),
  groups_poll_options: {
    scope: async (row, ctx) => ({ group: await pollGroup(ctx, row.poll_id) }),
    write: async (ctx, op, row, old) => {
      const r = row ?? old;
      const poll = await ctx.find('groups_polls', r.poll_id);
      if (!poll && op === 'delete') return; // the poll was deleted first
      if (!poll) forbid('This poll doesn’t exist.');
      if (poll.creator_id !== ctx.uid && !(await manager(ctx, poll.group_id))) forbid();
    },
  },
  groups_poll_votes: {
    scope: async (row, ctx) => ({ group: await pollGroup(ctx, row.poll_id) }),
    write: async (ctx, op, row, old) => {
      const r = row ?? old;
      if (r.user_id !== ctx.uid || (old && old.user_id !== ctx.uid)) forbid('You can only vote for yourself.');
      const groupId = await pollGroup(ctx, r.poll_id);
      if (!groupId && op === 'delete') return;
      if (!groupId || !(await activeMember(ctx, groupId))) forbid('Join this group first.');
    },
  },
  groups_invitations: groupContent(async (ctx, op, row, old) => {
    if (!(await manager(ctx, (row ?? old).group_id))) forbid('Only the group’s admins invite.');
  }),
  groups_messages: groupContent(async (ctx, op, row, old) => {
    if (!old) {
      if (op === 'delete') return;
      if (row.author_id !== ctx.uid) forbid('You can only write as yourself.');
      if (String(row.body ?? '').length > 4000) forbid('Messages are 4000 characters at most.');
      return;
    }
    if (old.author_id === ctx.uid) return;
    if (op === 'delete' && (await manager(ctx, old.group_id))) return;
    forbid();
  }),
  groups_shared_locations: groupContent(async (ctx, op, row, old) => {
    const r = row ?? old;
    if (r.user_id === ctx.uid && (!old || old.user_id === ctx.uid)) return;
    if (op === 'delete' && (await manager(ctx, r.group_id))) return;
    forbid('You can only share your own location.');
  }),
  groups_notifications: {
    scope: async (row) => ({ user: row.user_id }),
    write: async (ctx, op, row, old) => {
      const r = row ?? old;
      if (r.user_id === ctx.uid && (!old || old.user_id === ctx.uid)) return;
      // A notification for someone else: both must belong to that group.
      if (!old && op !== 'delete' && row.group_id) {
        if ((await related(ctx, row.group_id, ctx.uid)) && (await related(ctx, row.group_id, row.user_id))) return;
      }
      forbid();
    },
  },
  groups_saved_attractions: own(),
  groups_saved_guides: own(),

  // Guides: verified records read by everyone, written by admins.
  groups_guides: {
    scope: async () => ({ public: true }),
    write: async (ctx) => {
      if (!isAdmin(ctx)) forbid('Only administrators edit guide records.');
    },
  },
  groups_guide_verification_history: {
    scope: async () => ({ staff: true }),
    write: async (ctx) => {
      if (!isAdmin(ctx)) forbid();
    },
  },
  groups_guide_requests: {
    scope: async (row) => ({ user: row.requester_id, staff: true }),
    write: async (ctx, op, row, old) => {
      if (isStaff(ctx)) return;
      const r = row ?? old;
      if (r.requester_id !== ctx.uid || (old && old.requester_id !== ctx.uid)) forbid();
    },
  },
  groups_guide_feedback: {
    scope: async (row) => ({ user: row.user_id, staff: true, public: row.status === 'published' }),
    write: async (ctx, op, row, old) => {
      if (isStaff(ctx)) return;
      const r = row ?? old;
      if (r.user_id !== ctx.uid || (old && old.user_id !== ctx.uid)) forbid();
      if (row && row.status !== 'pending') forbid('Reviews are published after moderation.');
    },
  },

  // Events ---------------------------------------------------------------
  events_records: own(),
  event_memories: own(),

  // Feedback & Support ----------------------------------------------------
  // A review: its author and staff always; everyone once it was published.
  // A hidden one keeps reaching the phones that already had it, so they stop
  // showing it (the app only shows published reviews, and your own).
  feedback_reviews: {
    scope: async (row) => ({
      user: row.user_id,
      staff: true,
      public: row.status === 'published' || row.status === 'hidden',
    }),
    write: async (ctx, op, row, old) => {
      if (isStaff(ctx)) return; // moderation
      const r = row ?? old;
      if (r.user_id !== ctx.uid || (old && old.user_id !== ctx.uid)) forbid('You can only write your own reviews.');
      if (row && ![1, 2, 3, 4, 5].includes(row.rating)) forbid('A rating is 1 to 5.');
      // Only staff publish or hide: an edit keeps its status or goes back to
      // moderation. (A review first sent up from a phone comes as it is there,
      // so reviews written before sync existed aren't lost.)
      if (old && row && row.status !== 'pending' && row.status !== old.status) {
        forbid('Reviews are published after moderation.');
      }
    },
  },
  // A complaint: the traveller who made it, and staff.
  feedback_complaints: {
    scope: async (row) => ({ user: row.user_id, staff: true }),
    write: async (ctx, op, row, old) => {
      if (isStaff(ctx)) return;
      const r = row ?? old;
      if (r.user_id !== ctx.uid || (old && old.user_id !== ctx.uid)) forbid('You can only write your own complaints.');
      if (op === 'delete') forbid('Complaints are kept: staff close them.');
      // Handling it is the staff's part.
      if (old && (row.assigned_employee_id !== old.assigned_employee_id || row.priority !== old.priority)) forbid();
    },
  },
  // Its conversation: public replies reach the traveller; internal notes stay with staff.
  feedback_messages: {
    scope: async (row, ctx) => {
      if (row.message_type === 'internalNote') return { staff: true };
      const complaint = await ctx.find('feedback_complaints', row.complaint_id);
      return { user: complaint?.user_id ?? row.author_id, staff: true };
    },
    write: async (ctx, op, row, old) => {
      const r = row ?? old;
      if (r.author_id !== ctx.uid || (old && old.author_id !== ctx.uid)) forbid('You can only write as yourself.');
      if (String(r.message ?? '').length > 4000) forbid('Messages are 4000 characters at most.');
      if (isStaff(ctx)) return;
      if (r.message_type !== 'publicReply') forbid('Internal notes are for staff.');
      const complaint = await ctx.find('feedback_complaints', r.complaint_id);
      if (complaint?.user_id !== ctx.uid) forbid('This isn’t your complaint.');
    },
  },
  // What happened to it, in order. Entries about internal notes stay with staff.
  feedback_history: {
    scope: async (row, ctx) => {
      if (row.action_type === 'internalNoteAdded') return { staff: true };
      const complaint = await ctx.find('feedback_complaints', row.complaint_id);
      return { user: complaint?.user_id ?? row.actor_id, staff: true };
    },
    write: async (ctx, op, row, old) => {
      const r = row ?? old;
      if (old) forbid('History is never rewritten.');
      if (op === 'delete') forbid('History is never rewritten.');
      if (r.actor_id !== ctx.uid) forbid();
      if (isStaff(ctx)) return;
      const complaint = await ctx.find('feedback_complaints', r.complaint_id);
      if (complaint?.user_id !== ctx.uid) forbid('This isn’t your complaint.');
    },
  },
};

/** Tables whose rows every active member of the row's group reads. */
export const GROUP_SCOPED = Object.keys(TABLES).filter((t) =>
  ['groups_members', 'groups_meeting_points', 'groups_polls', 'groups_poll_options', 'groups_poll_votes',
    'groups_invitations', 'groups_messages', 'groups_shared_locations'].includes(t),
);
