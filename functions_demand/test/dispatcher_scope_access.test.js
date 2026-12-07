/**
 * Диспетчер доираси «A» ва «эски ҳужжат роли» тешиги — ядро codebase (эга 2026-12-07).
 *
 *   node functions_demand/test/dispatcher_scope_access.test.js
 *
 * Қулфланади:
 *   - assertAnalyticsAdmin: dispatcher рад; admin/superadmin ҳа
 *   - assertRole: канон (998…) ҳужжат бор бўлса эски 9 хонали ҳужжатдаги рол ҳисобга олинмайди; фақат эски ҳужжат — ҳа
 *   - admin_capabilities: dispatcher курьер capability'сини бошқаради, бошқа хизматни ва T-6 миграциясини — йўқ
 */
const assert = require('assert');
const { FakeFirestore } = require('./fake_firestore');
const access = require('../analytics/access');
const admin = require('../api/admin_capabilities');

let passed = 0;
const tests = [];
function ok(name, fn) { tests.push({ name, fn }); }

const ADMIN = '998909990001';
const SUPER = '998909990002';
const DISP = '998909990003';
const BYPASS = '998909990004'; // канон: user, эски 9 хонали: admin
const LEGACY_ONLY = '998909990005'; // фақат эски 9 хонали ҳужжат (admin)
const A = '998901110009';
const NOW = new Date('2026-12-07T10:00:00.000Z');
const ctx = (phone) => ({ auth: { token: { phone_number: `+${phone}` } } });

function makeDb(seed = {}) {
  const db = new FakeFirestore({
    [`users/${ADMIN}`]: { role: 'admin' },
    [`users/${SUPER}`]: { role: 'superadmin' },
    [`users/${DISP}`]: { role: 'dispatcher' },
    [`users/${BYPASS}`]: { role: 'user' },
    [`users/${BYPASS.slice(3)}`]: { role: 'admin' },
    [`users/${LEGACY_ONLY.slice(3)}`]: { role: 'admin' },
    ...seed,
  });
  db.runTransaction = async (fn) => {
    const tx = {
      get: (ref) => {
        if (tx._ops.length) throw new Error('Firestore transactions require all reads to be executed before all writes.');
        return ref.get();
      },
      set: (ref, data, opts) => { tx._ops.push(() => ref.set(data, opts)); },
      update: (ref, data) => { tx._ops.push(() => ref.update(data)); },
      delete: (ref) => { tx._ops.push(() => ref.delete()); },
      _ops: [],
    };
    const out = await fn(tx);
    for (const op of tx._ops) await op();
    return out;
  };
  return db;
}
const denied = (p) => assert.rejects(p, (e) => e.code === 'permission-denied');

ok('assertAnalyticsAdmin: admin/superadmin — ha; dispatcher — rad (variant A)', async () => {
  const db = makeDb();
  assert.strictEqual(await access.assertAnalyticsAdmin(db, ctx(ADMIN)), ADMIN);
  assert.strictEqual(await access.assertAnalyticsAdmin(db, ctx(SUPER)), SUPER);
  await denied(access.assertAnalyticsAdmin(db, ctx(DISP)));
  assert.strictEqual(await access.assertOpsAdmin(db, ctx(DISP)), DISP);
  assert.deepStrictEqual([...access.ADMIN_ROLES].sort(), ['admin', 'superadmin']);
});
ok('eski hujjat roli: kanon user + eski admin — rad; faqat eski hujjat — ha (orqaga moslik)', async () => {
  const db = makeDb();
  await denied(access.assertAnalyticsAdmin(db, ctx(BYPASS)));
  await denied(access.assertStrictAdmin(db, ctx(BYPASS)));
  await denied(access.assertOpsAdmin(db, ctx(BYPASS)));
  assert.strictEqual(await access.assertAnalyticsAdmin(db, ctx(LEGACY_ONLY)), LEGACY_ONLY);
});
ok('kuryer capability: dispatcher qo\'shadi (adminGrantCapability courier) va holatni o\'zgartiradi', async () => {
  const db = makeDb({ [`users/${A}`]: { phone: A } });
  const r = await admin.makeAdminGrantCapability({ db, now: () => NOW })({ phone: A, service: 'courier' }, ctx(DISP));
  assert.strictEqual(r.status, 'approved');
  const s = await admin.makeAdminSetCapabilityStatus({ db, now: () => NOW })(
    { accountId: r.accountId, service: 'courier', status: 'suspended', reason: 'test' }, ctx(DISP));
  assert.strictEqual(s.to, 'suspended');
});
ok('boshqa xizmat (taxi) holati, T-6 migratsiyasi — dispatcher rad; admin — ha', async () => {
  const db = makeDb({ 'provider_capabilities/acc1': { status: { taxi: 'verification_required' } } });
  await denied(admin.makeAdminSetCapabilityStatus({ db, now: () => NOW })(
    { accountId: 'acc1', service: 'taxi', status: 'suspended' }, ctx(DISP)));
  await denied(admin.makeAdminMigrateTaxiDrivers({ db, now: () => NOW })({}, ctx(DISP)));
  const out = await admin.makeAdminSetCapabilityStatus({ db, now: () => NOW })(
    { accountId: 'acc1', service: 'taxi', status: 'suspended', reason: 'x' }, ctx(ADMIN));
  assert.strictEqual(out.to, 'suspended');
});
ok('kuryer tasdiqlash rejimi — dispatcher ham (kuryer doirasi), oddiy foydalanuvchi — rad', async () => {
  const db = makeDb({ [`users/${A}`]: { role: 'user' } });
  const r = await admin.makeAdminSetCourierApprovalMode({ db, now: () => NOW })({ mode: 'auto' }, ctx(DISP));
  assert.strictEqual(r.mode, 'auto');
  await denied(admin.makeAdminSetCourierApprovalMode({ db, now: () => NOW })({ mode: 'manual' }, ctx(A)));
});

(async () => {
  for (const t of tests) {
    try { await t.fn(); passed += 1; console.log(`  OK  ${t.name}`); } catch (e) {
      console.error(`  XATO ${t.name}\n       ${e.message}`);
      process.exitCode = 1;
    }
  }
  console.log(`\n${passed} test o'tdi.`);
})();
