/**
 * `settings/device_security` — qurilma kirishi sozlamalari (ega 2026-12-06, «розиман» b/c-band).
 *
 *  - `legacyRawKeysAccepted` (bool, hujjat/maydon yo'q = TRUE): o'tish davrida server eski
 *    (xom hash ID'li) `device_bindings` hujjatlarini ham taniydi. Migratsiya
 *    (functions/tools/migrate_device_binding_keys.js) tugab, tekshirilgach ega FALSE qiladi.
 *  - `appCheckMode` ('off' | 'monitor' | 'enforce', yo'q = 'monitor'): auth callable'lar App Check
 *    tokenini tekshiradi. `monitor` — faqat log (`action: 'app_check'`, result valid|invalid|missing),
 *    HECH QACHON rad etmaydi; `enforce` — token yaroqsiz/yo'q bo'lsa `APP_CHECK_REQUIRED`.
 *    Faqat telefon (Android) callable'lariga; web (QR, admin panel) — App Check yo'q, ularga qo'llanmaydi.
 *
 * Issiq yo'l (checkDeviceBinding) uchun 30 s instansiya keshi; emulator testlarida kesh yo'q.
 */
'use strict';

const DOC = Object.freeze({ col: 'settings', id: 'device_security' });
const APP_CHECK_MODES = Object.freeze(['off', 'monitor', 'enforce']);
const CFG_TTL_MS = 30 * 1000;

const MESSAGES = Object.freeze({
  APP_CHECK_REQUIRED: {
    uz_Cyrl: 'Илова текширувдан ўтмади. AVA иловасини Google Play\'дан ўрнатинг ёки янгиланг.',
    uz_Latn: 'Ilova tekshiruvdan ötmadi. AVA ilovasini Google Play\'dan örnating yoki yangilang.',
    ru: 'Приложение не прошло проверку. Установите или обновите AVA из Google Play.',
  },
});

function normalizeDeviceSecurityConfig(raw) {
  const d = raw && typeof raw === 'object' ? raw : {};
  const mode = String(d.appCheckMode || '').trim().toLowerCase();
  return {
    legacyRawKeysAccepted: d.legacyRawKeysAccepted !== false,
    appCheckMode: APP_CHECK_MODES.includes(mode) ? mode : 'monitor',
  };
}

/**
 * App Check holati. firebase-functions v1 (4.9.0) `onCall`: yaroqli token → `context.app` to'ldiriladi;
 * yaroqsiz token — `enforceAppCheck` yo'q bo'lsa SDK ogohlantirib o'tkazadi (`context.app` yo'q);
 * sarlavha yo'q → missing.
 */
function appCheckStatusOf(context) {
  if (context && context.app) return 'valid';
  const req = context && context.rawRequest;
  let header = '';
  if (req) {
    if (typeof req.header === 'function') header = String(req.header('X-Firebase-AppCheck') || '');
    else header = String((req.headers || {})['x-firebase-appcheck'] || '');
  }
  return header ? 'invalid' : 'missing';
}

/** Rejim + holat → ruxsat. `off`/`monitor` — doim ruxsat; `enforce` — faqat `valid`. */
function appCheckAllows(mode, status) {
  return mode !== 'enforce' || status === 'valid';
}

function makeDeviceSecurityConfig({ db, functions }) {
  const ttl = process.env.FUNCTIONS_EMULATOR === 'true' ? 0 : CFG_TTL_MS;
  let cache = { at: 0, value: null };

  async function get() {
    const now = Date.now();
    if (cache.value && now - cache.at < ttl) return cache.value;
    let value;
    try {
      const snap = await db.collection(DOC.col).doc(DOC.id).get();
      value = normalizeDeviceSecurityConfig(snap.exists ? snap.data() : null);
    } catch (e) {
      // O'qib bo'lmasa — xavfsiz standart: eski hujjatlar taniladi (hech kim qulflanmaydi), App Check monitor.
      console.error(JSON.stringify({ action: 'device_security_config', result: 'error', errorCode: 'DEVICE_SECURITY_CONFIG_READ_FAILED' }));
      value = normalizeDeviceSecurityConfig(null);
    }
    cache = { at: now, value };
    return value;
  }

  /**
   * Callable boshida: holatni log qiladi; `enforce` rejimida token yaroqsiz bo'lsa rad etadi.
   * `cfg` berilsa qayta o'qilmaydi.
   */
  async function checkAppCheck(context, fn, cfg) {
    const c = cfg || await get();
    const status = appCheckStatusOf(context);
    if (c.appCheckMode !== 'off') {
      console.log(JSON.stringify({ action: 'app_check', fn: String(fn || ''), result: status, mode: c.appCheckMode }));
    }
    if (!appCheckAllows(c.appCheckMode, status)) {
      throw new functions.https.HttpsError('failed-precondition', MESSAGES.APP_CHECK_REQUIRED.uz_Cyrl, {
        code: 'APP_CHECK_REQUIRED', messages: MESSAGES.APP_CHECK_REQUIRED,
      });
    }
    return status;
  }

  return { get, checkAppCheck };
}

module.exports = {
  DOC,
  APP_CHECK_MODES,
  MESSAGES,
  normalizeDeviceSecurityConfig,
  appCheckStatusOf,
  appCheckAllows,
  makeDeviceSecurityConfig,
};
