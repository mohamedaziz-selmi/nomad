// Push notifications through Firebase Cloud Messaging (HTTP v1), for phones
// whose app is closed. Only a short line travels through Google ("New
// message from Sam" + the group's name): never message text, photos or files.
//
// Turned on by FIREBASE_SERVICE_ACCOUNT (the service account JSON of the
// Firebase project the app uses). Without it, nothing is sent.
import { SignJWT, importPKCS8 } from 'jose';

const SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';

export class Push {
  constructor(db, serviceAccountJson, { fetch = globalThis.fetch, isLive = () => false } = {}) {
    this.devices = db.collection('devices');
    this.rows = db.collection('rows');
    this.fetch = fetch;
    this.isLive = isLive;
    this.account = null;
    if (serviceAccountJson) {
      try {
        const a = JSON.parse(serviceAccountJson);
        if (a.client_email && a.private_key && a.project_id) this.account = a;
      } catch {
        console.error('nomad-sync: FIREBASE_SERVICE_ACCOUNT is not valid JSON; push is off.');
      }
    }
    this.token = null; // { value, expires }
  }

  get enabled() {
    return this.account != null;
  }

  static async indexes(db) {
    await db.collection('devices').createIndex({ userId: 1 });
  }

  async register(userId, body) {
    const token = typeof body.token === 'string' ? body.token.trim() : '';
    if (!token || token.length > 4096) return { ok: false };
    await this.devices.updateOne({ _id: token }, { $set: { userId, updatedAt: new Date() } }, { upsert: true });
    return { ok: true, push: this.enabled };
  }

  async unregister(userId, body) {
    const token = typeof body.token === 'string' ? body.token.trim() : '';
    if (token) await this.devices.deleteOne({ _id: token, userId });
    return { ok: true };
  }

  async forgetUser(userId) {
    await this.devices.deleteMany({ userId });
  }

  async #accessToken() {
    if (this.token && this.token.expires > Date.now() + 60_000) return this.token.value;
    const key = await importPKCS8(this.account.private_key, 'RS256');
    const now = Math.floor(Date.now() / 1000);
    const assertion = await new SignJWT({ scope: SCOPE })
      .setProtectedHeader({ alg: 'RS256', typ: 'JWT' })
      .setIssuer(this.account.client_email)
      .setAudience('https://oauth2.googleapis.com/token')
      .setIssuedAt(now)
      .setExpirationTime(now + 3600)
      .sign(key);
    const response = await this.fetch('https://oauth2.googleapis.com/token', {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }),
    });
    const json = await response.json();
    if (!response.ok || !json.access_token) throw new Error(`Google refused the service account (${response.status})`);
    this.token = { value: json.access_token, expires: Date.now() + (json.expires_in ?? 3600) * 1000 };
    return this.token.value;
  }

  /** Sends one short notification to these people's phones (skipping those with the app open). */
  async notify(userIds, { title, body, groupId }) {
    if (!this.enabled || userIds.length === 0) return 0;
    const targets = userIds.filter((u) => !this.isLive(u));
    if (targets.length === 0) return 0;
    const devices = await this.devices.find({ userId: { $in: targets } }).toArray();
    if (devices.length === 0) return 0;
    const access = await this.#accessToken();
    const url = `https://fcm.googleapis.com/v1/projects/${this.account.project_id}/messages:send`;
    let sent = 0;
    for (const device of devices) {
      const response = await this.fetch(url, {
        method: 'POST',
        headers: { authorization: `Bearer ${access}`, 'content-type': 'application/json' },
        body: JSON.stringify({
          message: {
            token: device._id,
            notification: { title, body },
            data: { type: 'group', groupId: groupId ?? '' },
            android: { priority: 'high', collapse_key: groupId ?? 'nomad', notification: { tag: groupId ?? 'nomad' } },
          },
        }),
      });
      if (response.ok) sent++;
      else if (response.status === 404 || response.status === 400) {
        // Uninstalled app or stale token: forget it.
        await this.devices.deleteOne({ _id: device._id });
      }
    }
    return sent;
  }

  /** What a push batch should announce: new chat messages and join requests. */
  async announce(events) {
    if (!this.enabled) return;
    for (const e of events) {
      const group = await this.rows.findOne({ _id: `groups_groups:${e.groupId}`, deleted: false });
      const groupName = group?.row?.name ?? 'Your group';
      const members = await this.rows
        .find({ table: 'groups_members', deleted: false, scopeGroup: e.groupId })
        .project({ row: 1 })
        .toArray();
      if (e.kind === 'message') {
        const to = members
          .filter((m) => m.row.status === 'active' && m.row.user_id !== e.authorId)
          .map((m) => m.row.user_id);
        await this.notify(to, { title: groupName, body: `New message from ${e.authorName || 'a member'}`, groupId: e.groupId });
      } else if (e.kind === 'request') {
        const admins = members
          .filter((m) => m.row.status === 'active' && (m.row.role === 'owner' || m.row.role === 'admin'))
          .map((m) => m.row.user_id);
        if (group?.row?.owner_id) admins.push(group.row.owner_id);
        await this.notify([...new Set(admins)], { title: groupName, body: `${e.name || 'Someone'} asks to join`, groupId: e.groupId });
      }
    }
  }
}
