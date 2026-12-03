-- AI assistants (Gemini): a daily allowance per signed-in user, so the shared
-- API key's free quota cannot be used up by one person or a script.
CREATE TABLE ai_usage (
  firebase_uid TEXT NOT NULL,
  day TEXT NOT NULL,          -- YYYY-MM-DD (UTC)
  feature TEXT NOT NULL,      -- budget, packs
  count INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (firebase_uid, day, feature)
);
