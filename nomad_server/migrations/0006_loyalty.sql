-- Nomad Rewards: loyalty points, ranks, rewards and achievements.
-- Additive only: new tables, two nullable columns on payments. Nothing is
-- dropped or rewritten; payments without rewards behave exactly as before.
--
-- A wallet belongs to one local NOMAD account on one install:
-- (firebase_uid, account_id). firebase_uid is verified (Firebase ID token);
-- account_id is the app's local account label ('' when none), scoped to that
-- verified install, so one person can never reach another install's points.

-- Membership ranks, by lifetime earned points (spending never lowers a rank).
CREATE TABLE loyalty_tiers (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  min_lifetime_points INTEGER NOT NULL UNIQUE CHECK (min_lifetime_points >= 0),
  -- JSON array of short benefit lines shown in the app.
  benefits TEXT NOT NULL DEFAULT '[]',
  badge TEXT NOT NULL,
  sort INTEGER NOT NULL
);

-- Points per amount paid, per booking type and currency:
-- floor(paid_minor * points / per_minor). Example: 1 point per 2 TND = (1, 2000).
CREATE TABLE loyalty_earning_rules (
  booking_type TEXT NOT NULL CHECK (booking_type IN ('transport', 'stay', 'pack')),
  currency TEXT NOT NULL CHECK (length(currency) = 3 AND currency = upper(currency)),
  points INTEGER NOT NULL CHECK (points >= 0),
  per_minor INTEGER NOT NULL CHECK (per_minor > 0),
  PRIMARY KEY (booking_type, currency)
);

CREATE TABLE loyalty_wallets (
  firebase_uid TEXT NOT NULL,
  account_id TEXT NOT NULL DEFAULT '',
  -- Spendable now. Can dip below zero only when earned points are reversed by a
  -- refund after being spent; redemptions then wait until it is positive again.
  available_points INTEGER NOT NULL DEFAULT 0,
  lifetime_points INTEGER NOT NULL DEFAULT 0 CHECK (lifetime_points >= 0),
  -- Held by unpaid checkouts (already taken out of available_points).
  reserved_points INTEGER NOT NULL DEFAULT 0 CHECK (reserved_points >= 0),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  PRIMARY KEY (firebase_uid, account_id)
);

-- The points ledger. Every change of a wallet has exactly one row here, and
-- idempotency_key makes each award, reversal or redemption happen once, however
-- often Stripe retries a webhook or the cron runs.
CREATE TABLE loyalty_transactions (
  id TEXT PRIMARY KEY,
  firebase_uid TEXT NOT NULL,
  account_id TEXT NOT NULL DEFAULT '',
  type TEXT NOT NULL CHECK (type IN ('EARN', 'REDEEM', 'REDEEM_RETURN', 'BONUS', 'REFUND_REVERSAL', 'EXPIRE')),
  -- Signed: positive adds, negative removes.
  points INTEGER NOT NULL,
  booking_type TEXT CHECK (booking_type IS NULL OR booking_type IN ('transport', 'stay', 'pack')),
  booking_id TEXT,
  booking_reference TEXT,
  payment_id TEXT REFERENCES payments (id),
  -- EARN: the eligible amount paid the points were computed on (minor units),
  -- so later partial refunds reverse exactly their share.
  amount_minor INTEGER,
  idempotency_key TEXT NOT NULL UNIQUE,
  description TEXT NOT NULL,
  created_at TEXT NOT NULL,
  FOREIGN KEY (firebase_uid, account_id) REFERENCES loyalty_wallets (firebase_uid, account_id)
);
CREATE INDEX loyalty_transactions_wallet ON loyalty_transactions (firebase_uid, account_id, created_at);
CREATE INDEX loyalty_transactions_payment ON loyalty_transactions (payment_id, type);

-- Discounts that points buy. Amounts are in major units (same figure in any
-- currency) and converted with the payment currency's exponent.
CREATE TABLE loyalty_rewards (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  points_required INTEGER NOT NULL CHECK (points_required > 0),
  discount_type TEXT NOT NULL CHECK (discount_type IN ('percent', 'fixed')),
  -- percent: whole percent (5 = 5 %); fixed: major units.
  discount_value REAL NOT NULL CHECK (discount_value > 0),
  max_discount REAL CHECK (max_discount IS NULL OR max_discount > 0),
  min_booking_amount REAL CHECK (min_booking_amount IS NULL OR min_booking_amount >= 0),
  -- Comma-separated booking types.
  eligible_booking_types TEXT NOT NULL DEFAULT 'transport,stay,pack',
  active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
  expires_at TEXT,
  sort INTEGER NOT NULL DEFAULT 0
);

-- Points held for one checkout, then spent (paid) or given back (cancelled,
-- expired, fully refunded). One per payment.
CREATE TABLE loyalty_redemptions (
  id TEXT PRIMARY KEY,
  firebase_uid TEXT NOT NULL,
  account_id TEXT NOT NULL DEFAULT '',
  reward_id TEXT NOT NULL REFERENCES loyalty_rewards (id),
  payment_id TEXT UNIQUE REFERENCES payments (id),
  booking_type TEXT NOT NULL CHECK (booking_type IN ('transport', 'stay', 'pack')),
  booking_id TEXT NOT NULL,
  points INTEGER NOT NULL CHECK (points > 0),
  discount_minor INTEGER NOT NULL CHECK (discount_minor > 0),
  currency TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('RESERVED', 'REDEEMED', 'RELEASED', 'RETURNED')),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  FOREIGN KEY (firebase_uid, account_id) REFERENCES loyalty_wallets (firebase_uid, account_id)
);
CREATE INDEX loyalty_redemptions_wallet ON loyalty_redemptions (firebase_uid, account_id, status);

-- The price before a points discount, and the redemption applied (both NULL
-- without one). amount_minor stays what Stripe charges.
ALTER TABLE payments ADD COLUMN list_amount_minor INTEGER;
ALTER TABLE payments ADD COLUMN redemption_id TEXT REFERENCES loyalty_redemptions (id);

-- Achievements, challenges and campaigns, configured here rather than in the app.
--   achievement / welcome: one-time, counted over all completed bookings
--   challenge: one-time, counted within starts_at..ends_at
--   campaign: multiplies points earned within its dates (e.g. 2.0 = double points)
--   referral / birthday: defined for later; inactive until the app can verify them
-- metric: bookings | transport | stay | pack | categories (distinct types)
CREATE TABLE loyalty_challenges (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  kind TEXT NOT NULL CHECK (kind IN ('achievement', 'welcome', 'challenge', 'campaign', 'referral', 'birthday')),
  metric TEXT CHECK (metric IS NULL OR metric IN ('bookings', 'transport', 'stay', 'pack', 'categories')),
  target INTEGER CHECK (target IS NULL OR target > 0),
  reward_points INTEGER NOT NULL DEFAULT 0 CHECK (reward_points >= 0),
  multiplier REAL CHECK (multiplier IS NULL OR multiplier >= 1),
  booking_type TEXT CHECK (booking_type IS NULL OR booking_type IN ('transport', 'stay', 'pack')),
  starts_at TEXT,
  ends_at TEXT,
  active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
  badge TEXT NOT NULL DEFAULT 'star',
  sort INTEGER NOT NULL DEFAULT 0
);
-- Progress is derived from the ledger (EARN rows) and completion is the BONUS
-- row keyed by challenge, so no separate progress table can drift out of sync.

-- ---------------------------------------------------------------- initial configuration

INSERT INTO loyalty_tiers (id, name, min_lifetime_points, benefits, badge, sort) VALUES
  ('explorer', 'Explorer', 0, '["Earn points on every booking","Redeem points for discounts"]', 'compass', 1),
  ('adventurer', 'Adventurer', 1000, '["Exclusive offers","Occasional bonus points"]', 'backpack', 2),
  ('globetrotter', 'Globetrotter', 3000, '["Partner discounts","Special promotions"]', 'globe', 3),
  ('nomad-elite', 'Nomad Elite', 6000, '["Exclusive offers","Premium rewards"]', 'crown', 4);

-- Transport 1 pt / 2 units, stays 1 pt / unit, packs 2 pts / unit (TND has 3 decimals).
INSERT INTO loyalty_earning_rules (booking_type, currency, points, per_minor) VALUES
  ('transport', 'TND', 1, 2000), ('stay', 'TND', 1, 1000), ('pack', 'TND', 2, 1000),
  ('transport', 'EUR', 1, 200), ('stay', 'EUR', 1, 100), ('pack', 'EUR', 2, 100),
  ('transport', 'USD', 1, 200), ('stay', 'USD', 1, 100), ('pack', 'USD', 2, 100);

INSERT INTO loyalty_rewards (id, name, description, points_required, discount_type, discount_value, sort) VALUES
  ('discount-5', '5% off', '5% off one booking', 1000, 'percent', 5, 1),
  ('discount-10', '10% off', '10% off one booking', 2000, 'percent', 10, 2),
  ('discount-15', '15% off', '15% off one booking', 3500, 'percent', 15, 3);

INSERT INTO loyalty_challenges (id, title, description, kind, metric, target, reward_points, badge, sort) VALUES
  ('welcome', 'Welcome to Nomad Rewards', 'Your first completed booking', 'welcome', 'bookings', 1, 100, 'sparkles', 1),
  ('first-transport', 'First journey', 'Complete a transport booking', 'achievement', 'transport', 1, 50, 'plane', 2),
  ('first-stay', 'First stay', 'Complete an accommodation booking', 'achievement', 'stay', 1, 50, 'bed', 3),
  ('first-pack', 'First travel pack', 'Buy a travel pack', 'achievement', 'pack', 1, 50, 'suitcase', 4),
  ('three-trips', 'Seasoned traveller', 'Complete three bookings', 'achievement', 'bookings', 3, 150, 'medal', 5),
  ('all-categories', 'Full Nomad', 'Book transport, a stay and a pack', 'achievement', 'categories', 3, 200, 'trophy', 6);

-- Ready to switch on: double points in a season, referral and birthday bonuses.
INSERT INTO loyalty_challenges (id, title, description, kind, multiplier, reward_points, active, badge, sort) VALUES
  ('double-points', 'Double points', 'Earn twice the points on bookings in this period', 'campaign', 2.0, 0, 0, 'bolt', 10),
  ('referral', 'Invite a friend', 'Points when someone you invited completes their first booking', 'referral', NULL, 200, 0, 'users', 11),
  ('birthday', 'Birthday bonus', 'Points in your birthday month', 'birthday', NULL, 100, 0, 'cake', 12);
