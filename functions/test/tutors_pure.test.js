/* eslint-disable no-console */
// «Ўқув марказлари ва репетиторлар» (эга 2026-11-28) — тоза функциялар. node test/tutors_pure.test.js
const assert = require('assert');
const t = require('../tutors');

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.message}`); }
};
const KEY = '998901234567';
const BUCKET = 'demo.firebasestorage.app';
const photo = (owner, name = 'tutor_1.jpg', bucket = BUCKET) =>
  `https://firebasestorage.googleapis.com/v0/b/${bucket}/o/${encodeURIComponent(`profiles/${owner}/${name}`)}?alt=media&token=x`;
const BASE = {
  fullName: 'Алиев Вали Каримович', photoUrl: '', subjects: ['math'], titles: [], centerKind: 'independent', centerName: '',
  scope: 'district', districtId: 'gurlan', lessonMode: 'offline', prices: { individualOffline: 50000 }, telegram: '', phone: '',
};
const norm = (o) => t.normalizeProfile({ ...BASE, ...o }, { key: KEY, buckets: [BUCKET] });

(async () => {
  await check('P1 фанлар: эга рўйхати + «Абитуриентларни тайёрлаш», 11 та, такрорсиз', () => {
    assert.deepStrictEqual(t.SUBJECTS, ['math', 'english', 'russian', 'native_lit', 'physics', 'chemistry',
      'biology', 'history', 'geography', 'informatics', 'abiturient']);
  });

  await check('P2 бепул давр: 3 календарь ой, Тошкент куни; ой охири қисқартирилади', () => {
    assert.strictEqual(t.addMonthsKey('2026-11-28', 3), '2027-02-28');
    assert.strictEqual(t.addMonthsKey('2026-11-30', 3), '2027-02-28');
    assert.strictEqual(t.addMonthsKey('2027-11-30', 3), '2028-02-29'); // кабиса
    assert.strictEqual(t.addMonthsKey('2026-10-31', 3), '2027-01-31');
    assert.strictEqual(t.addMonthsKey('2026-12-15', 1), '2027-01-15');
    // 2026-11-28 23:30 Тошкент (18:30Z) — ҳали 28-ноябр.
    const fp = t.freePeriodOf(Date.UTC(2026, 10, 28, 18, 30));
    assert.strictEqual(fp.startKey, '2026-11-28');
    assert.strictEqual(fp.endKey, '2027-02-28');
    assert.strictEqual(fp.freeUntilMs, Date.UTC(2027, 1, 27, 19, 0)); // 2027-02-28 00:00 Тошкент
    // 2026-11-28 19:30Z = 29-ноябр 00:30 Тошкент.
    assert.strictEqual(t.freePeriodOf(Date.UTC(2026, 10, 28, 19, 30)).startKey, '2026-11-29');
  });

  await check('P3 Telegram ҳаволаси: очиқ / ёпиқ таклиф / бўш / яроқсиз', () => {
    for (const s of ['@math_ustoz', 'math_ustoz', 't.me/math_ustoz', 'https://t.me/math_ustoz', 'https://telegram.me/math_ustoz/']) {
      assert.deepStrictEqual(t.parseTelegram(s), { kind: 'public', username: 'math_ustoz', url: 'https://t.me/math_ustoz' }, s);
    }
    assert.deepStrictEqual(t.parseTelegram('https://t.me/+AbCdEf123456'), { kind: 'private', username: '', url: 'https://t.me/+AbCdEf123456' });
    assert.deepStrictEqual(t.parseTelegram('t.me/joinchat/AbCdEf123456'), { kind: 'private', username: '', url: 'https://t.me/+AbCdEf123456' });
    assert.deepStrictEqual(t.parseTelegram(''), { empty: true });
    assert.deepStrictEqual(t.parseTelegram('   '), { empty: true });
    assert.ok(t.parseTelegram('t.me/+abc').invalid); // жуда қисқа код
    assert.ok(t.parseTelegram('abc').invalid); // 3 белги
    assert.ok(t.parseTelegram('https://evil.example/x').invalid);
    assert.ok(t.parseTelegram('t.me/1abc').invalid);
  });

  await check('P4 телефон: ихтиёрий, 998 + 9 рақам; 9 рақам ва +998 форматлари', () => {
    assert.strictEqual(t.normalizePhone(''), '');
    assert.strictEqual(t.normalizePhone(null), '');
    assert.strictEqual(t.normalizePhone('+998 90 123-45-67'), '998901234567');
    assert.strictEqual(t.normalizePhone('901234567'), '998901234567');
    assert.strictEqual(t.normalizePhone('12345'), null);
    assert.strictEqual(t.normalizePhone('997901234567'), null);
  });

  await check('P5 сурат: фақат ўз profiles/{рақам}/ папкаси ва ўз bucket', () => {
    assert.ok(t.isOwnProfilePhoto(photo(KEY), KEY, [BUCKET]));
    assert.ok(t.isOwnProfilePhoto(photo('901234567'), KEY, [BUCKET])); // эски 9 хонали папка
    assert.ok(!t.isOwnProfilePhoto(photo('998907777777'), KEY, [BUCKET]));
    assert.ok(!t.isOwnProfilePhoto(photo(KEY, 'a.jpg', 'other.appspot.com'), KEY, [BUCKET]));
    assert.ok(!t.isOwnProfilePhoto('https://example.com/a.jpg', KEY, [BUCKET]));
    assert.ok(!t.isOwnProfilePhoto(`https://firebasestorage.googleapis.com/v0/b/${BUCKET}/o/${encodeURIComponent(`ads/${KEY}/a.jpg`)}`, KEY, [BUCKET]));
  });

  await check('P6 профил: positive — тозалаш, фан тартиби, унвон ≤ 3, рўйхатдан ташқари ташланади', () => {
    const r = norm({
      fullName: '  Алиев   Вали  ', photoUrl: photo(KEY), subjects: ['physics', 'math', 'math', 'bogus'],
      titles: ['phd', 'docent', 'master', 'professor', 'x'], telegram: '@math_ustoz', phone: '+998 90 111 22 33',
    });
    assert.ok(r.ok, r.code);
    assert.strictEqual(r.clean.fullName, 'Алиев Вали');
    assert.deepStrictEqual(r.clean.subjects, ['math', 'physics']);
    assert.deepStrictEqual(r.clean.titles, ['phd', 'docent', 'master']);
    assert.deepStrictEqual(r.clean.telegram, { kind: 'public', username: 'math_ustoz', url: 'https://t.me/math_ustoz' });
    assert.strictEqual(r.clean.phone, '998901112233');
  });

  await check('P7 профил: negative — ном, фан, марказ номи, ҳудуд, Telegram, телефон, сурат', () => {
    assert.strictEqual(norm({ fullName: 'Ал' }).code, 'NAME_INVALID');
    assert.strictEqual(norm({ fullName: '12345' }).code, 'NAME_INVALID');
    assert.strictEqual(norm({ subjects: [] }).code, 'SUBJECTS_REQUIRED');
    assert.strictEqual(norm({ subjects: ['bogus'] }).code, 'SUBJECTS_REQUIRED');
    assert.strictEqual(norm({ centerKind: 'center', centerName: '' }).code, 'CENTER_NAME_REQUIRED');
    assert.ok(norm({ centerKind: 'center', centerName: 'Билим' }).ok);
    assert.strictEqual(norm({ centerKind: 'independent', centerName: 'Билим' }).clean.centerName, '');
    assert.strictEqual(norm({ districtId: '' }).code, 'AREA_REQUIRED');
    assert.strictEqual(norm({ districtId: 'Gurlan!' }).code, 'AREA_REQUIRED');
    assert.strictEqual(norm({ scope: 'world' }).code, 'INVALID_REQUEST');
    assert.strictEqual(norm({ lessonMode: 'tv' }).code, 'INVALID_REQUEST');
    assert.strictEqual(norm({ telegram: 'https://evil.example/x' }).code, 'TELEGRAM_INVALID');
    assert.strictEqual(norm({ phone: '123' }).code, 'PHONE_INVALID');
    assert.strictEqual(norm({ photoUrl: 'https://example.com/a.jpg' }).code, 'PHOTO_INVALID');
    assert.ok(norm({ telegram: '' }).ok, 'Telegram мажбурий эмас');
    assert.strictEqual(norm({ telegram: '' }).clean.telegram, null);
  });

  await check('P8 нархлар: бутун сўм, 10 000..10 000 000 (эга 2026-11-29); дарс шаклига мос катаклар; камида битта', () => {
    assert.strictEqual(t.MIN_PRICE, 10000);
    assert.strictEqual(norm({ prices: {} }).code, 'PRICE_REQUIRED');
    assert.strictEqual(norm({ prices: { individualOffline: 9999 } }).code, 'PRICE_INVALID');
    assert.strictEqual(norm({ prices: { individualOffline: 1000 } }).code, 'PRICE_INVALID');
    assert.ok(norm({ prices: { individualOffline: 10000 } }).ok);
    assert.ok(norm({ prices: { individualOffline: 10000000 } }).ok);
    assert.strictEqual(norm({ prices: { individualOffline: 10000001 } }).code, 'PRICE_INVALID');
    assert.strictEqual(norm({ prices: { individualOffline: 50000.5 } }).code, 'PRICE_INVALID');
    assert.strictEqual(norm({ prices: { individualOffline: '50000' } }).code, 'PRICE_INVALID');
    // Офлайн ўқитувчи онлайн нарх юборса — ташланади; фақат онлайн нарх бўлса — нарх йўқ.
    const off = norm({ prices: { individualOffline: 50000, individualOnline: 40000 } });
    assert.deepStrictEqual(off.clean.prices, { individualOnline: 0, individualOffline: 50000, groupOnline: 0, groupOffline: 0 });
    assert.strictEqual(norm({ prices: { individualOnline: 40000 } }).code, 'PRICE_REQUIRED');
    const both = norm({ lessonMode: 'both', prices: { individualOnline: 40000, groupOffline: 20000 } });
    assert.deepStrictEqual(both.clean.prices, { individualOnline: 40000, individualOffline: 0, groupOnline: 0, groupOffline: 20000 });
    assert.strictEqual(t.minPriceOf(both.clean.prices), 20000);
    assert.strictEqual(t.minPriceOf({}), 0);
  });

  await check('P9 қидирув калитлари: туман/вилоят/Республика + онлайн + all; сўров калитлари ≤ 30', () => {
    assert.deepStrictEqual(t.listKeysOf({ subjects: ['math'], scope: 'district', districtId: 'gurlan', regionId: 'xorazm', lessonMode: 'offline' }),
      ['math|all', 'math|d:gurlan']);
    assert.deepStrictEqual(t.listKeysOf({ subjects: ['math', 'physics'], scope: 'region', districtId: 'gurlan', regionId: 'xorazm', lessonMode: 'both' }),
      ['math|all', 'math|r:xorazm', 'math|on', 'physics|all', 'physics|r:xorazm', 'physics|on']);
    assert.deepStrictEqual(t.listKeysOf({ subjects: ['english'], scope: 'republic', districtId: 'gurlan', regionId: 'xorazm', lessonMode: 'online' }),
      ['english|all', 'english|uz', 'english|on']);
    assert.deepStrictEqual(t.queryKeysFor('math', 'gurlan', 'xorazm'), ['math|d:gurlan', 'math|r:xorazm', 'math|uz', 'math|on']);
    assert.deepStrictEqual(t.queryKeysFor('math', '', ''), ['math|uz', 'math|on']);
    // Энг кўп калит: 11 фан × 3 = 33 (ҳужжатда), сўровда эса 4.
    const all = t.listKeysOf({ subjects: t.SUBJECTS, scope: 'district', districtId: 'g', regionId: 'r', lessonMode: 'both' });
    assert.strictEqual(all.length, 33);
  });

  await check('P10 кўриниш: админ яширса — йўқ; тўлов талаби ўчиқ — давр тугаса ҳам кўринади; ёқилса — давр бўйича', () => {
    const now = Date.UTC(2027, 2, 1);
    const p = { adminState: 'active', freeUntil: Date.UTC(2027, 1, 28), paidUntil: null };
    assert.strictEqual(t.computeListed(p, { billingEnforced: false }, now), true);
    assert.strictEqual(t.computeListed({ ...p, adminState: 'hidden' }, { billingEnforced: false }, now), false);
    assert.strictEqual(t.computeListed(p, { billingEnforced: true }, now), false);
    assert.strictEqual(t.computeListed({ ...p, paidUntil: Date.UTC(2027, 2, 28) }, { billingEnforced: true }, now), true);
    assert.strictEqual(t.computeListed(p, { billingEnforced: true }, Date.UTC(2027, 1, 27)), true);
    assert.strictEqual(t.computeListed(null, {}, now), false);
  });

  await check('P11 оммавий карточка: телефон/давр/админ майдонлари йўқ; hasPhone; сон бўлмаса null (0 эмас)', () => {
    const c = t.cardOf(KEY, {
      fullName: 'А Б В', subjects: ['math'], scope: 'district', districtId: 'gurlan', regionId: 'xorazm', lessonMode: 'offline',
      prices: { individualOffline: 50000 }, centerKind: 'independent', telegram: null, phone: '998901112233',
      freeUntil: 1, paidUntil: 2, adminState: 'active', tg: { status: 'pending', subscribers: null },
    });
    assert.strictEqual(c.hasPhone, true);
    assert.strictEqual(c.tg.subscribers, null);
    for (const k of ['phone', 'freeUntil', 'paidUntil', 'adminState', 'freeEndsOn', 'activatedAt']) assert.ok(!(k in c), k);
    assert.strictEqual(c.minPrice, 50000);
  });

  await check('P12 Telegram: канал → сон; шахсий/йўқ → not_found; 429/тармоқ → error (аввалги сон қолади)', async () => {
    const TgError = class extends Error { constructor(code, d) { super(d); this.tgCode = code; this.description = d; } };
    const fake = (map) => async (token, method) => { const v = map[method]; if (v instanceof Error) throw v; return v; };
    assert.deepStrictEqual(await t.fetchTgStats(fake({ getChat: { type: 'channel' }, getChatMemberCount: 1532 }), 'tok', 'kanal'),
      { status: 'ok', chatType: 'channel', subscribers: 1532 });
    assert.deepStrictEqual(await t.fetchTgStats(fake({ getChat: new TgError(400, 'Bad Request: chat not found') }), 'tok', 'odam'),
      { status: 'not_found' });
    assert.strictEqual((await t.fetchTgStats(fake({ getChat: new TgError(429, 'Too Many Requests') }), 'tok', 'k')).status, 'error');
    assert.strictEqual((await t.fetchTgStats(fake({ getChat: new TgError(0, 'ECONNRESET') }), 'tok', 'k')).status, 'error');
    assert.strictEqual((await t.fetchTgStats(fake({ getChat: { type: 'private' } }), 'tok', 'k')).status, 'not_found');
    assert.strictEqual((await t.fetchTgStats(fake({ getChat: { type: 'supergroup' }, getChatMemberCount: new TgError(400, 'member list is inaccessible') }), 'tok', 'k')).status, 'unavailable');
    assert.strictEqual((await t.fetchTgStats(fake({}), '', 'k')).status, 'error');

    const now = Date.UTC(2026, 10, 28);
    const ok = t.mergeTg(null, { status: 'ok', chatType: 'channel', subscribers: 10 }, now, 15);
    assert.deepStrictEqual([ok.subscribers, ok.checkedAtMs, ok.nextCheckMs], [10, now, now + 15 * 86400000]);
    const prev = { subscribers: 10, checkedAt: now - 1000, chatType: 'channel' };
    const err = t.mergeTg(prev, { status: 'error' }, now, 15);
    assert.deepStrictEqual([err.status, err.subscribers, err.checkedAtMs, err.nextCheckMs], ['ok', 10, now - 1000, now + 86400000]);
    assert.strictEqual(t.mergeTg(null, { status: 'error' }, now, 15).status, 'pending');
    const nf = t.mergeTg(prev, { status: 'not_found' }, now, 15);
    assert.deepStrictEqual([nf.subscribers, nf.status], [null, 'not_found']);
  });

  await check('P13 ўзгарган майдонлар — фақат номлар (PII қийматлари журналга тушмайди)', () => {
    const a = norm({}).clean;
    assert.deepStrictEqual(t.changedFields(null, a).length, 12); // telegram: null — «ўзгармаган»; certificates: [] — бор
    assert.deepStrictEqual(t.changedFields(a, { ...a, phone: '998901112233', prices: { ...a.prices, groupOffline: 20000 } }), ['prices', 'phone']);
    assert.deepStrictEqual(t.changedFields(a, { ...a }), []);
    // Firestore map калитларини бошқа тартибда қайтаради — бу «ўзгариш» эмас.
    const tg = { kind: 'public', username: 'k_nal', url: 'https://t.me/k_nal' };
    assert.ok(t.sameValue(tg, { url: tg.url, username: tg.username, kind: tg.kind }));
    assert.deepStrictEqual(t.changedFields({ ...a, telegram: { url: tg.url, kind: 'public', username: 'k_nal' } }, { ...a, telegram: tg }), []);
    assert.ok(!t.sameValue(tg, { ...tg, username: 'other' }));
    assert.ok(t.sameValue(null, undefined));
  });

  await check('P15 сертификатлар (эга 2026-11-29): каталог, фанга битта, танланмаган фан/нотўғри даража ташланади', () => {
    assert.deepStrictEqual(Object.keys(t.CERTS.english), ['ielts', 'cefr', 'toefl']);
    assert.deepStrictEqual(t.CERTS.english.ielts, ['5.0', '5.5', '6.0', '6.5', '7.0', '7.5', '8.0', '8.5', '9.0']);
    assert.strictEqual(t.CERTS.english.toefl[0], '40');
    assert.strictEqual(t.CERTS.english.toefl.length, 81);
    assert.deepStrictEqual(Object.keys(t.CERTS.russian), ['torfl', 'cefr']);
    assert.deepStrictEqual(t.CERTS.math.national, ['A+', 'A', 'B+', 'B', 'C+', 'C']);
    assert.ok(!t.CERTS.informatics && !t.CERTS.abiturient);
    const subj = ['math', 'english', 'russian'];
    assert.deepStrictEqual(t.normalizeCertificates([
      { subject: 'russian', type: 'torfl', level: '2' },
      { subject: 'english', type: 'ielts', level: '7.5' },
      { subject: 'english', type: 'cefr', level: 'C1' }, // иккинчиси — ташланади
      { subject: 'math', type: 'national', level: 'A+' },
      { subject: 'physics', type: 'national', level: 'A' }, // фан танланмаган
      { subject: 'math', type: 'ielts', level: '7.0' }, // тур бу фанга тегишли эмас
    ], subj), [
      { subject: 'math', type: 'national', level: 'A+' },
      { subject: 'english', type: 'ielts', level: '7.5' },
      { subject: 'russian', type: 'torfl', level: '2' },
    ]);
    assert.deepStrictEqual(t.normalizeCertificates([{ subject: 'english', type: 'ielts', level: '9.5' }], subj), []);
    assert.deepStrictEqual(t.normalizeCertificates([{ subject: 'english', type: 'ielts', level: 7 }], subj), [], '7 ≠ «7.0» — илова сатр юборади');
    assert.deepStrictEqual(t.normalizeCertificates([{ subject: 'english', type: 'toefl', level: 120 }], subj),
      [{ subject: 'english', type: 'toefl', level: '120' }]);
    assert.deepStrictEqual(t.normalizeCertificates(null, subj), []);
    const r = norm({ subjects: ['english'], certificates: [{ subject: 'english', type: 'cefr', level: 'B2' }] });
    assert.deepStrictEqual(r.clean.certificates, [{ subject: 'english', type: 'cefr', level: 'B2' }]);
    assert.deepStrictEqual(t.cardOf(KEY, { ...r.clean, regionId: 'xorazm' }).certificates, r.clean.certificates);
    assert.deepStrictEqual(t.cardOf(KEY, { ...r.clean, certificates: undefined }).certificates, [], 'эски ҳужжат');
  });

  await check('P14 хабарлар 3 тилда (uz_Latn — янги алифбо)', () => {
    const m = t.messagesOf('PRICE_REQUIRED');
    assert.ok(m.uz_Cyrl && m.uz_Latn && m.ru);
    assert.ok(!/[ўқғҳ]/i.test(m.uz_Latn));
    assert.deepStrictEqual(t.messagesOf('NOPE'), t.messagesOf('INVALID_REQUEST'));
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
})();
