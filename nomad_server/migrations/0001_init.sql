-- NOMAD payments: the priced catalogue and the payment ledger.
-- Bookings themselves stay in each phone's SQLite; a payment points at one by
-- (firebase_uid, booking_type, booking_id).

-- Bookable offers. Prices are integers in the currency's smallest unit and are
-- the only amounts the server charges.
--   transport: price per seat     stay: price per night     pack: price per traveller
CREATE TABLE offers (
  id TEXT PRIMARY KEY,
  kind TEXT NOT NULL CHECK (kind IN ('transport', 'stay', 'pack')),
  title TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  currency TEXT NOT NULL CHECK (length(currency) = 3 AND currency = upper(currency)),
  price_minor INTEGER NOT NULL CHECK (price_minor >= 0),
  active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
  -- transport
  departure TEXT,
  arrival TEXT,
  transport_type TEXT,
  company TEXT,
  departs_at TEXT,
  arrives_at TEXT,
  seats INTEGER CHECK (seats IS NULL OR seats >= 0),
  -- stay (available_until is the last allowed check-out day)
  location TEXT,
  max_guests INTEGER CHECK (max_guests IS NULL OR max_guests > 0),
  available_from TEXT,
  available_until TEXT,
  -- pack (validity days are inclusive, as in the app's TravelPack.isAvailableOn)
  destination TEXT,
  duration_days INTEGER,
  valid_from TEXT,
  valid_until TEXT,
  includes_transport INTEGER NOT NULL DEFAULT 0,
  includes_accommodation INTEGER NOT NULL DEFAULT 0,
  updated_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
  CHECK (kind != 'transport' OR (departure IS NOT NULL AND arrival IS NOT NULL AND departs_at IS NOT NULL AND seats IS NOT NULL)),
  CHECK (kind != 'stay' OR (location IS NOT NULL AND max_guests IS NOT NULL)),
  CHECK (kind != 'pack' OR destination IS NOT NULL)
);
CREATE INDEX offers_kind ON offers (kind, active);

-- One row per payment attempt for a booking. Status only ever comes from Stripe
-- (webhook or a server-side re-read of the PaymentIntent).
CREATE TABLE payments (
  id TEXT PRIMARY KEY,
  firebase_uid TEXT NOT NULL,
  -- Labels sent by the app (its local account); never used for access decisions.
  local_user_id TEXT,
  customer_name TEXT,
  booking_type TEXT NOT NULL CHECK (booking_type IN ('transport', 'stay', 'pack')),
  booking_id TEXT NOT NULL,
  offer_id TEXT NOT NULL REFERENCES offers (id),
  -- seats, nights or travellers
  quantity INTEGER NOT NULL CHECK (quantity > 0),
  start_date TEXT,
  end_date TEXT,
  amount_minor INTEGER NOT NULL CHECK (amount_minor >= 0),
  currency TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('pending', 'processing', 'paid', 'failed', 'cancelled', 'refunded', 'partiallyRefunded')),
  amount_refunded_minor INTEGER NOT NULL DEFAULT 0,
  stripe_payment_intent TEXT UNIQUE,
  payment_method TEXT,
  failure_message TEXT,
  -- An unpaid payment holds its seat or nights until then.
  hold_expires_at TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  paid_at TEXT
);
-- At most one live payment per booking: a second Pay reuses it, a paid booking is refused.
CREATE UNIQUE INDEX payments_one_live_per_booking ON payments (firebase_uid, booking_type, booking_id)
  WHERE status IN ('pending', 'processing', 'failed', 'paid', 'partiallyRefunded');
CREATE INDEX payments_offer ON payments (offer_id, status);
CREATE INDEX payments_hold ON payments (status, hold_expires_at);

-- Stripe webhook events already applied (Stripe retries and may deliver twice).
CREATE TABLE processed_events (
  id TEXT PRIMARY KEY,
  type TEXT NOT NULL,
  received_at TEXT NOT NULL
);

-- Which local NOMAD account last paid from a Firebase identity (labels only).
CREATE TABLE customers (
  firebase_uid TEXT PRIMARY KEY,
  local_user_id TEXT,
  display_name TEXT,
  updated_at TEXT NOT NULL
);

-- Server-side administrators. Rows are added by the developer with
-- `wrangler d1 execute`, never by the app. Used by the admin phase (refunds).
CREATE TABLE admins (
  firebase_uid TEXT PRIMARY KEY,
  note TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
);
