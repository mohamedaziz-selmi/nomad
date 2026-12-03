import { HttpError } from './http';

export type BookingType = 'transport' | 'stay' | 'pack';
export const bookingTypes: readonly BookingType[] = ['transport', 'stay', 'pack'];

/** A row of the `offers` table. */
export interface Offer {
  id: string;
  kind: BookingType;
  title: string;
  description: string;
  currency: string;
  price_minor: number;
  active: number;
  departure: string | null;
  arrival: string | null;
  transport_type: string | null;
  company: string | null;
  departs_at: string | null;
  arrives_at: string | null;
  seats: number | null;
  location: string | null;
  max_guests: number | null;
  available_from: string | null;
  available_until: string | null;
  destination: string | null;
  duration_days: number | null;
  valid_from: string | null;
  valid_until: string | null;
  includes_transport: number;
  includes_accommodation: number;
}

/** What the app asks to pay for. It never sends an amount. */
export interface PriceRequest {
  bookingType: BookingType;
  checkIn?: string;
  checkOut?: string;
  guests?: number;
  travelers?: number;
}

export interface Quote {
  offerId: string;
  bookingType: BookingType;
  /** Seats, nights or travellers. */
  quantity: number;
  unitAmountMinor: number;
  amountMinor: number;
  currency: string;
  currencyExponent: number;
  startDate: string | null;
  endDate: string | null;
  description: string;
}

/** Stripe's zero- and three-decimal currencies; every other currency has two decimals. */
const zeroDecimal = new Set([
  'BIF', 'CLP', 'DJF', 'GNF', 'JPY', 'KMF', 'KRW', 'MGA', 'PYG', 'RWF', 'UGX', 'VND', 'VUV', 'XAF', 'XOF', 'XPF',
]);
const threeDecimal = new Set(['BHD', 'JOD', 'KWD', 'OMR', 'TND']);

export function currencyExponent(currency: string): number {
  if (zeroDecimal.has(currency)) return 0;
  if (threeDecimal.has(currency)) return 3;
  return 2;
}

export const maxNights = 90;
export const maxTravelers = 20;

const dayPattern = /^\d{4}-\d{2}-\d{2}$/;

/** Days since the epoch for a strict `YYYY-MM-DD`, or throws. */
export function dayNumber(value: string | undefined, field: string): number {
  if (value === undefined || !dayPattern.test(value)) throw new HttpError(400, 'invalid_field', `${field} must be YYYY-MM-DD`);
  const [year, month, day] = value.split('-').map(Number) as [number, number, number];
  const time = Date.UTC(year, month - 1, day);
  const check = new Date(time);
  if (check.getUTCFullYear() !== year || check.getUTCMonth() !== month - 1 || check.getUTCDate() !== day) {
    throw new HttpError(400, 'invalid_field', `${field} is not a real date`);
  }
  return time / 86_400_000;
}

export function isoDay(date: Date): string {
  return date.toISOString().slice(0, 10);
}

function unavailable(code: string, message: string): never {
  throw new HttpError(409, code, message);
}

/**
 * The server's price for a booking, from the catalogue only. Same rules as the
 * app: transport is one seat at the offer's fare, a stay is nights × nightly
 * rate (AirbnbReservation.totalPrice) and a pack is price × travellers.
 */
export function quote(offer: Offer, request: PriceRequest, now: Date): Quote {
  if (offer.kind !== request.bookingType) throw new HttpError(400, 'offer_type_mismatch', 'The offer is not for this kind of booking.');
  if (offer.active !== 1) unavailable('offer_unavailable', 'This offer is no longer available.');
  const today = dayNumber(isoDay(now), 'today');

  let quantity: number;
  let startDate: string | null = null;
  let endDate: string | null = null;
  let description: string;

  switch (offer.kind) {
    case 'transport': {
      if (offer.departs_at !== null && Date.parse(offer.departs_at) <= now.getTime()) {
        unavailable('offer_departed', 'This departure has already left.');
      }
      quantity = 1;
      description = `${offer.title} · ${offer.departs_at ?? ''}`;
      break;
    }
    case 'stay': {
      const checkIn = dayNumber(request.checkIn, 'checkIn');
      const checkOut = dayNumber(request.checkOut, 'checkOut');
      quantity = checkOut - checkIn;
      if (quantity < 1) throw new HttpError(400, 'invalid_dates', 'Check-out must be after check-in.');
      if (quantity > maxNights) throw new HttpError(400, 'invalid_dates', `A stay can be at most ${maxNights} nights.`);
      if (checkIn < today) unavailable('dates_in_past', 'Check-in is in the past.');
      if (offer.available_from !== null && checkIn < dayNumber(offer.available_from, 'available_from')) {
        unavailable('dates_unavailable', 'The stay is not open on these dates.');
      }
      if (offer.available_until !== null && checkOut > dayNumber(offer.available_until, 'available_until')) {
        unavailable('dates_unavailable', 'The stay is not open on these dates.');
      }
      const guests = request.guests ?? 1;
      if (!Number.isInteger(guests) || guests < 1) throw new HttpError(400, 'invalid_field', 'guests is invalid');
      if (offer.max_guests !== null && guests > offer.max_guests) {
        unavailable('too_many_guests', `This stay sleeps at most ${offer.max_guests}.`);
      }
      startDate = request.checkIn!;
      endDate = request.checkOut!;
      description = `${offer.title} · ${quantity} night${quantity === 1 ? '' : 's'}`;
      break;
    }
    case 'pack': {
      const travelers = request.travelers ?? 1;
      if (!Number.isInteger(travelers) || travelers < 1 || travelers > maxTravelers) {
        throw new HttpError(400, 'invalid_field', `travelers must be between 1 and ${maxTravelers}`);
      }
      if (offer.valid_from !== null && today < dayNumber(offer.valid_from, 'valid_from')) {
        unavailable('pack_not_yet_valid', 'This pack cannot be booked yet.');
      }
      if (offer.valid_until !== null && today > dayNumber(offer.valid_until, 'valid_until')) {
        unavailable('pack_expired', 'This pack can no longer be booked.');
      }
      quantity = travelers;
      description = `${offer.title} · ${travelers} traveller${travelers === 1 ? '' : 's'}`;
      break;
    }
  }

  const amountMinor = offer.price_minor * quantity;
  if (!Number.isSafeInteger(amountMinor)) throw new HttpError(400, 'amount_too_large');
  // Stripe only accepts three-decimal amounts rounded to the nearest ten.
  if (currencyExponent(offer.currency) === 3 && amountMinor % 10 !== 0) {
    throw new HttpError(500, 'offer_misconfigured', 'The offer price is not chargeable in this currency.');
  }
  return {
    offerId: offer.id,
    bookingType: offer.kind,
    quantity,
    unitAmountMinor: offer.price_minor,
    amountMinor,
    currency: offer.currency,
    currencyExponent: currencyExponent(offer.currency),
    startDate,
    endDate,
    description,
  };
}

/** The catalogue as the app sees it. */
export function offerToApi(offer: Offer) {
  return {
    id: offer.id,
    type: offer.kind,
    title: offer.title,
    description: offer.description,
    currency: offer.currency,
    currencyExponent: currencyExponent(offer.currency),
    priceMinor: offer.price_minor,
    departure: offer.departure,
    arrival: offer.arrival,
    transportType: offer.transport_type,
    company: offer.company,
    departsAt: offer.departs_at,
    arrivesAt: offer.arrives_at,
    location: offer.location,
    maxGuests: offer.max_guests,
    availableFrom: offer.available_from,
    availableUntil: offer.available_until,
    destination: offer.destination,
    durationDays: offer.duration_days,
    validFrom: offer.valid_from,
    validUntil: offer.valid_until,
    includesTransport: offer.includes_transport === 1,
    includesAccommodation: offer.includes_accommodation === 1,
  };
}
