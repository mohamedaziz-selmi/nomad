-- Sample catalogue for Stripe Test Mode. Safe to run again: rows are upserted.
-- The packs mirror the app's built-in packs (TravelDataStore._defaultPacks):
-- same ids, same price per traveller, USD (the app's default currency).

INSERT INTO offers (id, kind, title, description, currency, price_minor, departure, arrival, transport_type, company, departs_at, arrives_at, seats)
VALUES
  ('tr-tun-fco-0315', 'transport', 'Tunis → Rome', 'Morning flight', 'EUR', 9500, 'Tunis', 'Rome', 'Flight', 'Sample Air', '2027-03-15T08:10:00Z', '2027-03-15T09:40:00Z', 120),
  ('tr-tun-cdg-0402', 'transport', 'Tunis → Paris', 'Afternoon flight', 'EUR', 12000, 'Tunis', 'Paris', 'Flight', 'Sample Air', '2027-04-02T14:00:00Z', '2027-04-02T16:25:00Z', 150),
  ('tr-lis-opo-0510', 'transport', 'Lisbon → Porto', 'Intercity train', 'EUR', 2500, 'Lisbon', 'Porto', 'Train', 'Sample Rail', '2027-05-10T09:00:00Z', '2027-05-10T11:50:00Z', 2)
ON CONFLICT (id) DO UPDATE SET
  kind = excluded.kind, title = excluded.title, description = excluded.description, currency = excluded.currency,
  price_minor = excluded.price_minor, departure = excluded.departure, arrival = excluded.arrival,
  transport_type = excluded.transport_type, company = excluded.company, departs_at = excluded.departs_at,
  arrives_at = excluded.arrives_at, seats = excluded.seats, active = 1,
  updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now');

INSERT INTO offers (id, kind, title, description, currency, price_minor, location, max_guests, available_from, available_until)
VALUES
  ('stay-lis-alecrim', 'stay', 'Casa do Alecrim', 'Two-bedroom flat in Chiado', 'EUR', 8000, 'Lisbon', 4, '2026-11-01', '2027-12-31'),
  ('stay-rom-trastevere', 'stay', 'Trastevere loft', 'Loft near Piazza di Santa Maria', 'EUR', 9000, 'Rome', 2, '2026-11-01', '2027-12-31')
ON CONFLICT (id) DO UPDATE SET
  kind = excluded.kind, title = excluded.title, description = excluded.description, currency = excluded.currency,
  price_minor = excluded.price_minor, location = excluded.location, max_guests = excluded.max_guests,
  available_from = excluded.available_from, available_until = excluded.available_until, active = 1,
  updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now');

INSERT INTO offers (id, kind, title, description, currency, price_minor, destination, duration_days)
VALUES
  ('pack-lisbon', 'pack', 'Lisbon city break', 'A relaxed introduction to Lisbon and its neighbourhoods.', 'USD', 42000, 'Lisbon, Portugal', 4),
  ('pack-porto', 'pack', 'Porto & the Douro', 'Explore Porto and spend a day in the Douro Valley.', 'USD', 56000, 'Porto, Portugal', 5)
ON CONFLICT (id) DO UPDATE SET
  kind = excluded.kind, title = excluded.title, description = excluded.description, currency = excluded.currency,
  price_minor = excluded.price_minor, destination = excluded.destination, duration_days = excluded.duration_days,
  active = 1, updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now');
