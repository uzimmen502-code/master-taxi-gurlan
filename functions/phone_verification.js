/**
 * Telefon raqami egaligi isboti (ega 2026-12-06): FAQAT mavjud Telegram hamyon boti orqali
 * «контакт улашиш» («шу етарли» — SMS yo'q).
 *
 * Muammo (audit 2026-12-06): yangi raqam + yangi qurilma `checkDeviceBinding`da «birinchi bog'lash»
 * bilan raqam egaligini hech qanday isbotsiz token oladi. Birinchi bog'lash ishlayveradi (yangi
 * foydalanuvchilar qulflanmaydi), lekin bunday hisob TASDIQLANMAGAN hisoblanadi; darvoza yoqilganda
 * bonus olish, pul yechish va hamkor/sotuvchi ro'yxatdan o'tishi tasdiqni talab qiladi.
 *
 * Tasdiq (server, `markVerifiedByTelegram`): bot `message.contact` oladi →
 *   1) `contact.user_id === from.id` (kontakt yuboruvchining O'ZINIKI — boshqaning kontakti emas);
 *   2) yuboruvchi Telegram → AVA hisobiga mavjud bog'lash orqali bog'langan (`telegram_links`, faol);
 *   3) kontakt raqami (kanonik raqamlar) = o'sha bog'langan AVA hisob raqami.
 * Shunda `users/{uid}`: `phoneVerified: true`, `phoneVerifiedAt`, `phoneVerifiedMethod: 'telegram_contact'`,
 * `phoneVerifiedPhone` (qaysi raqam tasdiqlangan — raqam o'zgarsa tasdiq avtomatik amal qilmaydi),
 * `phoneVerifiedTelegramId`. Maydonlar faqat server yozadi (firestore.rules `walletFieldsUntouched`).
 * Har urinish — `phone_verification_events` (append-only, klient o'qimaydi; rules'da match yo'q).
 *
 * Darvoza: `settings/phone_verification.gateStage` — off | internal | pilot | public (hujjat yo'q = off,
 * ya'ni deploy hech narsani o'zgartirmaydi). internal → `testerIds`; pilot → `testerIds` + `pilotIds`;
 * public → hamma. Darvoza qo'llanadigan foydalanuvchi uchun `phoneVerified !== true` → rad
 * (`PHONE_NOT_VERIFIED`, 3 til xabar, `action: 'telegram_phone_verify'`).
 */
'use strict';

const GATE_DOC = Object.freeze({ col: 'settings', id: 'phone_verification' });
const GATE_STAGES = Object.freeze(['off', 'internal', 'pilot', 'public']);
const CODE = 'PHONE_NOT_VERIFIED';
const ACTION = 'telegram_phone_verify';
const METHOD_TELEGRAM_CONTACT = 'telegram_contact';
const EVENTS_COL = 'phone_verification_events';
const CFG_TTL_MS = 30 * 1000;

/** Foydalanuvchi matnlari — 3 til (§25: ichki kod alohida). */
const MESSAGES = Object.freeze({
  PHONE_NOT_VERIFIED: {
    uz_Cyrl: 'Бу амал учун рақамингизни Telegram орқали тасдиқланг: «Рақамни Telegram орқали тасдиқлаш» тугмасини босинг.',
    uz_Latn: 'Bu amal uçun raqamingizni Telegram orqali tasdiqlang: «Raqamni Telegram orqali tasdiqlaş» tugmasini bosing.',
    ru: 'Для этого действия подтвердите номер через Telegram: нажмите «Подтвердить номер через Telegram».',
  },
  // Qoldiqni qaytarish (2026-12-26: «pul yechish» -> «qoldiqni qaytarish», ega lug'ati): `message` LOTINCHA,
  // kirillsiz va «Avval…»/«Yetarli…» bilan boshlanmaydi — eski APK kirill matnni «kutilayotgan ariza» deb talqin
  // qiladi (wallet_topup_support WITHDRAW_BIRTH_DATE kabi).
  PHONE_NOT_VERIFIED_WITHDRAW: {
    uz_Cyrl: 'Қолдиқни қайтариш учун рақамингизни Telegram орқали тасдиқланг: «Рақамни Telegram орқали тасдиқлаш».',
    uz_Latn: 'Qoldiqni qaytariş uçun raqamingizni Telegram orqali tasdiqlang: «Raqamni Telegram orqali tasdiqlaş».',
    ru: 'Для возврата остатка подтвердите номер через Telegram: «Подтвердить номер через Telegram».',
  },
});

/** Bot javoblari (Telegram, 3 til bir xabarda — bot tilni bilmaydi). */
const BOT_TEXTS = Object.freeze({
  ask: '📱 Рақамингизни тасдиқлаш учун пастдаги «Рақамни юбориш» тугмасини босинг.\n'
    + 'Raqamingizni tasdiqlaş uçun «Raqamni yuboriş» tugmasini bosing.\n'
    + 'Чтобы подтвердить номер, нажмите «Отправить номер».',
  button: '📱 Рақамни юбориш / Raqamni yuboriş / Отправить номер',
  ok: '✅ Рақамингиз тасдиқланди. / Raqamingiz tasdiqlandi. / Номер подтверждён.',
  already: '✅ Рақамингиз аввал тасдиқланган. / Raqamingiz avval tasdiqlangan. / Номер уже подтверждён.',
  CONTACT_NOT_OWN: '❌ Фақат ЎЗ контактингизни «Рақамни юбориш» тугмаси орқали юборинг.\n'
    + 'Faqat Ö\'Z kontaktingizni «Raqamni yuboriş» tugmasi orqali yuboring.\n'
    + 'Отправьте СВОЙ контакт кнопкой «Отправить номер».',
  TELEGRAM_NOT_LINKED: '❌ Аввал AVA иловасида «Рақамни Telegram орқали тасдиқлаш» тугмасини босинг.\n'
    + 'Avval AVA ilovasida «Raqamni Telegram orqali tasdiqlaş» tugmasini bosing.\n'
    + 'Сначала нажмите в приложении AVA «Подтвердить номер через Telegram».',
  PHONE_MISMATCH: '❌ Telegram рақамингиз AVA ҳисобингиз рақамига мос эмас.\n'
    + 'Telegram raqamingiz AVA hisobingiz raqamiga mos emas.\n'
    + 'Номер Telegram не совпадает с номером аккаунта AVA.',
  USER_NOT_FOUND: '❌ AVA ҳисоби топилмади. / AVA hisobi topilmadi. / Аккаунт AVA не найден.',
});

const digitsOf = (v) => String(v == null ? '' : v).replace(/\D/g, '');

/** Kanonik raqam: 998 + 9 raqam (index.js canonicalUid bilan bir xil qoida). */
function canonicalPhone(v) {
  const d = digitsOf(v);
  return d.length === 9 ? `998${d}` : d;
}

function normalizeGateConfig(raw) {
  const d = raw && typeof raw === 'object' ? raw : {};
  const stage = String(d.gateStage || '').trim().toLowerCase();
  const ids = (arr) => new Set((Array.isArray(arr) ? arr : []).map(canonicalPhone).filter((p) => p.length >= 12));
  return {
    stage: GATE_STAGES.includes(stage) ? stage : 'off',
    testerIds: ids(d.testerIds),
    pilotIds: ids(d.pilotIds),
  };
}

/** Darvoza shu foydalanuvchiga qo'llanadimi (bosqich bo'yicha). */
function gateApplies(cfg, uid) {
  const c = cfg || normalizeGateConfig(null);
  const id = canonicalPhone(uid);
  if (c.stage === 'public') return true;
  if (c.stage === 'internal') return c.testerIds.has(id);
  if (c.stage === 'pilot') return c.testerIds.has(id) || c.pilotIds.has(id);
  return false;
}

/** Tasdiqlangan: belgi bor VA tasdiqlangan raqam = joriy hisob raqami. */
function isPhoneVerified(userData, uid) {
  const u = userData || {};
  return u.phoneVerified === true && canonicalPhone(u.phoneVerifiedPhone) === canonicalPhone(uid)
    && canonicalPhone(uid).length >= 12;
}

/**
 * Telegram kontakti tekshiruvi (sof). `contact` — Telegram `message.contact`; `fromId` — `message.from.id`;
 * `linkedUid` — `telegram_links/{fromId}` (faol) bo'yicha AVA hisobi yoki ''.
 */
function evaluateTelegramContact({ contact, fromId, linkedUid }) {
  if (!contact || typeof contact !== 'object') return { ok: false, code: 'CONTACT_MISSING' };
  const from = String(fromId == null ? '' : fromId).trim();
  const owner = String(contact.user_id == null ? '' : contact.user_id).trim();
  // Telefon kitobidan ulashilgan kontaktda `user_id` bo'lmasligi yoki boshqaniki bo'lishi mumkin.
  if (!from || !owner || owner !== from) return { ok: false, code: 'CONTACT_NOT_OWN' };
  const uid = canonicalPhone(linkedUid);
  if (uid.length < 12) return { ok: false, code: 'TELEGRAM_NOT_LINKED' };
  const phone = canonicalPhone(contact.phone_number);
  if (phone.length < 12 || phone !== uid) return { ok: false, code: 'PHONE_MISMATCH', uid };
  return { ok: true, uid, phone };
}

function messagesFor(variant) {
  return variant === 'withdraw' ? MESSAGES.PHONE_NOT_VERIFIED_WITHDRAW : MESSAGES.PHONE_NOT_VERIFIED;
}

function notVerifiedError(functions, variant) {
  const messages = messagesFor(variant);
  return new functions.https.HttpsError(
    'failed-precondition',
    variant === 'withdraw' ? messages.uz_Latn : messages.uz_Cyrl,
    { code: CODE, messages, action: ACTION },
  );
}

/** Ichki: telefon tasdig'i yo'li (bot) — boshqa modullar shu helper orqali. */
function makePhoneVerification({ db, admin, functions, canonicalUid }) {
  const ts = () => admin.firestore.FieldValue.serverTimestamp();
  const canon = (v) => (typeof canonicalUid === 'function' ? canonicalUid(v) : canonicalPhone(v));
  // Emulator testlarida kesh yo'q (sozlama test ichida almashadi).
  const ttl = process.env.FUNCTIONS_EMULATOR === 'true' ? 0 : CFG_TTL_MS;
  let cache = { at: 0, value: null };

  async function gateConfig() {
    const now = Date.now();
    if (cache.value && now - cache.at < ttl) return cache.value;
    let value;
    try {
      const snap = await db.collection(GATE_DOC.col).doc(GATE_DOC.id).get();
      value = normalizeGateConfig(snap.exists ? snap.data() : null);
    } catch (e) {
      // O'qib bo'lmasa — darvoza OFF (hozirgi xatti-harakat; hech kim to'satdan bloklanmaydi). Log'da ko'rinadi.
      console.error(JSON.stringify({ action: 'phone_gate_config', result: 'error', errorCode: 'PHONE_GATE_CONFIG_READ_FAILED' }));
      value = normalizeGateConfig(null);
    }
    cache = { at: now, value };
    return value;
  }

  /** `users` hujjati: kanonik (998…), bo'lmasa eski 9 xonali. */
  async function userDocOf(uid) {
    const id = canon(uid);
    for (const docId of [id, id.length === 12 ? id.slice(3) : '']) {
      if (!docId) continue;
      const s = await db.collection('users').doc(docId).get();
      if (s.exists) return s;
    }
    return null;
  }

  /** Darvoza shu foydalanuvchiga hozir qo'llanadimi (o'qish — faqat keshlangan sozlama). */
  async function appliesTo(uid) {
    return gateApplies(await gateConfig(), canon(uid));
  }

  /** `{ gated, verified }` — rad etmaydi (masalan, oila bonusi «skip» qiladi). */
  async function statusFor(uid) {
    const id = canon(uid);
    const cfg = await gateConfig();
    const gated = gateApplies(cfg, id);
    const snap = await userDocOf(id);
    const verified = isPhoneVerified(snap ? snap.data() : null, id);
    return { gated, verified, stage: cfg.stage };
  }

  /** Darvoza qo'llansa va tasdiq yo'q bo'lsa — `PHONE_NOT_VERIFIED`. `variant: 'withdraw'` — pul yechish matni. */
  async function assertVerifiedFor(uid, action, { variant } = {}) {
    const id = canon(uid);
    const cfg = await gateConfig();
    if (!gateApplies(cfg, id)) return { gated: false };
    const snap = await userDocOf(id);
    if (isPhoneVerified(snap ? snap.data() : null, id)) return { gated: true, verified: true };
    console.warn(JSON.stringify({
      action: String(action || 'gated_action'), result: 'refused', errorCode: CODE,
      stage: cfg.stage, userTail: id.slice(-4),
    }));
    throw notVerifiedError(functions, variant);
  }

  async function logEvent(e) {
    try {
      await db.collection(EVENTS_COL).add({ ...e, at: ts() });
    } catch (err) {
      console.error(JSON.stringify({ action: 'phone_verification_event', result: 'error', errorCode: 'EVENT_WRITE_FAILED' }));
    }
  }

  /**
   * Bot: Telegram kontakti → tasdiq. Idempotent (bir xil raqam qayta tasdiqlansa — yozuv yo'q,
   * `duplicate: true`). Qaytaradi: `{ ok, code?, duplicate?, uid? }`.
   */
  async function markVerifiedByTelegram({ contact, fromId, linkedUid }) {
    const ev = evaluateTelegramContact({ contact, fromId, linkedUid: canon(linkedUid || '') });
    const tgId = String(fromId == null ? '' : fromId).slice(0, 32);
    if (!ev.ok) {
      await logEvent({
        method: METHOD_TELEGRAM_CONTACT, result: 'refused', errorCode: ev.code,
        userTail: canon(linkedUid || '').slice(-4), telegramUserId: tgId,
      });
      console.warn(JSON.stringify({ action: 'phone_verify_telegram', result: 'refused', errorCode: ev.code }));
      return { ok: false, code: ev.code };
    }
    const snap = await userDocOf(ev.uid);
    if (!snap) {
      await logEvent({ method: METHOD_TELEGRAM_CONTACT, result: 'refused', errorCode: 'USER_NOT_FOUND', userTail: ev.uid.slice(-4), telegramUserId: tgId });
      return { ok: false, code: 'USER_NOT_FOUND' };
    }
    const ref = snap.ref;
    const res = await db.runTransaction(async (t) => {
      const s = await t.get(ref);
      const u = s.exists ? (s.data() || {}) : {};
      if (isPhoneVerified(u, ev.uid)) return { duplicate: true };
      t.set(ref, {
        phoneVerified: true,
        phoneVerifiedAt: ts(),
        phoneVerifiedMethod: METHOD_TELEGRAM_CONTACT,
        phoneVerifiedPhone: ev.uid,
        phoneVerifiedTelegramId: tgId,
        updatedAt: ts(),
      }, { merge: true });
      return { duplicate: false };
    });
    if (!res.duplicate) {
      await logEvent({ method: METHOD_TELEGRAM_CONTACT, result: 'verified', uid: ev.uid, telegramUserId: tgId });
    }
    console.log(JSON.stringify({
      action: 'phone_verify_telegram', result: res.duplicate ? 'duplicate' : 'verified', userTail: ev.uid.slice(-4),
    }));
    return { ok: true, duplicate: res.duplicate, uid: ev.uid };
  }

  function attach(exportsObj) {
    /** Ilova: o'z tasdiq holati (`gateActive` — darvoza shu foydalanuvchiga hozir qo'llanadimi). */
    exportsObj.getMyPhoneVerification = functions.https.onCall(async (data, context) => {
      if (!context || !context.auth) {
        throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
      }
      const raw = String((context.auth.token && context.auth.token.phone_number) || '');
      const uid = canon(raw);
      if (uid.length < 12) throw new functions.https.HttpsError('permission-denied', 'Phone login required');
      const cfg = await gateConfig();
      const snap = await userDocOf(uid);
      const u = snap ? (snap.data() || {}) : {};
      const verified = isPhoneVerified(u, uid);
      const at = u.phoneVerifiedAt;
      return {
        verified,
        verifiedAtMs: verified && at && typeof at.toMillis === 'function' ? at.toMillis() : null,
        method: verified ? String(u.phoneVerifiedMethod || '') : '',
        gateActive: gateApplies(cfg, uid),
      };
    });
  }

  return {
    gateConfig,
    appliesTo,
    statusFor,
    assertVerifiedFor,
    markVerifiedByTelegram,
    attach,
  };
}

module.exports = {
  GATE_DOC,
  GATE_STAGES,
  CODE,
  ACTION,
  METHOD_TELEGRAM_CONTACT,
  EVENTS_COL,
  MESSAGES,
  BOT_TEXTS,
  canonicalPhone,
  normalizeGateConfig,
  gateApplies,
  isPhoneVerified,
  evaluateTelegramContact,
  messagesFor,
  notVerifiedError,
  makePhoneVerification,
};
