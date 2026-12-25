/**
 * «AVA оилавий тармоғи» S5 — 9–10-босқичлар: робот эслатмалари (туғилган кунлар + маросимлар) ва муаллифга тасдиқ хулосаси
 * (спец S5 §9; эга жавоблари 2026-12-24 §17а-7/8/9/10/11 ва §17б — CONFIRMED).
 *
 * `familyRobot` — `fnCaps.schedule(…, '*\/15 0-11,19-21 * * *')`, Asia/Tashkent:
 *   A. Режа (00:00…11:59): `holiday_birthday_index` + `holiday_self_birthday_index` `md in M` (M ≤ 10 қиймат) → тугун →
 *      компонент (ҳамма фойдаланувчи СКАНЛАНМАЙДИ) → `birthdayAudience`; маросимлар `family_messages status==active,
 *      remind==true, eventDay in [d0,d1,d3]` → фаол олувчилар. Ҳар R учун `family_robot_daily/{date}_{uid}` (бирлаштирилади).
 *      Маркер `family_robot_marks/{date}_{c|m}_{id}` — компонент/хабар кунига бир марта (қайта ишлаш хавфсиз: калит бўйича).
 *   B. Push (pushHour 09:00…11:59, режа тугагач): `pending → sent` транзакцияда (аввал белги), маросим бандлари қайта
 *      текширилади (бекор/сана ўзгарган — ташланади); одамга кунига БИТТА push (туғилган кун + маросим бир карточкада).
 *   C. Хулоса (19:30…21:59): `family_confirm_digest` `day==today && state==pending` → муаллифга кунига БИТТА хабар (§17б).
 * Супермаркет D-5 «саватча» эслатмаси (holiday.js runBirthdayReminders) — `robotBirthdays == public` ва
 * `replaceHolidayBirthdayPush` бўлса роботга қўшилади (банд `basket:true`, алоҳида push йўқ — эга §17а-9).
 * Илова очилганда робот хабари (кунига бир марта, in-app — эга §17а-8) — `getMyDigest.family` (daily_digest.js) шу ҳужжатдан.
 * AI йўқ; табрик автоматик юборилмайди (C14). Эски кун ҳужжатлари `expireAt` бўйича кодда тозаланади (≤ 200/тик).
 */
'use strict';

const kinship = require('./tree_kinship');
const holiday = require('./holiday');
const C = require('./family_config');
const i18n = require('./notif_i18n');
const { MSG, REC, CONF, JOBS, SENDS, whenText } = require('./family_messages');

const DAILY = 'family_robot_daily';
const RUNS = 'family_robot_runs';
const MARKS = 'family_robot_marks';
const SCHEDULE = '*/15 0-11,19-21 * * *';
const TICK_BUDGET_MS = 420 * 1000;
const BD_PAGE = 300;
const CER_PAGE = 100;
const PUSH_PAGE = 200;
const KEEP_DAYS = 3;
const BD_DAYS = Object.freeze([0, 1, 3, 7]);
const MARK_LEASE_MS = 9 * 60 * 1000;
/** M4 (REVIEW_pre_C 2026-12-25): битта оила (компонент/маросим) хатоси бутун тикни тўхтатмасин — шунча уринишдан кейин
 *  ўша куни ташланади (маркер `done`, `gaveUp:true`); қайта уриниш — режа охиридаги `retry` фазасида. */
const ITEM_MAX_ATTEMPTS = 3;
const RETRY_PAGE = 50;
const MD_IN_MAX = 30;
const CLEAN_PAGE = 200;
const CLEAN_MAX_PAGES = 10;

const firstName = (s) => String(s || '').trim().split(/\s+/)[0].slice(0, 40);

/** Банд калити бўйича бирлаштириш (соф): мавжуд + янги → items, push бор-йўқлиги. */
function mergeItems(cur, add) {
  const byKey = new Map((cur || []).map((x) => [x.key, x]));
  for (const it of add) {
    const old = byKey.get(it.key);
    byKey.set(it.key, old ? { ...old, ...it, push: !!(old.push || it.push), basket: !!(old.basket || it.basket) } : it);
  }
  const items = [...byKey.values()].sort((a, b) => (a.daysLeft - b.daysLeft) || (a.key < b.key ? -1 : a.key > b.key ? 1 : 0));
  return { items, anyPush: items.some((x) => x.push) };
}

/** Push матни (соф): битта туғилган кун · бир нечта · битта маросим (таъзия — хотиржам) · аралаш. */
function robotPushText(items, lang) {
  const push = items.filter((x) => x.push);
  const bds = push.filter((x) => x.k === 'bd');
  const cers = push.filter((x) => x.k === 'cer');
  if (bds.length === 1 && !cers.length) {
    const b = bds[0];
    return b.daysLeft === 0 ? i18n.render('family_robot_bd_today', lang, { name: b.name })
      : i18n.render('family_robot_bd_one', lang, { name: b.name, days: b.daysLeft });
  }
  if (bds.length > 1 && !cers.length) {
    return i18n.render('family_robot_bd_many', lang, { names: bds.map((b) => b.name).filter(Boolean).slice(0, 5).join(', ') });
  }
  if (cers.length === 1 && !bds.length) {
    const c = cers[0];
    const title = c.title || i18n.fragment(`family_type_${c.type}`, lang) || i18n.fragment('family_type_other', lang);
    const when = whenText({ eventAtMs: c.eventAtMs, timeKnown: c.timeKnown, place: { text: c.placeText } });
    return i18n.render(c.calm ? 'family_robot_cer_calm' : 'family_robot_cer', lang, { title, when });
  }
  return i18n.render('family_robot_mix', lang, { n: push.length });
}

function attachFamilyRobot(exportsObj, deps) {
  const { functions, db, admin, fnCaps, treeCore, canonicalUid, notifyUserInApp, cfgApi } = deps;
  const FV = admin.firestore.FieldValue;
  const TS = admin.firestore.Timestamp;
  const DOC_ID = admin.firestore.FieldPath.documentId();
  const now = () => (deps.nowMs ? deps.nowMs() : Date.now());
  const log = (o) => console.log(JSON.stringify({ module: 'family_robot', ...o }));
  const expireAtOf = (today) => TS.fromMillis(holiday.startOfKeyMs(holiday.addDays(today, KEEP_DAYS)));

  /** Супермаркет туғилган кун байрами (D-5) — роботга қўшиладими ва неча кун олдин. */
  async function basketDaysOf(cfg) {
    if (cfg.stages.robotBirthdays !== 'public' || !cfg.replaceHolidayBirthdayPush) return null;
    const q = await db.collection(holiday.OCCASIONS).where('kind', '==', 'birthday').limit(1).get();
    if (q.empty) return null;
    const occ = q.docs[0].data() || {};
    if (occ.stage === 'off') return null;
    return holiday.remindDaysOf(occ);
  }

  /** Босқич (internal/pilot) учун рухсат этилган uid'лар; pilot — туман `users` getAll (fieldMask). */
  async function allowedUids(cfg, key, uids) {
    const stage = cfg.stages[key];
    if (stage === 'off') return new Set();
    if (stage === 'public') return new Set(uids);
    const out = new Set(uids.filter((u) => cfg.internalPhones.includes(u)));
    if (stage === 'pilot' && cfg.pilotDistrictIds.length) {
      const rest = uids.filter((u) => !out.has(u));
      for (let i = 0; i < rest.length; i += 100) {
        const part = rest.slice(i, i + 100);
        const snaps = await db.getAll(...part.map((u) => db.collection('users').doc(u)), { fieldMask: ['districtId'] });
        snaps.forEach((s, j) => { if (s.exists && cfg.pilotDistrictIds.includes(String((s.data() || {}).districtId || ''))) out.add(part[j]); });
      }
    }
    return out;
  }

  /** Маркер: кунига бир марта (done) ёки ўтган ижара / хато (`failed`, уриниш < чегара) — давом. → true (ишлаш керак) | false.
   *  [kind] 'c'|'m', [target] — компонент/хабар id (retry фазаси учун). Уринишлар сони сақланади. */
  async function claimMark(id, today, kind, target) {
    const ref = db.collection(MARKS).doc(id);
    return db.runTransaction(async (t) => {
      const s = await t.get(ref);
      const m = s.exists ? (s.data() || {}) : null;
      if (m && m.state === 'done') return false;
      const lu = m && m.leaseUntil && typeof m.leaseUntil.toMillis === 'function' ? m.leaseUntil.toMillis() : 0;
      if (m && m.state === 'running' && lu > now()) return false;
      const attempts = m && Number.isInteger(m.attempts) ? m.attempts : 0;
      t.set(ref, { state: 'running', date: today, kind, target, attempts,
        leaseUntil: TS.fromMillis(now() + MARK_LEASE_MS), expireAt: expireAtOf(today) });
      return true;
    });
  }
  const doneMark = (id) => db.collection(MARKS).doc(id).update({ state: 'done', doneAt: FV.serverTimestamp() });
  /** Хато: уриниш +1; чегарага етса — `done` + `gaveUp` (ўша куни бошқа уринилмайди). Логда — фақат id ва код. */
  async function failMark(id, kind, err, stat) {
    const ref = db.collection(MARKS).doc(id);
    let gaveUp = false;
    try {
      await db.runTransaction(async (t) => {
        const s = await t.get(ref);
        const m = s.exists ? (s.data() || {}) : {};
        const attempts = (Number.isInteger(m.attempts) ? m.attempts : 0) + 1;
        gaveUp = attempts >= ITEM_MAX_ATTEMPTS;
        t.set(ref, { state: gaveUp ? 'done' : 'failed', attempts, errorCode: 'FAMILY_ROBOT_ITEM_FAILED', ...(gaveUp ? { gaveUp: true } : {}),
          failedAt: FV.serverTimestamp() }, { merge: true });
      });
    } catch (e) { /* маркер ёзилмади — ижара тугагач қайта уринилади */ }
    stat.failed += 1;
    log({ action: 'robotItem', result: gaveUp ? 'gave_up' : 'error', errorCode: 'FAMILY_ROBOT_ITEM_FAILED', kind, markId: id,
      msg: String((err && err.message) || err).slice(0, 160) });
  }
  /** Бир бандни изоляция билан ишлаш (M4): хато — failMark, тик давом этади. */
  async function isolated(markId, kind, stat, fn) {
    try {
      await fn();
    } catch (e) {
      await failMark(markId, kind, e, stat);
    }
  }

  /** R бўйича бандларни кун ҳужжатига бирлаштириш (транзакция; юборилгандан кейин push ҳолати ўзгармайди). */
  async function mergeDaily(today, uid, add, stat) {
    const ref = db.collection(DAILY).doc(`${today}_${uid}`);
    await db.runTransaction(async (t) => {
      const s = await t.get(ref);
      const cur = s.exists ? (s.data() || {}) : null;
      const { items, anyPush } = mergeItems(cur ? cur.items : [], add);
      let pushState = cur ? cur.pushState : null;
      if (pushState !== 'sent') pushState = anyPush ? 'pending' : (pushState || 'skipped');
      t.set(ref, { uid, date: today, items, pushState, expireAt: expireAtOf(today), updatedAt: FV.serverTimestamp() });
    });
    stat.daily += 1;
  }

  /** Бир компонент: туғилган кунлар → аудитория → R бандлари. Ўқиш: кеш нусха (≤ 4) + settings/users getAll. */
  async function processComponent(cid, today, ctx, stat) {
    const markId = `${today}_c_${cid}`;
    if (!(await claimMark(markId, today, 'c', cid))) return;
    await isolated(markId, 'c', stat, () => componentBody(cid, markId, today, ctx, stat));
  }
  async function componentBody(cid, markId, today, ctx, stat) {
    const v = await treeCore.loadComponentView(cid, {});
    const G = kinship.buildGraph(v.nodes || [], null);
    const perR = new Map(); // uid → [{P, d, nodeId}]
    for (const [P, n] of G.nodes) {
      // Тўлиқ сана (фақат йил — йўқ, §9.1); MM-DD — Тошкент бўйича (holiday индекси билан бир хил қоида).
      if (n.deceased || n.placeholder || n.birthMs == null) continue;
      const days = ctx.mdDays.get(holiday.mdOfBirth(n.birthMs));
      if (!days) continue;
      const aud = kinship.birthdayAudience(G, P, 4);
      for (const d of days) {
        for (const r of aud) {
          const uid = canonicalUid(String(r.uid));
          if (!uid) continue;
          if (!perR.has(uid)) perR.set(uid, { nodeId: r.nodeId, list: [] });
          perR.get(uid).list.push({ P, d });
        }
      }
    }
    if (perR.size) {
      const uids = [...perR.keys()];
      const [okSet, sets] = await Promise.all([allowedUids(ctx.cfg, 'robotBirthdays', uids), cfgApi.userSettingsMany(uids)]);
      for (const uid of uids) {
        if (!okSet.has(uid)) continue;
        const R = perR.get(uid);
        const user = sets.get(uid);
        const rowsR = kinship.kinshipFrom(G, R.nodeId);
        const items = [];
        for (const { P, d } of R.list) {
          const row = rowsR.get(P);
          if (!row) continue;
          const pinned = user.pinnedNodeIds.includes(P);
          const level = C.levelOf(row);
          const n = G.nodes.get(P);
          const base = { k: 'bd', key: `bd_${P}`, nodeId: P, name: firstName(n.name), code: row.code, daysLeft: d };
          const target = holiday.addDays(today, d);
          const by = Number(holiday.dateKeyOf(n.birthMs).slice(0, 4));
          if (by && by > 1800) base.turning = Number(target.slice(0, 4)) - by;
          const dec = C.birthdayDecision({ level, pinned, daysLeft: d, cfg: ctx.cfg, user });
          if (dec) items.push({ ...base, level: dec.level, push: dec.push });
          if (ctx.basketDays != null && d === ctx.basketDays) {
            const lv = pinned ? 1 : level;
            const push = lv <= 3 && user.bdMode !== 'off' && !(user.bdMode === 'close' && lv > ctx.cfg.closeMaxLevel);
            items.push({ ...base, level: lv, push, basket: true });
          }
        }
        if (items.length) await mergeDaily(today, uid, items, stat);
      }
    }
    await doneMark(markId);
    stat.components += 1;
  }

  /** Бир маросим: фаол олувчиларга 3/1/0 (даражага қарамай, эга §17а-11); таъзия — `calm` (эга §17а-10). */
  async function processCeremony(doc, today, ctx, stat) {
    const m = doc.data() || {};
    const markId = `${today}_m_${doc.id}`;
    const daysLeft = holiday.daysBetween(today, m.eventDay);
    if (!ctx.cfg.ceremonyOffsets.includes(daysLeft)) return;
    if (!(await claimMark(markId, today, 'm', doc.id))) return;
    await isolated(markId, 'm', stat, () => ceremonyBody(doc, m, markId, today, daysLeft, ctx, stat));
  }
  async function ceremonyBody(doc, m, markId, today, daysLeft, ctx, stat) {
    let cursor = null;
    for (;;) {
      let q = db.collection(REC).where('messageId', '==', doc.id).where('active', '==', true).orderBy(DOC_ID).limit(PUSH_PAGE);
      if (cursor) q = q.startAfter(cursor);
      const snap = await q.get();
      if (snap.empty) break;
      cursor = snap.docs[snap.docs.length - 1].id;
      const recs = snap.docs.map((s) => s.data() || {}).filter((r) => r.role !== 'author' && r.uid);
      const uids = recs.map((r) => r.uid);
      const [okSet, sets] = await Promise.all([allowedUids(ctx.cfg, 'robotCeremonies', uids), cfgApi.userSettingsMany(uids)]);
      for (const r of recs) {
        if (!okSet.has(r.uid)) continue;
        const dec = C.ceremonyDecision({ daysLeft, cfg: ctx.cfg, user: sets.get(r.uid) });
        if (!dec) continue;
        await mergeDaily(today, r.uid, [{
          k: 'cer', key: `cer_${doc.id}`, messageId: doc.id, type: m.type, title: String(m.title || '').slice(0, 60),
          eventAtMs: m.eventAt && typeof m.eventAt.toMillis === 'function' ? m.eventAt.toMillis() : null, timeKnown: m.timeKnown === true,
          placeText: m.place && m.place.text ? String(m.place.text).slice(0, 60) : '', eventDay: m.eventDay, daysLeft,
          calm: C.CALM_TYPES.has(m.type), push: dec.push,
        }], stat);
      }
      if (snap.size < PUSH_PAGE) break;
    }
    await doneMark(markId);
    stat.ceremonies += 1;
  }

  /** A. Режа. Курсор саҳифа ишланганидан КЕЙИН ёзилади (маркерлар қайта ишлашни хавфсиз қилади). */
  async function plan(today, cfg, t0, stat) {
    const runRef = db.collection(RUNS).doc(today);
    const run = (await runRef.get()).data() || {};
    if (run.planDone === true) return true;
    const bdOn = cfg.stages.robotBirthdays !== 'off';
    const cerOn = cfg.stages.robotCeremonies !== 'off';
    const basketDays = bdOn ? await basketDaysOf(cfg) : null;
    const mdDays = new Map();
    if (bdOn) {
      // L4: режа кунлари — админ созлаган `levelOffsets` (0…30) бирлашмаси (сукут 0/1/3/7 ҳам); `md in` ≤ 30 қиймат —
      // ошса энг яқин кунлар олинади ва лог (жимгина йўқолмасин).
      const cfgDays = Object.values(cfg.levelOffsets || {}).flat().filter((d) => Number.isInteger(d) && d >= 0 && d <= 30);
      const days = [...new Set([...BD_DAYS, ...cfgDays, ...(basketDays != null ? [basketDays] : [])])].sort((a, b) => a - b);
      for (const d of days) {
        const mds = holiday.birthdayMdTargets(today, d).mds;
        if (mds.some((md) => !mdDays.has(md)) && mdDays.size + mds.length > MD_IN_MAX) {
          log({ action: 'robotPlan', result: 'truncated', errorCode: 'FAMILY_ROBOT_OFFSETS_TRUNCATED', fromDay: d });
          break;
        }
        for (const md of mds) {
          if (!mdDays.has(md)) mdDays.set(md, []);
          if (!mdDays.get(md).includes(d)) mdDays.get(md).push(d);
        }
      }
    }
    const ctx = { cfg, mdDays, basketDays };
    const indexes = [holiday.BD_INDEX, holiday.SELF_BD_INDEX];
    let phase = run.phase || (bdOn ? 'bd0' : 'cer');
    let cursor = run.cursor || null;
    // L1: туғилган кунлар режа ўртасида ўчирилса — `md in []` хатоси ўрнига маросимларга ўтилади.
    if (!bdOn && (phase === 'bd0' || phase === 'bd1')) { phase = 'cer'; cursor = null; }
    const seen = new Set();
    while (Date.now() - t0 < TICK_BUDGET_MS) {
      if (phase === 'bd0' || phase === 'bd1') {
        const col = indexes[phase === 'bd0' ? 0 : 1];
        let q = db.collection(col).where('md', 'in', [...mdDays.keys()]).orderBy(DOC_ID).limit(BD_PAGE);
        if (cursor) q = q.startAfter(cursor);
        const snap = await q.get();
        const pids = [...new Set(snap.docs.map((s) => String((s.data() || {}).personId || '')).filter(Boolean))];
        const cids = new Set();
        for (let i = 0; i < pids.length; i += 100) {
          const part = pids.slice(i, i + 100);
          const ps = await db.getAll(...part.map((id) => db.collection('tree_persons').doc(id)), { fieldMask: ['componentId'] });
          for (const p of ps) if (p.exists && (p.data() || {}).componentId) cids.add(String(p.data().componentId));
        }
        for (const cid of cids) {
          if (seen.has(cid)) continue;
          seen.add(cid);
          await processComponent(cid, today, ctx, stat);
        }
        stat.indexRows += snap.size;
        if (snap.size < BD_PAGE) { phase = phase === 'bd0' ? 'bd1' : 'cer'; cursor = null; } else cursor = snap.docs[snap.docs.length - 1].id;
        await runRef.set({ phase, cursor, date: today, expireAt: expireAtOf(today), updatedAt: FV.serverTimestamp() }, { merge: true });
        continue;
      }
      if (phase === 'cer') {
        if (!cerOn) { phase = 'retry'; cursor = null; continue; }
        const days = [...new Set(cfg.ceremonyOffsets)].map((d) => holiday.addDays(today, d)).slice(0, 10);
        let q = db.collection(MSG).where('status', '==', 'active').where('remind', '==', true).where('eventDay', 'in', days)
          .orderBy(DOC_ID).limit(CER_PAGE);
        if (cursor) q = q.startAfter(cursor);
        const snap = await q.get();
        for (const d of snap.docs) await processCeremony(d, today, ctx, stat);
        if (snap.size < CER_PAGE) { phase = 'retry'; cursor = null; } else cursor = snap.docs[snap.docs.length - 1].id;
        await runRef.set({ phase, cursor, date: today, expireAt: expireAtOf(today), updatedAt: FV.serverTimestamp() }, { merge: true });
        continue;
      }
      if (phase === 'retry') {
        // M4: бугун хато берган бандлар (уриниш < чегара) — яна бир марта; ҳар бири ўз маркери билан (кунига ≤ 3 уриниш).
        const snap = await db.collection(MARKS).where('date', '==', today).where('state', '==', 'failed').limit(RETRY_PAGE).get();
        for (const mk of snap.docs) {
          const x = mk.data() || {};
          if (x.kind === 'c' && x.target) {
            if (bdOn) await processComponent(String(x.target), today, ctx, stat);
            else await doneMark(mk.id);
          } else if (x.kind === 'm' && x.target) {
            const md = await db.collection(MSG).doc(String(x.target)).get();
            if (cerOn && md.exists) await processCeremony(md, today, ctx, stat);
            else await doneMark(mk.id);
          } else await doneMark(mk.id);
        }
        phase = 'done';
        continue;
      }
      await runRef.set({ phase: 'done', planDone: true, cursor: null, date: today, expireAt: expireAtOf(today), updatedAt: FV.serverTimestamp() }, { merge: true });
      return true;
    }
    return false;
  }

  /** B. Push: одамга кунига битта. */
  async function pushPhase(today, t0, stat) {
    while (Date.now() - t0 < TICK_BUDGET_MS) {
      const snap = await db.collection(DAILY).where('date', '==', today).where('pushState', '==', 'pending').orderBy(DOC_ID).limit(PUSH_PAGE).get();
      if (snap.empty) return;
      const mids = new Set();
      for (const s of snap.docs) for (const it of (s.data() || {}).items || []) if (it.k === 'cer') mids.add(it.messageId);
      const msgs = new Map();
      const midList = [...mids];
      for (let i = 0; i < midList.length; i += 100) {
        const part = midList.slice(i, i + 100);
        const ms = await db.getAll(...part.map((id) => db.collection(MSG).doc(id)), { fieldMask: ['status', 'eventDay'] });
        ms.forEach((s, j) => msgs.set(part[j], s.exists ? (s.data() || {}) : null));
      }
      const uids = snap.docs.map((s) => (s.data() || {}).uid);
      const us = await db.getAll(...uids.map((u) => db.collection('users').doc(u)), { fieldMask: ['appLang'] });
      const langOf = new Map(us.map((s, i) => [uids[i], s.exists ? (s.data() || {}).appLang : null]));
      for (const s of snap.docs) {
        const res = await db.runTransaction(async (t) => {
          const cur = await t.get(s.ref);
          const d = cur.exists ? (cur.data() || {}) : null;
          if (!d || d.pushState !== 'pending') return null;
          const items = (d.items || []).filter((it) => {
            if (it.k !== 'cer') return true;
            const m = msgs.get(it.messageId);
            return !!m && m.status === 'active' && m.eventDay === it.eventDay;
          });
          const anyPush = items.some((x) => x.push);
          t.update(s.ref, { items, pushState: anyPush ? 'sent' : 'skipped', pushedAt: FV.serverTimestamp() });
          return anyPush ? { uid: d.uid, items } : null;
        });
        if (!res) { stat.skipped += 1; continue; }
        const lang = i18n.normalizeLang(langOf.get(res.uid));
        const txt = robotPushText(res.items, lang);
        try {
          await notifyUserInApp({
            userId: res.uid, title: txt.title, body: txt.body, category: 'info', source: 'family_robot', dataType: 'family_robot',
            screen: 'relatives', tab: 'robot', newsDocId: `family_robot_${res.uid}`, extraData: { date: today },
          });
          stat.pushed += 1;
        } catch (e) {
          stat.skipped += 1;
          log({ action: 'robotPush', result: 'notify_error', errorCode: 'FAMILY_ROBOT_NOTIFY_FAILED', user: String(res.uid).slice(-4) });
        }
      }
      if (snap.size < PUSH_PAGE) return;
    }
  }

  /** C. Муаллифга тасдиқ хулосаси (кунига битта; ҳар тасдиқ учун алоҳида push ЙЎҚ — эга §17б). */
  async function summaryPhase(today, t0, stat) {
    while (Date.now() - t0 < TICK_BUDGET_MS) {
      const snap = await db.collection(CONF).where('day', '==', today).where('state', '==', 'pending').orderBy(DOC_ID).limit(PUSH_PAGE).get();
      if (snap.empty) return;
      const uids = snap.docs.map((s) => (s.data() || {}).uid);
      const us = await db.getAll(...uids.map((u) => db.collection('users').doc(u)), { fieldMask: ['appLang'] });
      const langOf = new Map(us.map((s, i) => [uids[i], s.exists ? (s.data() || {}).appLang : null]));
      for (const s of snap.docs) {
        const d = await db.runTransaction(async (t) => {
          const cur = await t.get(s.ref);
          const x = cur.exists ? (cur.data() || {}) : null;
          if (!x || x.state !== 'pending') return null;
          t.update(s.ref, { state: 'sent', sentAt: FV.serverTimestamp(), expireAt: expireAtOf(today) });
          return x;
        });
        if (!d) continue;
        const lang = i18n.normalizeLang(langOf.get(d.uid));
        const entries = Object.entries(d.msgs || {});
        const first = entries.length ? entries[0][1] : {};
        const title = entries.length === 1
          ? (first.title || i18n.fragment(`family_type_${first.type}`, lang) || i18n.fragment('family_type_other', lang))
          : entries.map(([, v]) => v.title || i18n.fragment(`family_type_${v.type}`, lang)).filter(Boolean).slice(0, 3).join(', ');
        const txt = i18n.render('family_confirm_summary', lang, { n: Number(d.total) || 0, title });
        try {
          await notifyUserInApp({
            userId: d.uid, title: txt.title, body: txt.body, category: 'info', source: 'family_confirm', dataType: 'family_message',
            screen: 'relatives', tab: 'messages', newsDocId: `family_confirm_${d.uid}`,
            extraData: entries.length === 1 ? { messageId: entries[0][0], kind: 'confirm_summary' } : { kind: 'confirm_summary' },
          });
          stat.summaries += 1;
        } catch (e) {
          log({ action: 'confirmSummary', result: 'notify_error', errorCode: 'FAMILY_ROBOT_NOTIFY_FAILED', user: String(d.uid).slice(-4) });
        }
      }
      if (snap.size < PUSH_PAGE) return;
    }
  }

  /** Эски ҳужжатлар (`expireAt` < ҳозир): DAILY, MARKS, RUNS + тасдиқ хулосаси (CONF) ва тугаган тарқатиш ишлари (JOBS) —
   *  L2/L3: саҳифалаб, коллекция бошига тикда ≤ CLEAN_MAX_PAGES × 200 (вақт бюджети ичида). */
  async function cleanup(stat, t0) {
    for (const col of [DAILY, MARKS, RUNS, CONF, JOBS, SENDS]) {
      for (let page = 0; page < CLEAN_MAX_PAGES && Date.now() - t0 < TICK_BUDGET_MS; page++) {
        const q = await db.collection(col).where('expireAt', '<', TS.fromMillis(now())).limit(CLEAN_PAGE).get();
        if (q.empty) break;
        const b = db.batch();
        q.docs.forEach((d) => b.delete(d.ref));
        await b.commit();
        stat.cleaned += q.size;
        if (q.size < CLEAN_PAGE) break;
      }
    }
  }

  async function runFamilyRobot() {
    const t0 = Date.now();
    const nowMs = now();
    const cfg = await cfgApi.loadSettings();
    const stat = { components: 0, ceremonies: 0, daily: 0, indexRows: 0, pushed: 0, skipped: 0, summaries: 0, cleaned: 0, failed: 0 };
    const robotOn = cfg.stages.robotBirthdays !== 'off' || cfg.stages.robotCeremonies !== 'off';
    const msgOn = cfg.stages.messages !== 'off';
    if (!robotOn && !msgOn) return { reason: 'OFF' };
    const today = C.dayKeyOf(nowMs);
    let planDone = null;
    if (robotOn && C.minuteOfDay(nowMs) < 12 * 60) {
      planDone = await plan(today, cfg, t0, stat);
      if (planDone && C.inRobotPushWindow(nowMs, cfg)) await pushPhase(today, t0, stat);
    }
    if (msgOn && C.inSummaryWindow(nowMs, cfg)) await summaryPhase(today, t0, stat);
    await cleanup(stat, t0);
    if (stat.components || stat.ceremonies || stat.pushed || stat.summaries || stat.cleaned || stat.failed) {
      log({ action: 'familyRobot', result: 'ok', date: today, planDone, ...stat, duration: Date.now() - t0 });
    }
    return { date: today, planDone, ...stat };
  }

  exportsObj.familyRobot = fnCaps.schedule(functions.runWith(fnCaps.scheduler({ timeoutSeconds: 540 })).pubsub, SCHEDULE)
    .timeZone('Asia/Tashkent')
    .onRun(() => runFamilyRobot());

  return { runFamilyRobot };
}

/** «Бугун AVA'да» / илова очилганда робот хабари (daily_digest.getMyDigest): 1 ўқиш. → null | {date, items}. */
async function familyDigestFor(db, uid, nowMs) {
  const today = C.dayKeyOf(nowMs);
  const s = await db.collection(DAILY).doc(`${today}_${uid}`).get();
  if (!s.exists) return null;
  const d = s.data() || {};
  const items = Array.isArray(d.items) ? d.items.map((it) => {
    const o = { ...it };
    delete o.eventDay;
    return o;
  }) : [];
  return items.length ? { date: today, items } : null;
}

module.exports = { attachFamilyRobot, familyDigestFor, mergeItems, robotPushText, DAILY, RUNS, MARKS, SCHEDULE, BD_DAYS };
