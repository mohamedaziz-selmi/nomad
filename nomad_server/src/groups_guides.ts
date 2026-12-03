import type { Caller } from './auth';
import type { Deps } from './deps';
import { HttpError, requireString, readJson } from './http';
import { requireAdmin } from './admin';

const statuses = new Set(['pending', 'verified', 'rejected', 'suspended', 'inactive']);
const list = (value: unknown) => Array.isArray(value) && value.every((item) => typeof item === 'string') ? value : [];
const api = (row: Record<string, unknown>) => ({
  id: row.id, name: row.name, bio: row.bio, destination: row.destination,
  languages: JSON.parse(String(row.languages ?? '[]')), specialties: JSON.parse(String(row.specialties ?? '[]')),
  qualifications: JSON.parse(String(row.qualifications ?? '[]')), availability: row.availability,
  experienceYears: row.experience_years, accessibility: row.accessibility,
  travelStyles: JSON.parse(String(row.travel_styles ?? '[]')), status: row.status,
  active: Number(row.active) === 1, dataSource: row.data_source, verificationReason: row.verification_reason,
  createdAt: row.created_at, updatedAt: row.updated_at,
});

export async function publicGuides(deps: Deps) {
  const { results } = await deps.db.prepare("SELECT * FROM groups_guides WHERE status = 'verified' AND active = 1 ORDER BY updated_at DESC").all<Record<string, unknown>>();
  return { guides: results.map(api) };
}

export async function adminGuides(deps: Deps, caller: Caller) {
  await requireAdmin(deps, caller);
  const { results } = await deps.db.prepare('SELECT * FROM groups_guides ORDER BY updated_at DESC').all<Record<string, unknown>>();
  return { guides: results.map(api) };
}

export async function upsertGuide(deps: Deps, caller: Caller, id: string | null, request: Request) {
  await requireAdmin(deps, caller);
  const body = await readJson(request);
  const name = requireString(body, 'name').trim();
  const destination = requireString(body, 'destination').trim();
  if (name.length < 2 || name.length > 160 || destination.length < 2 || destination.length > 160) throw new HttpError(400, 'invalid_guide', 'Name and destination are required.');
  const now = deps.now().toISOString();
  const guideId = id ?? crypto.randomUUID();
  const values = [guideId, name, typeof body.bio === 'string' ? body.bio.slice(0, 5000) : '', destination, JSON.stringify(list(body.languages)), JSON.stringify(list(body.specialties)), JSON.stringify(list(body.qualifications)), typeof body.availability === 'string' ? body.availability.slice(0, 500) : '', typeof body.experienceYears === 'number' ? body.experienceYears : null, typeof body.accessibility === 'string' ? body.accessibility.slice(0, 1000) : '', JSON.stringify(list(body.travelStyles)), 'pending', 1, typeof body.dataSource === 'string' ? body.dataSource.slice(0, 500) : '', '', caller.uid, now, now];
  if (id) {
    const result = await deps.db.prepare(`UPDATE groups_guides SET name=?, bio=?, destination=?, languages=?, specialties=?, qualifications=?, availability=?, experience_years=?, accessibility=?, travel_styles=?, data_source=?, updated_at=? WHERE id=?`).bind(name, values[2], destination, values[4], values[5], values[6], values[7], values[8], values[9], values[10], values[13], now, id).run();
    if (!result.meta.changes) throw new HttpError(404, 'not_found', 'Guide not found.');
  } else {
    await deps.db.prepare(`INSERT INTO groups_guides (id,name,bio,destination,languages,specialties,qualifications,availability,experience_years,accessibility,travel_styles,status,active,data_source,verification_reason,created_by,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`).bind(...values).run();
  }
  return { guide: api((await deps.db.prepare('SELECT * FROM groups_guides WHERE id=?').bind(guideId).first<Record<string, unknown>>())!) };
}

export async function setGuideStatus(deps: Deps, caller: Caller, id: string, request: Request) {
  await requireAdmin(deps, caller);
  const body = await readJson(request);
  const status = requireString(body, 'status');
  if (!statuses.has(status)) throw new HttpError(400, 'invalid_status', 'Unknown guide status.');
  const reason = typeof body.reason === 'string' ? body.reason.slice(0, 1000) : '';
  const now = deps.now().toISOString();
  const result = await deps.db.prepare('UPDATE groups_guides SET status=?, verified=?, active=?, verification_reason=?, updated_at=? WHERE id=?').bind(status, status === 'verified' ? 1 : 0, status === 'inactive' || status === 'suspended' ? 0 : 1, reason, now, id).run();
  if (!result.meta.changes) throw new HttpError(404, 'not_found', 'Guide not found.');
  await deps.db.prepare('INSERT INTO groups_guide_verification_history (guide_id,actor_uid,status,reason,created_at) VALUES (?,?,?,?,?)').bind(id, caller.uid, status, reason, now).run();
  return { ok: true };
}
