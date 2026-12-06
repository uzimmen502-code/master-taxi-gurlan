/**
 * K1 (аудит, эга 2026-12-07): `functions/tv_clip_stats.js` нинг СОФ қисми.
 * Firestore керак эмас.  Ишлатиш (functions/ ичидан): npm run test:tv-clip-stats
 */
'use strict';
const assert = require('assert');
const {
  PLAYBACK_KEYS, mergeTvClipCounts, withMergedCounts, planTvClipStatsFold,
} = require('../tv_clip_stats');

const results = [];
function check(name, fn) {
  try {
    fn();
    results.push(true);
    console.log(`  ok   ${name}`);
  } catch (e) {
    results.push(false);
    console.log(` FAIL  ${name} :: ${e.message}`);
  }
}

// ── mergeTvClipCounts ──
check('йиғинди: клип (эски/йиғилган) + дельта', () => {
  assert.deepStrictEqual(mergeTvClipCounts({viewCount: 10, likeCount: 3, commentCount: 2},
      {viewCount: 4, likeCount: 1, commentCount: 1}), {viewCount: 14, likeCount: 4, commentCount: 3});
});
check('stats йўқ — клипнинг ўзи', () => {
  assert.deepStrictEqual(mergeTvClipCounts({viewCount: 7, likeCount: 1}),
      {viewCount: 7, likeCount: 1, commentCount: 0});
});
check('клипда майдон йўқ (эски ҳужжат) — фақат дельта', () => {
  assert.deepStrictEqual(mergeTvClipCounts({}, {viewCount: 2}), {viewCount: 2, likeCount: 0, commentCount: 0});
});
check('манфий лайк дельтаси (эски лайк янги иловада олинди) — айирилади', () => {
  assert.strictEqual(mergeTvClipCounts({likeCount: 3}, {likeCount: -1}).likeCount, 2);
});
check('чегара: жами 0 дан пастга тушмайди', () => {
  assert.strictEqual(mergeTvClipCounts({likeCount: 0}, {likeCount: -2}).likeCount, 0);
});
check('ҳимоя: манфий кўриш/изоҳ дельтаси эътиборсиз (rules рухсат бермайди)', () => {
  const m = mergeTvClipCounts({viewCount: 5, commentCount: 2}, {viewCount: -3, commentCount: -9});
  assert.strictEqual(m.viewCount, 5);
  assert.strictEqual(m.commentCount, 2);
});
check('нотўғри турлар (сатр/null) — 0 деб олинади, йиқилмайди', () => {
  assert.deepStrictEqual(mergeTvClipCounts({viewCount: 'x', likeCount: null}, {viewCount: '2'}),
      {viewCount: 2, likeCount: 0, commentCount: 0});
});
check('withMergedCounts: асл объект ўзгармайди, белги қўшилади', () => {
  const clip = {title: 't', viewCount: 1};
  const out = withMergedCounts(clip, {viewCount: 1});
  assert.strictEqual(clip.viewCount, 1);
  assert.strictEqual(out.viewCount, 2);
  assert.strictEqual(out.statsMerged, true);
  assert.strictEqual(out.title, 't');
});

// ── planTvClipStatsFold ──
check('йиғиш: мутлақ қийматлар', () => {
  const p = planTvClipStatsFold({viewCount: 10, likeCount: 2, commentCount: 0},
      {viewCount: 3, likeCount: 1, commentCount: 2}, 'T');
  assert.deepStrictEqual(p, {viewCount: 13, likeCount: 3, commentCount: 2});
});
check('йиғиш: дельта 0 — патч йўқ (null)', () => {
  assert.strictEqual(planTvClipStatsFold({viewCount: 5}, {viewCount: 0, likeCount: 0}, 'T'), null);
  assert.strictEqual(planTvClipStatsFold({viewCount: 5}, {}, 'T'), null);
});
check('йиғиш чегараси: лайк 0 + (-1) — клипга ёзилмайди (0 қолади)', () => {
  assert.strictEqual(planTvClipStatsFold({likeCount: 0}, {likeCount: -1}, 'T'), null);
});
check('йиғиш: лайк 2 + (-1) = 1', () => {
  assert.deepStrictEqual(planTvClipStatsFold({likeCount: 2}, {likeCount: -1}, 'T'), {likeCount: 1});
});
check('йиғиш: playbackStats калитлари қўшилади + updatedAt', () => {
  const p = planTvClipStatsFold({playbackStats: {views: 4, watchedMs: 1000}},
      {playbackStats: {views: 2, watchedMs: 500, errors: 1, updatedAt: 'old'}}, 'T');
  assert.deepStrictEqual(p, {
    'playbackStats.views': 6, 'playbackStats.watchedMs': 1500, 'playbackStats.errors': 1,
    'playbackStats.updatedAt': 'T',
  });
});
check('йиғиш: нотаниш playback калити ташланади', () => {
  const p = planTvClipStatsFold({}, {playbackStats: {injected: 99}}, 'T');
  assert.strictEqual(p, null);
  assert.ok(!PLAYBACK_KEYS.includes('injected'));
});
check('йиғиш: клипда playbackStats йўқ — дельтанинг ўзи', () => {
  const p = planTvClipStatsFold({}, {playbackStats: {views: 1}}, 'T');
  assert.strictEqual(p['playbackStats.views'], 1);
});

const failed = results.filter((r) => !r).length;
console.log(`\n${results.length - failed}/${results.length} tv_clip_stats pure checks passed.`);
if (failed) process.exitCode = 1;
