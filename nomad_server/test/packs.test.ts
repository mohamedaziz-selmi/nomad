import { env } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';

import { seedOffers, setup } from './helpers';

const admin = 'uid:root';
const traveller = 'uid:alice';

beforeEach(async () => {
  await seedOffers();
  await env.DB.prepare(`INSERT INTO admins (firebase_uid) VALUES ('root')`).run();
});

// A pack as the app's Pack catalogue saves it (id from the phone).
const tunis = {
  title: 'Tunis discovery',
  description: 'Medina, Carthage and Sidi Bou Said',
  destination: 'Tunis, Tunisia',
  currency: 'EUR',
  price: 350,
  durationDays: 4,
  validFrom: '2026-01-01',
  validUntil: '2027-12-31',
  includesTransport: false,
  includesAccommodation: true,
};

describe('Publishing travel packs made in the app', () => {
  it('an admin publishes a pack; a trip made from it can then be paid', async () => {
    const { call } = setup();
    const id = 'pack-1793456789-0';
    // Before: the server doesn't know it (the bug reported in the app).
    const before = await call('POST', '/payments', { token: traveller, body: { bookingType: 'pack', bookingId: 'trip-1', offerId: id, travelers: 2 } });
    expect(before).toMatchObject({ status: 404, body: { error: 'offer_not_found' } });

    const published = await call('PUT', `/admin/offers/packs/${id}`, { token: admin, body: tunis });
    expect(published.status).toBe(200);
    expect(published.body.offer).toMatchObject({ id, type: 'pack', title: 'Tunis discovery', priceMinor: 35000, currency: 'EUR' });

    const paid = await call('POST', '/payments', { token: traveller, body: { bookingType: 'pack', bookingId: 'trip-1', offerId: id, travelers: 2 } });
    expect(paid.status).toBe(201);
    expect(paid.body.payment).toMatchObject({ amountMinor: 70000, currency: 'EUR' });
    expect((await call('GET', '/offers?type=pack', {})).body.offers.map((o: { id: string }) => o.id)).toContain(id);
  });

  it('editing updates the price; withdrawing takes it off sale but keeps it', async () => {
    const { call } = setup();
    const id = 'pack-edit-1';
    await call('PUT', `/admin/offers/packs/${id}`, { token: admin, body: tunis });
    await call('PUT', `/admin/offers/packs/${id}`, { token: admin, body: { ...tunis, price: 399.99 } });
    const quote = await call('POST', '/quotes', { body: { bookingType: 'pack', bookingId: 'b', offerId: id, travelers: 1 } });
    expect(quote.body.quote.amountMinor).toBe(39999);

    expect((await call('POST', `/admin/offers/packs/${id}/withdraw`, { token: admin })).body.offer).toMatchObject({ id });
    expect((await env.DB.prepare('SELECT active FROM offers WHERE id = ?').bind(id).first<{ active: number }>())?.active).toBe(0);
    const offSale = await call('POST', '/payments', { token: traveller, body: { bookingType: 'pack', bookingId: 'trip-2', offerId: id, travelers: 1 } });
    expect(offSale).toMatchObject({ status: 409, body: { error: 'offer_unavailable' } });
    // Withdrawing a pack that was never published is harmless.
    expect((await call('POST', '/admin/offers/packs/never-published/withdraw', { token: admin })).body).toEqual({ offer: null });

    const audit = await env.DB.prepare(`SELECT action FROM admin_audit ORDER BY id`).all<{ action: string }>();
    expect(audit.results.map((r) => r.action)).toEqual(['pack_published', 'pack_published', 'pack_withdrawn']);
  });

  it('three-decimal currencies are stored in steps of 10 millimes', async () => {
    const { call } = setup();
    const body = (await call('PUT', '/admin/offers/packs/pack-tnd', { token: admin, body: { ...tunis, currency: 'TND', price: 875.4567 } })).body;
    expect(body.offer).toMatchObject({ priceMinor: 875460, currencyExponent: 3 });
  });

  it('only server administrators publish, and inputs are checked', async () => {
    const { call } = setup();
    expect((await call('PUT', '/admin/offers/packs/pack-x', { body: tunis })).status).toBe(401);
    expect((await call('PUT', '/admin/offers/packs/pack-x', { token: traveller, body: tunis })).status).toBe(403);
    for (const bad of [{ title: '' }, { price: -1 }, { currency: 'eur' }, { destination: '' }, { validFrom: '2027-01-01', validUntil: '2026-01-01' }, { durationDays: 0 }]) {
      expect((await call('PUT', '/admin/offers/packs/pack-x', { token: admin, body: { ...tunis, ...bad } })).status).toBe(400);
    }
    // A pack can't take over a transport or stay offer's id.
    const taken = await call('PUT', '/admin/offers/packs/tr-1', { token: admin, body: tunis });
    expect(taken).toMatchObject({ status: 409, body: { error: 'offer_id_taken' } });
  });
});
