# nomad-sync

Accounts and text sync for NOMAD, on MongoDB Atlas, hosted on Render.

- **Online:** accounts, groups (members, meeting points, polls, chat, shared
  locations, invitations, guide requests and reviews) and events. Text rows only,
  16 KB each at most.
- **Never online:** documents, photos, scans, OCR, medical records. They stay
  encrypted on the phone.
- **The phone works offline first.** Its SQLite tables are the copy people use.
  Triggers record each change, sync pushes them, then pulls what changed for
  this person. A first sign-in on a new phone downloads their groups and events.

## Endpoints

| Route | |
|---|---|
| `GET /health` | `{ ok, db }` |
| `POST /auth/signup` | `{ id?, name, email, password }` → `{ user, token, recoveryCode }` |
| `POST /auth/signin` | `{ email, password }` → `{ user, token }` |
| `POST /auth/reset` | `{ email, recoveryCode, newPassword }` → `{ recoveryCode }` |
| `GET/PATCH/DELETE /me`, `POST /me/password`, `POST /me/recovery` | Bearer token |
| `GET /sync?since=&known=` | rows this person may see, changed after `since` |
| `POST /sync` | `{ changes: [{ table, id, op, row }] }`, each checked by `src/rules.js` |
| `POST /groups/join` | `{ token }`: join with an invitation code |

## Run locally

```
cp .env.example .env    # fill MONGODB_URI; JWT_SECRET 32+ characters
npm install
npm start               # http://localhost:8788
npm test                # against a throwaway database on the cluster
```

Point the app at it with `nomad_app/sync_server.json`
(`{"NOMAD_SYNC_URL": "http://10.0.2.2:8788"}` from the Android emulator), then
build with `--dart-define-from-file=sync_server.json`.

## Deploy on Render

1. Render deploys from a Git repository: put this folder (or the project) in
   GitHub or GitLab.
2. Render → New → Blueprint → choose the repo (`render.yaml` sets it up), or New
   → Web Service with root directory `nomad_sync`, build `npm ci --omit=dev`, start
   `npm start`, health check `/health`.
3. Environment: `MONGODB_URI` (from the Atlas credentials file), `MONGODB_DB=nomad`,
   `JWT_SECRET` (the blueprint generates it).
4. Atlas → Network Access: allow `0.0.0.0/0`. Render's free plan has no fixed IP
   address; access still needs the user and password.
5. Push notifications (optional): `FIREBASE_SERVICE_ACCOUNT` = the whole JSON of a
   service account key of the app's Firebase project (Firebase console → Project
   settings → Service accounts → Generate new private key). Without it push is off.
   Alerts carry only "New message from <name>" / "<name> asks to join" and the
   group's name; message text never goes through Google. Phones with the app open
   are skipped (they have the live updates). `/health` shows `push: true` when on.
6. In the app: `nomad_app/sync_server.json` → `{"NOMAD_SYNC_URL": "https://<service>.onrender.com"}`.

The free plan sleeps after 15 minutes idle and takes up to a minute to wake. The
app waits, and keeps working offline meanwhile.
