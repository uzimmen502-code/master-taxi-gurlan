/**
 * ҲИСОБНИ ЎЧИРИШ — якуний ўчириш қадамлари: очиқ контент, провайдер/чат ҳужжатлари, шахсий майдонларни тозалаш
 * (docs/hisobni_ochirish_2026-10-24_uz.md §5). Ҳар қадам идемпотент: қайта юритса зарарсиз.
 *
 * Майдон номлари — коддан/rules'дан тасдиқланган (A1 + инвентаризация, 2026-10-24):
 *  ads.ownerId (market) / ads.authorPhone (ish), tv_clips/tv_shop_items.ownerPhone, businesses/yuk_listings/
 *  yuk_local_drivers.ownerId, realty_listings.ownerKey (= users.realtyOwnerKey), wholesale_products.sellerId,
 *  ev_charging_stations.createdBy, schedules.driverId; ҳужжат ID = телефон: tv_shops, tv_public_profiles,
 *  wholesale_sellers, drivers, queue, driver_requests, couriers, intercity_drivers, provider_presence,
 *  support_chats, relatives.
 * Тозаланадиган шахсий майдонлар: orders.userName/address/note; trips.userName/fromAddr/toAddr (йўловчи) ва
 * trips.acceptedDriver{Name,Phone,Car,Plate} (ҳайдовчи); restaurant_bookings.userName;
 * wallet_topup/withdraw_requests.telegram*; wallet_withdraw_requests.payoutCard*.
 * Молиявий калитлар (userPhone/uid) ЎЗГАРМАЙДИ — 3 йил сақланади (web/delete-account.html).
 * Истисно — хизмат буюртмалари (эга 2026-12-07, `redact_service_orders`): гилам/сут/мой ёзувларидан телефон ҳам
 * олинади (web/delete-account.html: «телефон боғлиқлиги олиб ташланган ҳолда»); summa/ҳолат/сана/курьер — қолади.
 *
 * ЎЧИРИЛМАЙДИ (UNKNOWN/кейинга): comments/ratings ва AVAGram'дан бошқа likes (муаллиф бўйича индекс йўқ; AVAGram
 * лайклари `liked_tv_clips` кўзгуси орқали ўчади — account_deletion.js `delete_tv_likes`, эга 2026-12-15), relative_phone_watchers,
 * notifications, admin_news (шахсий хабарлар), давра постлари/чати ва шажара (эга: кейинга; давра АЛБОМИДАГИ ўз
 * суратлари — ўчади, эга 2026-12-07), topup_receipts (молиявий далил), logistics/* (escrow далили),
 * restaurants/* (эга блокланади).
 */
'use strict';

const { MARK } = require('./account_deletion_hide');
const { ACTIVE } = require('./account_deletion_core');
const { circleAlbumLocation, deleteOwnAlbumPhoto } = require('./circle_album');
const { TV_UID_MEDIA_ROOTS } = require('./tv_clip_media_path');

const PAGE = 400;
const uniq = (arr) => [...new Set(arr.filter((x) => typeof x === 'string' && x !== ''))];
/** `tutor_profiles` даги шахсий майдонлар (tutors.js `normalizeProfile` + Telegram ҳолати). */
const TUTOR_PII_FIELDS = Object.freeze(['fullName', 'photoUrl', 'centerName', 'telegram', 'phone', 'certificates',
  'tg', 'tgNextCheckAt']);

/**
 * Хизмат буюртмалари — шахсий майдонлар (эга 2026-12-07: «фойдаланувчи умуман аккаунтини ўчирса майли ўчирилсин»).
 * Майдонлар коддан: `placeCarpetWashOrder`/`placeAgroPickupOrder` (index.js: customerPhone = телефон, customerId = users
 * ҳужжат ID = телефон, customerName, pickupAddress, note, pickupLat/Lng) ва `oil_change_repository.dart createBooking`
 * (uid = телефон, phone, name, vehicleLabel — давлат рақами билан). Қолади: summa (finalPrice/priceFrom), ҳолат, саналар,
 * курьер (pickup/returnCourierId, тўлов майдонлари — courier_task_payout), ҳудуд (regionId/districtId), миқдорлар.
 * `keys` — қидириш майдони ва identity тўплами (`forms` — телефон шакллари, `ids` — рақамли ID'лар).
 * `active` — фаол ҳолатлар (account_deletion_core ACTIVE, ягона манба): ўчириш блоклайди; бу ерда яна текширилади.
 */
const SERVICE_ORDER_PII = Object.freeze([
  {
    col: 'carpet_wash_orders', active: ACTIVE.carpet,
    keys: [['customerPhone', 'forms'], ['customerId', 'ids']],
    fields: ['customerPhone', 'customerId', 'customerName', 'pickupAddress', 'note', 'pickupLat', 'pickupLng'],
  },
  {
    col: 'agro_pickup_orders', active: ACTIVE.agro,
    keys: [['customerPhone', 'forms'], ['customerId', 'ids']],
    fields: ['customerPhone', 'customerId', 'customerName', 'pickupAddress', 'note', 'pickupLat', 'pickupLng'],
  },
  {
    col: 'oil_change_bookings', active: ACTIVE.oilBooking,
    keys: [['uid', 'ids']],
    fields: ['uid', 'phone', 'name', 'vehicleLabel'],
  },
]);

function createContentSteps({ db, admin, auth, deleteStoragePrefix, deleteStoragePath }) {
  const FV = admin.firestore.FieldValue;
  const storagePrefix = deleteStoragePrefix || (async () => {});
  const storagePath = deleteStoragePath || (async () => {});

  /**
   * Телефонсиз юклаш папкалари (эга 2026-12-15): `tv_clips_u/<Auth uid>/`, `tv_profile_u/<Auth uid>/`. Uid — телефон
   * бўйича Auth'дан (Auth ёзуви кейинроқ `auth_delete` қадамида ўчади). Ёзув йўқ — ''; бошқа хато — қадам йиқилади
   * ва қайта юритилади (қадамлар идемпотент).
   */
  async function authUidOf(d12) {
    if (!auth || !d12) return '';
    try {
      const u = await auth.getUserByPhoneNumber(`+${d12}`);
      const uid = String((u && u.uid) || '');
      return /^[A-Za-z0-9_-]{1,128}$/.test(uid) ? uid : '';
    } catch (e) {
      if (e && e.code === 'auth/user-not-found') return '';
      throw e;
    }
  }

  /** `field == value` бўйича саҳифалаб (ҳужжат ID тартибида, startAfter курсор) `fn(docSnap)` чақиради. */
  async function eachDoc(col, field, value, fn) {
    let last = null;
    // eslint-disable-next-line no-constant-condition
    while (true) {
      let q = db.collection(col).where(field, '==', value).limit(PAGE);
      if (last) q = q.startAfter(last);
      const snap = await q.get();
      if (snap.empty) return;
      for (const d of snap.docs) await fn(d);
      last = snap.docs[snap.docs.length - 1];
      if (snap.size < PAGE) return;
    }
  }

  async function deleteWhere(col, field, values) {
    let n = 0;
    for (const v of uniq(values)) {
      await eachDoc(col, field, v, async (d) => { await db.recursiveDelete(d.ref); n += 1; });
    }
    return n;
  }

  /** Ота ҳужжат йўқ бўлса ҳам ости-коллекциялар қолиши мумкин (виртуал ота: relatives/{uid}) — доим recursiveDelete. */
  async function deleteDocIds(col, ids) {
    let n = 0;
    for (const id of uniq(ids)) {
      const ref = db.collection(col).doc(id);
      const s = await ref.get();
      await db.recursiveDelete(ref);
      if (s.exists) n += 1;
    }
    return n;
  }

  /** `fields` ни `update`+delete билан олиб ташлайди (ҳужжат ўзи қолади). */
  async function stripFields(col, field, values, fields) {
    let n = 0;
    const patch = {};
    for (const f of fields) patch[f] = FV.delete();
    for (const v of uniq(values)) {
      await eachDoc(col, field, v, async (d) => {
        const data = d.data() || {};
        if (!fields.some((f) => f in data)) return;
        await d.ref.update(patch);
        n += 1;
      });
    }
    return n;
  }

  const STEPS = [
    {
      name: 'delete_public_content',
      async run({ identity }) {
        const c = {};
        c.ads = await deleteWhere('ads', 'ownerId', identity.ids) + await deleteWhere('ads', 'authorPhone', identity.forms);
        c.tvClips = await deleteWhere('tv_clips', 'ownerPhone', identity.forms);
        c.tvShopItems = await deleteWhere('tv_shop_items', 'ownerPhone', identity.forms);
        c.businesses = await deleteWhere('businesses', 'ownerId', identity.ids);
        c.yuk = await deleteWhere('yuk_listings', 'ownerId', identity.ids)
          + await deleteWhere('yuk_local_drivers', 'ownerId', identity.ids);
        c.realty = await deleteWhere('realty_listings', 'ownerKey', identity.realtyOwnerKeys);
        c.wholesaleProducts = await deleteWhere('wholesale_products', 'sellerId', identity.ids);
        const phoneIds = [identity.d12, identity.d9];
        c.byId = await deleteDocIds('tv_shops', phoneIds)
          + await deleteDocIds('tv_public_profiles', phoneIds)
          + await deleteDocIds('wholesale_sellers', phoneIds);
        for (const p of phoneIds) {
          for (const root of ['ads', 'wholesale_products', 'profiles', 'relatives', 'tv_clips', 'tv_profile', 'tv_shop']) {
            await storagePrefix(`${root}/${p}/`);
          }
        }
        const authUid = await authUidOf(identity.d12);
        if (authUid) {
          for (const root of TV_UID_MEDIA_ROOTS) await storagePrefix(`${root}/${authUid}/`);
        }
        return c;
      },
    },
    {
      name: 'delete_view_stats',
      /**
       * Дўкон/эълон кўришлари статистикаси (эга 2026-12-17 «ҳа»): кунлик `shop_stats/{ownerPhone}_{yyyymmdd}`
       * (shop_stats.js:16; `ownerPhone` — 12 хонали шакл) ва «жами» `shop_stats_total/{ownerPhone}` (daily_digest.js).
       * Рақам қайта берилса янги эга эски сонларни кўрмасин (rules: эга ўз кунлик ҳужжатини ID билан ўқийди).
       * Тартиб: аввал кунлик ҳужжатлар, КЕЙИН жами — кунлик иш (`accumulateViewTotals`) жамини транзакцияда фақат манба
       * кунлик ҳужжат ҳали бор бўлса ёзади, шунда ўчган ҳисобга жами қайта пайдо бўлмайди. `delete_public_content`дан
       * кейин: дўкон/маҳсулот/йўналиш ўчгач `recordShopEvent` янги кунлик ҳужжат очмайди. Ости-коллекция йўқ — batch
       * (PAGE). Идемпотент: қайта юритса 0/0. Натижада фақат сонлар (телефон йўқ).
       */
      async run({ identity }) {
        const c = { daily: 0, totals: 0 };
        const owners = uniq((identity.forms || []).filter((x) => /^998\d{9}$/.test(x)));
        for (const p of owners) {
          // eslint-disable-next-line no-constant-condition
          while (true) {
            const snap = await db.collection('shop_stats').where('ownerPhone', '==', p).select().limit(PAGE).get();
            if (snap.empty) break;
            const b = db.batch();
            snap.docs.forEach((d) => b.delete(d.ref));
            await b.commit();
            c.daily += snap.size;
            if (snap.size < PAGE) break;
          }
        }
        for (const p of owners) {
          const ref = db.collection('shop_stats_total').doc(p);
          if ((await ref.get()).exists) {
            await ref.delete();
            c.totals += 1;
          }
        }
        return c;
      },
    },
    {
      name: 'close_sm_partner',
      /**
       * «AVA ҳамкори» (эга 2026-12-03 аудит): ҳамкор ҳужжати ҳолати 'deleted' ва шахсий майдонлари (Ф.И.Ш., манзил, харитадаги
       * жой, телефон) тозаланади — `history/v{n}` нусхаларида ҳам; маҳсулотлари каталогдан яширилади. Маҳсулот ҳужжатлари ва
       * тарихдаги оферта қабули (юридик далил) қолади: эски буюртмалар, чеклар ва ҳамкор тўлови ҳисоб-китоби уларга таянади.
       * Тугалланмаган буюртма бўлса — ўчириш аввалроқ тўхтайди (account_deletion_core SM_PARTNER_ORDER_ACTIVE).
       */
      async run({ identity }) {
        const { partnerKeyOf } = require('./supermarket'); // кеч юклаш — айланма require бўлмасин
        const c = { partners: 0, offers: 0 };
        for (const id of uniq([identity.d12, identity.d9])) {
          const ref = db.collection('sm_partners').doc(id);
          const s = await ref.get();
          if (s.exists && (s.data() || {}).status !== 'deleted') {
            await ref.update({
              status: 'deleted', statusReason: '', deletedAt: FV.serverTimestamp(), updatedAt: FV.serverTimestamp(),
              ownerName: FV.delete(), address: FV.delete(), lat: FV.delete(), lng: FV.delete(), phone: FV.delete(), stir: FV.delete(),
            });
            c.partners += 1;
          }
          // Тарих нусхалари (эга 2026-12-03 аудит «тузат»): шахсий майдонлар тозаланади; оферта қабули, мақом, версия — қолади.
          const hist = await ref.collection('history').limit(500).get();
          for (const h of hist.docs) {
            const x = h.data() || {};
            if (['ownerName', 'address', 'lat', 'lng', 'phone', 'stir'].some((k) => k in x)) {
              await h.ref.update({ ownerName: FV.delete(), address: FV.delete(), lat: FV.delete(), lng: FV.delete(), phone: FV.delete(), stir: FV.delete(), piiRedactedAt: FV.serverTimestamp() });
              c.history = (c.history || 0) + 1;
            }
          }
          await eachDoc('platform_products', 'smPartnerKey', partnerKeyOf(id), async (d) => {
            const x = d.data() || {};
            if (x.smDeleted === true && x.smStatus === 'hidden') return;
            await d.ref.update({ smDeleted: true, smPartnerLeft: true, smStatus: 'hidden', updatedAt: FV.serverTimestamp() });
            c.offers += 1;
          });
        }
        return c;
      },
    },
    {
      name: 'release_ev_stations',
      /** Станция жамоат инфратузилмаси: қолади, фақат эга боғланиши олинади; яширилган бўлса қайта фаоллаштирилади. */
      async run({ identity, uid }) {
        let n = 0;
        for (const v of uniq(identity.ids)) {
          await eachDoc('ev_charging_stations', 'createdBy', v, async (d) => {
            const data = d.data() || {};
            const patch = { createdBy: '' };
            if (data[MARK] === true) {
              patch.isActive = true;
              patch[MARK] = FV.delete();
              await db.collection('account_deletions').doc(uid).collection('hidden').doc(`ev_stations__${d.id}`)
                .set({ restored: true, restoredAt: FV.serverTimestamp() }, { merge: true });
            }
            await d.ref.update(patch);
            n += 1;
          });
        }
        return { stations: n };
      },
    },
    {
      name: 'delete_provider_and_support',
      async run({ identity }) {
        const ids = [identity.d12, identity.d9];
        const c = {};
        for (const col of ['drivers', 'queue', 'driver_requests', 'couriers', 'intercity_drivers', 'provider_presence',
          'support_chats', 'relatives']) {
          c[col] = await deleteDocIds(col, ids);
        }
        c.schedules = await deleteWhere('schedules', 'driverId', identity.ids);
        return c;
      },
    },
    {
      name: 'anonymize_records',
      async run({ identity }) {
        const c = {};
        c.orders = await stripFields('orders', 'userPhone', identity.forms, ['userName', 'address', 'note']);
        c.tripsPassenger = await stripFields('trips', 'userPhone', identity.forms, ['userName', 'fromAddr', 'toAddr']);
        const driverFields = ['acceptedDriverName', 'acceptedDriverPhone', 'acceptedDriverCar', 'acceptedDriverPlate'];
        c.tripsDriver = await stripFields('trips', 'driverId', identity.ids, driverFields)
          + await stripFields('trips', 'acceptedDriverId', identity.ids, driverFields);
        c.bookings = await stripFields('restaurant_bookings', 'userPhone', identity.forms, ['userName']);
        const tg = ['telegramUserId', 'telegramChatId', 'telegramUsername'];
        c.topups = await stripFields('wallet_topup_requests', 'uid', identity.ids, tg);
        c.withdraws = await stripFields('wallet_withdraw_requests', 'uid', identity.ids,
          [...tg, 'payoutCardNumber', 'payoutCardHolder']);
        return c;
      },
    },
    {
      name: 'redact_tutor_profile',
      /**
       * «Ўқув марказлари ва репетиторлар» (S4, аудит 2026-12-07; tutors.js): оммавий карточка (`tutor_cards`),
       * телефон ёзуви (`tutor_contacts`) ва статистика (`tutor_stats`) ўчирилади; `tutor_profiles` дан шахсий
       * майдонлар олинади. Профил ҳужжати ЎЗИ ҚОЛАДИ — бепул давр телефон рақамига БИР МАРТА (эга 2026-11-28,
       * tutors.js: «ҳужжат ўчирилмайди»), шунинг учун давр майдонлари (freeUntil, paidUntil…) сақланади.
       * `tutor_events` (ўзгармас, PII'сиз) тегилмайди — фақат битта `account_deleted` ҳодисаси қўшилади.
       * ID доим 12 хонали (`personKeyOf`). Идемпотент: қайта юритса ўзгариш 0.
       */
      async run({ identity }) {
        const c = { profiles: 0, cards: 0, contacts: 0, stats: 0 };
        const id = identity.d12;
        for (const col of ['tutor_cards', 'tutor_contacts', 'tutor_stats']) {
          const ref = db.collection(col).doc(id);
          if ((await ref.get()).exists) {
            await ref.delete();
            c[col.slice('tutor_'.length)] += 1;
          }
        }
        const ref = db.collection('tutor_profiles').doc(id);
        const snap = await ref.get();
        // Махфийлик S4 (эга 2026-12-15): тасодифий ID'ли нусхалар (`tutor_cards_v2` / `tutor_contacts_v2`, ID —
        // профилдаги `cardId`) ҳам ўчади; ҳисоб — ўша `cards`/`contacts` калитларида.
        const cardId = snap.exists ? String((snap.data() || {}).cardId || '') : '';
        if (/^tc_[0-9a-f]{24}$/.test(cardId)) {
          for (const [col, key] of [['tutor_cards_v2', 'cards'], ['tutor_contacts_v2', 'contacts']]) {
            const r = db.collection(col).doc(cardId);
            if ((await r.get()).exists) {
              await r.delete();
              c[key] += 1;
            }
          }
        }
        if (snap.exists) {
          const p = snap.data() || {};
          const pii = TUTOR_PII_FIELDS.filter((f) => f in p);
          if (pii.length || p.ownerState !== 'deleted' || p.listed !== false) {
            const patch = { ownerState: 'deleted', ownerStateAt: FV.serverTimestamp(), listed: false,
              piiRedactedAt: FV.serverTimestamp(), updatedAt: FV.serverTimestamp() };
            for (const f of TUTOR_PII_FIELDS) patch[f] = FV.delete();
            const b = db.batch();
            b.update(ref, patch);
            b.create(db.collection('tutor_events').doc(), {
              tutorId: id, type: 'account_deleted', fields: pii, actor: 'account_deletion', at: FV.serverTimestamp(),
            });
            await b.commit();
            c.profiles += 1;
          }
        }
        return c;
      },
    },
    {
      name: 'redact_service_orders',
      /**
       * Гилам / сут / мой буюртмалари (эга 2026-12-07): буюртма ЁЗУВИ қолади (ҳисоб-китоб, курьер тўлови), шахсий
       * майдонлар — телефон (калит ҳам), исм, манзил, харитадаги нуқта, изоҳ, машина рақами — олинади, `piiRedactedAt`.
       * Фаол буюртма тегилмайди (`skippedActive`; блокловчи текширувдан кейин янги буюртма тушган бўлса).
       * Идемпотент: калит майдони олингач ёзув қайта топилмайди — иккинчи юриш 0.
       */
      async run({ identity }) {
        const c = { carpet: 0, agro: 0, oil: 0, skippedActive: 0 };
        const label = { carpet_wash_orders: 'carpet', agro_pickup_orders: 'agro', oil_change_bookings: 'oil' };
        const skipped = new Set(); // бир ёзув икки калит бўйича топилиши мумкин — бир марта санаймиз
        for (const spec of SERVICE_ORDER_PII) {
          const patch = { piiRedactedAt: FV.serverTimestamp() };
          for (const f of spec.fields) patch[f] = FV.delete();
          for (const [field, set] of spec.keys) {
            for (const v of uniq(identity[set] || [])) {
              await eachDoc(spec.col, field, v, async (d) => {
                const x = d.data() || {};
                if (spec.active.includes(String(x.status == null ? '' : x.status))) {
                  skipped.add(d.ref.path);
                  return;
                }
                if (!spec.fields.some((f) => f in x)) return;
                await d.ref.update(patch);
                c[label[spec.col]] += 1;
              });
            }
          }
        }
        c.skippedActive = skipped.size;
        return c;
      },
    },
    {
      name: 'delete_circle_album_photos',
      /**
       * Давра албоми (эга 2026-12-07 «ҳа»): ўчираётган фойдаланувчининг ЎЗИ юклаган суратлари (Storage файли + ёзув)
       * барча давраларда (чиққанларида ҳам). Бошқа аъзолар суратлари ва давранинг ўзи тегилмайди. Файл йўли фақат шу
       * давра албоми ва бошқа ёзув ишлатмаётган бўлса ўчади (circle_album.js). Идемпотент: ёзув ўчгач қайта топилмайди.
       */
      async run({ identity }) {
        const c = { photos: 0, files: 0, filesKept: 0, skipped: 0 };
        for (const v of uniq(identity.ids)) {
          let last = null;
          // eslint-disable-next-line no-constant-condition
          while (true) {
            let q = db.collectionGroup('album').where('uploaderId', '==', v).limit(PAGE);
            if (last) q = q.startAfter(last);
            const snap = await q.get();
            if (snap.empty) break;
            for (const d of snap.docs) {
              const loc = circleAlbumLocation(d.ref);
              if (!loc) { c.skipped += 1; continue; }
              const r = await deleteOwnAlbumPhoto({ db, deleteObject: storagePath }, d.ref, d.data() || {}, loc.circleId);
              c.photos += 1;
              if (r.file === 'deleted') c.files += 1;
              if (r.file === 'kept_shared') c.filesKept += 1;
            }
            last = snap.docs[snap.docs.length - 1];
            if (snap.size < PAGE) break;
          }
        }
        return c;
      },
    },
  ];

  return { STEPS };
}

module.exports = { createContentSteps, TUTOR_PII_FIELDS, SERVICE_ORDER_PII };
