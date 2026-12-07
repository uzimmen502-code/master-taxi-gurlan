/**
 * МУДДАТИ ЎТГАН АРАЛАШ ЭЪЛОНИ — 3 ОЙДАН КЕЙИН РАСМЛАРИ ЎЧАДИ (эга 2026-12-07: «3 ой давомида очилмаса ўчир»).
 *
 * Қоида (эга): эълон янгиланиши мумкин экан — расмлари туради. Муддати ўтган (expired) эълон 3 ой ичида қайта
 * очилмаса — расмлари ўчади. Фаол эълон ёки 3 ой ичида қайта очилган эълоннинг расми ҲЕЧ ҚАЧОН ўчмайди.
 * «3 ой» = [PURGE_AFTER_DAYS] = 90 кун (INFERRED: эга «3 ой» деди; календарь ойи эмас, қатъий 90 кун).
 *
 * Қамров — Аралаш эълонлари (CONFIRMED коддан):
 *   - `tv_shop_items`: Аралаш «＋» маҳсулоти = `market` майдони йўқ/бўш ВА `businessId` бўш (бошқа бозорлар —
 *     мол/мошина/гўшт/деҳқон… — `market` билан; бизнес каталоги — `businessId` билан: ҚАМРОВДА ЭМАС).
 *     Муддат: `marketListingsExpirySweep` → `status: 'expired'`, `expiredAt` (market_moderation.js planExpiry).
 *   - `ads` (type `cheap_product`, эски Аралаш эълони, F-1 2026-11-28 дан янгиси йўқ): `expirePendingTrips` →
 *     `status: 'inactive'` + `autoExpiredAt` (эга яширгани — `autoExpiredAt`сиз; админ рад этгани — `adminRejected`).
 *
 * Механизм:
 *   - муддат тугаганда эълонга [DUE] = тугаш + 90 кун ёзилади (planExpiry / expirePendingTrips). Эски эълонлар —
 *     `tools/backfill_photo_purge_due.js` (dry-run; эга 2026-12-07: ҲАММАСИГА ишга тушириш + 90 кун, дарҳол ўчмайди);
 *   - `marketListingsExpirySweep` (ҳар соат) шу модулни чақиради: `DUE <= now` (ягона майдонли автоматик индекс),
 *     ҳар юришда энг кўпи [PER_RUN_CAP] ҳужжат;
 *   - ҳар ҳужжат ТРАНЗАКЦИЯДА қайта текширилади: ҳали муддати ўтган (қайта очилмаган), тугашдан 90 кун ўтган. Қайта
 *     очилган бўлса — [DUE] олинади (расм тегилмайди);
 *   - аввал ҳужжат (транзакция): расм URL'лари тозаланади, [PURGED] = вақт, ўчириладиган объектлар [PENDING]га; кейин
 *     Storage'дан ўчирилади; ҳаммаси ўчгач [PENDING] ва [DUE] олинади. Ўчириш чала қолса — кейинги юриш давом этади
 *     (файл етим қолмайди, янгилаш ҳам эски URL'ни қайтара олмайди).
 *   - файл ФАҚАТ эгасининг ўз папкасидан (`tv_shop/<эга>/…`, `ads/<эга>/…`) ва бошқа ҳужжат ишлатмаётган бўлса ўчади
 *     (shop_item_purge.js ёрдамчилари). Бошқа URL — фақат ҳужжатдан олинади.
 *   - тозаланган эълонни янгилаш учун расм қайта қўшилиши шарт (renewMarketListing `PHOTOS_REQUIRED`; эга таҳрири расмсиз
 *     бўлса expired қолади — planShopItemWrite).
 */
'use strict';

const shopPurge = require('./shop_item_purge');

const PURGE_AFTER_DAYS = 90;
const DAY_MS = 24 * 60 * 60 * 1000;
const PURGE_AFTER_MS = PURGE_AFTER_DAYS * DAY_MS;
const DUE = 'photoPurgeDueAt';
const PURGED = 'photosPurgedAt';
const PENDING = 'photoPurgePaths';
const PER_RUN_CAP = 200;
const COLLECTIONS = Object.freeze(['tv_shop_items', 'ads']);
/** Расм бошқа ҳужжатда ишлатилаяптими — shop_item_purge PHOTO_REFS + эски эълонлар. */
const PHOTO_REFS = Object.freeze([...shopPurge.PHOTO_REFS, ['ads', 'imageUrls', 'array-contains']]);
const FOLDER = Object.freeze({ tv_shop_items: 'tv_shop', ads: 'ads' });

function millisOf(v) {
  if (v == null) return null;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (v instanceof Date) return v.getTime();
  if (typeof v === 'number') return v;
  return null;
}
const str = (v) => (typeof v === 'string' ? v.trim() : '');

/** Соф: эълон қамровдами (Аралаш). */
function photoPurgeEligible(collection, d) {
  const x = d || {};
  if (collection === 'tv_shop_items') return !str(x.market) && !str(x.businessId);
  if (collection === 'ads') return x.type === 'cheap_product';
  return false;
}

/** Соф: ҳали «муддати ўтган» ҳолатдами (қайта очилмаган). */
function isStillExpired(collection, d) {
  const x = d || {};
  if (collection === 'tv_shop_items') return x.status === 'expired';
  if (collection === 'ads') return x.status === 'inactive' && x.autoExpiredAt != null && x.adminRejected !== true;
  return false;
}

/** Соф: муддат тугаган пайт (мс) ёки null (номаълум). */
function expiryMsOf(collection, d) {
  const x = d || {};
  return millisOf(collection === 'ads' ? x.autoExpiredAt : x.expiredAt);
}

/** Соф: ҳужжатдаги расм URL'лари. */
function photoUrlsOf(collection, d) {
  const x = d || {};
  const out = [];
  const add = (u) => { if (typeof u === 'string' && u && !out.includes(u)) out.push(u); };
  if (collection === 'ads') {
    if (Array.isArray(x.imageUrls)) x.imageUrls.forEach(add);
  } else {
    if (Array.isArray(x.photoUrls)) x.photoUrls.forEach(add);
    add(x.photoUrl);
  }
  return out;
}

/** Соф: расм майдонларини тозалаш патчи (`del` — FieldValue.delete фабрикаси). */
function clearPhotosPatch(collection, del) {
  return collection === 'ads' ? { imageUrls: [] } : { photoUrls: [], photoUrl: del() };
}

/** Соф: тугашдан кейинги ўчириш муддати (мс). */
function dueAtMs(expiryMs) {
  return expiryMs + PURGE_AFTER_MS;
}

/**
 * Соф режа: { action } —
 *   'finish'     — аввалги юришда ҳужжат тозаланган, файллар ([PENDING]) ҳали ўчмаган;
 *   'clear'      — қамровда эмас ёки қайта очилган: фақат [DUE] олинади, расм тегилмайди;
 *   'skip'       — [DUE] йўқ (сўровга тушмаслиги керак эди);
 *   'reschedule' — [DUE] келди, лекин тугашдан 90 кун ҳали ўтмаган (номувофиқ): тўғри муддат `dueMs` га;
 *   'wait'       — муддат келмаган;
 *   'mark'       — муддат келди, расм йўқ: [PURGED] ёзилади, [DUE] олинади;
 *   'purge'      — расмлар ўчирилади.
 * Тугаш вақти номаълум бўлса — фақат [DUE] (backfill уни «ишга тушириш + 90 кун» қилиб ёзади).
 */
function planPhotoPurge(collection, d, nowMs) {
  const x = d || {};
  if (Array.isArray(x[PENDING]) && x[PENDING].length > 0) return { action: 'finish' };
  if (!photoPurgeEligible(collection, x) || !isStillExpired(collection, x)) return { action: 'clear' };
  const due = millisOf(x[DUE]);
  if (due == null) return { action: 'skip' };
  if (due > nowMs) return { action: 'wait' };
  // Хавфсизлик: [DUE] қандай ёзилган бўлмасин, тугашдан 90 кун ўтмагунча ўчмайди (тўғри муддатга кўчирилади).
  const exp = expiryMsOf(collection, x);
  if (exp != null && dueAtMs(exp) > nowMs) return { action: 'reschedule', dueMs: dueAtMs(exp) };
  if (photoUrlsOf(collection, x).length === 0) return { action: 'mark' };
  return { action: 'purge' };
}

/**
 * ctx: { db, admin, canon, buckets, deleteObject, now?, log? }. → { runPhotoPurgeSweep, purgeOne }.
 */
function createExpiredPhotoPurge(ctx) {
  const { db, admin, canon, buckets, deleteObject } = ctx;
  const now = ctx.now || (() => Date.now());
  const log = ctx.log || ((f) => console.log(JSON.stringify({ module: 'expired_photo_purge', ...f })));
  const FV = admin.firestore.FieldValue;
  const TS = admin.firestore.Timestamp;

  /** Ўчириладиган объектлар (ўз папкаси, бошқа ҳужжат ишлатмайди). Текширувда хато — объект қолади (хавфсиз). */
  async function objectsToDelete(collection, id, d) {
    const owner = canon(String((collection === 'ads' ? d.ownerId : d.ownerPhone) || ''));
    const out = [];
    for (const url of photoUrlsOf(collection, d)) {
      const obj = shopPurge.ownShopPhotoObjectOf(url, owner, canon, buckets, FOLDER[collection]);
      if (!obj) continue;
      let shared;
      try {
        shared = await shopPurge.photoInUseElsewhere(db, url, id, { selfCollection: collection, refs: PHOTO_REFS });
      } catch (_) {
        shared = true;
      }
      if (!shared) out.push({ bucket: obj.bucket, path: obj.path, url });
    }
    return out;
  }

  async function purgeOne(collection, id) {
    const ref = db.collection(collection).doc(id);
    const pre = await ref.get();
    if (!pre.exists) return { result: 'gone' };
    const nowMs = now();
    const first = planPhotoPurge(collection, pre.data(), nowMs);
    // Объектлар транзакциядан ТАШҚАРИДА аниқланади (сўровлар); транзакцияда расм рўйхати ўзгармаганлиги текширилади.
    const objs = first.action === 'purge' ? await objectsToDelete(collection, id, pre.data() || {}) : [];
    const before = JSON.stringify(photoUrlsOf(collection, pre.data()));
    const outcome = await db.runTransaction(async (t) => {
      const s = await t.get(ref);
      if (!s.exists) return { result: 'gone' };
      const cur = s.data() || {};
      const plan = planPhotoPurge(collection, cur, nowMs);
      if (plan.action === 'clear' || plan.action === 'reschedule') {
        t.update(ref, { [DUE]: plan.action === 'clear' ? FV.delete() : TS.fromMillis(plan.dueMs) });
        return { result: plan.action };
      }
      if (plan.action === 'mark') {
        t.update(ref, { [PURGED]: FV.serverTimestamp(), [DUE]: FV.delete() });
        return { result: 'mark' };
      }
      if (plan.action === 'finish') return { result: 'finish', pending: cur[PENDING] };
      if (plan.action !== 'purge') return { result: plan.action };
      if (first.action !== 'purge' || JSON.stringify(photoUrlsOf(collection, cur)) !== before) return { result: 'changed' };
      const pending = objs.map((o) => ({ bucket: o.bucket, path: o.path }));
      t.update(ref, {
        ...clearPhotosPatch(collection, () => FV.delete()),
        [PURGED]: FV.serverTimestamp(),
        photoPurgeCount: photoUrlsOf(collection, cur).length,
        ...(pending.length ? { [PENDING]: pending } : { [DUE]: FV.delete() }),
      });
      return { result: 'purged', pending };
    });
    if (!Array.isArray(outcome.pending) || outcome.pending.length === 0) return { result: outcome.result, deleted: 0, failed: 0 };
    let deleted = 0;
    let failed = 0;
    for (const o of outcome.pending) {
      try {
        await deleteObject(o);
        deleted += 1;
      } catch (_) {
        failed += 1;
      }
    }
    if (failed === 0) await ref.update({ [PENDING]: FV.delete(), [DUE]: FV.delete() });
    return { result: failed ? 'files_failed' : outcome.result, deleted, failed };
  }

  /** Жадвал қадами: ҳар коллекцияда `DUE <= now`, жами [cap] гача. Битта ҳужжат хатоси қолганини тўхтатмайди. */
  async function runPhotoPurgeSweep({ cap = PER_RUN_CAP } = {}) {
    const t0 = now();
    const stats = { scanned: 0, purged: 0, mark: 0, clear: 0, reschedule: 0, finish: 0, filesDeleted: 0, filesFailed: 0, errors: 0 };
    let left = cap;
    for (const collection of COLLECTIONS) {
      if (left <= 0) break;
      const snap = await db.collection(collection).where(DUE, '<=', TS.fromMillis(t0)).orderBy(DUE).limit(left).get();
      left -= snap.size;
      for (const d of snap.docs) {
        stats.scanned += 1;
        try {
          const r = await purgeOne(collection, d.id);
          if (stats[r.result] !== undefined) stats[r.result] += 1;
          stats.filesDeleted += r.deleted || 0;
          stats.filesFailed += r.failed || 0;
          if (r.result === 'files_failed') {
            log({ action: 'expiredPhotoPurge', collection, listingId: d.id, result: 'files_failed', errorCode: 'PHOTO_DELETE_FAILED', failed: r.failed });
          }
        } catch (e) {
          stats.errors += 1;
          log({ action: 'expiredPhotoPurge', collection, listingId: d.id, result: 'error', errorCode: 'PHOTO_PURGE_FAILED', message: String((e && e.message) || e).slice(0, 200) });
        }
      }
    }
    log({ action: 'expiredPhotoPurge', result: 'ok', stats, durationMs: now() - t0 });
    return stats;
  }

  return { runPhotoPurgeSweep, purgeOne };
}

module.exports = {
  createExpiredPhotoPurge, planPhotoPurge, photoPurgeEligible, isStillExpired, expiryMsOf, photoUrlsOf, dueAtMs,
  clearPhotosPatch, PURGE_AFTER_DAYS, PURGE_AFTER_MS, DUE, PURGED, PENDING, PER_RUN_CAP, COLLECTIONS, millisOf,
};
