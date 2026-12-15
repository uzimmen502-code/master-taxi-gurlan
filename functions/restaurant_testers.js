/**
 * Махфийлик 2-қисм, S3 (эга 2026-12-15, «ҳа»): ресторан бўлимлари / стол бронь СИНОВЧИЛАРИ рўйхати — телефонлар.
 * Шартнома: docs/privacy2_contract.md §6.
 *
 * Аввал рўйхат оммавий `settings/restaurant_sections.testerIds` ва `settings/restaurant_bookings.testerIds` да эди
 * (rules: settings/* ҳаммага ўқилади). Энди ҲАҚИҚИЙ рўйхат — `server_config/restaurant_testers` (rules'да match йўқ =
 * клиентга ёпиқ): `{sections: [998…], bookings: [998…], updatedAt}`. Сервер текширувлари шу ҳужжатдан ўқийди
 * (ҳужжат/майдон йўқ — эски оммавий майдон: миграциягача орқага мослик).
 *
 * Эски APK (≤147) синовчини ўзи текширади (`bookings.dart` visibleFor, `restaurant_sections.dart` isVisible) — рўйхат
 * унга ФАҚАТ `internal` босқичда керак (`public` — ҳамма, `off` — ҳеч ким). Шунинг учун оммавий `testerIds` фақат
 * шу ҳужжатда `internal` босқич бўлса тўлиқ ёзилади, акс ҳолда `[]`. PROPOSED (cutoff): ҳеч қачон оммага чиқмасин.
 * Янги илова: `getRestaurantsAccess({features: true})` → `{bookings, sections}` (сервер ҳисоблайди).
 */
'use strict';

const { SECTION_KEYS } = require('./restaurant_dish_index');

const PRIVATE_DOC = Object.freeze(['server_config', 'restaurant_testers']);
const KINDS = Object.freeze(['sections', 'bookings']);

/** Шу ҳужжатда `internal` босқич борми (тоза). */
function hasInternalStage(kind, cfg) {
  const c = cfg || {};
  if (kind === 'bookings') return c.stage === 'internal';
  const s = c.sections && typeof c.sections === 'object' ? c.sections : {};
  return Object.values(s).includes('internal');
}

/** Оммавий ҳужжатга ёзиладиган `testerIds` (тоза): `internal` бўлмаса — бўш. */
function publicTesterIds(kind, cfg, testerIds) {
  return hasInternalStage(kind, cfg) && Array.isArray(testerIds) ? [...testerIds] : [];
}

/**
 * Синовчилар (тоза): махфий ҳужжатда шу тур бўлса — ўша, бўлмаса оммавий ҳужжатдаги эски майдон.
 * @param {'sections'|'bookings'} kind
 * @param {object|null} privateDoc `server_config/restaurant_testers` маълумоти.
 * @param {object|null} publicDoc `settings/restaurant_*` маълумоти.
 * @param {function} [canon] телефонни каноник шаклга.
 */
function testersOf(kind, privateDoc, publicDoc, canon = (x) => String(x)) {
  const p = privateDoc && Array.isArray(privateDoc[kind]) ? privateDoc[kind] : null;
  const raw = p || (publicDoc && Array.isArray(publicDoc.testerIds) ? publicDoc.testerIds : []);
  return raw.map((x) => canon(String(x || ''))).filter(Boolean);
}

/**
 * `getRestaurantsAccess({features: true})` қўшимчаси (тоза): чақирувчига бронь ва қайси бўлимлар кўринади.
 * @return {{bookings: boolean, sections: string[]}}
 */
function featureAccessOf({ bookingsDoc, sectionsDoc, privateDoc, uid, canon }) {
  const b = bookingsDoc || null;
  const bTesters = testersOf('bookings', privateDoc, b, canon);
  const bookings = !!b && (b.stage === 'public' || (b.stage === 'internal' && !!uid && bTesters.includes(uid)));
  const s = sectionsDoc || null;
  const sTesters = testersOf('sections', privateDoc, s, canon);
  const stages = s && s.sections && typeof s.sections === 'object' ? s.sections : {};
  const sections = s ? SECTION_KEYS.filter((k) => stages[k] === 'public'
    || (stages[k] === 'internal' && !!uid && sTesters.includes(uid))) : [];
  return { bookings, sections };
}

const privateRef = (db) => db.collection(PRIVATE_DOC[0]).doc(PRIVATE_DOC[1]);

module.exports = { PRIVATE_DOC, KINDS, hasInternalStage, publicTesterIds, testersOf, featureAccessOf, privateRef };
