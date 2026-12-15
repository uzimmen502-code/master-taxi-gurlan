/**
 * `tools/queue_type_census.js` — фақат ўқиш, фақат сонлар/турлар (эга 2026-12-15).
 *   firebase emulators:exec --only firestore --project demo-qtypes "node test/queue_type_census.test.js"
 *  S. Соф функциялар: тур номлари, rules қоидаси, эски парсер.
 *  E. Эмулятор: ҳақиқий восита (child process) — сонлар тўғри, ЧИҚИШДА қиймат/телефон/ID ЙЎҚ,
 *     маълумот ўзгармади (ёзув йўқ).
 */
'use strict';
const assert = require('assert');
const path = require('path');
const { execFileSync } = require('child_process');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
const PROJECT = process.env.GCLOUD_PROJECT || 'demo-qtypes';
process.env.GCLOUD_PROJECT = PROJECT;

const admin = require('firebase-admin');
if (!admin.apps.length) admin.initializeApp({ projectId: PROJECT });
const db = admin.firestore();
const { Timestamp } = admin.firestore;
const census = require('../tools/queue_type_census');

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : e}`);
  }
};

const PHONE_A = '998907771234';
const PHONE_B = '998907775678';
const SECRET = 'SECRET_NAME_QX';

async function main() {
  await check('S1 typeName / ruleViolation / oldParserCrashes', async () => {
    assert.strictEqual(census.typeName(undefined), 'absent');
    assert.strictEqual(census.typeName(NaN), 'number_non_finite');
    assert.strictEqual(census.typeName(3), 'number_integral');
    assert.strictEqual(census.typeName(Timestamp.now()), 'timestamp');
    assert.strictEqual(census.typeName(['a']), 'list');
    assert.strictEqual(census.ruleViolation('driverName', 5), 'wrong_type');
    assert.strictEqual(census.ruleViolation('driverName', null), 'null');
    assert.strictEqual(census.ruleViolation('lat', null), null);
    assert.strictEqual(census.ruleViolation('todayTrips', -1), 'negative');
    assert.strictEqual(census.ruleViolation('price', Infinity), 'non_finite');
    assert.strictEqual(census.ruleViolation('stops', ['a', 1]), 'non_string_element');
    assert.strictEqual(census.ruleViolation('stops', Array(33).fill('a')), 'too_many');
    assert.strictEqual(census.ruleViolation('expiresAt', 'x'), 'wrong_type');
    assert.strictEqual(census.ruleViolation('seats', 'x'), null, 'текширилмайдиган майдон');
    assert.strictEqual(census.oldParserCrashes('todayTrips', NaN), true);
    assert.strictEqual(census.oldParserCrashes('lat', NaN), false, 'toDouble NaN — йиқилмайди');
    assert.strictEqual(census.oldParserCrashes('stops', ['a', null]), true);
    assert.strictEqual(census.oldParserCrashes('driverName', null), false);
  });

  const wipe = async (col) => {
    const s = await db.collection(col).get();
    await Promise.all(s.docs.map((d) => d.ref.delete()));
  };
  await Promise.all(['queue', 'schedules'].map(wipe));
  const good = (id, over = {}) => ({
    driverId: id, driverName: SECRET, driverPhone: `+${id}`, car: 'Damas', plate: '01A777AA', taxiType: 'marshrut',
    from: 'A', to: 'B', stops: ['A', 'B'], direction: 'forward', seatsLeft: 4, price: 5000, scheduleId: 'SCH1',
    todayTrips: 1, todayRejects: 0, todayTimeouts: 0, isActive: true, expiresAt: Timestamp.now(), lat: 41.5, lng: 60.6,
    ...over,
  });
  await db.collection('queue').doc(PHONE_A).set(good(PHONE_A));
  await db.collection('queue').doc(PHONE_B).set(good(PHONE_B, { todayTrips: 'x', stops: ['A', 7], extraZ: 1 }));
  await db.collection('queue').doc('L1').set({ taxiType: 'alone', isActive: false, lat: null, todayTrips: NaN });
  await db.collection('schedules').doc('SCH1').set({ isActive: true, driverId: PHONE_A, from: 'A', seats: 4,
    todayTrips: 'y' });
  await db.collection('schedules').doc('SCH2').set({ isActive: false, driverId: PHONE_B, seats: 'z' });
  const beforeA = (await db.collection('queue').doc(PHONE_A).get()).updateTime;

  let out = '';
  await check('E1 восита ишлайди (child process, эмулятор)', async () => {
    out = execFileSync(process.execPath, [path.join(__dirname, '..', 'tools', 'queue_type_census.js'), '--project', PROJECT],
      { env: process.env, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
    assert.ok(out.includes('queue_type_census'));
  });
  await check('E2 сонлар тўғри', async () => {
    const r = JSON.parse(out);
    assert.strictEqual(r.readOnly, true);
    assert.strictEqual(r.queue.total, 3);
    assert.strictEqual(r.queue.active, 2);
    assert.strictEqual(r.queue.activeMarshrut, 2);
    assert.strictEqual(r.queue.fieldTypes.todayTrips.number_integral, 1);
    assert.strictEqual(r.queue.fieldTypes.todayTrips.string, 1);
    assert.strictEqual(r.queue.fieldTypes.todayTrips.number_non_finite, 1);
    assert.deepStrictEqual(r.queue.ruleViolations.todayTrips, { wrong_type: 1, non_finite: 1 });
    assert.deepStrictEqual(r.queue.ruleViolations.stops, { non_string_element: 1 });
    assert.strictEqual(r.queue.ruleViolations.lat, undefined, 'lat: null рухсат');
    assert.strictEqual(r.queue.oldParserCrash.docs, 2);
    assert.strictEqual(r.queue.oldParserCrash.activeMarshrutDocs, 1);
    assert.deepStrictEqual(r.queue.oldParserCrash.byField, { todayTrips: 2, stops: 1 });
    assert.deepStrictEqual(r.queue.stops.lengthBuckets, { '1-4': 2 });
    assert.deepStrictEqual(r.queue.unknownFields, { extraZ: 1 });
    assert.strictEqual(r.queue.taxiType.known, 3);
    assert.strictEqual(r.schedulesActive.activeTotal, 1, 'фақат isActive == true');
    assert.deepStrictEqual(r.schedulesActive.ruleViolations, { todayTrips: { wrong_type: 1 } });
  });
  await check('E3 чиқишда ҚИЙМАТ йўқ: исм, телефон, ҳужжат ID, жадвал ID, рақам белгиси', async () => {
    for (const s of [SECRET, PHONE_A, PHONE_B, '7771234', 'SCH1', '01A777AA', 'Damas']) {
      assert.ok(!out.includes(s), `чиқишда бор: ${s.slice(0, 3)}…`);
    }
  });
  await check('E4 маълумот ўзгармади (ёзув йўқ)', async () => {
    const after = (await db.collection('queue').doc(PHONE_A).get()).updateTime;
    assert.ok(after.isEqual(beforeA));
    assert.strictEqual((await db.collection('queue').get()).size, 3);
  });
  await check('E5 --project бўлмаса ишламайди (exit 2)', async () => {
    let code = 0;
    try {
      execFileSync(process.execPath, [path.join(__dirname, '..', 'tools', 'queue_type_census.js')],
        { env: process.env, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
    } catch (e) { code = e.status; }
    assert.strictEqual(code, 2);
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
