-- Admin payment management: refund history and an audit trail of admin actions.

-- Every Stripe refund of a NOMAD payment, whoever issued it. Rows are written
-- from Stripe's own data (the refund call's result and refund.* webhooks).
CREATE TABLE refunds (
  id TEXT PRIMARY KEY,                -- Stripe refund id (re_…)
  payment_id TEXT NOT NULL REFERENCES payments (id),
  amount_minor INTEGER NOT NULL CHECK (amount_minor > 0),
  currency TEXT NOT NULL,
  status TEXT NOT NULL,               -- Stripe: pending, requires_action, succeeded, failed, canceled
  reason TEXT,
  failure_reason TEXT,
  -- The admin's Firebase uid; NULL when issued outside NOMAD (e.g. the Stripe Dashboard).
  requested_by TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
CREATE INDEX refunds_payment ON refunds (payment_id, created_at);

-- What administrators did, kept even when the action failed.
CREATE TABLE admin_audit (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  admin_uid TEXT NOT NULL,
  action TEXT NOT NULL,               -- refund_requested, refund_created, refund_failed
  payment_id TEXT,
  detail TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL
);
CREATE INDEX admin_audit_payment ON admin_audit (payment_id, created_at);

CREATE INDEX payments_created ON payments (created_at);
