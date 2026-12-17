'use strict';
/**
 * «Бугун AVA'да» — кунлик дайжест СЕРВЕРИ (эга 2026-12-17, 8-кундан кейинги экран; матн — эга спецификацияси, 6 бўлим).
 *
 * Эга қарорлари (CONFIRMED, 2026-12-17): шахсий маълумот умумийдан олдин; ҳар куни янгиланади; янгилиги йўқ қатор
 * яширилади; қизиқиш = ♥ танланганлар + охирги қидирувлар + персона; тежов/савдо тушуми ҳисоблагичлари ЙЎҚ;
 * 5-бўлимда фақат сони > 0 йўналишлар (илова 2–3 тасини танлайди); 3-бўлим нархлари — sm_price_index (бу файлда эмас).
 * Сервер иши (бу файл): 2-бўлим (туман янгиликлари) ва 5-бўлим (имкониятлар) сонлари — соатлик жадвал, 1-бўлим
 * («Сизни кутаётганлар») — шахсий callable. UI йўқ. Пул/тариф коди йўқ.
 *
 * Манбалар рўйхати (коллекция/майдон/сўров, file:line) — docs/digest_sources_2026-12-17.md (ИНВЕНТАР). Майдон номлари
 * шу инвентардан; топилмагани — UNKNOWN, кодга киритилмаган (1-банд).
 *
 * ── A. Туман дайжести (жадвал `dailyDigestHourly`) ──
 * Нарх қоидаси (37-банд, вазифа шарти): туман × манба бўйича count сўрови ЙЎҚ. Ҳар МАНБА учун БИТТА сўров «охирги 24
 * соатда яратилган» (`createdAt >= now − 24 соат`, `select()` — фақат керакли майдонлар), натижа хотирада туман бўйича
 * гуруҳланади. Тўлиқ 24 соатлик ойна ҳар ишда қайта саналади (инкрементал курсор ЭМАС): кейин модерациядан ўтган,
 * ўчирилган ёки яширилган ҳужжат кейинги ишда ўзи тўғриланади (ҳолатга асосланган, ўзини тиклайди). Нархи: 24 × кунлик
 * янги ҳужжатлар сони ўқиш/кун — ҳозирги ҳажмда арзон; ўсса (кунига 100 000+ янги ҳужжат) — соатлик пақирлар билан
 * инкрементал ўқишга ўтиш (PROPOSED, docs'да).
 * Фойдаланувчиси йўқ туман: алоҳида «қайси туманда фойдаланувчи бор» сўрови КЕРАК ЭМАС — ҳужжат фақат 24 соатда янги
 * нарсаси бор туманга ёзилади; ҳаммаси 0 бўлган туман ҳужжати ўчирилади (илова: ҳужжат йўқ = «янгилик йўқ», қатор
 * яширилади).
 * Ёзиш тежами: ҳар туман сонлари хеши ҳолат ҳужжатида; ўзгармаган туман қайта ёзилмайди.
 * Идемпотент (21-банд): бир даврда (`periodMinutes`) иккинчи иш — DONE (ёзувсиз); мажбурий қайта иш (force) ўша вақтда
 * ўша ҳужжатлар (хеш тенг — ёзув йўқ). Устма-уст иш — lease (транзакция; ҳолат ҳужжати), фақат бир ғолиб (22-банд).
 * Узилиш (23-банд): ҳолат хешлари ёзишлардан КЕЙИН янгиланади — кейинги иш қолганини қайта ёзади; lease муддати тугаса
 * кейинги тик давом этади.
 *
 * ── B. Шахсий қисм (callable `getMyDigest`) ──
 * Фақат чақирувчининг ўз маълумоти; телефон рақами ёки бошқа одамнинг ПИИ'си жавобда ЙЎҚ (махфийлик 2-қисм; 40-банд).
 * Охирги қидирувлар — илова юборади (≤ 3 сўз), серверда САҚЛАНМАЙДИ. Ўқиш бюджети — кўпи билан ~15 (пастда).
 *
 * Коллекциялар:
 *   settings/daily_digest           — {stage off|internal|pilot|public, internalPhones[], pilotDistrictIds[], periodMinutes,
 *                                      birthdayDays, priceGroupIds[], version}. Ҳужжат йўқ = OFF. Ўқиш — фақат админ
 *                                      (internalPhones — телефонлар), ёзиш — мижоздан ҲЕЧ КИМ (консол/Admin SDK).
 *   district_digest/{districtId}    — {districtId, schema, windowHours, asOf, news{…}, opportunities{…}} — фақат сони > 0
 *                                      калитлар. Ўқиш — тизимга кирган ҳар ким (агрегат, ПИИ йўқ); ёзиш — фақат сервер.
 *   district_digest_meta/national   — бутун мамлакат бўйича йўналишлар (туманга боғланмаган манбалар), шу шакл.
 *   daily_digest_state/main         — lease, охирги давр, туман хешлари, статистика (фақат сервер; rules'да match йўқ).
 */

const crypto = require('crypto');
const sm = require('./supermarket');
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const { personKeyOf, stageAllows } = require('./family_links');
const holiday = require('./holiday');
const promo = require('./product_promo');
const mst = require('./market_search_tokens');

const MODULE = 'daily_digest';
const SETTINGS_DOC = Object.freeze(['settings', 'daily_digest']);
const DIGEST = 'district_digest';
const NATIONAL_DOC = Object.freeze(['district_digest_meta', 'national']);
const STATE_DOC = Object.freeze(['daily_digest_state', 'main']);
const STAGES = sm.STAGES; // off · internal · pilot · public
const SCHEMA = 1;
const HOUR_MS = 3600000;
const WINDOW_HOURS = 24;
const WINDOW_MS = WINDOW_HOURS * HOUR_MS;
/**
 * Жадвал: ҳар соат 17-дақиқада (Тошкент) — бошқа соатлик/тунги ишлар билан бир дақиқага тушмайди. Давр созламада
 * (`periodMinutes`, сукут 60 — PROPOSED): тик ҳар соат келади, давр тугамаган бўлса иш ёзувсиз ўтказилади — даврни
 * deploy'сиз ўзгартириш мумкин.
 */
const SCHEDULE = '17 * * * *';
const PHONE_RE = /^998\d{9}$/;
const DISTRICT_RE = /^[a-z0-9_-]{2,40}$/;
const ID_RE = /^[A-Za-z0-9_-]{1,64}$/;
const LIMITS = Object.freeze({
  periodMin: 60, periodMax: 1440, periodDefault: 60,
  birthdayDaysMin: 1, birthdayDaysMax: 14, birthdayDaysDefault: 7,
  phones: 50, districts: 30, priceGroups: 20,
  /** Бир манба сўрови чегараси (36-банд): ошса — лог + `capped` (сон «камида»). */
  perSource: 20000,
  writeChunk: 400,
  /** lease > функция тайм-аути (300 с), < тик оралиғи (3600 с). */
  leaseMs: 540000,
  // getMyDigest
  terms: 3, termMaxLen: 40, favorites: 3, parcels: 2,
});

const isObj = sm.isPlainObject;
const intIn = (v, lo, hi) => Number.isInteger(v) && v >= lo && v <= hi;
const msOf = (v) => {
  if (v && typeof v.toMillis === 'function') return v.toMillis();
  if (typeof v === 'number' && Number.isFinite(v)) return v;
  return null;
};
const cmpStr = (a, b) => (a < b ? -1 : a > b ? 1 : 0);

// ══════════════════════ СОЗЛАМА (соф) ══════════════════════

/**
 * Сақланган ҳужжат → самарали созлама (йўқ/бузуқ = OFF; нотўғри майдон — сукут, 26-банд). birthday_prompt.js
 * normalizeSettings билан бир хил шакл (internalPhones + pilotDistrictIds — family_links.stageAllows).
 */
function normalizeSettings(raw) {
  const r = isObj(raw) ? raw : {};
  const list = (v, re, max) => (Array.isArray(v) ? [...new Set(v.filter((x) => typeof x === 'string' && re.test(x)))].slice(0, max) : []);
  return {
    stage: STAGES.includes(r.stage) ? r.stage : 'off',
    internalPhones: list(r.internalPhones, PHONE_RE, LIMITS.phones),
    pilotDistrictIds: list(r.pilotDistrictIds, DISTRICT_RE, LIMITS.districts),
    periodMinutes: intIn(r.periodMinutes, LIMITS.periodMin, LIMITS.periodMax) ? r.periodMinutes : LIMITS.periodDefault,
    birthdayDays: intIn(r.birthdayDays, LIMITS.birthdayDaysMin, LIMITS.birthdayDaysMax) ? r.birthdayDays : LIMITS.birthdayDaysDefault,
    priceGroupIds: list(r.priceGroupIds, ID_RE, LIMITS.priceGroups),
    version: Number.isInteger(r.version) ? r.version : 0,
  };
}

/** Давр калити: nowMs даврлари (periodMinutes) бўйича тартиб рақами. */
function periodKeyOf(nowMs, periodMinutes) {
  return Math.floor(nowMs / (periodMinutes * 60000));
}

// ══════════════════════ МАНБАЛАР (инвентар асосида) ══════════════════════
// Ҳар манба — БИТТА коллекция сўрови. `created` — яратилиш майдони ва тури ('ts' — Firestore Timestamp, 'ms' — сон
// мс). `fields` — select() рўйхати (ҳисоб ўқийдиган ҳар майдон шу ерда — соф тест текширади). `districtOf` — туман id
// (йўқ — бутун мамлакат ҳисобига эмас, ташланади; `national: true` манба — фақат мамлакат ҳужжатига). `bump(d, add)` —
// кўринадиган ҳужжат учун калитларни санайди (`add('news', 'ads')`).
const SOURCES = Object.freeze([]);

/** Манба сўрови учун «ойна боши» қиймати (тур бўйича). */
function sinceValueOf(source, sinceMs, Timestamp) {
  return source.created.kind === 'ms' ? sinceMs : Timestamp.fromMillis(sinceMs);
}

/**
 * Гуруҳлаш (соф): {sourceKey: [docData…]} → { districts: {districtId: {news, opportunities}}, national: {news,
 * opportunities}, stats }. Фақат сони > 0 калитлар; бўш туман — натижада йўқ.
 */
function groupByDistrict(docsBySource, sources = SOURCES) {
  const districts = Object.create(null);
  const national = { news: {}, opportunities: {} };
  const stats = {};
  for (const src of sources) {
    const docs = Array.isArray(docsBySource[src.key]) ? docsBySource[src.key] : [];
    let counted = 0;
    let noDistrict = 0;
    for (const d of docs) {
      if (!isObj(d)) continue;
      const adds = [];
      src.bump(d, (section, key) => adds.push([section, key]));
      if (!adds.length) continue;
      counted += 1;
      if (src.national) {
        for (const [section, key] of adds) national[section][key] = (national[section][key] || 0) + 1;
        continue;
      }
      const dist = src.districtOf(d);
      if (typeof dist !== 'string' || !DISTRICT_RE.test(dist)) { noDistrict += 1; continue; }
      const t = districts[dist] || (districts[dist] = { news: {}, opportunities: {} });
      for (const [section, key] of adds) t[section][key] = (t[section][key] || 0) + 1;
    }
    stats[src.key] = { docs: docs.length, counted, noDistrict };
  }
  return { districts, national, stats };
}

/** Ҳужжат мазмуни хеши (соф, детерминистик): ўзгармаган туман қайта ёзилмасин. */
function hashOf(counts) {
  return crypto.createHash('sha1').update(sm.stableStringify(counts)).digest('hex').slice(0, 16);
}

/** Сонлар бўшми (ҳамма бўлимда калит йўқ). */
const emptyCounts = (c) => !c || (!Object.keys(c.news || {}).length && !Object.keys(c.opportunities || {}).length);

/**
 * Ёзиш режаси (соф). prevHashes — {districtId: hash} (ҳолатдан), next — groupByDistrict().districts.
 * Қайтаради { write: [districtId…], del: [districtId…], hashes } — тартибланган (детерминистик).
 */
function planWrites(prevHashes, next) {
  const prev = isObj(prevHashes) ? prevHashes : {};
  const hashes = {};
  const write = [];
  for (const id of Object.keys(next).sort(cmpStr)) {
    if (emptyCounts(next[id])) continue;
    const h = hashOf(next[id]);
    hashes[id] = h;
    if (prev[id] !== h) write.push(id);
  }
  const del = Object.keys(prev).filter((id) => !hashes[id]).sort(cmpStr);
  return { write, del, hashes };
}

// ══════════════════════ ШАХСИЙ ҚИСМ (соф) ══════════════════════

/**
 * Иловадан келган охирги қидирувлар (соф): ≤ 3 та, сатр, бўш/такрор ташланади, ҳар бири ≤ 40 белги. Ҳар сўз учун
 * сўров токени — market_search_tokens.words (илова AdSearchText билан бир хил нормализация) дан ЭНГ УЗУН сўз (битта
 * array-contains; энг аниқ сўз — PROPOSED). Сақланмайди (вазифа шарти).
 * Қайтаради [{term, token}] (term — тозаланган матн, илова кўрсатиши учун).
 */
function sanitizeTerms(raw) {
  const arr = Array.isArray(raw) ? raw : [];
  const out = [];
  const seen = new Set();
  for (const x of arr) {
    if (out.length >= LIMITS.terms) break;
    if (typeof x !== 'string') continue;
    const term = x.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, LIMITS.termMaxLen).trim();
    if (!term) continue;
    const ws = mst.words(term);
    if (!ws.length) continue;
    const token = ws.reduce((a, b) => (b.length > a.length ? b : a));
    if (seen.has(token)) continue;
    seen.add(token);
    out.push({ term, token });
  }
  return out;
}

/**
 * Бугундан (Тошкент санаси) бошлаб `days` кун ичидаги туғилган кун 'MM-DD'лари ва қолган кунлар (соф). Кабиса бўлмаган
 * йилда 02-28 га 02-29 ҳам қўшилади — holiday.birthdayMdTargets (эслатмалар билан бир хил қоида).
 */
function birthdayTargets(todayKey, days) {
  const out = [];
  for (let i = 0; i <= days; i += 1) {
    for (const md of holiday.birthdayMdTargets(todayKey, i).mds) out.push({ md, daysLeft: i });
  }
  return out;
}

/**
 * ♥ танланган маҳсулот арзонлашдими (соф). fav — users/{uid}/favorites ҳужжати (price — сақлаш пайтидаги нарх
 * нусхаси, фақат кўрсатиш учун; rules), item — маҳсулот ҳужжати (null — йўқ). Нарх — product_promo.priceOf (tv —
 * `price`, ulgurji — энг кичик поғона; «−%» белгиси билан бир хил манба, 7-банд). Фақат кўринадиган маҳсулот
 * (`visible(collection, item)`). Қайтаради {oldPrice, newPrice, priceSinceMs?} ёки null.
 */
function favoriteDrop(fav, item, visible) {
  if (!isObj(fav) || !isObj(item) || !visible(fav.collection, item)) return null;
  const oldPrice = Number.isSafeInteger(fav.price) && fav.price > 0 ? fav.price : null;
  const newPrice = promo.priceOf(fav.collection, item);
  if (oldPrice == null || !Number.isSafeInteger(newPrice) || newPrice <= 0 || newPrice >= oldPrice) return null;
  const since = msOf(item.priceSince);
  return { oldPrice, newPrice, ...(since != null ? { priceSinceMs: since } : {}) };
}

// ══════════════════════ ТУМАН ДАЙЖЕСТИ — ИШ ══════════════════════

/**
 * Битта иш (жадвал ва CF тести шуни чақиради). opts: nowMs, log, force (давр тугамаган бўлса ҳам — фақат тест/консол),
 * sources (тест учун; сукут SOURCES). Қайтаради {result: 'ok'|'skip'|'error', reason?, …статистика}.
 *  1) созлама: stage off (ёки ҳужжат йўқ) — ҲЕЧ НАРСА ёзилмайди (ҳолат ҳужжати ҳам);
 *  2) lease (транзакция): бошқа иш давом этаётган бўлса — LEASED; шу давр бажарилган бўлса — DONE;
 *  3) ҳар манба — битта сўров (параллел), хотирада гуруҳлаш;
 *  4) ўзгарган туман ҳужжатлари ёзилади, бўшаганлари ўчирилади (≤ 400 талик пачкалар), мамлакат ҳужжати;
 *  5) ҳолат (хешлар, давр) — ёзишлардан КЕЙИН; lease шу иш ўзиники бўлса бўшатилади.
 */
async function runDistrictDigest(db, admin, opts = {}) {
  const started = Date.now();
  const nowMs = Number.isFinite(opts.nowMs) ? opts.nowMs : Date.now();
  const log = typeof opts.log === 'function' ? opts.log : () => {};
  const sources = Array.isArray(opts.sources) ? opts.sources : SOURCES;
  const FV = admin.firestore.FieldValue;
  const Timestamp = admin.firestore.Timestamp;
  const cfgSnap = await db.collection(SETTINGS_DOC[0]).doc(SETTINGS_DOC[1]).get();
  const cfg = normalizeSettings(cfgSnap.exists ? cfgSnap.data() : null);
  if (cfg.stage === 'off') return { result: 'skip', reason: 'STAGE_OFF' };
  const periodKey = periodKeyOf(nowMs, cfg.periodMinutes);
  const stateRef = db.collection(STATE_DOC[0]).doc(STATE_DOC[1]);
  const runId = `${nowMs}_${crypto.randomBytes(4).toString('hex')}`;
  const lease = await db.runTransaction(async (t) => {
    const s = await t.get(stateRef);
    const st = s.exists ? (s.data() || {}) : {};
    if (!opts.force && st.lastPeriodKey === periodKey && st.lastPeriodMinutes === cfg.periodMinutes) return { ok: false, reason: 'DONE' };
    if ((msOf(st.leaseUntil) || 0) > nowMs) return { ok: false, reason: 'LEASED' };
    t.set(stateRef, { leaseUntil: Timestamp.fromMillis(nowMs + LIMITS.leaseMs), leaseRunId: runId, updatedAt: FV.serverTimestamp() }, { merge: true });
    return { ok: true, hashes: isObj(st.hashes) ? st.hashes : {}, nationalHash: typeof st.nationalHash === 'string' ? st.nationalHash : null };
  });
  if (!lease.ok) return { result: 'skip', reason: lease.reason, periodKey };

  const release = (extra) => db.runTransaction(async (t) => {
    const s = await t.get(stateRef);
    if (!s.exists || (s.data() || {}).leaseRunId !== runId) return false; // бошқа иш олиб қўйган — тегилмайди
    // update — `hashes` харитаси БУТУНЛАЙ алмашади (merge эски туман калитларини қолдирарди).
    t.update(stateRef, { ...extra, leaseUntil: FV.delete(), leaseRunId: FV.delete(), updatedAt: FV.serverTimestamp() });
    return true;
  });

  try {
    const sinceMs = nowMs - WINDOW_MS;
    const capped = [];
    const snaps = await Promise.all(sources.map((src) => db.collection(src.collection)
      .where(src.created.field, '>=', sinceValueOf(src, sinceMs, Timestamp))
      .select(...src.fields).limit(LIMITS.perSource + 1).get()));
    const docsBySource = {};
    sources.forEach((src, i) => {
      let docs = snaps[i].docs;
      if (docs.length > LIMITS.perSource) { capped.push(src.key); docs = docs.slice(0, LIMITS.perSource); }
      // Ойна охири — ҳозир (келажак санаси бўлган ҳужжат — масалан, соат хатоси — санамаймиз).
      docsBySource[src.key] = docs.map((s) => s.data()).filter((d) => {
        const c = msOf(d && d[src.created.field]);
        return c != null && c < nowMs + 1;
      });
    });
    if (capped.length) log({ action: 'dailyDigest', result: 'capped', errorCode: 'DAILY_DIGEST_SOURCE_CAPPED', sources: capped, limit: LIMITS.perSource });
    const grouped = groupByDistrict(docsBySource, sources);
    const plan = planWrites(lease.hashes, grouped.districts);
    const nationalHash = emptyCounts(grouped.national) ? null : hashOf(grouped.national);
    const asOf = Timestamp.fromMillis(nowMs);
    const docOf = (c, extra) => ({ ...extra, schema: SCHEMA, windowHours: WINDOW_HOURS, asOf, news: c.news, opportunities: c.opportunities,
      ...(capped.length ? { capped } : {}) });
    const writes = [];
    for (const id of plan.write) writes.push({ ref: db.collection(DIGEST).doc(id), data: docOf(grouped.districts[id], { districtId: id }) });
    for (const id of plan.del) writes.push({ ref: db.collection(DIGEST).doc(id), del: true });
    const natRef = db.collection(NATIONAL_DOC[0]).doc(NATIONAL_DOC[1]);
    if (nationalHash !== lease.nationalHash) writes.push(nationalHash ? { ref: natRef, data: docOf(grouped.national, { scope: 'national' }) } : { ref: natRef, del: true });
    for (let i = 0; i < writes.length; i += LIMITS.writeChunk) {
      const batch = db.batch();
      for (const w of writes.slice(i, i + LIMITS.writeChunk)) {
        if (w.del) batch.delete(w.ref); else batch.set(w.ref, w.data);
      }
      await batch.commit();
    }
    const stats = { districts: Object.keys(plan.hashes).length, written: plan.write.length, deleted: plan.del.length, sources: grouped.stats };
    // Ҳолат — ёзишлардан КЕЙИН (узилса кейинги иш эски хешлар билан қайта солиштиради — ёзилмагани ёзилади).
    await release({ hashes: plan.hashes, nationalHash: nationalHash || FV.delete(), lastPeriodKey: periodKey, lastPeriodMinutes: cfg.periodMinutes,
      lastRunAt: asOf, lastStats: { districts: stats.districts, written: stats.written, deleted: stats.deleted, writes: writes.length } });
    return { result: 'ok', periodKey, stage: cfg.stage, writes: writes.length, ...stats, durationMs: Date.now() - started };
  } catch (e) {
    await release({}).catch(() => {});
    log({ action: 'dailyDigest', result: 'error', errorCode: 'DAILY_DIGEST_FAILED', message: String((e && e.message) || e).slice(0, 300) });
    return { result: 'error', errorCode: 'DAILY_DIGEST_FAILED', periodKey };
  }
}

// ══════════════════════ ШАХСИЙ ҚИСМ — callable ══════════════════════

const MSG = Object.freeze({
  UNAUTHENTICATED: ['Илтимос, телефон рақамингиз билан киринг.', 'Iltimos, telefon raqamingiz bilan kiring.', 'Пожалуйста, войдите по номеру телефона.'],
  INVALID_REQUEST: ['Маълумот нотўғри.', "Ma'lumot notöğri.", 'Неверные данные.'],
  INTERNAL: ['Маълумотни олиб бўлмади. Қайта уриниб кўринг.', "Ma'lumotni olib bölmadi. Qayta urinib köring.", 'Не удалось получить данные. Попробуйте ещё раз.'],
});
const messagesOf = (code) => { const m = MSG[code] || MSG.INTERNAL; return { uz_Cyrl: m[0], uz_Latn: m[1], ru: m[2] }; };

/** ♥ танланганлардан нархи солиштириладиган коллекциялар (product_promo.priceOf — бутун сўм нарх). */
const FAVORITE_PRICE_COLLECTIONS = Object.freeze(['tv_shop_items', 'wholesale_products']);
/** Иккала коллекцияда оммага кўринадиган ҳолат — `status == 'active'` (rules: wholesale_products read; shop_stats). */
const itemVisible = (collection, item) => FAVORITE_PRICE_COLLECTIONS.includes(collection) && isObj(item) && item.status === 'active';
const FAVORITE_ITEM_FIELDS = Object.freeze(['status', 'price', 'priceTiers', 'priceSince']);
/**
 * Жўнатмалар: ORDER ҳолати (core/logistics.js deriveOrderStatus — ҳар ўзгаришдан кейин recomputeOrderStatus ёзади).
 * Дайжестда фақат ҳали тугамаганлари (closed/cancelled/empty — йўқ).
 */
const PARCEL_ACTIVE = Object.freeze(['awaiting_payment', 'ready', 'in_transit', 'delivered', 'disputed', 'problem']);
const placeOf = (p) => {
  const x = isObj(p) ? p : {};
  const ok = (v) => (typeof v === 'string' && DISTRICT_RE.test(v) ? v : null);
  return { regionId: ok(x.regionId), districtId: ok(x.districtId) }; // манзил матни/координата — ЙЎҚ (40-банд)
};

/** Жўнатма қатори (соф): ORDER ҳужжатидан фақат ҳолат ва туман/вилоят id (телефон, исм, манзил — йўқ). */
function parcelRowOf(id, o, role) {
  const x = isObj(o) ? o : {};
  if (!PARCEL_ACTIVE.includes(x.status)) return null;
  return { orderId: id, role, status: x.status, from: placeOf(x.origin), to: placeOf(x.destination) };
}

function attachDailyDigest(exportsObj, deps) {
  const { functions, db, admin, callerPhone, canonicalUid } = deps;
  const HttpsError = functions.https.HttpsError;
  const now = () => (deps.nowMs ? deps.nowMs() : Date.now());
  const fail = (status, code, extra = {}) => new HttpsError(status, messagesOf(code).uz_Cyrl, { code, messages: messagesOf(code), ...extra });
  const log = (o) => console.log(JSON.stringify({ module: MODULE, ...o }));
  const tail = (p) => String(p || '').slice(-4);
  const Timestamp = admin.firestore.Timestamp;

  // Созлама кэши (instance'да 60 с): ҳар чақирувда ўқиш йўқ (37-банд). Жадвал ҳар ишда янгидан ўқийди.
  let cfgCache = null;
  async function settings() {
    const t = now();
    if (cfgCache && t - cfgCache.at < 60000) return cfgCache.cfg;
    const s = await db.collection(SETTINGS_DOC[0]).doc(SETTINGS_DOC[1]).get();
    cfgCache = { at: t, cfg: normalizeSettings(s.exists ? s.data() : null) };
    return cfgCache.cfg;
  }

  /** Фойдаланувчи ҳужжати: канон (998…) бўлса — у, йўқ бўлса — эски 9 хонали (кетма-кет: одатда 1 ўқиш). */
  async function userDocOf(key) {
    for (const id of [key, key.slice(3)]) {
      const s = await db.collection('users').doc(id).get();
      if (s.exists) return { id: s.id, data: s.data() || {} };
    }
    return null;
  }

  exportsObj.dailyDigestHourly = functions.runWith(fnCaps.scheduler({ timeoutSeconds: 300 }))
    .pubsub.schedule(SCHEDULE).timeZone('Asia/Tashkent')
    .onRun(async () => {
      const out = await runDistrictDigest(db, admin, { nowMs: now(), log });
      log({ action: 'dailyDigestHourly', ...out });
      return null;
    });

  /**
   * getMyDigest({ terms?: string[] }) → 1-бўлим «Сизни кутаётганлар» (фақат чақирувчиники).
   * Ўқишлар (37-банд; илова натижани ~1 соат кэшлайди): созлама (кэш) + users 1 + ♥ ≤3 + маҳсулот ≤3 + қидирув ≤3
   * (count) + кўришлар 1 + жўнатмалар ≤ 2+2 + туғилган кун ≥1 — одатда 6–10, энг кўпи ~17.
   */
  exportsObj.getMyDigest = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    if (!context || !context.auth) throw fail('unauthenticated', 'UNAUTHENTICATED');
    const key = personKeyOf(canonicalUid(callerPhone(context) || ''));
    if (!key) throw fail('unauthenticated', 'UNAUTHENTICATED'); // аноним (телефонсиз) сессия — шахсий маълумот йўқ
    const d = isObj(data) ? data : {};
    if (d.terms !== undefined && !Array.isArray(d.terms)) throw fail('invalid-argument', 'INVALID_REQUEST', { errors: ['terms'] });
    const terms = sanitizeTerms(d.terms);
    try {
      const cfg = await settings();
      const user = await userDocOf(key);
      const districtId = user && typeof user.data.districtId === 'string' ? user.data.districtId : '';
      if (!user || !stageAllows(cfg, key, districtId)) {
        log({ action: 'getMyDigest', result: 'disabled', userId: tail(key), stage: cfg.stage });
        return { ok: true, enabled: false };
      }
      const nowMs = now();
      const day = holiday.dateKeyOf(nowMs);
      const since = Timestamp.fromMillis(nowMs - WINDOW_MS);
      const uref = db.collection('users').doc(user.id);

      const favP = (async () => {
        const favs = (await uref.collection('favorites').orderBy('addedAt', 'desc').limit(LIMITS.favorites).get()).docs
          .map((s) => s.data() || {}).filter((f) => FAVORITE_PRICE_COLLECTIONS.includes(f.collection) && typeof f.itemId === 'string'
            && ID_RE.test(f.itemId) && Number.isSafeInteger(f.price) && f.price > 0);
        if (!favs.length) return [];
        const snaps = await db.getAll(...favs.map((f) => db.collection(f.collection).doc(f.itemId)), { fieldMask: [...FAVORITE_ITEM_FIELDS] });
        const out = [];
        favs.forEach((f, i) => {
          const drop = favoriteDrop(f, snaps[i].exists ? snaps[i].data() : null, itemVisible);
          if (drop) out.push({ collection: f.collection, itemId: f.itemId, ...drop });
        });
        return out;
      })();
      const searchP = Promise.all(terms.map(async (t) => {
        const c = await db.collection('tv_shop_items').where('status', '==', 'active').where('searchTokens', 'array-contains', t.token)
          .where('createdAt', '>=', since).count().get();
        return { term: t.term, count: c.data().count };
      })).then((rows) => rows.filter((r) => r.count > 0));
      const viewsP = db.collection('shop_stats').doc(`${key}_${day.replace(/-/g, '')}`).get().then((s) => {
        if (!s.exists) return null;
        const x = s.data() || {};
        const n = (v) => (Number.isSafeInteger(v) && v > 0 ? v : 0);
        const v = { shop: n(x.shopViews), product: n(x.productViews) };
        return v.shop || v.product ? { today: v } : null;
      });
      const ordersCol = db.collection('logistics_orders');
      const sentP = ordersCol.where('ownerId', '==', key).orderBy('createdAt', 'desc').limit(LIMITS.parcels).get()
        .then((q) => q.docs.map((s) => parcelRowOf(s.id, s.data(), 'sent')).filter(Boolean));
      const incomingP = ordersCol.where('recipient.phone', '==', key).orderBy('createdAt', 'desc').limit(LIMITS.parcels).get()
        .then((q) => q.docs.filter((s) => (s.data() || {}).ownerId !== key).map((s) => parcelRowOf(s.id, s.data(), 'incoming')).filter(Boolean));
      const targets = birthdayTargets(day, cfg.birthdayDays);
      const leftOf = new Map();
      for (const t of targets) if (!leftOf.has(t.md)) leftOf.set(t.md, t.daysLeft);
      const bdP = db.collection(holiday.BD_INDEX).where('ownerId', '==', user.id).where('md', 'in', [...leftOf.keys()]).limit(10).get()
        .then((q) => q.docs.map((s) => ({ personId: String((s.data() || {}).personId || ''), daysLeft: leftOf.get((s.data() || {}).md) }))
          .filter((x) => x.personId && Number.isInteger(x.daysLeft)).sort((a, b) => a.daysLeft - b.daysLeft || cmpStr(a.personId, b.personId)));

      const [favoriteDrops, searches, views, sent, incoming, birthdays] = await Promise.all([favP, searchP, viewsP, sentP, incomingP, bdP]);
      const out = {
        ok: true, enabled: true, schema: SCHEMA, day, districtId: districtId || null,
        waiting: { favoriteDrops, searches, views, parcels: [...sent, ...incoming], birthdays },
        prices: { groupIds: cfg.priceGroupIds },
      };
      log({ action: 'getMyDigest', result: 'ok', userId: tail(key), terms: terms.length, rows: favoriteDrops.length + searches.length
        + (views ? 1 : 0) + sent.length + incoming.length + birthdays.length, duration: Date.now() - started });
      return out;
    } catch (e) {
      if (e instanceof HttpsError) throw e;
      log({ action: 'getMyDigest', result: 'error', errorCode: 'DIGEST_FAILED', userId: tail(key), message: String((e && e.message) || e).slice(0, 200) });
      throw fail('internal', 'INTERNAL');
    }
  });

  return { runDistrictDigest: (o) => runDistrictDigest(db, admin, { log, ...o }) };
}

module.exports = {
  MODULE, SETTINGS_DOC, DIGEST, NATIONAL_DOC, STATE_DOC, SCHEMA, WINDOW_HOURS, SCHEDULE, LIMITS, SOURCES,
  FAVORITE_PRICE_COLLECTIONS, PARCEL_ACTIVE,
  normalizeSettings, periodKeyOf, sinceValueOf, groupByDistrict, hashOf, planWrites, sanitizeTerms, birthdayTargets,
  favoriteDrop, parcelRowOf, msOf, messagesOf, runDistrictDigest, attachDailyDigest,
};
