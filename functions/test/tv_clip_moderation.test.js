/**
 * TV клип модерацияси: «тасдиқланди» хабари қачон юборилади —
 * `functions/tv_clip_moderation.js`.
 *
 * Ишлатиш (functions/ ичидан):
 *   npm run test:tv-clip-moderation
 */
'use strict';
const {tvClipBecameApproved} = require('../tv_clip_moderation');

const results = [];
function check(name, pass) {
  results.push({name, pass});
  console.log(`${pass ? '  ok  ' : ' FAIL '} ${name}`);
}

// Ижобий: қўлда модерацияда админ тасдиқлади.
check('pending → active: хабар бор',
    tvClipBecameApproved({status: 'pending'}, {status: 'active'}) === true);
check('product/service/news ҳам',
    ['product', 'service', 'news'].every((category) => tvClipBecameApproved(
        {status: 'pending', category}, {status: 'active', category}) === true));

// Салбий.
check('пуллик реклама (ad) — йўқ',
    tvClipBecameApproved({status: 'pending', category: 'ad'},
        {status: 'active', category: 'ad'}) === false);
check('active → active (бошқа майдон ўзгарди) — йўқ',
    tvClipBecameApproved({status: 'active'}, {status: 'active'}) === false);
check('pending → pending — йўқ',
    tvClipBecameApproved({status: 'pending'}, {status: 'pending'}) === false);
check('pending → blocked — йўқ (бу onTvClipRejected)',
    tvClipBecameApproved({status: 'pending'}, {status: 'blocked'}) === false);
check('blocked → active (админ тиклади) — йўқ',
    tvClipBecameApproved({status: 'blocked'}, {status: 'active'}) === false);
check('expired → active — йўқ',
    tvClipBecameApproved({status: 'expired'}, {status: 'active'}) === false);

// Чегара: бўш/етишмайдиган маълумот йиқилмайди.
check('undefined before/after — йиқилмайди',
    tvClipBecameApproved(undefined, undefined) === false);
check('before статуссиз (эски ҳужжат) — йўқ',
    tvClipBecameApproved({}, {status: 'active'}) === false);

// ── AVA-002 (эга 2026-12-06): onTvClipBackfillRequested — оғир қайта кодлаш қачон ишга тушади ──
const {tvClipBackfillRequested} = require('../tv_clip_moderation');
const ts = (ms) => ({toMillis: () => ms, isEqual: (o) => !!o && typeof o.toMillis === 'function' && o.toMillis() === ms});
// Аввалги (тузатилмаган) шарт — регрессияни кўрсатиш учун айнан нусха.
const oldGuardRuns = (before, after) => {
  const marker = after.backfillVariantsAt;
  if (!marker) return false;
  const prev = before.backfillVariantsAt;
  return !(prev && typeof prev.isEqual === 'function' && prev.isEqual(marker));
};

check('backfill: янги Timestamp белги — ишга тушади',
    tvClipBackfillRequested({}, {backfillVariantsAt: ts(1000)}) === true);
check('backfill: белги янгиланди (бошқа вақт) — ишга тушади',
    tvClipBackfillRequested({backfillVariantsAt: ts(1000)}, {backfillVariantsAt: ts(2000)}) === true);
check('backfill: ўз ёзуви / transcode / viewCount (белги ўша-ўша) — ТУШМАЙДИ',
    tvClipBackfillRequested({backfillVariantsAt: ts(1000), viewCount: 1},
        {backfillVariantsAt: ts(1000), viewCount: 2, processedVideoUrl: undefined}) === false);
check('backfill РЕГРЕССИЯ: сон белги, кейинги ҳар ўзгариш — эски шарт қайта ишга туширарди, янгиси — йўқ',
    oldGuardRuns({backfillVariantsAt: 1, viewCount: 1}, {backfillVariantsAt: 1, viewCount: 2}) === true &&
    tvClipBackfillRequested({backfillVariantsAt: 1, viewCount: 1}, {backfillVariantsAt: 1, viewCount: 2}) === false);
check('backfill: сон / матн / true / объект белги — ҳеч қачон',
    [1, '2026-12-06', true, {seconds: 1}].every((m) =>
        tvClipBackfillRequested({}, {backfillVariantsAt: m}) === false));
check('backfill: эски белги сон, янгиси Timestamp — бир марта ишга тушади',
    tvClipBackfillRequested({backfillVariantsAt: 5}, {backfillVariantsAt: ts(5)}) === true);
check('backfill: белги йўқ / ўчирилди / undefined — йўқ, йиқилмайди',
    tvClipBackfillRequested({}, {}) === false &&
    tvClipBackfillRequested({backfillVariantsAt: ts(1)}, {}) === false &&
    tvClipBackfillRequested(undefined, undefined) === false);

const failed = results.filter((r) => !r.pass);
console.log(`\n${results.length - failed.length}/${results.length} passed`);
process.exit(failed.length ? 1 : 0);
