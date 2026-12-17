/**
 * core/terms.js — шартлар розилиги қоидаси (createLogisticsOrder + createDemand учун битта манба).
 *
 *   node functions_demand/test/terms.test.js
 *
 * Эга 2026-12-18: клиент санаси — фақат «рози: ҳа/йўқ» белгиси, вақтни сервер ёзади.
 */
const assert = require('assert');
const { termsAcceptedFlag, termsAcceptanceOf } = require('../core/terms');

let passed = 0;
function ok(name, fn) {
  try {
    fn();
    passed += 1;
    console.log(`  OK  ${name}`);
  } catch (e) {
    console.error(`  XATO ${name}\n       ${e.message}`);
    process.exitCode = 1;
  }
}

const RE = /^logistics_terms_v\d+_[0-9-]+$/;
const V1 = 'logistics_terms_v1_2026-12-17';

ok('белги: true ва бўш бўлмаган матн — рози (матн мазмуни/санаси аҳамиятсиз)', () => {
  for (const v of [true, '2026-12-18T09:00:00Z', '1999-01-01T00:00:00Z', 'x']) {
    assert.strictEqual(termsAcceptedFlag(v), true, JSON.stringify(v));
  }
});

ok('белги: йўқ / null / false / бўш / фақат бўшлиқ / сон / объект — рози ЭМАС', () => {
  for (const v of [undefined, null, false, '', '   ', 0, 1, {}, []]) {
    assert.strictEqual(termsAcceptedFlag(v), false, JSON.stringify(v));
  }
});

ok('версия шакли берилмаса — версия ўқилмайди (null), хато ҳам йўқ', () => {
  const t = termsAcceptanceOf({ termsAcceptedAt: '2026-12-18T09:00:00Z', termsVersion: 'нима бўлса ҳам' });
  assert.deepStrictEqual(t, { accepted: true, version: null, versionInvalid: false });
});

ok('тўғри версия + розилик — сақланади; розиликсиз — null', () => {
  assert.deepStrictEqual(termsAcceptanceOf({ termsAcceptedAt: true, termsVersion: V1 }, { versionPattern: RE }),
    { accepted: true, version: V1, versionInvalid: false });
  assert.deepStrictEqual(termsAcceptanceOf({ termsVersion: V1 }, { versionPattern: RE }),
    { accepted: false, version: null, versionInvalid: false });
});

ok('бузуқ версия — versionInvalid (розилик бўлса ҳам, бўлмаса ҳам)', () => {
  for (const v of ['', 'v1', 'logistics_terms_vX_2026', 42, true, {}]) {
    assert.strictEqual(termsAcceptanceOf({ termsAcceptedAt: true, termsVersion: v }, { versionPattern: RE }).versionInvalid,
      true, JSON.stringify(v));
    assert.strictEqual(termsAcceptanceOf({ termsVersion: v }, { versionPattern: RE }).versionInvalid,
      true, `розиликсиз ${JSON.stringify(v)}`);
  }
});

ok('чегара: версия узунлиги = max ўтади, max+1 — бузуқ', () => {
  const v64 = `logistics_terms_v1_${'1'.repeat(64 - 'logistics_terms_v1_'.length)}`;
  assert.strictEqual(v64.length, 64);
  assert.strictEqual(termsAcceptanceOf({ termsAcceptedAt: true, termsVersion: v64 }, { versionPattern: RE, versionMaxLen: 64 }).version, v64);
  assert.strictEqual(termsAcceptanceOf({ termsAcceptedAt: true, termsVersion: `${v64}1` }, { versionPattern: RE, versionMaxLen: 64 }).versionInvalid, true);
});

ok('эски клиент: бўш юклама / undefined — рози эмас, версия null, хато йўқ', () => {
  const want = { accepted: false, version: null, versionInvalid: false };
  assert.deepStrictEqual(termsAcceptanceOf({}, { versionPattern: RE }), want);
  assert.deepStrictEqual(termsAcceptanceOf(undefined, { versionPattern: RE }), want);
  assert.deepStrictEqual(termsAcceptanceOf({ termsVersion: null }, { versionPattern: RE }), want);
});

console.log(`\n${passed} test o'tdi.`);
