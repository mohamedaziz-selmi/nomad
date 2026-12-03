-- Exchange rates for the currency converter, cached so repeated conversions
-- are instant and spare the rate source.
CREATE TABLE fx_rates (
  base TEXT NOT NULL,           -- ISO 4217, e.g. EUR
  quote TEXT NOT NULL,          -- ISO 4217, e.g. TND
  rate REAL NOT NULL CHECK (rate > 0),   -- 1 base = rate quote
  as_of TEXT,                   -- the day the source's rates are from
  sources TEXT NOT NULL DEFAULT '[]',    -- JSON [{title, uri}]: the source to credit
  fetched_at TEXT NOT NULL,
  PRIMARY KEY (base, quote)
);
