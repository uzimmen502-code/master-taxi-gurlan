/**
 * Муддати ўтган Аралаш эълони — 3 ойдан кейин расм тозалаш (эга 2026-12-07): тоза режа, қамров, backfill муддати,
 * planExpiry муддат белгиси, renew/таҳрир қулфи (эмуляторсиз).
 *   node test/expired_photo_purge_pure.test.js
 */
'use strict';
const assert = require('assert');
const p = require('../expired_photo_purge');
const m = require('../market_moderation');
const { backfillDueMs } = require('../tools/backfill_photo_purge_due');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};
const ts = (ms) => ({ toMillis: () => ms });
const fv = { ts: () => 'TS', del: () => 'DEL', at: (ms) => ({ at: ms }) };
const DAY = 24 * 60 * 60 * 1000;
const NOW = Date.UTC(2027, 2, 20, 12, 0, 0);
const tvExpired = (daysAgo, extra = {}) => ({
  ownerPhone: '998901112233', status: 'expired', photoUrls: ['u1'], expiredAt: ts(NOW - daysAgo * DAY),
  [p.DUE]: ts(NOW - daysAgo * DAY + 90 * DAY), ...extra,
});

check('E1 3 ой = 90 кун; муддат = тугаш + 90 кун', () => {
  assert.strictEqual(p.PURGE_AFTER_DAYS, 90);
  assert.strictEqual(p.dueAtMs(NOW), NOW + 90 * DAY);
});
check('E2 чегара: 89 кун — кутади (wait), 90 кун — ўчади, 91 кун — ўчади', () => {
  assert.strictEqual(p.planPhotoPurge('tv_shop_items', tvExpired(89), NOW).action, 'wait');
  assert.strictEqual(p.planPhotoPurge('tv_shop_items', tvExpired(90), NOW).action, 'purge');
  assert.strictEqual(p.planPhotoPurge('tv_shop_items', tvExpired(91), NOW).action, 'purge');
});
check('E3 қайта очилган (pending/active/deleted) — clear (расм тегилмайди), муддат ўтган бўлса ҳам', () => {
  for (const st of ['pending', 'active', 'rejected', 'blocked']) {
    assert.strictEqual(p.planPhotoPurge('tv_shop_items', tvExpired(200, { status: st }), NOW).action, 'clear', st);
  }
});
check('E4 хавфсизлик: DUE эрта ёзилган (тугашга 10 кун) — ўчмайди, тугаш + 90 кунга кўчади', () => {
  const d = tvExpired(10, { [p.DUE]: ts(NOW - DAY) });
  const r = p.planPhotoPurge('tv_shop_items', d, NOW);
  assert.strictEqual(r.action, 'reschedule');
  assert.strictEqual(r.dueMs, NOW - 10 * DAY + 90 * DAY);
});
check('E5 тугаш вақти номаълум: DUE келмаган — кутади; келган — ўчади; DUE йўқ — skip', () => {
  const unk = { ownerPhone: '998901112233', status: 'expired', photoUrls: ['u1'] };
  assert.strictEqual(p.planPhotoPurge('tv_shop_items', { ...unk, [p.DUE]: ts(NOW + DAY) }, NOW).action, 'wait');
  assert.strictEqual(p.planPhotoPurge('tv_shop_items', { ...unk, [p.DUE]: ts(NOW - DAY) }, NOW).action, 'purge');
  assert.strictEqual(p.planPhotoPurge('tv_shop_items', unk, NOW).action, 'skip');
});
check('E6 қамров: market бор (бошқа бозор) ёки businessId бор (бизнес каталоги) — clear; Аралаш — purge', () => {
  assert.strictEqual(p.planPhotoPurge('tv_shop_items', tvExpired(100, { market: 'livestock' }), NOW).action, 'clear');
  assert.strictEqual(p.planPhotoPurge('tv_shop_items', tvExpired(100, { businessId: 'b1' }), NOW).action, 'clear');
  assert.strictEqual(p.planPhotoPurge('tv_shop_items', tvExpired(100, { market: '', businessId: '' }), NOW).action, 'purge');
  assert.strictEqual(p.photoPurgeEligible('wholesale_products', {}), false);
  assert.strictEqual(p.photoPurgeEligible('realty_listings', {}), false);
});
check('E7 ads: авто-муддат (autoExpiredAt) — purge; эга яширган (autoExpiredAt йўқ) / админ рад — clear; иш эълони — clear', () => {
  const ad = { type: 'cheap_product', ownerId: '998901112233', status: 'inactive', imageUrls: ['a'], autoExpiredAt: ts(NOW - 91 * DAY), [p.DUE]: ts(NOW - DAY) };
  assert.strictEqual(p.planPhotoPurge('ads', ad, NOW).action, 'purge');
  assert.strictEqual(p.planPhotoPurge('ads', { ...ad, autoExpiredAt: null }, NOW).action, 'clear');
  assert.strictEqual(p.planPhotoPurge('ads', { ...ad, adminRejected: true }, NOW).action, 'clear');
  assert.strictEqual(p.planPhotoPurge('ads', { ...ad, type: 'work' }, NOW).action, 'clear');
  assert.strictEqual(p.planPhotoPurge('ads', { ...ad, status: 'active' }, NOW).action, 'clear');
  assert.strictEqual(p.planPhotoPurge('ads', { ...ad, autoExpiredAt: ts(NOW - 89 * DAY) }, NOW).action, 'reschedule');
});
check('E8 расм йўқ — mark; чала қолган ўчириш (PENDING) — finish', () => {
  assert.strictEqual(p.planPhotoPurge('tv_shop_items', tvExpired(100, { photoUrls: [] }), NOW).action, 'mark');
  assert.strictEqual(p.planPhotoPurge('tv_shop_items', tvExpired(100, { photoUrls: [], [p.PENDING]: [{ bucket: 'b', path: 'x' }] }), NOW).action, 'finish');
});
check('E9 photoUrlsOf / clearPhotosPatch: tv photoUrls+photoUrl (такрорсиз), ads imageUrls', () => {
  assert.deepStrictEqual(p.photoUrlsOf('tv_shop_items', { photoUrls: ['a', 'b'], photoUrl: 'a' }), ['a', 'b']);
  assert.deepStrictEqual(p.photoUrlsOf('tv_shop_items', { photoUrl: 'c' }), ['c']);
  assert.deepStrictEqual(p.photoUrlsOf('ads', { imageUrls: ['x'], photoUrls: ['y'] }), ['x']);
  assert.deepStrictEqual(p.clearPhotosPatch('tv_shop_items', () => 'DEL'), { photoUrls: [], photoUrl: 'DEL' });
  assert.deepStrictEqual(p.clearPhotosPatch('ads', () => 'DEL'), { imageUrls: [] });
});
check('E10 planExpiry: Аралаш active → expired + DUE (= now + 90 кун); бошқа бозор/бизнес/realty — DUE йўқ', () => {
  const a = m.planExpiry('tv_shop_items', { status: 'active', expiresAt: ts(1) }, fv, NOW);
  assert.deepStrictEqual(a.patch[p.DUE], { at: NOW + 90 * DAY });
  assert.strictEqual(a.patch.status, 'expired');
  assert.ok(!(p.DUE in m.planExpiry('tv_shop_items', { status: 'active', market: 'meat' }, fv, NOW).patch));
  assert.ok(!(p.DUE in m.planExpiry('tv_shop_items', { status: 'active', businessId: 'b' }, fv, NOW).patch));
  assert.ok(!(p.DUE in m.planExpiry('realty_listings', { status: 'active' }, fv, NOW).patch));
  assert.ok(!(p.DUE in m.planExpiry('tv_shop_items', { status: 'pending' }, fv, NOW).patch), 'faqat active → expired');
});
check('E11 planShopItemWrite: тозаланган expired + расмсиз таҳрир/сервер ёзуви — null; расм қўшилса — edit_pending', () => {
  const before = { ownerPhone: '998901112233', status: 'expired', title: 'a', photoUrls: ['u'] };
  const purged = { ...before, photoUrls: [], photosPurgedAt: ts(NOW) };
  assert.strictEqual(m.planShopItemWrite(before, purged, NOW), null, 'server purge write');
  assert.strictEqual(m.planShopItemWrite(purged, { ...purged, title: 'b' }, NOW), null, 'title-only edit');
  assert.deepStrictEqual(m.planShopItemWrite(purged, { ...purged, photoUrls: ['n'] }, NOW), { kind: 'edit_pending', fromStatus: 'expired' });
  // тозаланмаган expired — аввалгидек
  assert.deepStrictEqual(m.planShopItemWrite(before, { ...before, title: 'b' }, NOW), { kind: 'edit_pending', fromStatus: 'expired' });
});
check('E12 needsPhotosToReopen + PHOTOS_REQUIRED 3 тилда', () => {
  assert.strictEqual(m.needsPhotosToReopen('tv_shop_items', { photosPurgedAt: ts(1), photoUrls: [] }), true);
  assert.strictEqual(m.needsPhotosToReopen('tv_shop_items', { photosPurgedAt: ts(1), photoUrls: ['n'] }), false);
  assert.strictEqual(m.needsPhotosToReopen('tv_shop_items', { photoUrls: [] }), false, 'hech qachon tozalanmagan');
  assert.strictEqual(m.needsPhotosToReopen('ads', { photosPurgedAt: ts(1), imageUrls: [] }), true);
  assert.deepStrictEqual(Object.keys(m.PHOTOS_REQUIRED_MESSAGES).sort(), ['ru', 'uz_Cyrl', 'uz_Latn']);
});
check('E13 backfill (эга 2026-12-07): ҲАММАСИ ишга тушириш + 90 кун (90 кундан олдин тугаганлари ҳам — дарҳол ўчмайди); DUE/PURGED бор, қайта очилган, бошқа бозор — null', () => {
  const RUN = NOW;
  const old = { status: 'expired', expiredAt: ts(RUN - 200 * DAY), photoUrls: ['a'] };
  assert.strictEqual(backfillDueMs('tv_shop_items', old, RUN), RUN + 90 * DAY);
  assert.strictEqual(backfillDueMs('tv_shop_items', { status: 'expired', expiredAt: ts(RUN - 90 * DAY) }, RUN), RUN + 90 * DAY);
  assert.strictEqual(backfillDueMs('tv_shop_items', { status: 'expired' }, RUN), RUN + 90 * DAY);
  assert.strictEqual(backfillDueMs('ads', { type: 'cheap_product', status: 'inactive', autoExpiredAt: ts(RUN - DAY) }, RUN), RUN + 90 * DAY);
  assert.strictEqual(backfillDueMs('ads', { type: 'cheap_product', status: 'inactive', autoExpiredAt: ts(RUN - 300 * DAY) }, RUN), RUN + 90 * DAY);
  // Белгиланган эски эълон: ишга туширишда ва 89 кундан кейин — кутади; 90 кундан кейин — ўчади.
  const marked = { ...old, [p.DUE]: ts(backfillDueMs('tv_shop_items', old, RUN)) };
  assert.strictEqual(p.planPhotoPurge('tv_shop_items', marked, RUN).action, 'wait');
  assert.strictEqual(p.planPhotoPurge('tv_shop_items', marked, RUN + 89 * DAY).action, 'wait');
  assert.strictEqual(p.planPhotoPurge('tv_shop_items', marked, RUN + 90 * DAY).action, 'purge');
  assert.strictEqual(backfillDueMs('tv_shop_items', { status: 'expired', [p.DUE]: ts(1) }, RUN), null);
  assert.strictEqual(backfillDueMs('tv_shop_items', { status: 'expired', [p.PURGED]: ts(1) }, RUN), null);
  assert.strictEqual(backfillDueMs('tv_shop_items', { status: 'pending', expiredAt: ts(1) }, RUN), null);
  assert.strictEqual(backfillDueMs('tv_shop_items', { status: 'expired', market: 'farm' }, RUN), null);
  assert.strictEqual(backfillDueMs('ads', { type: 'cheap_product', status: 'inactive' }, RUN), null, 'ega yashirgan');
});

const failed = results.filter((x) => !x).length;
console.log(`\n${results.length - failed}/${results.length} passed`);
process.exit(failed ? 1 : 0);
