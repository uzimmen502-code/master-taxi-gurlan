/**
 * «AVA оилавий тармоғи» S5 — 5, 7, 8-босқичлар: оилавий хабарлар, маросим янгилаш/бекор, альбомлар, тасдиқ
 * (спец S5 §3, §5–§8, §10; эга жавоблари 2026-12-24 §17а/§17б — CONFIRMED).
 *
 * `attachFamilyMessages(exports, deps)`:
 *   previewFamilyMessageRecipients — «Кимларга?» сони (исм/телефон қайтарилмайди)
 *   sendFamilyMessage              — хабар + муаллиф ёзуви + тарқатиш иши (битта транзакция, `tree_ops/{uid}_fm_{opId}`)
 *   updateFamilyMessage            — фақат муаллиф, CAS (`expectedVersion`), сана/вақт/манзил ўзгарса push; олувчи қўшиш/олиш
 *   cancelFamilyMessage            — бекор, МУҲИМ push (push ўчирилган олувчига ҳам — эга §17а-4)
 *   confirmFamilyMessage           — олувчи «Тасдиқлайман» (push ЙЎҚ; муаллифга кунига битта хулоса 19:30 — family_robot.js)
 *   getFamilyMessageConfirmations  — муаллифга «Тасдиқлади: N/M» рўйхати (тугун id'лари, исм илова шажарасидан)
 *   addFamilyAlbumPhotos / removeFamilyAlbumPhoto — альбом (≤ 300 / ≤ 50 киши бошига; Storage ёпиқ, URL сақланмайди)
 *   onFamilyNotifyJob (trigger) + familyNotifySweep (15 дақ) — олувчиларга тарқатиш (бир олувчига бир версияда ≤ 1 push)
 *
 * Коллекциялар (ҳаммаси фақат сервер ёзади; rules: §10.1):
 *   family_messages/{id}                    — хабар (телефон йўқ); /server/meta {authorUid} — ёпиқ; /history/{auto} — ўзгармас;
 *                                             /photos/{photoId} — альбом
 *   family_message_recipients/{mid}_{uid}   — рухсат + «Оилавий хабарлар» рўйхати (summary — N+1 йўқ); мижоз фақат `readAt`
 *   family_notify_jobs/{mid}_v{v}[_add]     — тарқатиш иши (ёпиқ)
 *   family_confirm_digest/{day}_{authorUid} — кунлик тасдиқ хулосаси навбати (ёпиқ)
 *
 * Бизнес-лимит ЙЎҚ (эга §17а-2): хабар сони/олувчи сони чекланмайди; фақат техник чегара (ҳужжат ҳажми, function_caps).
 * Лог: {module:'family_msg', action, result, errorCode?, user:<охирги 4>, messageId, version, recipients, duration} — матн/телефон йўқ.
 */
'use strict';

const crypto = require('crypto');
const kinship = require('./tree_kinship');
const C = require('./family_config');
const i18n = require('./notif_i18n');
const holiday = require('./holiday');

const MSG = 'family_messages';
const REC = 'family_message_recipients';
const JOBS = 'family_notify_jobs';
const CONF = 'family_confirm_digest';
/** §17в (эга 2026-12-25): юборувчининг Тошкент кунидаги янги хабарлари санағи `{day}_{uid}` (ёпиқ, фақат сервер). */
const SENDS = 'family_msg_daily';
const SENDS_KEEP_DAYS = 3;
const SIDES = Object.freeze(['close', 'father', 'mother', 'spouse', 'other']);
const ID_RE = /^[A-Za-z0-9_-]{1,128}$/;
const FILE_RE = /^[A-Za-z0-9_-]{8,40}\.jpg$/;
const PAGE = 200;
const PARALLEL = 10;
const LEASE_MS = 6 * 60 * 1000;
const JOB_ATTEMPTS_MAX = 5;
const TMP_PREFIX = 'family_albums/_tmp/';
const TMP_TTL_MS = 24 * 3600 * 1000;
/** M8 (REVIEW_pre_C 2026-12-25): `_tmp` тозалаш саҳифалаб (200 дан ошса ҳам) — бир тикда ≤ шунча саҳифа; давоми
 *  `family_sweep_state/tmp.pageToken` да (кейинги тик шу ердан, охирига етса — бошидан). */
const TMP_PAGE = 200;
const TMP_MAX_PAGES = 10;
const SWEEP_STATE = 'family_sweep_state';
/** M5 (эга 2026-12-25 CONFIRMED): тадбир ўзгариш push'и — хабарга соатига ≤ 1; соат ичидаги таҳрирлар битта кечиктирилган
 *  push'га бирлашади (охирги қийматлар). Ҳолат `family_messages/{id}/server/meta` да (мижозга ёпиқ). */
const CHANGE_PUSH_WINDOW_MS = 3600 * 1000;
/** L2/L3: тугаган иш (done/failed/superseded) `expireAt` олади — family_robot.cleanup ўчиради (техник сақлаш, хабар тарихи
 *  `family_messages/{id}/history` да қолади). */
const JOB_KEEP_MS = 7 * 24 * 3600 * 1000;

/** Йўлда телефон бўлмасин (§3.4): uid → 16 hex. Storage rules шу калитни текшира олмайди — сервер текширади. */
const uploaderKeyOf = (uid) => crypto.createHash('sha256').update(String(uid)).digest('hex').slice(0, 16);
const pad = (n) => String(n).padStart(2, '0');

/** Push/карточка учун «қачон · қаерда» (3 тилда бир хил шакл: 25.12.2026 · 18:00 · манзил). */
function whenText(m) {
  const parts = [];
  const ms = m.eventAt && typeof m.eventAt.toMillis === 'function' ? m.eventAt.toMillis() : (Number.isFinite(m.eventAtMs) ? m.eventAtMs : null);
  if (ms != null) {
    const t = new Date(ms + 5 * 3600000);
    parts.push(`${pad(t.getUTCDate())}.${pad(t.getUTCMonth() + 1)}.${t.getUTCFullYear()}`);
    if (m.timeKnown) parts.push(`${pad(t.getUTCHours())}:${pad(t.getUTCMinutes())}`);
  }
  const place = m.place && typeof m.place.text === 'string' ? m.place.text.trim().slice(0, 60) : '';
  if (place) parts.push(place);
  return parts.join(' · ');
}

/** Олувчи ёзувидаги қисқа нусха (рўйхат N+1 ўқимайди). */
function summaryOf(m) {
  return {
    type: m.type,
    title: String(m.title || '').slice(0, C.TECH.titleMax),
    eventAtMs: m.eventAt && typeof m.eventAt.toMillis === 'function' ? m.eventAt.toMillis() : null,
    timeKnown: m.timeKnown === true,
    placeText: m.place && m.place.text ? String(m.place.text).slice(0, 60) : '',
    status: m.status,
    version: m.version,
    coverPath: m.coverPath || '',
    authorNodeId: m.authorNodeId || '',
    authorFirstName: m.authorFirstName || '',
  };
}

/** Push матни (олувчи тилида). */
function pushTextFor(kind, m, lang) {
  const key = kind === 'changed' ? 'family_msg_changed' : kind === 'cancelled' ? 'family_msg_cancelled' : 'family_msg_new';
  const type = i18n.fragment(`family_type_${m.type}`, lang) || i18n.fragment('family_type_other', lang);
  const r = i18n.render(key, lang, { type, author: m.authorFirstName || '', when: whenText(m) });
  return { title: r.title.replace(/:\s*$/, ''), body: r.body || (m.title ? String(m.title).slice(0, 120) : '') };
}

function attachFamilyMessages(exportsObj, deps) {
  const { functions, db, admin, fnCaps, treeCore, datingCallerUid, canonicalUid, notifyUserInApp, phoneGate, cfgApi } = deps;
  const FV = admin.firestore.FieldValue;
  const TS = admin.firestore.Timestamp;
  const now = () => (deps.nowMs ? deps.nowMs() : Date.now());
  const fail = (code, extra) => C.familyError(functions, code, extra);
  const log = (o) => console.log(JSON.stringify({ module: 'family_msg', ...o }));
  const bucket = () => (deps.bucket ? deps.bucket() : admin.storage().bucket());
  const msgRef = (id) => db.collection(MSG).doc(id);
  const metaRef = (id) => msgRef(id).collection('server').doc('meta');
  const recRef = (mid, uid) => db.collection(REC).doc(`${mid}_${uid}`);
  const opRef = (uid, opId) => db.collection('tree_ops').doc(`${uid}_fm_${opId}`);
  const jobExpireAt = () => TS.fromMillis(now() + JOB_KEEP_MS);

  // ── кириш текшируви ──
  const bad = (field) => fail('FAMILY_MSG_INVALID', { field });
  function readOpId(d) {
    const s = typeof d.opId === 'string' ? d.opId.trim() : '';
    if (!/^[A-Za-z0-9_.:-]{4,128}$/.test(s)) throw bad('opId');
    return s;
  }
  function readMsgId(v) {
    const s = typeof v === 'string' ? v.trim() : '';
    if (!ID_RE.test(s)) throw bad('messageId');
    return s;
  }
  function readIds(v, field, max = 500) {
    if (v === undefined || v === null) return [];
    if (!Array.isArray(v) || v.length > max || !v.every((x) => typeof x === 'string' && ID_RE.test(x))) throw bad(field);
    return [...new Set(v)];
  }
  function readSides(v, allowEmpty) {
    if (v === undefined || v === null) { if (allowEmpty) return []; throw bad('sides'); }
    if (!Array.isArray(v) || v.length > SIDES.length || !v.every((x) => SIDES.includes(x))) throw bad('sides');
    return [...new Set(v)];
  }
  function readText(v, max, field) {
    if (v === undefined || v === null) return '';
    if (typeof v !== 'string') throw bad(field);
    const s = v.replace(/\r\n/g, '\n').trim();
    if (s.length > max) throw bad(field);
    return s;
  }
  function readEventAt(v) {
    if (v === undefined || v === null || v === '') return null;
    const n = Number(v);
    const t = now();
    if (!Number.isFinite(n) || n < t - C.DAY_MS || n > t + 2 * 366 * C.DAY_MS) throw bad('eventAtMs');
    return TS.fromMillis(Math.round(n));
  }
  function readPlace(v) {
    if (v === undefined || v === null) return null;
    if (typeof v !== 'object' || Array.isArray(v)) throw bad('place');
    const text = readText(v.text, C.TECH.placeMax, 'place');
    const out = { text };
    for (const k of ['lat', 'lng']) {
      if (v[k] === undefined || v[k] === null) continue;
      const n = Number(v[k]);
      if (!Number.isFinite(n) || Math.abs(n) > (k === 'lat' ? 90 : 180)) throw bad('place');
      out[k] = n;
    }
    return text || out.lat != null ? out : null;
  }
  function readCover(v, uid) {
    if (v === undefined || v === null || v === '') return '';
    const s = String(v);
    const m = /^family_albums\/_tmp\/([0-9a-f]{16})\/([A-Za-z0-9_-]{8,40}\.jpg)$/.exec(s);
    if (!m || m[1] !== uploaderKeyOf(uid)) throw bad('coverPath');
    return s;
  }

  /** Чақирувчи: шажара компоненти, «Мен» тугуни, исм, туман. */
  async function callerOf(uid) {
    const us = await db.collection('users').doc(uid).get();
    const u = us.exists ? (us.data() || {}) : {};
    let cid = String(u.treeComponentId || '');
    let selfId = String(u.treePersonId || '');
    if (!cid || !selfId) {
      const e = await treeCore.ensureTreeForUid(uid);
      cid = e.componentId;
      selfId = e.selfId;
    }
    const firstName = String(u.name || u.fullName || u.displayName || '').trim().split(/\s+/)[0].slice(0, 40) || '';
    return { uid, cid, selfId, firstName, districtId: String(u.districtId || '') };
  }

  async function requireStage(cfg, key, ctx) {
    if (!C.stageAllows(cfg, key, ctx.uid, ctx.districtId)) throw fail('FAMILY_FEATURE_OFF', { feature: key });
  }

  /**
   * Олувчиларни аниқлаш (§6, C4, C5, C17): йўналиш бўйича тирик, placeholder эмас, AVA'ли, такрорсиз; собиқ турмуш ўртоғи
   * томони сукутда чиқарилади (`includeNodeIds` билан қайтади); `excludeNodeIds` — олиб ташланади. Чақирувчи — компонент
   * аъзоси («Мен» тугуни `claimedBy == uid`). → {list[{uid, nodeId, side}], withoutAccount, bySide, G, ego}.
   */
  async function resolveRecipients(ctx, { sides, excludeNodeIds, includeNodeIds }) {
    const v = await treeCore.loadComponentView(ctx.cid, { selfId: ctx.selfId });
    const G = kinship.buildGraph(v.nodes || [], null);
    const ego = kinship.resolveId(G, ctx.selfId);
    if (!ego || canonicalUid(String(G.nodes.get(ego).claimedBy || '')) !== ctx.uid) throw fail('FAMILY_PERMISSION_DENIED');
    const rows = kinship.kinshipFrom(G, ego);
    const ex = kinship.exSpouseSideIds(G, ego);
    const include = new Set(includeNodeIds.map((id) => kinship.resolveId(G, id)).filter(Boolean));
    const exclude = new Set(excludeNodeIds.map((id) => kinship.resolveId(G, id)).filter(Boolean));
    const keepRow = (id) => !exclude.has(id) && (!ex.has(id) || include.has(id));
    const byUid = new Map();
    for (const r of kinship.recipientsByDirection(G, ego, sides, { rows })) {
      if (!keepRow(r.nodeId)) continue;
      const uid = canonicalUid(String(r.uid));
      if (uid && uid !== ctx.uid && !byUid.has(uid)) byUid.set(uid, { uid, nodeId: r.nodeId, side: r.side });
    }
    for (const id of include) {
      if (exclude.has(id) || id === ego || !rows.has(id)) continue;
      const n = G.nodes.get(id);
      if (!n || n.deceased || n.placeholder || !n.claimedBy) continue;
      const uid = canonicalUid(String(n.claimedBy));
      if (uid && uid !== ctx.uid && !byUid.has(uid)) byUid.set(uid, { uid, nodeId: id, side: rows.get(id).side });
    }
    const want = new Set(sides);
    let withoutAccount = 0;
    for (const r of rows.values()) {
      if (r.id === ego || !(want.has(r.side) || (r.alsoMother && want.has('mother')) || include.has(r.id)) || !keepRow(r.id)) continue;
      const n = G.nodes.get(r.id);
      if (n && !n.deceased && !n.placeholder && !n.claimedBy) withoutAccount += 1;
    }
    const list = [...byUid.values()];
    const bySide = {};
    for (const r of list) bySide[r.side] = (bySide[r.side] || 0) + 1;
    return { list, withoutAccount, bySide, G, ego, rows };
  }

  // ═══════════════════════ 5-босқич: preview / send ═══════════════════════

  exportsObj.previewFamilyMessageRecipients = functions.runWith({ memory: '256MB', timeoutSeconds: 60 }).https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = datingCallerUid(context);
    const d = data || {};
    const sides = readSides(d.sides, true);
    const includeNodeIds = readIds(d.includeNodeIds, 'includeNodeIds');
    const excludeNodeIds = readIds(d.excludeNodeIds, 'excludeNodeIds');
    const [cfg, ctx] = await Promise.all([cfgApi.loadSettings(), callerOf(uid)]);
    await requireStage(cfg, 'messages', ctx);
    const r = await resolveRecipients(ctx, { sides, includeNodeIds, excludeNodeIds });
    log({ action: 'preview', result: 'ok', user: uid.slice(-4), recipients: r.list.length, duration: Date.now() - started });
    return {
      ok: true, total: r.list.length + r.withoutAccount, withAccount: r.list.length, withoutAccount: r.withoutAccount, bySide: r.bySide,
      nodeIds: r.list.map((x) => x.nodeId),
    };
  });

  /** Олувчи режаси (job ичида): [{u, n}] — uid ва тугун. */
  const planOf = (list) => list.map((r) => ({ u: r.uid, n: r.nodeId }));

  exportsObj.sendFamilyMessage = functions.runWith({ memory: '256MB', timeoutSeconds: 60 }).https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = datingCallerUid(context);
    const d = data || {};
    const opId = readOpId(d);
    const type = String(d.type || '');
    if (!C.MESSAGE_TYPES.includes(type)) throw bad('type');
    const title = readText(d.title, C.TECH.titleMax, 'title');
    const text = readText(d.text, C.TECH.textMax, 'text');
    const eventAt = type === 'album' ? null : readEventAt(d.eventAtMs);
    const timeKnown = eventAt ? d.timeKnown === true : false;
    const place = readPlace(d.place);
    const coverPath = readCover(d.coverPath, uid);
    const sides = readSides(d.sides, true);
    const includeNodeIds = readIds(d.includeNodeIds, 'includeNodeIds');
    const excludeNodeIds = readIds(d.excludeNodeIds, 'excludeNodeIds');
    if (!sides.length && !includeNodeIds.length) throw bad('sides');

    const replay = await opRef(uid, opId).get();
    if (replay.exists) return { replay: true, ...((replay.data() || {}).result || {}) };

    const [cfg, ctx] = await Promise.all([cfgApi.loadSettings(), callerOf(uid)]);
    await requireStage(cfg, 'messages', ctx);
    if (phoneGate) await phoneGate.assertVerifiedFor(uid, 'sendFamilyMessage');
    // §17в: кунлик чегара — аввал арзон текширув (олувчилар ҳисобланмасин); ҳақиқий текширув транзакцияда.
    const dayMax = cfg.limits.messagesPerDayMax;
    const sendDay = C.dayKeyOf(now());
    const sendsRef = db.collection(SENDS).doc(`${sendDay}_${uid}`);
    const overLimit = () => {
      log({ action: 'send', result: 'refused', errorCode: 'FAMILY_MSG_DAILY_LIMIT', user: uid.slice(-4), day: sendDay, limit: dayMax });
      return fail('FAMILY_MSG_DAILY_LIMIT', { limit: dayMax });
    };
    if ((Number(((await sendsRef.get()).data() || {}).count) || 0) >= dayMax) throw overLimit();
    const r = await resolveRecipients(ctx, { sides, includeNodeIds, excludeNodeIds });
    if (!r.list.length) throw fail('FAMILY_MSG_NO_RECIPIENTS', { withoutAccount: r.withoutAccount });
    if (r.list.length > C.TECH.recipientsMax) {
      log({ action: 'send', result: 'refused', errorCode: 'FAMILY_MSG_TOO_MANY', user: uid.slice(-4), recipients: r.list.length });
      throw fail('FAMILY_MSG_TOO_MANY');
    }
    const mid = db.collection(MSG).doc().id;
    const authorNodeId = r.ego;
    const authorFirstName = ctx.firstName || String((r.G.nodes.get(authorNodeId) || {}).name || '').split(/\s+/)[0].slice(0, 40);
    const eventDay = eventAt ? C.dayKeyOf(eventAt.toMillis()) : null;
    const msgDoc = {
      schemaV: 1, componentId: ctx.cid, authorNodeId, authorFirstName, type, title, text, eventAt, eventDay, timeKnown,
      place: place || null, coverPath: '', status: 'active', cancelReason: '', version: 1, remind: C.remindOf(type, !!eventAt),
      sides, recipientCount: r.list.length, withoutAccountCount: r.withoutAccount, confirmedCount: 0, photoCount: 0, shareV: 0,
      createdAt: FV.serverTimestamp(), updatedAt: FV.serverTimestamp(),
    };
    // Муқова `_tmp`дан хабар йўлига (транзакциядан олдин; хабар яратилмаса — sweeper `_tmp`ни тозалайди, нусха эса бегона
    // хабар йўлига тушмайди: id ҳали ҳеч кимга маълум эмас).
    if (coverPath) {
      const dest = `family_albums/${mid}/${uploaderKeyOf(uid)}/cover_${coverPath.split('/').pop()}`;
      try {
        await bucket().file(coverPath).copy(bucket().file(dest));
        msgDoc.coverPath = dest;
      } catch (e) {
        log({ action: 'send', result: 'cover_skipped', errorCode: 'FAMILY_ALBUM_FILE_INVALID', user: uid.slice(-4) });
        throw fail('FAMILY_ALBUM_FILE_INVALID', { field: 'coverPath' });
      }
    }
    const out = await db.runTransaction(async (t) => {
      const os = await t.get(opRef(uid, opId));
      if (os.exists) return { replay: true, ...((os.data() || {}).result || {}) };
      // §17в: санақ шу транзакцияда — икки параллел юбориш 50-ўринни бирга ололмайди; қайта юбориш (opId) санамайди.
      const sent = Number(((await t.get(sendsRef)).data() || {}).count) || 0;
      if (sent >= dayMax) throw overLimit();
      t.set(sendsRef, { uid, day: sendDay, count: sent + 1, updatedAt: FV.serverTimestamp(),
        expireAt: TS.fromMillis(holiday.startOfKeyMs(holiday.addDays(sendDay, SENDS_KEEP_DAYS))) }, { merge: true });
      const result = { ok: true, messageId: mid, recipientCount: r.list.length, withoutAccountCount: r.withoutAccount };
      t.create(msgRef(mid), msgDoc);
      t.create(metaRef(mid), { authorUid: uid, createdAt: FV.serverTimestamp() });
      t.create(msgRef(mid).collection('history').doc(), {
        v: 1, kind: 'create', actorNodeId: authorNodeId, changes: [], push: 'normal', at: FV.serverTimestamp(),
      });
      t.create(recRef(mid, uid), {
        messageId: mid, uid, nodeId: authorNodeId, role: 'author', active: true, addedV: 1, notifiedV: 1, summaryV: 1,
        confirmed: false, photoCount: 0, readAt: null, sentAt: FV.serverTimestamp(), summary: summaryOf({ ...msgDoc, eventAt }),
      });
      t.create(db.collection(JOBS).doc(`${mid}_v1`), {
        messageId: mid, version: 1, kind: 'new', push: 'normal', recipientPlan: planOf(r.list), state: 'queued', cursor: 0,
        attempts: 0, leaseUntil: TS.fromMillis(0), createdAt: FV.serverTimestamp(),
      });
      t.create(opRef(uid, opId), { kind: 'family_send', result, createdAt: FV.serverTimestamp() });
      return result;
    });
    log({ action: 'send', result: out.replay ? 'replay' : 'ok', user: uid.slice(-4), messageId: out.messageId, version: 1,
      recipients: out.recipientCount, duration: Date.now() - started });
    return out;
  });

  // ═══════════════════════ Тарқатиш (job) ═══════════════════════

  /**
   * Бир олувчи: транзакцияда аввал белги (notifiedV / summaryV), кейин юбориш (энг кўпи бир марта, holiday.js намунаси).
   * → 'sent' | 'muted' | 'skip' | 'summary'.
   */
  async function deliverOne(job, m, target, user, fset) {
    const v = job.version;
    const ref = recRef(job.messageId, target.u);
    const mode = await db.runTransaction(async (t) => {
      const s = await t.get(ref);
      const cur = s.exists ? (s.data() || {}) : null;
      const summary = summaryOf(m);
      if (job.kind === 'new' || job.kind === 'recipients_add') {
        if (cur && Number(cur.notifiedV || 0) >= v) return 'skip';
        if (cur && Number(cur.removedV || 0) >= v) return 'skip'; // шу версиядан кейин олиб ташланган — қайта қўшилмайди
        // Хабар аллақачон бекор — ёзув очилади (рўйхатда «бекор»), push ЙЎҚ; notifiedV = жорий версия → бекор иши ҳам
        // юбормайди (бекор қилинган маросим ҳақида биринчи хабар юборилмайди — notifyKindFor).
        const cancelled = m.status === 'cancelled';
        const nv = cancelled ? Math.max(v, Number(m.version) || v) : v;
        if (!cur) {
          t.create(ref, {
            messageId: job.messageId, uid: target.u, nodeId: target.n, role: 'recipient', active: true, addedV: v, notifiedV: nv,
            summaryV: m.version, confirmed: false, photoCount: 0, readAt: null, sentAt: FV.serverTimestamp(), summary,
          });
        } else {
          t.update(ref, { active: true, addedV: v, notifiedV: nv, summaryV: m.version, summary, sentAt: FV.serverTimestamp() });
        }
        return cancelled ? 'summary' : { kind: 'new' };
      }
      if (!cur || cur.active !== true || cur.role === 'author') return 'skip';
      const patch = {};
      if (Number(cur.summaryV || 0) < m.version) { patch.summaryV = m.version; patch.summary = summary; }
      let kind = null;
      if (job.push !== 'none' && Number(cur.notifiedV || 0) < v) {
        kind = C.notifyKindFor(job.kind, cur.notifiedV);
        patch.notifiedV = v;
      }
      if (!Object.keys(patch).length) return 'skip';
      t.update(ref, patch);
      return kind ? { kind } : 'summary';
    });
    if (typeof mode === 'string') return mode;
    const lang = i18n.normalizeLang(user && user.appLang);
    const txt = pushTextFor(mode.kind, m, lang);
    const allowed = C.pushAllowed(mode.kind, fset);
    await notifyUserInApp({
      userId: target.u, title: txt.title, body: txt.body, category: 'info', source: 'family_message', dataType: 'family_message',
      screen: 'relatives', tab: 'messages', extraData: { messageId: job.messageId, kind: mode.kind },
      extraNews: { messageId: job.messageId }, newsDocId: `fm_${job.messageId}_${target.u}`, skipPush: !allowed,
    });
    return allowed ? 'sent' : 'muted';
  }

  async function mapPool(items, n, fn) {
    const out = new Array(items.length);
    let i = 0;
    const workers = Array.from({ length: Math.min(n, items.length) }, async () => {
      while (i < items.length) { const k = i++; out[k] = await fn(items[k]); }
    });
    await Promise.all(workers);
    return out;
  }

  /** Иш: ижара олиш → саҳифалар → done. Қайта чақириш хавфсиз (ижара, notifiedV). */
  async function processJob(jobId) {
    const started = Date.now();
    const jRef = db.collection(JOBS).doc(jobId);
    const lease = await db.runTransaction(async (t) => {
      const s = await t.get(jRef);
      if (!s.exists) return null;
      const j = s.data() || {};
      if (!['queued', 'running'].includes(j.state)) return null;
      const lu = j.leaseUntil && typeof j.leaseUntil.toMillis === 'function' ? j.leaseUntil.toMillis() : 0;
      if (j.state === 'running' && lu > now()) return null;
      // M5: кечиктирилган ўзгариш push'и — вақти келмагунча олинмайди (leaseUntil = notBefore; sweep кейин олади).
      const nb = j.notBefore && typeof j.notBefore.toMillis === 'function' ? j.notBefore.toMillis() : 0;
      if (nb > now()) return null;
      if (Number(j.attempts || 0) >= JOB_ATTEMPTS_MAX) { t.update(jRef, { state: 'failed', expireAt: jobExpireAt(), updatedAt: FV.serverTimestamp() }); return null; }
      t.update(jRef, { state: 'running', attempts: FV.increment(1), leaseUntil: TS.fromMillis(now() + LEASE_MS), updatedAt: FV.serverTimestamp() });
      return j;
    });
    if (!lease) return { state: 'skipped' };
    const job = { ...lease };
    const stats = { sent: 0, muted: 0, skip: 0, summary: 0 };
    let cursor = job.cursor || 0;
    for (;;) {
      const ms = await msgRef(job.messageId).get();
      if (!ms.exists) { await jRef.update({ state: 'failed', errorCode: 'FAMILY_MSG_NOT_FOUND', expireAt: jobExpireAt() }); return { state: 'failed' }; }
      const m = ms.data() || {};
      if ((job.push === 'none' && Number(m.version) > job.version) || (job.kind === 'update' && m.status === 'cancelled')) {
        await jRef.update({ state: 'superseded', expireAt: jobExpireAt(), updatedAt: FV.serverTimestamp() });
        log({ action: 'notifyJob', result: 'superseded', messageId: job.messageId, version: job.version });
        return { state: 'superseded' };
      }
      let targets = [];
      let nextCursor;
      if (job.kind === 'new' || job.kind === 'recipients_add') {
        const plan = Array.isArray(job.recipientPlan) ? job.recipientPlan : [];
        targets = plan.slice(cursor, cursor + PAGE);
        nextCursor = cursor + targets.length;
      } else {
        let q = db.collection(REC).where('messageId', '==', job.messageId).where('active', '==', true)
          .orderBy(admin.firestore.FieldPath.documentId()).limit(PAGE);
        if (cursor) q = q.startAfter(String(cursor));
        const snap = await q.get();
        targets = snap.docs.map((s) => ({ u: (s.data() || {}).uid, n: (s.data() || {}).nodeId })).filter((x) => x.u);
        nextCursor = snap.docs.length ? snap.docs[snap.docs.length - 1].id : cursor;
      }
      if (!targets.length) break;
      const uids = targets.map((x) => x.u);
      const [userSnaps, fsets] = await Promise.all([
        db.getAll(...uids.map((u) => db.collection('users').doc(u)), { fieldMask: ['appLang'] }), cfgApi.userSettingsMany(uids),
      ]);
      const users = new Map(userSnaps.map((s, i) => [uids[i], s.exists ? (s.data() || {}) : null]));
      const res = await mapPool(targets, PARALLEL, async (tg) => {
        try { return await deliverOne(job, m, tg, users.get(tg.u), fsets.get(tg.u)); } catch (e) {
          log({ action: 'notifyJob', result: 'deliver_error', errorCode: 'FAMILY_NOTIFY_FAILED', messageId: job.messageId, user: String(tg.u).slice(-4) });
          return 'skip';
        }
      });
      for (const x of res) stats[x] = (stats[x] || 0) + 1;
      cursor = nextCursor;
      await jRef.update({ cursor, leaseUntil: TS.fromMillis(now() + LEASE_MS), updatedAt: FV.serverTimestamp() });
      if (targets.length < PAGE) break;
    }
    await jRef.update({ state: 'done', stats, doneAt: FV.serverTimestamp(), expireAt: jobExpireAt() });
    log({ action: 'notifyJob', result: 'done', messageId: job.messageId, version: job.version, kind: job.kind, ...stats, duration: Date.now() - started });
    return { state: 'done', stats };
  }

  // Trigger фақат recipients, admin_news, badge ва ЎЗ job'ини ёзади; onCreate → job update'и уни қайта ёқмайди (T-QUI).
  exportsObj.onFamilyNotifyJob = functions.runWith(fnCaps.trigger({ timeoutSeconds: 300 })).firestore
    .document(`${JOBS}/{jobId}`)
    .onCreate(async (snap, context) => { await processJob(context.params.jobId); return null; });

  /** Узилган иш давоми + `_tmp` тозалаш (24 соат). Бўш тик — 1 сўров. */
  async function runSweep() {
    const snap = await db.collection(JOBS).where('state', 'in', ['queued', 'running'])
      .where('leaseUntil', '<', TS.fromMillis(now())).orderBy('leaseUntil').limit(20).get();
    let resumed = 0;
    for (const d of snap.docs) {
      const r = await processJob(d.id);
      if (r.state !== 'skipped') resumed += 1;
    }
    let tmpDeleted = 0;
    try {
      const stRef = db.collection(SWEEP_STATE).doc('tmp');
      const st = (await stRef.get()).data() || {};
      const maxPages = Number.isInteger(deps.tmpSweepMaxPages) && deps.tmpSweepMaxPages > 0 ? deps.tmpSweepMaxPages : TMP_MAX_PAGES;
      let pageToken = typeof st.pageToken === 'string' && st.pageToken ? st.pageToken : undefined;
      for (let page = 0; page < maxPages; page++) {
        const [files, next] = await bucket().getFiles({ prefix: TMP_PREFIX, maxResults: TMP_PAGE, autoPaginate: false, ...(pageToken ? { pageToken } : {}) });
        for (const f of files) {
          const created = Date.parse((f.metadata && f.metadata.timeCreated) || '');
          if (Number.isFinite(created) && now() - created > TMP_TTL_MS) { await f.delete().catch(() => null); tmpDeleted += 1; }
        }
        pageToken = next && next.pageToken ? next.pageToken : undefined;
        if (!pageToken) break;
      }
      if ((pageToken || null) !== (st.pageToken || null)) {
        await stRef.set({ pageToken: pageToken || null, updatedAt: FV.serverTimestamp() }, { merge: true });
      }
    } catch (e) {
      log({ action: 'sweep', result: 'tmp_error', errorCode: 'FAMILY_TMP_SWEEP_FAILED' });
    }
    if (snap.size || tmpDeleted) log({ action: 'sweep', result: 'ok', jobs: snap.size, resumed, tmpDeleted });
    return { jobs: snap.size, resumed, tmpDeleted };
  }
  exportsObj.familyNotifySweep = fnCaps.schedule(functions.runWith(fnCaps.scheduler({ timeoutSeconds: 300 })).pubsub, 'every 15 minutes')
    .timeZone('Asia/Tashkent')
    .onRun(() => runSweep());

  // ═══════════════════════ 7-босқич: update / cancel ═══════════════════════

  /** Муаллиф текшируви (транзакция ичида): хабар + meta. */
  async function loadForAuthor(t, mid, uid) {
    const [ms, meta] = await Promise.all([t.get(msgRef(mid)), t.get(metaRef(mid))]);
    if (!ms.exists) throw fail('FAMILY_MSG_NOT_FOUND');
    if (!meta.exists || (meta.data() || {}).authorUid !== uid) throw fail('FAMILY_MSG_NOT_AUTHOR');
    return ms.data() || {};
  }
  const tsMs = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : null);
  const placeKey = (p) => (p ? JSON.stringify([p.text || '', p.lat ?? null, p.lng ?? null]) : '');

  exportsObj.updateFamilyMessage = functions.runWith({ memory: '256MB', timeoutSeconds: 60 }).https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = datingCallerUid(context);
    const d = data || {};
    const opId = readOpId(d);
    const mid = readMsgId(d.messageId);
    if (!Number.isInteger(d.expectedVersion) || d.expectedVersion < 1) throw bad('expectedVersion');
    const p = d.patch && typeof d.patch === 'object' && !Array.isArray(d.patch) ? d.patch : {};
    for (const k of Object.keys(p)) if (!['title', 'text', 'eventAtMs', 'timeKnown', 'place', 'coverPath'].includes(k)) throw bad(`patch.${k}`);
    const includeNodeIds = readIds(d.includeNodeIds, 'includeNodeIds');
    const removeNodeIds = readIds(d.removeNodeIds, 'removeNodeIds');
    const addSides = readSides(d.addSides, true);
    const replay = await opRef(uid, opId).get();
    if (replay.exists) return { replay: true, ...((replay.data() || {}).result || {}) };

    const next = {};
    if ('title' in p) next.title = readText(p.title, C.TECH.titleMax, 'title');
    if ('text' in p) next.text = readText(p.text, C.TECH.textMax, 'text');
    if ('eventAtMs' in p) next.eventAt = readEventAt(p.eventAtMs);
    if ('timeKnown' in p) next.timeKnown = p.timeKnown === true;
    if ('place' in p) next.place = readPlace(p.place);
    let newCover = '';
    if ('coverPath' in p) newCover = readCover(p.coverPath, uid);

    // Олувчи қўшиш (граф) — транзакциядан олдин; мавжуд ёзувлар транзакцияда текширилади.
    let adds = [];
    const ctx = await callerOf(uid);
    if (addSides.length || includeNodeIds.length) {
      const r = await resolveRecipients(ctx, { sides: addSides, includeNodeIds, excludeNodeIds: [] });
      adds = r.list;
    }
    // Олиб ташланадиганлар — тугун бўйича ёзувлар (≤ 500).
    let removeRefs = [];
    if (removeNodeIds.length) {
      const chunks = [];
      for (let i = 0; i < removeNodeIds.length; i += 30) chunks.push(removeNodeIds.slice(i, i + 30));
      for (const c of chunks) {
        const q = await db.collection(REC).where('messageId', '==', mid).where('nodeId', 'in', c).get();
        removeRefs.push(...q.docs.filter((s) => (s.data() || {}).role !== 'author').map((s) => s.ref));
      }
    }
    if (newCover) {
      const dest = `family_albums/${mid}/${uploaderKeyOf(uid)}/cover_${newCover.split('/').pop()}`;
      try { await bucket().file(newCover).copy(bucket().file(dest)); newCover = dest; } catch (e) { throw fail('FAMILY_ALBUM_FILE_INVALID', { field: 'coverPath' }); }
    }
    if ('coverPath' in p) next.coverPath = newCover;

    const out = await db.runTransaction(async (t) => {
      const os = await t.get(opRef(uid, opId));
      if (os.exists) return { replay: true, ...((os.data() || {}).result || {}) };
      const m = await loadForAuthor(t, mid, uid);
      if (m.status !== 'active') throw fail('FAMILY_MSG_CANCELLED');
      if (Number(m.version) !== d.expectedVersion) throw fail('FAMILY_MSG_STALE', { version: m.version });
      const meta = (await t.get(metaRef(mid))).data() || {};
      const deferredRef = meta.deferredJobId ? db.collection(JOBS).doc(String(meta.deferredJobId)) : null;
      const deferredSnap = deferredRef ? await t.get(deferredRef) : null;
      const addSnaps = adds.length ? await t.getAll(...adds.map((a) => recRef(mid, a.uid))) : [];
      const newAdds = adds.filter((a, i) => !addSnaps[i].exists || (addSnaps[i].data() || {}).active !== true);
      const removeSnaps = removeRefs.length ? await t.getAll(...removeRefs) : [];
      const removing = removeSnaps.filter((s) => s.exists && (s.data() || {}).active === true);
      const changes = [];
      const cmp = (field, before, after) => { if (before !== after) changes.push({ field, before, after }); };
      if ('title' in next) cmp('title', m.title || '', next.title);
      if ('text' in next && next.text !== (m.text || '')) changes.push({ field: 'text' }); // матн қиймати тарихга ёзилмайди
      if ('eventAt' in next) cmp('eventAt', tsMs(m.eventAt), tsMs(next.eventAt));
      if ('timeKnown' in next) cmp('timeKnown', m.timeKnown === true, next.timeKnown);
      if ('place' in next) cmp('place', placeKey(m.place), placeKey(next.place));
      if ('coverPath' in next) cmp('coverPath', m.coverPath || '', next.coverPath);
      if (!changes.length && !newAdds.length && !removing.length) {
        const result = { ok: true, version: m.version, pushed: false, noop: true };
        t.create(opRef(uid, opId), { kind: 'family_update', result, createdAt: FV.serverTimestamp() });
        return result;
      }
      const v = Number(m.version) + 1;
      const push = C.editPushClass(changes);
      const patch = { version: v, updatedAt: FV.serverTimestamp() };
      for (const c of changes) {
        if (c.field === 'eventAt') {
          patch.eventAt = next.eventAt;
          patch.eventDay = next.eventAt ? C.dayKeyOf(next.eventAt.toMillis()) : null;
          patch.remind = C.remindOf(m.type, !!next.eventAt);
          if (!next.eventAt) patch.timeKnown = false;
        } else if (c.field === 'text') patch.text = next.text;
        else if (c.field === 'place') patch.place = next.place;
        else patch[c.field] = next[c.field];
      }
      // Ўзгарганлар тарихда (матн қиймати ёзилмайди, §16 + §40); push тури.
      const histChanges = changes;
      const recipientDelta = newAdds.length - removing.length;
      if (recipientDelta) patch.recipientCount = FV.increment(recipientDelta);
      t.update(msgRef(mid), patch);
      const after = { ...m, ...patch, recipientCount: Number(m.recipientCount || 0) + recipientDelta };
      t.update(recRef(mid, uid), { summary: summaryOf(after), summaryV: v });
      let deferred = false;
      if (changes.length) {
        t.create(msgRef(mid).collection('history').doc(), { v, kind: 'update', actorNodeId: m.authorNodeId, changes: histChanges, push, at: FV.serverTimestamp() });
        const nowMs = now();
        const lastAt = Number.isFinite(meta.changePushAtMs) ? meta.changePushAtMs : 0;
        const dj = deferredSnap && deferredSnap.exists ? (deferredSnap.data() || {}) : null;
        if (push !== 'none' && dj && dj.state === 'queued' && dj.kind === 'update') {
          // M5: соат ичида кутаётган push бор — шу иш энг охирги версияга кўтарилади (битта push, охирги қийматлар).
          t.update(deferredRef, { version: v, push: 'normal', updatedAt: FV.serverTimestamp() });
          deferred = true;
        } else if (push !== 'none' && nowMs < lastAt + CHANGE_PUSH_WINDOW_MS) {
          // M5: охирги push'дан бир соат ўтмаган — push соат тугагач (sweep олади); кейинги таҳрирлар шунга бирлашади.
          const nb = lastAt + CHANGE_PUSH_WINDOW_MS;
          t.create(db.collection(JOBS).doc(`${mid}_v${v}`), {
            messageId: mid, version: v, kind: 'update', push, state: 'queued', cursor: 0, attempts: 0,
            notBefore: TS.fromMillis(nb), leaseUntil: TS.fromMillis(nb), createdAt: FV.serverTimestamp(),
          });
          t.set(metaRef(mid), { changePushAtMs: nb, deferredJobId: `${mid}_v${v}` }, { merge: true });
          deferred = true;
        } else {
          t.create(db.collection(JOBS).doc(`${mid}_v${v}`), {
            messageId: mid, version: v, kind: 'update', push, state: 'queued', cursor: 0, attempts: 0, leaseUntil: TS.fromMillis(0),
            createdAt: FV.serverTimestamp(),
          });
          if (push !== 'none') t.set(metaRef(mid), { changePushAtMs: nowMs, deferredJobId: null }, { merge: true });
        }
      }
      if (newAdds.length) {
        t.create(msgRef(mid).collection('history').doc(), {
          v, kind: 'recipients_add', actorNodeId: m.authorNodeId, changes: [{ field: 'recipients', before: null, after: newAdds.length }],
          push: 'normal', at: FV.serverTimestamp(),
        });
        t.create(db.collection(JOBS).doc(`${mid}_v${v}_add`), {
          messageId: mid, version: v, kind: 'recipients_add', push: 'normal', recipientPlan: planOf(newAdds), state: 'queued', cursor: 0,
          attempts: 0, leaseUntil: TS.fromMillis(0), createdAt: FV.serverTimestamp(),
        });
      }
      if (removing.length) {
        for (const s of removing) t.update(s.ref, { active: false, removedV: v });
        t.create(msgRef(mid).collection('history').doc(), {
          v, kind: 'recipients_remove', actorNodeId: m.authorNodeId, changes: [{ field: 'recipients', before: removing.length, after: null }],
          push: 'none', at: FV.serverTimestamp(),
        });
      }
      const result = { ok: true, version: v, pushed: push !== 'none', added: newAdds.length, removed: removing.length,
        ...(deferred ? { pushDeferred: true } : {}) };
      t.create(opRef(uid, opId), { kind: 'family_update', result, createdAt: FV.serverTimestamp() });
      return result;
    });
    log({ action: 'update', result: out.replay ? 'replay' : 'ok', user: uid.slice(-4), messageId: mid, version: out.version,
      recipients: (out.added || 0) - (out.removed || 0), duration: Date.now() - started });
    return out;
  });

  exportsObj.cancelFamilyMessage = functions.runWith({ memory: '256MB', timeoutSeconds: 60 }).https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = datingCallerUid(context);
    const d = data || {};
    const opId = readOpId(d);
    const mid = readMsgId(d.messageId);
    const reason = readText(d.reason, C.TECH.reasonMax, 'reason');
    const out = await db.runTransaction(async (t) => {
      const os = await t.get(opRef(uid, opId));
      if (os.exists) return { replay: true, ...((os.data() || {}).result || {}) };
      const m = await loadForAuthor(t, mid, uid);
      if (m.status === 'cancelled') return { ok: true, already: true, version: m.version };
      const v = Number(m.version) + 1;
      t.update(msgRef(mid), { status: 'cancelled', cancelReason: reason, version: v, remind: false, updatedAt: FV.serverTimestamp() });
      t.update(recRef(mid, uid), { summary: summaryOf({ ...m, status: 'cancelled', version: v }), summaryV: v });
      t.create(msgRef(mid).collection('history').doc(), {
        v, kind: 'cancel', actorNodeId: m.authorNodeId, changes: [{ field: 'status', before: 'active', after: 'cancelled' }],
        push: 'important', at: FV.serverTimestamp(),
      });
      t.create(db.collection(JOBS).doc(`${mid}_v${v}`), {
        messageId: mid, version: v, kind: 'cancel', push: 'important', state: 'queued', cursor: 0, attempts: 0,
        leaseUntil: TS.fromMillis(0), createdAt: FV.serverTimestamp(),
      });
      const result = { ok: true, version: v };
      t.create(opRef(uid, opId), { kind: 'family_cancel', result, createdAt: FV.serverTimestamp() });
      return result;
    });
    log({ action: 'cancel', result: out.already ? 'already' : out.replay ? 'replay' : 'ok', user: uid.slice(-4), messageId: mid,
      version: out.version, duration: Date.now() - started });
    return out;
  });

  // ═══════════════════════ Тасдиқ (эга §17а-4, §17б) ═══════════════════════

  /**
   * Олувчи «Тасдиқлайман»: ёзувда `confirmed`, хабарда `confirmedCount`, муаллифнинг кунлик хулоса навбатига +1.
   * Push ЙЎҚ (хулоса — 19:30, family_robot.js). Такрор — `{already:true}`. 4–5 ўқиш.
   */
  exportsObj.confirmFamilyMessage = functions.runWith({ memory: '256MB', timeoutSeconds: 30 }).https.onCall(async (data, context) => {
    const uid = datingCallerUid(context);
    const mid = readMsgId((data || {}).messageId);
    const cfg = await cfgApi.loadSettings();
    const out = await db.runTransaction(async (t) => {
      const [rs, ms, meta] = await Promise.all([t.get(recRef(mid, uid)), t.get(msgRef(mid)), t.get(metaRef(mid))]);
      if (!rs.exists || (rs.data() || {}).active !== true) throw fail('FAMILY_MSG_NOT_RECIPIENT');
      if (!ms.exists || !meta.exists) throw fail('FAMILY_MSG_NOT_FOUND');
      const rec = rs.data() || {};
      if (rec.role === 'author') throw fail('FAMILY_MSG_NOT_RECIPIENT');
      if (rec.confirmed === true) return { ok: true, already: true };
      const m = ms.data() || {};
      if (m.status !== 'active') throw fail('FAMILY_MSG_CANCELLED');
      const authorUid = (meta.data() || {}).authorUid;
      let day = C.summaryDayFor(now(), cfg);
      let dRef = db.collection(CONF).doc(`${day}_${authorUid}`);
      let ds = await t.get(dRef);
      if (ds.exists && (ds.data() || {}).state !== 'pending') {
        day = holiday.addDays(day, 1);
        dRef = db.collection(CONF).doc(`${day}_${authorUid}`);
        ds = await t.get(dRef);
      }
      t.update(rs.ref, { confirmed: true, confirmedAt: FV.serverTimestamp(), readAt: rec.readAt || FV.serverTimestamp() });
      t.update(ms.ref, { confirmedCount: FV.increment(1) });
      const base = ds.exists ? {} : { uid: authorUid, day, state: 'pending', createdAt: FV.serverTimestamp() };
      t.set(dRef, { ...base, total: FV.increment(1), msgs: { [mid]: { n: FV.increment(1), title: String(m.title || '').slice(0, 60), type: m.type } },
        updatedAt: FV.serverTimestamp() }, { merge: true });
      return { ok: true, confirmedCount: Number(m.confirmedCount || 0) + 1 };
    });
    log({ action: 'confirm', result: out.already ? 'already' : 'ok', user: uid.slice(-4), messageId: mid });
    return out;
  });

  /** Муаллиф: «Тасдиқлади: N/M» рўйхати — тугун id'лари ва вақт (исм — иловадаги шажарадан). ≤ 1000. */
  exportsObj.getFamilyMessageConfirmations = functions.https.onCall(async (data, context) => {
    const uid = datingCallerUid(context);
    const mid = readMsgId((data || {}).messageId);
    const [ms, meta] = await Promise.all([msgRef(mid).get(), metaRef(mid).get()]);
    if (!ms.exists) throw fail('FAMILY_MSG_NOT_FOUND');
    if (!meta.exists || (meta.data() || {}).authorUid !== uid) throw fail('FAMILY_MSG_NOT_AUTHOR');
    const q = await db.collection(REC).where('messageId', '==', mid).where('confirmed', '==', true).limit(1000).get();
    const m = ms.data() || {};
    const confirmed = q.docs.map((s) => s.data() || {}).filter((r) => r.active === true)
      .map((r) => ({ nodeId: r.nodeId, atMs: tsMs(r.confirmedAt) }));
    return { ok: true, recipientCount: Number(m.recipientCount || 0), confirmedCount: Number(m.confirmedCount || 0), confirmed };
  });

  // ═══════════════════════ 8-босқич: альбомлар ═══════════════════════

  exportsObj.addFamilyAlbumPhotos = functions.runWith({ memory: '256MB', timeoutSeconds: 60 }).https.onCall(async (data, context) => {
    const started = Date.now();
    const uid = datingCallerUid(context);
    const d = data || {};
    const opId = readOpId(d);
    const mid = readMsgId(d.messageId);
    if (!Array.isArray(d.files) || !d.files.length || d.files.length > C.TECH.filesPerCall) throw bad('files');
    const key = uploaderKeyOf(uid);
    const files = d.files.map((f) => {
      const name = f && typeof f.name === 'string' ? f.name : '';
      if (!FILE_RE.test(name)) throw fail('FAMILY_ALBUM_FILE_INVALID', { field: 'name' });
      return { name, caption: readText(f.caption, C.TECH.captionMax, 'caption'), id: name.slice(0, -4) };
    });
    if (new Set(files.map((f) => f.id)).size !== files.length) throw bad('files');
    const replay = await opRef(uid, opId).get();
    if (replay.exists) return { replay: true, ...((replay.data() || {}).result || {}) };
    const [cfg, us] = await Promise.all([cfgApi.loadSettings(), db.collection('users').doc(uid).get()]);
    const districtId = us.exists ? String((us.data() || {}).districtId || '') : '';
    if (!C.stageAllows(cfg, 'albums', uid, districtId)) throw fail('FAMILY_FEATURE_OFF', { feature: 'albums' });
    // Файл бор, расм, ≤ 8 MB, йўл чақирувчининг калити остида (бегона калит — рад; rules sha256 ҳисоблай олмайди).
    const metas = await Promise.all(files.map(async (f) => {
      const path = `family_albums/${mid}/${key}/${f.name}`;
      try {
        const [md] = await bucket().file(path).getMetadata();
        const size = Number(md.size);
        if (!/^image\//.test(String(md.contentType || '')) || !(size > 0) || size > C.TECH.fileBytesMax) return null;
        return { ...f, path, bytes: size };
      } catch (e) { return null; }
    }));
    if (metas.some((x) => !x)) throw fail('FAMILY_ALBUM_FILE_INVALID');
    const out = await db.runTransaction(async (t) => {
      const os = await t.get(opRef(uid, opId));
      if (os.exists) return { replay: true, ...((os.data() || {}).result || {}) };
      const [rs, ms] = await Promise.all([t.get(recRef(mid, uid)), t.get(msgRef(mid))]);
      if (!rs.exists || (rs.data() || {}).active !== true) throw fail('FAMILY_MSG_NOT_RECIPIENT');
      if (!ms.exists) throw fail('FAMILY_MSG_NOT_FOUND');
      const m = ms.data() || {};
      if (m.status !== 'active') throw fail('FAMILY_MSG_CANCELLED');
      const photoRefs = metas.map((f) => msgRef(mid).collection('photos').doc(f.id));
      const existing = await t.getAll(...photoRefs);
      const fresh = metas.filter((f, i) => !existing[i].exists);
      const rec = rs.data() || {};
      if (Number(m.photoCount || 0) + fresh.length > cfg.limits.photosPerMessage
        || Number(rec.photoCount || 0) + fresh.length > cfg.limits.photosPerPerson) {
        throw fail('FAMILY_ALBUM_LIMIT', { perMessage: cfg.limits.photosPerMessage, perPerson: cfg.limits.photosPerPerson });
      }
      const firstName = String((us.data() || {}).name || '').trim().split(/\s+/)[0].slice(0, 40);
      for (const f of fresh) {
        t.create(msgRef(mid).collection('photos').doc(f.id), {
          path: f.path, uploaderKey: key, uploaderNodeId: rec.nodeId || '', uploaderFirstName: firstName, bytes: f.bytes,
          caption: f.caption, createdAt: FV.serverTimestamp(),
        });
      }
      if (fresh.length) {
        t.update(ms.ref, { photoCount: FV.increment(fresh.length) });
        t.update(rs.ref, { photoCount: FV.increment(fresh.length) });
        t.create(msgRef(mid).collection('history').doc(), {
          v: m.version, kind: 'photo_add', actorNodeId: rec.nodeId || '', changes: [{ field: 'photos', before: null, after: fresh.length }],
          push: 'none', at: FV.serverTimestamp(),
        });
      }
      const result = { ok: true, added: fresh.length, photoIds: metas.map((f) => f.id) };
      t.create(opRef(uid, opId), { kind: 'family_album_add', result, createdAt: FV.serverTimestamp() });
      return result;
    });
    log({ action: 'albumAdd', result: out.replay ? 'replay' : 'ok', user: uid.slice(-4), messageId: mid, added: out.added, duration: Date.now() - started });
    return out;
  });

  exportsObj.removeFamilyAlbumPhoto = functions.runWith({ memory: '256MB', timeoutSeconds: 30 }).https.onCall(async (data, context) => {
    const uid = datingCallerUid(context);
    const d = data || {};
    const opId = readOpId(d);
    const mid = readMsgId(d.messageId);
    const pid = readMsgId(d.photoId);
    const key = uploaderKeyOf(uid);
    const out = await db.runTransaction(async (t) => {
      const os = await t.get(opRef(uid, opId));
      if (os.exists) return { replay: true, ...((os.data() || {}).result || {}) };
      const pRef = msgRef(mid).collection('photos').doc(pid);
      const [ps, ms, meta, rs] = await Promise.all([t.get(pRef), t.get(msgRef(mid)), t.get(metaRef(mid)), t.get(recRef(mid, uid))]);
      if (!ms.exists) throw fail('FAMILY_MSG_NOT_FOUND');
      if (!ps.exists) {
        const result = { ok: true, already: true };
        t.create(opRef(uid, opId), { kind: 'family_album_remove', result, createdAt: FV.serverTimestamp() });
        return result;
      }
      const p = ps.data() || {};
      const isAuthor = meta.exists && (meta.data() || {}).authorUid === uid;
      if (p.uploaderKey !== key && !isAuthor) throw fail('FAMILY_PERMISSION_DENIED');
      t.delete(pRef);
      t.update(ms.ref, { photoCount: FV.increment(-1) });
      // Юкловчининг ёзуви: калит бўйича (муаллиф бегона расмни ўчирса, юкловчи ёзуви uid'сиз — тугун бўйича қидирилмайди;
      // юкловчининг ўз чегараси камаймайди — PROPOSED, эҳтиёткор).
      if (p.uploaderKey === key && rs.exists) t.update(rs.ref, { photoCount: FV.increment(-1) });
      t.create(msgRef(mid).collection('history').doc(), {
        v: (ms.data() || {}).version, kind: 'photo_remove', actorNodeId: (rs.exists && (rs.data() || {}).nodeId) || '',
        changes: [{ field: 'photos', before: 1, after: null }], push: 'none', at: FV.serverTimestamp(),
      });
      const result = { ok: true, path: p.path };
      t.create(opRef(uid, opId), { kind: 'family_album_remove', result, createdAt: FV.serverTimestamp() });
      return result;
    });
    if (out.path && !out.replay) await bucket().file(out.path).delete().catch(() => null);
    log({ action: 'albumRemove', result: out.already ? 'already' : 'ok', user: uid.slice(-4), messageId: mid });
    return { ok: true, ...(out.already ? { already: true } : {}) };
  });

  return { processJob, runSweep, resolveRecipients, uploaderKeyOf };
}

module.exports = { attachFamilyMessages, uploaderKeyOf, whenText, summaryOf, pushTextFor, MSG, REC, JOBS, CONF, SENDS, SIDES };
