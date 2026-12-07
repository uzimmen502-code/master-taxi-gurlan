/**
 * `tools/backfill_tutor_pii_deleted.js` — соф қисм (Firestore керак эмас).
 *   node test/backfill_tutor_pii_deleted.test.js
 */
'use strict';
const assert = require('assert');
const { profileNeedsRedaction, decide, encode, decode, maskId } = require('../tools/backfill_tutor_pii_deleted');

let n = 0;
const ok = (name, fn) => { fn(); n += 1; console.log(`PASS - ${name}`); };
const ts = (ms) => ({ toMillis: () => ms });

ok('profileNeedsRedaction: PII бор / ownerState deleted эмас / listed true — керак; тозаланган — керак эмас', () => {
  assert.strictEqual(profileNeedsRedaction({ fullName: 'A', ownerState: 'deleted', listed: false }), true);
  assert.strictEqual(profileNeedsRedaction({ ownerState: 'active', listed: false }), true);
  assert.strictEqual(profileNeedsRedaction({ ownerState: 'deleted', listed: true }), true);
  assert.strictEqual(profileNeedsRedaction({ ownerState: 'deleted', listed: false, freeUntil: 1 }), false);
  assert.strictEqual(profileNeedsRedaction(null), true); // ҳолат йўқ — эҳтиёткор
});

ok('decide: қобиқ (deleted:true) ёки users йўқ — мос; тирилган ҳисоб — revived; кейин янгиланган — updated_after_deletion', () => {
  assert.deepStrictEqual(decide({ users: [{ exists: true, data: { deleted: true } }], profile: {}, completedAtMs: 100 }), { eligible: true, reason: 'deleted' });
  assert.deepStrictEqual(decide({ users: [{ exists: false }], profile: null, completedAtMs: 100 }), { eligible: true, reason: 'deleted' });
  assert.strictEqual(decide({ users: [{ exists: true, data: { deleted: true } }, { exists: true, data: { name: 'x' } }], profile: {}, completedAtMs: 100 }).reason, 'revived');
  assert.strictEqual(decide({ users: [{ exists: true, data: { deleted: true } }], profile: { updatedAt: ts(101) }, completedAtMs: 100 }).reason, 'updated_after_deletion');
  // чегара: айнан ўчирилган пайтда янгиланган — мос
  assert.strictEqual(decide({ users: [{ exists: true, data: { deleted: true } }], profile: { updatedAt: ts(100) }, completedAtMs: 100 }).eligible, true);
});

ok('encode/decode: Timestamp ичма-ич объект/массивда қайтади, бошқа қийматлар ўзгармайди', () => {
  class T { constructor(s, ns) { this.seconds = s; this.nanoseconds = ns; } toMillis() { return this.seconds * 1000; } }
  const src = { a: new T(5, 7), b: [new T(1, 0), 'x', 2], c: { d: null, e: true }, f: 'z' };
  const json = JSON.parse(JSON.stringify(encode(src)));
  assert.deepStrictEqual(json.a, { __ts: [5, 7] });
  const back = decode(json, T);
  assert.ok(back.a instanceof T && back.a.seconds === 5 && back.a.nanoseconds === 7);
  assert.ok(back.b[0] instanceof T);
  assert.deepStrictEqual([back.b[1], back.b[2], back.c, back.f], ['x', 2, { d: null, e: true }, 'z']);
});

ok('maskId: фақат охирги 4 рақам', () => {
  assert.strictEqual(maskId('998901234567'), '********4567');
  assert.strictEqual(maskId('12'), '****');
});

console.log(`\n${n}/${n} passed`);
