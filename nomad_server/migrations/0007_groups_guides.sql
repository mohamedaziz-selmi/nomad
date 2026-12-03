-- Groups guide catalogue. Records are not public recommendations until verified and active.
CREATE TABLE IF NOT EXISTS groups_guides (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  bio TEXT NOT NULL DEFAULT '',
  destination TEXT NOT NULL,
  languages TEXT NOT NULL DEFAULT '[]',
  specialties TEXT NOT NULL DEFAULT '[]',
  qualifications TEXT NOT NULL DEFAULT '[]',
  availability TEXT NOT NULL DEFAULT '',
  experience_years INTEGER,
  accessibility TEXT NOT NULL DEFAULT '',
  travel_styles TEXT NOT NULL DEFAULT '[]',
  status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','verified','rejected','suspended','inactive')),
  active INTEGER NOT NULL DEFAULT 1,
  data_source TEXT NOT NULL DEFAULT '',
  verification_reason TEXT NOT NULL DEFAULT '',
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS groups_guide_verification_history (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  guide_id TEXT NOT NULL REFERENCES groups_guides(id),
  actor_uid TEXT NOT NULL,
  status TEXT NOT NULL,
  reason TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS groups_guides_public ON groups_guides(status, active, destination);
