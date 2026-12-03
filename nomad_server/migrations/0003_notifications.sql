-- Email notifications about payments (Gmail SMTP from the Worker).

-- Labels sent by the app with a payment: where the signed-in user wants email,
-- and the booking reference they see (e.g. NMD-7KQ2XD).
ALTER TABLE payments ADD COLUMN notify_email TEXT;
ALTER TABLE payments ADD COLUMN booking_reference TEXT;

-- One row per email. UNIQUE (payment_id, event) means each event emails once,
-- however many times Stripe repeats it or the app re-checks the payment.
CREATE TABLE notifications (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  payment_id TEXT NOT NULL REFERENCES payments (id),
  event TEXT NOT NULL CHECK (event IN ('paid', 'failed', 'cancelled')),
  recipient TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('queued', 'sent', 'failed')),
  attempts INTEGER NOT NULL DEFAULT 0,
  last_error TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE (payment_id, event)
);
CREATE INDEX notifications_retry ON notifications (status, attempts, updated_at);
