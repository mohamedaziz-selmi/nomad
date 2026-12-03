import { describe, expect, it } from 'vitest';

import { HttpError } from '../src/http';
import { currencyExponent, quote, type Offer } from '../src/pricing';

const base: Offer = {
  id: 'x',
  kind: 'transport',
  title: 'T',
  description: '',
  currency: 'EUR',
  price_minor: 9500,
  active: 1,
  departure: 'Tunis',
  arrival: 'Rome',
  transport_type: 'Flight',
  company: null,
  departs_at: '2027-03-15T08:10:00Z',
  arrives_at: null,
  seats: 10,
  location: null,
  max_guests: null,
  available_from: null,
  available_until: null,
  destination: null,
  duration_days: null,
  valid_from: null,
  valid_until: null,
  includes_transport: 0,
  includes_accommodation: 0,
};
const now = new Date('2026-12-01T10:00:00Z');
const stay: Offer = { ...base, kind: 'stay', price_minor: 8000, location: 'Lisbon', max_guests: 4, available_from: '2026-11-01', available_until: '2027-12-31' };
const pack: Offer = { ...base, kind: 'pack', price_minor: 42000, currency: 'USD', destination: 'Lisbon' };

function code(fn: () => unknown) {
  try {
    fn();
  } catch (error) {
    return (error as HttpError).code;
  }
  return 'none';
}

describe('quote', () => {
  it('charges one seat at the offer fare for transport', () => {
    expect(quote(base, { bookingType: 'transport' }, now)).toMatchObject({ quantity: 1, amountMinor: 9500, currency: 'EUR' });
  });

  it('refuses a departure that has left', () => {
    expect(code(() => quote(base, { bookingType: 'transport' }, new Date('2027-03-15T09:00:00Z')))).toBe('offer_departed');
  });

  it('charges nights × nightly rate, like AirbnbReservation.totalPrice', () => {
    const result = quote(stay, { bookingType: 'stay', checkIn: '2026-12-10', checkOut: '2026-12-13', guests: 2 }, now);
    expect(result).toMatchObject({ quantity: 3, amountMinor: 24000, startDate: '2026-12-10', endDate: '2026-12-13' });
  });

  it('validates stay dates and guests', () => {
    const at = (checkIn: string, checkOut: string, guests = 1) => code(() => quote(stay, { bookingType: 'stay', checkIn, checkOut, guests }, now));
    expect(at('2026-12-10', '2026-12-10')).toBe('invalid_dates');
    expect(at('2026-02-30', '2026-03-02')).toBe('invalid_field');
    expect(at('2026-11-20', '2026-11-22')).toBe('dates_in_past');
    expect(at('2027-12-30', '2028-01-02')).toBe('dates_unavailable');
    expect(at('2026-12-10', '2026-12-12', 5)).toBe('too_many_guests');
  });

  it('charges a pack per traveller and respects its validity', () => {
    expect(quote(pack, { bookingType: 'pack', travelers: 3 }, now)).toMatchObject({ quantity: 3, amountMinor: 126000 });
    expect(code(() => quote(pack, { bookingType: 'pack', travelers: 0 }, now))).toBe('invalid_field');
    expect(code(() => quote({ ...pack, valid_until: '2026-11-30' }, { bookingType: 'pack' }, now))).toBe('pack_expired');
    expect(code(() => quote({ ...pack, valid_from: '2027-01-01' }, { bookingType: 'pack' }, now))).toBe('pack_not_yet_valid');
  });

  it('refuses mismatched or inactive offers', () => {
    expect(code(() => quote(base, { bookingType: 'stay' }, now))).toBe('offer_type_mismatch');
    expect(code(() => quote({ ...base, active: 0 }, { bookingType: 'transport' }, now))).toBe('offer_unavailable');
  });

  it('knows zero- and three-decimal currencies', () => {
    expect([currencyExponent('JPY'), currencyExponent('EUR'), currencyExponent('TND')]).toEqual([0, 2, 3]);
    expect(code(() => quote({ ...base, currency: 'TND', price_minor: 95005 }, { bookingType: 'transport' }, now))).toBe('offer_misconfigured');
  });
});
