import { adminMe, listPayments, paymentDetail, paymentStats, publishPack, refundPayment, requireAdmin, withdrawPack } from './admin';
import { budgetAssistant, recommendPacks } from './ai';
import { authenticate } from './auth';
import { achievementsApi, checkoutPreview, estimateApi, rewardsApi, tiersApi, transactionsApi, walletApi } from './loyalty';
import { draftComplaintResponse, qualityInsights, translate, writeReview } from './feedback_ai';
import { convertCurrency } from './fx';
import { adminGuides, publicGuides, setGuideStatus, upsertGuide } from './groups_guides';
import type { Deps } from './deps';
import { HttpError, errorResponse, json, readJson, requireString } from './http';
import {
  cancelPayment,
  createPayment,
  findPayment,
  getPayment,
  handleWebhook,
  loadOffer,
  parseBookingType,
  parsePriceRequest,
} from './payments';
import { offerToApi, quote, type Offer } from './pricing';

/**
 * Routes
 *   GET  /health                       which secrets are configured (never their values)
 *   GET  /offers?type=transport|stay|pack   the bookable catalogue
 *   POST /quotes                       the server's price for a booking (no payment)
 *   POST /payments                     start or continue the payment of a booking   [signed in]
 *   GET  /payments?bookingType=&bookingId=   latest payment of one of my bookings   [signed in]
 *   GET  /payments/:id                 one of my payments, re-checked with Stripe   [signed in]
 *   POST /payments/:id/cancel          give up an unpaid payment                      [signed in]
 *   POST /webhooks/stripe              Stripe events (signature checked)
 *
 * Admin (signed in and listed in the `admins` table):
 *   GET  /admin/me                     my uid and whether I am a payments admin (any signed-in caller)
 *   GET  /admin/payments/stats         counts per status, revenue and refunds per currency
 *   GET  /admin/payments               search, filter, sort, paginate (see listPayments)
 *   GET  /admin/payments/:id           details, refund history, admin history
 *   POST /admin/payments/:id/refunds   full or partial refund
 *   PUT  /admin/offers/packs/:id       publish or update a travel pack made in the app (so it can be paid)
 *   POST /admin/offers/packs/:id/withdraw   take a pack off sale (kept for past payments)
 *
 * AI assistants (signed in; Gemini explains, the Worker computes):
 *   POST /api/ai/budget-assistant          trip costs vs budget, cheaper catalogue options
 *   POST /api/ai/recommend-travel-packs    rank the bookable packs for a request
 *   POST /api/fx/convert                   amount in another currency (ExchangeRate-API rate, cached)
 *
 * Nomad Rewards (signed in; `account` = the app's local account on this install):
 *   GET  /loyalty/wallet?account=          points, rank, progress to the next rank
 *   GET  /loyalty/transactions?account=    points history
 *   GET  /loyalty/rewards?account=         discount catalogue and what the points afford
 *   GET  /loyalty/tiers                    ranks and their benefits
 *   GET  /loyalty/achievements?account=    achievements and progress
 *   GET  /loyalty/challenges?account=      challenges and running campaigns
 *   GET  /loyalty/booking-estimate?bookingType=&amountMinor=&currency=   points an amount would earn
 *   POST /loyalty/validate-redemption      checkout breakdown: price, discount, payable, points to earn
 *   Reserving and releasing points happen with the payment: POST /payments { rewardId }
 *   reserves, Stripe's confirmation spends, cancellation / expiry / full refund gives back.
 *
 * Feedback & Support AI (signed in; Groq drafts, a person reviews and sends):
 *   POST /api/ai/review-writer             a review from the traveler's notes
 *   POST /api/ai/complaint-response        a reply draft for an employee
 *   POST /api/ai/quality-insights          themes and actions from reviews and complaints
 *   POST /api/ai/translate                 reviews and complaints in another language
 */
export function createApp(deps: Deps) {
  return {
    async fetch(request: Request): Promise<Response> {
      try {
        return await route(deps, request);
      } catch (error) {
        if (error instanceof HttpError) return errorResponse(error);
        console.error('Unhandled error', error);
        return json({ error: 'internal_error', message: 'Something went wrong.' }, 500);
      }
    },
  };
}

async function route(deps: Deps, request: Request): Promise<Response> {
  const url = new URL(request.url);
  const path = url.pathname.replace(/\/+$/, '') || '/';
  const method = request.method;

  if (path === '/health' && method === 'GET') {
    return json({
      ok: true,
      payments: deps.provider !== undefined,
      webhooks: deps.webhooks !== undefined,
      emails: deps.mailer !== undefined,
      ai: deps.ai !== undefined,
      feedbackAi: deps.feedbackAi !== undefined,
    });
  }

  if (path === '/groups/guides' && method === 'GET') return json(await publicGuides(deps));
  if (path === '/admin/groups/guides' && method === 'GET') return json(await adminGuides(deps, await authenticate(request, deps.verifyToken)));
  if (path === '/admin/groups/guides' && method === 'POST') { const caller = await authenticate(request, deps.verifyToken); return json(await upsertGuide(deps, caller, null, request), 201); }
  const guide = /^\/admin\/groups\/guides\/([\w-]+)$/.exec(path);
  if (guide) { const caller = await authenticate(request, deps.verifyToken); if (method === 'PUT') return json(await upsertGuide(deps, caller, guide[1]!, request)); if (method === 'POST') return json(await setGuideStatus(deps, caller, guide[1]!, request)); throw new HttpError(405, 'method_not_allowed'); }

  if (path === '/offers' && method === 'GET') {
    const type = url.searchParams.get('type');
    const now = deps.now().toISOString();
    const statement =
      type === null
        ? deps.db.prepare(
            `SELECT * FROM offers WHERE active = 1 AND (departs_at IS NULL OR departs_at > ?) ORDER BY kind, title`,
          ).bind(now)
        : deps.db.prepare(
            `SELECT * FROM offers WHERE active = 1 AND kind = ? AND (departs_at IS NULL OR departs_at > ?) ORDER BY title`,
          ).bind(parseBookingType(type), now);
    const { results } = await statement.all<Offer>();
    return json({ offers: results.map(offerToApi) });
  }

  if (path === '/quotes' && method === 'POST') {
    const body = await readJson(request);
    const offer = await loadOffer(deps.db, requireString(body, 'offerId'));
    return json({ quote: quote(offer, parsePriceRequest(body), deps.now()) });
  }

  if (path === '/payments' && method === 'POST') {
    const caller = await authenticate(request, deps.verifyToken);
    const result = await createPayment(deps, caller, await readJson(request));
    return json(result, result.reused ? 200 : 201);
  }

  if (path === '/payments' && method === 'GET') {
    const caller = await authenticate(request, deps.verifyToken);
    const bookingType = parseBookingType(url.searchParams.get('bookingType'));
    const bookingId = requireString({ bookingId: url.searchParams.get('bookingId') }, 'bookingId');
    return json({ payment: await findPayment(deps, caller, bookingType, bookingId) });
  }

  const one = /^\/payments\/(pay_[0-9a-f]{32})(\/cancel)?$/.exec(path);
  if (one) {
    const caller = await authenticate(request, deps.verifyToken);
    const [, id, cancel] = one as unknown as [string, string, string | undefined];
    if (!cancel && method === 'GET') return json({ payment: await getPayment(deps, caller, id) });
    if (cancel && method === 'POST') return json({ payment: await cancelPayment(deps, caller, id) });
    throw new HttpError(405, 'method_not_allowed');
  }

  if (path.startsWith('/admin/')) {
    const caller = await authenticate(request, deps.verifyToken);
    if (path === '/admin/me' && method === 'GET') return json(await adminMe(deps, caller));
    await requireAdmin(deps, caller);
    if (path === '/admin/payments/stats' && method === 'GET') return json(await paymentStats(deps));
    const pack = /^\/admin\/offers\/packs\/([\w.:-]{1,128})(\/withdraw)?$/.exec(path);
    if (pack) {
      const [, id, withdraw] = pack as unknown as [string, string, string | undefined];
      if (!withdraw && method === 'PUT') return json({ offer: await publishPack(deps, caller, id, await readJson(request)) });
      if (withdraw && method === 'POST') return json(await withdrawPack(deps, caller, id));
      throw new HttpError(405, 'method_not_allowed');
    }
    if (path === '/admin/payments' && method === 'GET') return json(await listPayments(deps, url.searchParams));
    const admin = /^\/admin\/payments\/(pay_[0-9a-f]{32})(\/refunds)?$/.exec(path);
    if (admin) {
      const [, id, refunds] = admin as unknown as [string, string, string | undefined];
      if (!refunds && method === 'GET') return json({ payment: await paymentDetail(deps, id) });
      if (refunds && method === 'POST') return json({ payment: await refundPayment(deps, caller, id, await readJson(request)) });
      throw new HttpError(405, 'method_not_allowed');
    }
    throw new HttpError(404, 'not_found');
  }

  if (path.startsWith('/loyalty/')) {
    const caller = await authenticate(request, deps.verifyToken);
    const params = url.searchParams;
    if (method === 'GET') {
      if (path === '/loyalty/wallet') return json(await walletApi(deps, caller, params));
      if (path === '/loyalty/transactions') return json(await transactionsApi(deps, caller, params));
      if (path === '/loyalty/rewards') return json(await rewardsApi(deps, caller, params));
      if (path === '/loyalty/tiers') return json(await tiersApi(deps));
      if (path === '/loyalty/achievements') return json(await achievementsApi(deps, caller, params, ['achievement', 'welcome']));
      if (path === '/loyalty/challenges') return json(await achievementsApi(deps, caller, params, ['challenge', 'campaign']));
      if (path === '/loyalty/booking-estimate') return json(await estimateApi(deps, params));
    }
    if (path === '/loyalty/validate-redemption' && method === 'POST') {
      const body = await readJson(request);
      const request_ = parsePriceRequest(body);
      const price = quote(await loadOffer(deps.db, requireString(body, 'offerId')), request_, deps.now());
      return json(await checkoutPreview(deps, caller, body, price, request_.bookingType));
    }
    throw new HttpError(404, 'not_found');
  }

  if (path === '/api/ai/budget-assistant' && method === 'POST') {
    const caller = await authenticate(request, deps.verifyToken);
    return json(await budgetAssistant(deps, caller, await readJson(request)));
  }
  if (path === '/api/ai/recommend-travel-packs' && method === 'POST') {
    const caller = await authenticate(request, deps.verifyToken);
    return json(await recommendPacks(deps, caller, await readJson(request)));
  }

  if (path === '/api/ai/review-writer' && method === 'POST') {
    const caller = await authenticate(request, deps.verifyToken);
    return json(await writeReview(deps, caller, await readJson(request)));
  }
  if (path === '/api/ai/complaint-response' && method === 'POST') {
    const caller = await authenticate(request, deps.verifyToken);
    return json(await draftComplaintResponse(deps, caller, await readJson(request, 64 * 1024)));
  }
  if (path === '/api/ai/quality-insights' && method === 'POST') {
    const caller = await authenticate(request, deps.verifyToken);
    return json(await qualityInsights(deps, caller, await readJson(request, 160 * 1024)));
  }

  if (path === '/api/ai/translate' && method === 'POST') {
    const caller = await authenticate(request, deps.verifyToken);
    return json(await translate(deps, caller, await readJson(request, 64 * 1024)));
  }

  if (path === '/api/fx/convert' && method === 'POST') {
    const caller = await authenticate(request, deps.verifyToken);
    return json(await convertCurrency(deps, caller, await readJson(request)));
  }

  if (path === '/webhooks/stripe' && method === 'POST') {
    return json(await handleWebhook(deps, request));
  }

  throw new HttpError(404, 'not_found');
}
