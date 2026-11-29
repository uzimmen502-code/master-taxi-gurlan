/**
 * Kompyuterda QR orqali kirish — WhatsApp Web uslubi (ega 2026-11-28, 10-band).
 *
 * Nega: hamkorlar (ulgurji sotuvchilar) mahsulotni kompyuterdan qo'shishi kerak. Oddiy web kirish
 * (telefon + brauzer fingerprint) mavjud hisobda «Бу сизми?» orqali bog'lanishni BRAUZERGA KO'CHIRADI
 * (telefon bog'lanishdan chiqadi). QR kirish telefon bog'lanishiga TEGMAYDI — alohida web sessiya.
 *
 * Oqim:
 *  1. Web `qrLoginStart` (auth yo'q) → {sid, secret, watchId, expiresAtMs, qrPayload}. QR'da faqat `sid`.
 *     `secret` va `watchId` faqat shu brauzerda (QR'da YO'Q).
 *  2. Web `qr_login_watch/{watchId}` hujjatini tinglaydi (rules: faqat `get`, `list` yo'q; watchId —
 *     256 bit tasodifiy = «sirni bilgan o'qiydi»). Hujjatda faqat {status, expiresAt} — PII/token YO'Q.
 *  3. Bog'langan telefon (auth + joriy alias qurilmasi) QR'ni skanerlaydi → `qrLoginPeek` (pending →
 *     scanned, egasi = shu telefon) → «Компьютерда киришни тасдиқлайсизми?» → `qrLoginApprove`.
 *  4. Web status `approved` ni ko'radi → `qrLoginConsume({sid, secret})` — bir martalik, tranzaksiyada
 *     approved → consumed + `qr_web_sessions/{wsid}` (active) + custom token (faqat javobda).
 *  5. Ega 2026-11-28: doimiy web kirish YO'Q — «ҳар сафар кирганда янгидан сканерлаш», brauzer yopilsa
 *     yoki kompyuter o'chib-yonsa — tizimdan ajraladi. Klient Firebase Auth'ni SESSION persistence bilan
 *     ochadi (vkladka yopilsa token yo'qoladi); jim qayta kirish (renew) YO'Q. Server sessiyasi
 *     heartbeat bilan yashaydi (`qrWebSessionHeartbeat`, PROPOSED: har 5 daq., 15 daq. jim qolsa —
 *     expired). Telefondan «Компьютерни тизимдан чиқариш» → revoked + hisob refresh token'lari bekor
 *     (telefon o'zi darhol qayta kiradi); web sessiya hujjatini tinglab darhol chiqadi.
 *  6. Ega 2026-11-29: bitta raqam bilan oddiy web — 7 tagacha, admin panel — 10 tagacha faol sessiya
 *     (har target alohida, QR_WEB.MAX_ACTIVE_SESSIONS — yagona manba). Chegaradan oshsa — shu target'ning
 *     ENG ESKI sessiyasi shu tranzaksiyada `revoked` (revokedBy `replaced_oldest`; «эскиси ёпилсин»).
 *
 * Holatlar (yagona manba — QR_STATES / canTransitionQr): pending → scanned → approved → consumed;
 * istalgan faol holat → expired; scanned → rejected; pending/scanned → cancelled.
 *
 * Bosqich (42-qoida): `server_config/qr_web_login` {stage: off|internal|public, testerIds}. Hujjat yo'q
 * → OFF. «Чиқиш» va ro'yxat OFF'da ham ishlaydi (xavfsizlik).
 *
 * Audit: `device_binding_events` (mavjud, append-only, faqat server) — action `qr_*`.
 * Rate limit: `device_binding_rate` (mavjud) — `q*_` prefikslari.
 *
 * Admin panel QR orqali (ega 2026-11-29, «2»-variant): `qrLoginStart({target: 'admin'})` — QR sessiya va
 * web sessiyada `target: 'admin'`. PIN shart emas; tasdiq — bog'langan telefon + HOZIRGI panel roli
 * (`admin_pin.PANEL_ROLES`), rol tekshiruvi peek, approve, consume va har heartbeat'da (tranzaksiya ichida).
 * Telefon tasdiqlashda `confirmTarget: 'admin'` yuborishi shart — eski ilova (umumiy «Компьютерда
 * кириш» matni) admin QR'ni tasdiqlay olmaydi (aldab tasdiqlatishdan himoya). Audit: device_binding_events
 * (channel `qr_admin`) + `admin_audit` kind `admin_qr_login`. Sessiya chegarasi har target uchun alohida
 * (ega tasdiqladi 2026-11-29). Bosqich: umumiy `stage` + `adminEnabled: false` — faqat admin QR'ni
 * o'chiruvchi kalit (ega tasdiqladi; maydon yo'q = yoqiq). Kirish xabari — faqat shu adminning o'ziga.
 */
'use strict';

const crypto = require('crypto');

const QR_WEB = Object.freeze({
  QR_TTL_MS: 2 * 60 * 1000,
  /** Telefon tasdiqlagach web shu vaqt ichida token olishi kerak. */
  CONSUME_WINDOW_MS: 60 * 1000,
  /**
   * PROPOSED (arzon): web har 5 daqiqada heartbeat yuboradi; 15 daqiqa jim qolsa (vkladka yopildi,
   * kompyuter o'chdi/uxladi) sessiya expired. 30 kunlik umr olib tashlandi (ega 2026-11-28).
   */
  HEARTBEAT_INTERVAL_MS: 5 * 60 * 1000,
  IDLE_TIMEOUT_MS: 15 * 60 * 1000,
  /**
   * Ega 2026-11-29: «Админ учун: 1 та телефон орқали 10 тагача веб Админ очилсин. Оддий фойдаланувчи
   * учун: 1 та телефон орқали 7 тагача веб версия очилсин», «эскиси ёпилсин». Har target alohida
   * sanaladi; oshsa — eng eski(lar) revoked (`replaced_oldest`). Avvalgi «1 raqam = 1 kompyuter» bekor.
   */
  MAX_ACTIVE_SESSIONS: Object.freeze({ user: 7, admin: 10 }),
  RATE_WINDOW_MS: 60 * 60 * 1000,
  /** CGNAT: UZ mobil operatorlarida ko'p abonent bitta IP'da; bitta QR sahifasi soatiga ≤6 ta. */
  RATE_START_PER_IP: 120,
  /** Firestore TTL (expireAt) — QR hujjatlari muddatidan shuncha keyin o'chiriladi (TTL siyosati yoqilsa). */
  TTL_GRACE_MS: 24 * 60 * 60 * 1000,
  RATE_CONSUME_PER_IP: 60,
  RATE_APPROVER_PER_PHONE: 20,
  RATE_HEARTBEAT_PER_SESSION: 40,
  // Ega 2026-11-28: QR tasdig'idan keyin pul chiqimi bloki YO'Q («тасдиқлаяптику ўзи эканлигини»).
  // Telefon bog'lanishidagi yangi qurilma 24 soat qoidasi o'zgarmagan (device_security.js).
  /** Ro'yxat (7 user + 10 admin + zaxira). */
  LIST_LIMIT: 30,
  /** Consume tranzaksiyasida o'qiladigan faol sessiyalar chegarasi (muddati o'tganlari shu yerda yopiladi). */
  CONSUME_SCAN_LIMIT: 60,
});

const QR_COL = Object.freeze({
  SESSIONS: 'qr_login_sessions',
  WATCH: 'qr_login_watch',
  WEB_SESSIONS: 'qr_web_sessions',
  /**
   * `{phone}_{target}` — faqat server (rules'da match yo'q). Parallel consume'larni ketma-ket qiladi:
   * har consume tranzaksiyasi shu hujjatni o'qib-yozadi (aks holda ikkala tranzaksiya bir xil 6 ta
   * sessiyani ko'rib, chegara 7 dan oshib ketardi).
   */
  SLOTS: 'qr_web_slots',
  CONFIG: ['server_config', 'qr_web_login'],
});

const QR_STATES = Object.freeze({
  PENDING: 'pending',
  SCANNED: 'scanned',
  APPROVED: 'approved',
  CONSUMED: 'consumed',
  REJECTED: 'rejected',
  EXPIRED: 'expired',
  CANCELLED: 'cancelled',
});

const TRANSITIONS = Object.freeze({
  pending: ['scanned', 'approved', 'rejected', 'expired', 'cancelled'],
  scanned: ['scanned', 'approved', 'rejected', 'expired', 'cancelled'],
  approved: ['consumed', 'expired'],
  consumed: [],
  rejected: [],
  expired: [],
  cancelled: [],
});

const STAGES = Object.freeze(['off', 'internal', 'public']);

/** QR kirish maqsadi: oddiy ilova (web) yoki admin panel (ega 2026-11-29). */
const QR_TARGETS = Object.freeze({ USER: 'user', ADMIN: 'admin' });
const QR_PREFIX = 'AVAQR1:';
const SID_RE = /^[a-f0-9]{32}$/;
const SECRET_RE = /^[a-f0-9]{64}$/;
const WSID_RE = /^[a-f0-9]{32}$/;

const MESSAGES = Object.freeze({
  QR_LOGIN_DISABLED: {
    uz_Cyrl: 'Компьютерда QR орқали кириш ҳозирча ёпиқ.',
    uz_Latn: 'Kompyuterda QR orqali kiriş hozirça yopiq.',
    ru: 'Вход на компьютере по QR пока недоступен.',
  },
  QR_SESSION_INVALID: {
    uz_Cyrl: 'QR код эскирган ёки нотўғри. Компьютердаги янги QR кодни сканерланг.',
    uz_Latn: 'QR kod eskirgan yoki notöğri. Kompyuterdagi yangi QR kodni skanerlang.',
    ru: 'QR-код устарел или неверный. Отсканируйте новый QR-код на компьютере.',
  },
  QR_SESSION_OTHER_USER: {
    uz_Cyrl: 'Бу QR кодни бошқа телефон сканерлаган.',
    uz_Latn: 'Bu QR kodni boşqa telefon skanerlagan.',
    ru: 'Этот QR-код уже отсканирован другим телефоном.',
  },
  QR_SESSION_NOT_PENDING: {
    uz_Cyrl: 'Бу QR код аллақачон ишлатилган ёки муддати тугаган.',
    uz_Latn: 'Bu QR kod allaqaçon işlatilgan yoki muddati tugagan.',
    ru: 'Этот QR-код уже использован или истёк.',
  },
  QR_WEB_SESSION_LIMIT: {
    uz_Cyrl: 'Компьютерлардаги фаол киришлар сони чегарага етди. Аввал биттасидан чиқинг.',
    uz_Latn: 'Kompyuterlardagi faol kirişlar soni çegaraga yetdi. Avval bittasidan çiqing.',
    ru: 'Достигнут лимит активных входов на компьютерах. Сначала завершите один из них.',
  },
  QR_RATE_LIMITED: {
    uz_Cyrl: 'Жуда кўп уриниш бўлди. Бироздан кейин қайта уриниб кўринг.',
    uz_Latn: 'Juda köp uriniş böldi. Birozdan keyin qayta urinib köring.',
    ru: 'Слишком много попыток. Повторите немного позже.',
  },
  QR_WEB_SESSION_INVALID: {
    uz_Cyrl: 'Компьютердаги кириш тугаган. QR код орқали қайта киринг.',
    uz_Latn: 'Kompyuterdagi kiriş tugagan. QR kod orqali qayta kiring.',
    ru: 'Сеанс на компьютере завершён. Войдите снова по QR-коду.',
  },
  QR_TOKEN_FAILED: {
    uz_Cyrl: 'Киришни якунлаб бўлмади. Қайта уриниб кўринг.',
    uz_Latn: 'Kirişni yakunlab bölmadi. Qayta urinib köring.',
    ru: 'Не удалось завершить вход. Попробуйте ещё раз.',
  },
  DEVICE_NOT_BOUND: {
    uz_Cyrl: 'Фақат рақам боғланган (асосий) телефондан тасдиқлаш мумкин.',
    uz_Latn: 'Faqat raqam boğlangan (asosiy) telefondan tasdiqlaş mumkin.',
    ru: 'Подтвердить можно только с основного телефона, к которому привязан номер.',
  },
  QR_ADMIN_ROLE_REQUIRED: {
    uz_Cyrl: 'Админ панелга кириш учун ҳисобингизда админ панел роли бўлиши керак.',
    uz_Latn: 'Admin panelga kiriş uçun hisobingizda admin panel roli bölişi kerak.',
    ru: 'Для входа в админ-панель у вашего аккаунта должна быть роль админ-панели.',
  },
  QR_ADMIN_CONFIRM_REQUIRED: {
    uz_Cyrl: 'Админ панелга кириш учун AVA иловасини янгиланг.',
    uz_Latn: 'Admin panelga kiriş uçun AVA ilovasini yangilang.',
    ru: 'Чтобы войти в админ-панель, обновите приложение AVA.',
  },
});

function qrMessagesFor(code) {
  return MESSAGES[code] || MESSAGES.QR_SESSION_INVALID;
}

function qrError(functions, httpsCode, code, extra = {}) {
  return new functions.https.HttpsError(httpsCode, code, { code, messages: qrMessagesFor(code), ...extra });
}

// ── Sof yordamchilar (testlanadi) ────────────────────────────────────────

function canTransitionQr(from, to) {
  return (TRANSITIONS[String(from || '')] || []).includes(String(to || ''));
}

const toMs = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : 0);

/** Faol (yakunlanmagan) holat muddati o'tgan bo'lsa — `expired`. */
function effectiveStatus(doc, nowMs) {
  const st = String((doc && doc.status) || '');
  if (!['pending', 'scanned', 'approved'].includes(st)) return st;
  const exp = toMs(doc.expiresAt);
  return exp > 0 && exp <= nowMs ? QR_STATES.EXPIRED : st;
}

function normalizeStage(cfg) {
  const s = String((cfg && cfg.stage) || '').trim().toLowerCase();
  return STAGES.includes(s) ? s : 'off';
}

/** Bosqich shu raqamga ruxsat beradimi (`internal` — faqat testerIds). */
function stageAllows(cfg, phone) {
  const stage = normalizeStage(cfg);
  if (stage === 'public') return true;
  if (stage !== 'internal') return false;
  const ids = Array.isArray(cfg && cfg.testerIds) ? cfg.testerIds.map((x) => String(x)) : [];
  return ids.includes(String(phone || ''));
}

/** So'rovdagi target: faqat aniq 'admin' admin; qolgani (yo'q/noma'lum) — 'user' (eski web). */
function normalizeTarget(v) {
  return String(v || '').trim().toLowerCase() === QR_TARGETS.ADMIN ? QR_TARGETS.ADMIN : QR_TARGETS.USER;
}

/** Saqlangan hujjat target'i (eski hujjatlarda maydon yo'q → 'user'). */
function targetOf(doc) {
  return normalizeTarget(doc && doc.target);
}

/**
 * Admin QR yoqiqmi: umumiy bosqich OFF emas VA `adminEnabled !== false` (PROPOSED kill switch —
 * maydon yo'q bo'lsa yoqiq, prod config yozuvi shart emas).
 */
function adminTargetAllowed(cfg) {
  return normalizeStage(cfg) !== 'off' && !(cfg && cfg.adminEnabled === false);
}

/** Target uchun faol sessiya chegarasi (QR_WEB.MAX_ACTIVE_SESSIONS — yagona manba). */
function maxSessionsFor(target) {
  return QR_WEB.MAX_ACTIVE_SESSIONS[normalizeTarget(target)];
}

/**
 * Yangi sessiya qo'shilishidan oldin: muddati o'tgan «active»lar (`expired`) va chegaradan oshsa
 * yopiladigan ENG ESKI(lar) (`evict`). Kirish: shu target'ning status=active hujjatlari
 * `[{id, createdAtMs, expiresAtMs}]`. Yangi sessiya bilan birga faol soni ≤ max bo'ladi.
 */
function planSessionSlots(items, nowMs, max) {
  const expired = [];
  const live = [];
  for (const it of items || []) {
    if (it.expiresAtMs > 0 && it.expiresAtMs <= nowMs) expired.push(it.id);
    else live.push(it);
  }
  live.sort((a, b) => (a.createdAtMs - b.createdAtMs) || String(a.id).localeCompare(String(b.id)));
  const over = Math.max(0, live.length + 1 - Math.max(1, max));
  return { expired, evict: live.slice(0, over).map((x) => x.id), keep: live.length - over };
}

/** `users` hujjat ID nomzodlari (index.js `findUserDocByPhone` bilan bir xil tartib, kanonik telefon uchun). */
function userDocIdsForPhone(phone) {
  const p = String(phone || '').replace(/\D/g, '');
  const ids = [];
  if (p.length >= 9) ids.push(p);
  if (p.length >= 12 && p.startsWith('998')) ids.push(p.substring(3));
  return ids;
}

function randomHex(bytes) {
  return crypto.randomBytes(bytes).toString('hex');
}

function sha256Hex(s) {
  return crypto.createHash('sha256').update(`ava-qr-v1|${String(s || '')}`).digest('hex');
}

/** Vaqt bo'yicha teng solishtirish (timing-safe). */
function secretMatches(secret, storedHash) {
  const a = Buffer.from(sha256Hex(secret), 'hex');
  const bHex = String(storedHash || '');
  if (!/^[a-f0-9]{64}$/.test(bHex)) return false;
  const b = Buffer.from(bHex, 'hex');
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

function qrPayloadFor(sid) {
  return `${QR_PREFIX}${sid}`;
}

/** QR matnidan sid ('AVAQR1:<32 hex>'); noto'g'ri bo'lsa ''. */
function parseQrPayload(raw) {
  const s = String(raw || '').trim();
  if (!s.startsWith(QR_PREFIX)) return '';
  const sid = s.slice(QR_PREFIX.length).toLowerCase();
  return SID_RE.test(sid) ? sid : '';
}

/** User-Agent → «Chrome · Windows» (taxminiy; to'liq UA saqlanmaydi). */
function browserLabelFromUA(ua) {
  const s = String(ua || '');
  let browser = '';
  if (/Edg\//.test(s)) browser = 'Edge';
  else if (/OPR\/|Opera/.test(s)) browser = 'Opera';
  else if (/YaBrowser\//.test(s)) browser = 'Yandex';
  else if (/Firefox\//.test(s)) browser = 'Firefox';
  else if (/Chrome\//.test(s)) browser = 'Chrome';
  else if (/Safari\//.test(s)) browser = 'Safari';
  let os = '';
  if (/Windows/.test(s)) os = 'Windows';
  else if (/Android/.test(s)) os = 'Android';
  else if (/iPhone|iPad|iPod/.test(s)) os = 'iOS';
  else if (/Mac OS X|Macintosh/.test(s)) os = 'macOS';
  else if (/CrOS/.test(s)) os = 'ChromeOS';
  else if (/Linux/.test(s)) os = 'Linux';
  return [browser, os].filter(Boolean).join(' · ');
}

function clip(s, n) {
  return String(s == null ? '' : s).trim().slice(0, n);
}

/** Web sessiya ro'yxati elementi (telefon/IP/sir YO'Q). */
function sessionItem(id, x, nowMs) {
  const exp = toMs(x.expiresAt);
  const status = String(x.status || '') === 'active' && exp > 0 && exp <= nowMs ? 'expired' : String(x.status || '');
  return {
    webSessionId: id,
    target: targetOf(x),
    status,
    browserLabel: String(x.browserLabel || ''),
    approxCity: String(x.approxCity || ''),
    createdAtMs: toMs(x.createdAt),
    lastActiveAtMs: toMs(x.lastActiveAt),
    expiresAtMs: exp,
  };
}

/** Hisob egasiga xabar (3 til). */
function texts(kind, { label = '', city = '', at = '' } = {}) {
  const meta = [label, city, at].filter(Boolean).join(' · ');
  const m = meta ? ` (${meta})` : '';
  const T = {
    web_login: {
      uz_Cyrl: ['💻 Компьютерда кирилди', `Ҳисобингизга компьютерда кирилди${m}. Сиз бўлмасангиз — «Компьютерда кириш» бўлимида «Чиқиш» ни босинг.`],
      uz_Latn: ['💻 Kompyuterda kirildi', `Hisobingizga kompyuterda kirildi${m}. Siz bölmasangiz — «Kompyuterda kiriş» bölimida «Çiqiş» ni bosing.`],
      ru: ['💻 Вход на компьютере', `В ваш аккаунт вошли на компьютере${m}. Если это не вы — нажмите «Выйти» в разделе «Вход на компьютере».`],
    },
    // PROPOSED (ega 2026-11-29 dizayni): faqat shu adminning o'ziga ilova ichida xabar.
    admin_login: {
      uz_Cyrl: ['🛡 Админ панелга кирилди', `Админ панелга QR орқали кирилди${m}. Сиз бўлмасангиз — «Компьютерда кириш» бўлимида «Чиқиш» ни босинг ва superadmin'га хабар беринг.`],
      uz_Latn: ['🛡 Admin panelga kirildi', `Admin panelga QR orqali kirildi${m}. Siz bölmasangiz — «Kompyuterda kiriş» bölimida «Çiqiş» ni bosing va superadmin'ga xabar bering.`],
      ru: ['🛡 Вход в админ-панель', `В админ-панель вошли по QR${m}. Если это не вы — нажмите «Выйти» в разделе «Вход на компьютере» и сообщите superadmin.`],
    },
  };
  const t = T[kind] || T.web_login;
  const i18n = {};
  for (const l of ['uz_Cyrl', 'uz_Latn', 'ru']) i18n[l] = { title: t[l][0], body: t[l][1] };
  return { title: t.uz_Cyrl[0], body: t.uz_Cyrl[1], i18n };
}

// ── Callable'lar ─────────────────────────────────────────────────────────

function attachQrWebLogin(exports, deps) {
  // Har funksiyaga YANGI builder: firebase-functions v1 da runWith builder'ni o'zgartiradi (mutate),
  // umumiy authFunctions esa checkDeviceBinding dan minInstances: 1 ni o'zida saqlaydi - QR
  // funksiyalari uni meros olib, doim uyg'oq nusxa (oylik to'lov) ochmasligi uchun (2026-11-28).
  const qrRegion = () => deps.functions.region('europe-west1');
  const {
    functions,
    authFunctions,
    db,
    admin,
    canonicalUid,
    callerPhone,
    isValidFingerprintHash,
    boundDeviceMatch,
    createPhoneCustomToken,
    notifyUserInApp,
    deviceSecurity,
    sec,
  } = deps;
  const ts = () => admin.firestore.FieldValue.serverTimestamp();
  const tsAt = (ms) => admin.firestore.Timestamp.fromMillis(ms);
  const now = () => Date.now();

  function log(o) {
    console.log(JSON.stringify({ module: 'qr_web_login', ...o }));
  }

  async function loadConfig() {
    try {
      const snap = await db.collection(QR_COL.CONFIG[0]).doc(QR_COL.CONFIG[1]).get();
      return snap.exists ? (snap.data() || {}) : {};
    } catch (e) {
      log({ action: 'config_read', result: 'error', err: String(e && e.message).slice(0, 120) });
      return {};
    }
  }

  /**
   * Consume: bir raqamning parallel kirishlari slot hujjatida to'qnashadi. SDK ABORTED'ni o'zi qayta
   * uradi; to'qnashuvda bekor qilingan tranzaksiya ba'zan INVALID_ARGUMENT «Transaction is invalid or
   * closed» (commit BO'LMAGAN) bilan qaytadi — shuni 4 martagacha qayta uramiz (yozuv yo'q = xavfsiz).
   */
  async function runTxRetry(fn) {
    for (let attempt = 1; ; attempt += 1) {
      try {
        return await db.runTransaction(fn);
      } catch (e) {
        const msg = String((e && e.message) || '');
        const retriable = (e && (e.code === 3 || e.code === 10)) && /Transaction is invalid or closed|ABORTED/i.test(msg);
        if (!retriable || attempt >= 4) throw e;
        log({ action: 'tx_retry', attempt, err: msg.slice(0, 80) });
        await new Promise((r) => setTimeout(r, 50 * attempt + Math.floor(Math.random() * 50)));
      }
    }
  }

  /** Umumiy 1 soatlik oyna hisoblagichi (`device_binding_rate`, sof `rateStep`). */
  async function rateLimit(specs) {
    const list = specs.filter((s) => s && s.id);
    if (!list.length) return;
    const refs = list.map((s) => db.collection('device_binding_rate').doc(s.id));
    const nowMs = now();
    const res = await db.runTransaction(async (tx) => {
      const snaps = await tx.getAll(...refs);
      const steps = snaps.map((s, i) => deviceSecurity.rateStep(
        s.exists ? s.data() : null, nowMs, QR_WEB.RATE_WINDOW_MS, list[i].limit));
      const denied = steps.filter((s) => !s.allowed);
      if (denied.length) return { allowed: false, retryAfterMs: Math.max(...denied.map((s) => s.retryAfterMs)) };
      steps.forEach((s, i) => tx.set(refs[i], {
        ...s.next, updatedAt: ts(), expireAt: tsAt(nowMs + 2 * QR_WEB.RATE_WINDOW_MS),
      }));
      return { allowed: true };
    });
    if (!res.allowed) {
      log({ action: 'rate_limited', key: list.map((s) => s.id.slice(0, 6)).join(','), retryAfterMs: res.retryAfterMs });
      throw qrError(functions, 'resource-exhausted', 'QR_RATE_LIMITED', { retryAfterMs: res.retryAfterMs });
    }
  }

  function requirePhone(context) {
    if (!context || !context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
    }
    const phone = canonicalUid(callerPhone(context));
    if (!phone || phone.length < 12) {
      throw new functions.https.HttpsError('unauthenticated', 'Phone token required');
    }
    return phone;
  }

  /** Faqat bog'langan (asosiy) telefon — web sessiya boshqa web'ni tasdiqlay olmaydi. */
  async function requireBoundDevice(phone, data) {
    const hash = String((data && data.deviceFingerprintHash) || '').trim().toLowerCase();
    if (!isValidFingerprintHash(hash)) {
      throw qrError(functions, 'permission-denied', 'DEVICE_NOT_BOUND');
    }
    const match = await boundDeviceMatch(phone, hash, deviceSecurity.cleanFingerprint(data && data.fingerprint));
    if (!match.ok) throw qrError(functions, 'permission-denied', 'DEVICE_NOT_BOUND');
    return hash;
  }

  /**
   * Tranzaksiya ichida HOZIRGI panel roli (`users/{id}.role`, `admin_pin.PANEL_ROLES`). Rol olib
   * qo'yilsa — keyingi approve/consume/heartbeat darhol rad etadi. '' — hujjat yo'q.
   */
  async function roleInTx(tx, phone) {
    for (const id of userDocIdsForPhone(phone)) {
      const s = await tx.get(db.collection('users').doc(id));
      if (s.exists) return String((s.data() || {}).role || 'user').trim().toLowerCase();
    }
    return '';
  }
  const isPanelRole = (role) => deviceSecurity.isPrivilegedRole(role);
  const channelOf = (target) => (target === QR_TARGETS.ADMIN ? 'qr_admin' : 'qr_web');

  function sidOf(data) {
    const raw = String((data && (data.sid || data.qr)) || '').trim();
    const sid = SID_RE.test(raw.toLowerCase()) ? raw.toLowerCase() : parseQrPayload(raw);
    if (!sid) throw qrError(functions, 'invalid-argument', 'QR_SESSION_INVALID');
    return sid;
  }

  /** Web uchun: brauzer QR so'raydi (auth yo'q). `probe: true` — faqat bosqich holati. */
  exports.qrLoginStart = qrRegion()
    .runWith({ timeoutSeconds: 30, memory: '256MB' })
    .https.onCall(async (data, context) => {
      const cfg = await loadConfig();
      const enabled = normalizeStage(cfg) !== 'off';
      if (data && data.probe === true) return { enabled, adminEnabled: adminTargetAllowed(cfg) };
      const target = normalizeTarget(data && data.target);
      if (!enabled || (target === QR_TARGETS.ADMIN && !adminTargetAllowed(cfg))) {
        throw qrError(functions, 'failed-precondition', 'QR_LOGIN_DISABLED');
      }

      const ipKey = deviceSecurity.ipKeyOf(context);
      await rateLimit([{ id: `qs_i_${ipKey || 'noip'}`, limit: QR_WEB.RATE_START_PER_IP }]);

      const headers = (context && context.rawRequest && context.rawRequest.headers) || {};
      const browserLabel = clip(browserLabelFromUA(headers['user-agent'])
        || clip(data && data.browserLabel, 60), 60);
      const city = deviceSecurity.approxCityOf(context);
      const sid = randomHex(16);
      const secret = randomHex(32);
      const watchId = randomHex(32);
      const expiresAtMs = now() + QR_WEB.QR_TTL_MS;

      const batch = db.batch();
      batch.set(db.collection(QR_COL.SESSIONS).doc(sid), {
        status: QR_STATES.PENDING,
        target,
        secretHash: sha256Hex(secret),
        watchId,
        browserLabel,
        approxCity: city,
        ipKey,
        createdAt: ts(),
        updatedAt: ts(),
        expiresAt: tsAt(expiresAtMs),
        expireAt: tsAt(expiresAtMs + QR_WEB.TTL_GRACE_MS),
        version: 1,
      });
      batch.set(db.collection(QR_COL.WATCH).doc(watchId), {
        status: QR_STATES.PENDING,
        expiresAt: tsAt(expiresAtMs),
        expireAt: tsAt(expiresAtMs + QR_WEB.TTL_GRACE_MS),
      });
      await batch.commit();
      log({ action: 'qr_start', result: 'ok', sid: sid.slice(0, 8), target });
      return { sid, secret, watchId, expiresAtMs, qrPayload: qrPayloadFor(sid), ttlMs: QR_WEB.QR_TTL_MS, target, maxSessions: maxSessionsFor(target) };
    });

  /** Telefon: QR'ni skanerladi — ma'lumot olish va sessiyani shu raqamga «band qilish». */
  exports.qrLoginPeek = qrRegion()
    .runWith({ timeoutSeconds: 30, memory: '256MB' })
    .https.onCall(async (data, context) => {
      const phone = requirePhone(context);
      const sid = sidOf(data);
      const cfg = await loadConfig();
      if (!stageAllows(cfg, phone)) {
        throw qrError(functions, 'failed-precondition', 'QR_LOGIN_DISABLED');
      }
      const hash = await requireBoundDevice(phone, data);
      await rateLimit([{ id: `qa_p_${phone}`, limit: QR_WEB.RATE_APPROVER_PER_PHONE }]);

      const ref = db.collection(QR_COL.SESSIONS).doc(sid);
      const out = await db.runTransaction(async (tx) => {
        const s = await tx.get(ref);
        if (!s.exists) return { ok: false, code: 'QR_SESSION_INVALID' };
        const x = s.data() || {};
        const st = effectiveStatus(x, now());
        const target = targetOf(x);
        // Admin QR: rol tekshiruvi skanerda ham (oddiy foydalanuvchi QR'ni «band qila» olmaydi,
        // aniq xato oladi). O'qishlar yozuvlardan oldin.
        if (target === QR_TARGETS.ADMIN && (st === QR_STATES.PENDING || st === QR_STATES.SCANNED)) {
          if (!adminTargetAllowed(cfg)) return { ok: false, code: 'QR_LOGIN_DISABLED', target };
          if (!isPanelRole(await roleInTx(tx, phone))) return { ok: false, code: 'QR_ADMIN_ROLE_REQUIRED', target };
        }
        if (st === QR_STATES.EXPIRED && x.status !== QR_STATES.EXPIRED) {
          tx.set(ref, { status: QR_STATES.EXPIRED, updatedAt: ts() }, { merge: true });
          if (x.watchId) tx.set(db.collection(QR_COL.WATCH).doc(x.watchId), { status: QR_STATES.EXPIRED }, { merge: true });
        }
        if (st === QR_STATES.SCANNED && x.scannedBy !== phone) return { ok: false, code: 'QR_SESSION_OTHER_USER', target };
        if (st !== QR_STATES.PENDING && st !== QR_STATES.SCANNED) {
          return { ok: false, code: st === QR_STATES.EXPIRED ? 'QR_SESSION_INVALID' : 'QR_SESSION_NOT_PENDING', status: st, target };
        }
        if (st === QR_STATES.PENDING) {
          tx.set(ref, {
            status: QR_STATES.SCANNED, scannedBy: phone, scannedAt: ts(),
            scannerHashPrefix: deviceSecurity.hashPrefix(hash), updatedAt: ts(),
          }, { merge: true });
          if (x.watchId) tx.set(db.collection(QR_COL.WATCH).doc(x.watchId), { status: QR_STATES.SCANNED }, { merge: true });
        }
        return { ok: true, x, target, first: st === QR_STATES.PENDING };
      });
      if (!out.ok) {
        await sec.logEvent({
          phone, action: 'qr_scan_refused', result: out.code, requestId: sid, channel: channelOf(out.target), actor: `phone:${phone}`,
        });
        const denied = out.code === 'QR_SESSION_OTHER_USER' || out.code === 'QR_ADMIN_ROLE_REQUIRED';
        throw qrError(functions, denied ? 'permission-denied' : 'failed-precondition',
          out.code, out.status ? { status: out.status } : {});
      }
      if (out.first) {
        await sec.logEvent({
          phone, action: 'qr_scanned', result: 'scanned', hash, requestId: sid, channel: channelOf(out.target),
          actor: `phone:${phone}`, label: out.x.browserLabel, city: out.x.approxCity,
        });
      }
      return {
        sid,
        target: out.target,
        maxSessions: maxSessionsFor(out.target),
        status: QR_STATES.SCANNED,
        browserLabel: String(out.x.browserLabel || ''),
        approxCity: String(out.x.approxCity || ''),
        createdAtMs: toMs(out.x.createdAt),
        expiresAtMs: toMs(out.x.expiresAt),
      };
    });

  /** Telefon: «Тасдиқлайман» / «Бекор қилиш». Bitta g'olib (tranzaksiya). */
  exports.qrLoginApprove = qrRegion()
    .runWith({ timeoutSeconds: 30, memory: '256MB' })
    .https.onCall(async (data, context) => {
      const phone = requirePhone(context);
      const sid = sidOf(data);
      const approve = data && data.approve === true;
      const cfg = approve ? await loadConfig() : null;
      if (approve && !stageAllows(cfg, phone)) {
        throw qrError(functions, 'failed-precondition', 'QR_LOGIN_DISABLED');
      }
      const hash = await requireBoundDevice(phone, data);
      await rateLimit([{ id: `qa_p_${phone}`, limit: QR_WEB.RATE_APPROVER_PER_PHONE }]);

      const ref = db.collection(QR_COL.SESSIONS).doc(sid);
      const target = approve ? QR_STATES.APPROVED : QR_STATES.REJECTED;
      const confirmTarget = normalizeTarget(data && data.confirmTarget);
      const out = await db.runTransaction(async (tx) => {
        const s = await tx.get(ref);
        if (!s.exists) return { ok: false, code: 'QR_SESSION_INVALID' };
        const x = s.data() || {};
        const st = effectiveStatus(x, now());
        const qrTarget = targetOf(x);
        let role = '';
        // Admin QR tasdig'i: HOZIRGI panel roli + yangi ilova «Админ панелга кириш» ekranini ko'rsatgani
        // (`confirmTarget: 'admin'`). Rad etish (approve=false) — har doim mumkin (xavfsiz yo'nalish).
        if (approve && qrTarget === QR_TARGETS.ADMIN && st !== QR_STATES.EXPIRED) {
          if (!adminTargetAllowed(cfg)) return { ok: false, code: 'QR_LOGIN_DISABLED', qrTarget };
          role = await roleInTx(tx, phone);
          if (!isPanelRole(role)) return { ok: false, code: 'QR_ADMIN_ROLE_REQUIRED', qrTarget };
          if (confirmTarget !== QR_TARGETS.ADMIN) return { ok: false, code: 'QR_ADMIN_CONFIRM_REQUIRED', qrTarget };
        }
        if (st === QR_STATES.EXPIRED) {
          if (x.status !== QR_STATES.EXPIRED) {
            tx.set(ref, { status: QR_STATES.EXPIRED, updatedAt: ts() }, { merge: true });
            if (x.watchId) tx.set(db.collection(QR_COL.WATCH).doc(x.watchId), { status: QR_STATES.EXPIRED }, { merge: true });
          }
          return { ok: false, code: 'QR_SESSION_INVALID' };
        }
        if (x.scannedBy && x.scannedBy !== phone) return { ok: false, code: 'QR_SESSION_OTHER_USER' };
        if (!canTransitionQr(st, target) || st === QR_STATES.APPROVED) {
          return { ok: false, code: 'QR_SESSION_NOT_PENDING', status: st };
        }
        const patch = {
          status: target,
          scannedBy: phone,
          decidedAt: ts(),
          approverHashPrefix: deviceSecurity.hashPrefix(hash),
          updatedAt: ts(),
        };
        let expiresAtMs = toMs(x.expiresAt);
        if (approve) {
          expiresAtMs = Math.max(expiresAtMs, now() + QR_WEB.CONSUME_WINDOW_MS);
          patch.expiresAt = tsAt(expiresAtMs);
        }
        tx.set(ref, patch, { merge: true });
        if (x.watchId) {
          tx.set(db.collection(QR_COL.WATCH).doc(x.watchId), { status: target, expiresAt: tsAt(expiresAtMs) }, { merge: true });
        }
        sec.logEventInTx(tx, {
          phone, action: approve ? 'qr_approved' : 'qr_rejected', result: target, hash, requestId: sid,
          channel: channelOf(qrTarget), actor: `phone:${phone}`, label: x.browserLabel, city: x.approxCity,
          note: role ? `role:${role}` : undefined,
        });
        return { ok: true, qrTarget };
      });
      if (!out.ok) {
        if (out.qrTarget === QR_TARGETS.ADMIN) {
          await sec.logEvent({
            phone, action: 'qr_approve_refused', result: out.code, requestId: sid, channel: 'qr_admin', actor: `phone:${phone}`,
          });
        }
        const denied = ['QR_SESSION_OTHER_USER', 'QR_ADMIN_ROLE_REQUIRED'].includes(out.code);
        throw qrError(functions, denied ? 'permission-denied' : 'failed-precondition',
          out.code, out.status ? { status: out.status } : {});
      }
      log({ action: approve ? 'qr_approved' : 'qr_rejected', sid: sid.slice(0, 8), phoneTail: phone.slice(-4), target: out.qrTarget });
      return { status: target, sid, target: out.qrTarget };
    });

  /** Web: tasdiqlangan QR → bir martalik custom token + web sessiya. */
  exports.qrLoginConsume = qrRegion()
    .runWith({ timeoutSeconds: 30, memory: '256MB' })
    .https.onCall(async (data, context) => {
      const sid = sidOf(data);
      const secret = String((data && data.secret) || '').trim().toLowerCase();
      if (!SECRET_RE.test(secret)) throw qrError(functions, 'permission-denied', 'QR_SESSION_INVALID');
      const cfg = await loadConfig();
      if (normalizeStage(cfg) === 'off') {
        throw qrError(functions, 'failed-precondition', 'QR_LOGIN_DISABLED');
      }
      const ipKey = deviceSecurity.ipKeyOf(context);
      await rateLimit([{ id: `qc_i_${ipKey || 'noip'}`, limit: QR_WEB.RATE_CONSUME_PER_IP }]);

      const ref = db.collection(QR_COL.SESSIONS).doc(sid);
      const wsid = randomHex(16);
      // Sessiya muddati — heartbeat bilan suriladigan «jimlik» chegarasi (doimiy umr yo'q).
      const sessionExpiresAtMs = now() + QR_WEB.IDLE_TIMEOUT_MS;
      const out = await runTxRetry(async (tx) => {
        const s = await tx.get(ref);
        if (!s.exists) return { ok: false, code: 'QR_SESSION_INVALID' };
        const x = s.data() || {};
        if (!secretMatches(secret, x.secretHash)) return { ok: false, code: 'QR_SESSION_INVALID', badSecret: true };
        const st = effectiveStatus(x, now());
        if (st !== QR_STATES.APPROVED || !canTransitionQr(st, QR_STATES.CONSUMED)) {
          return { ok: false, code: 'QR_SESSION_NOT_PENDING', status: st };
        }
        const phone = canonicalUid(x.scannedBy || '');
        if (phone.length < 12) return { ok: false, code: 'QR_SESSION_INVALID' };
        const target = targetOf(x);
        const channel = channelOf(target);
        // Admin QR: rol tasdiq va consume orasida olib qo'yilgan bo'lsa — token BERILMAYDI.
        let role = '';
        if (target === QR_TARGETS.ADMIN) {
          if (!adminTargetAllowed(cfg)) return { ok: false, code: 'QR_LOGIN_DISABLED', target };
          role = await roleInTx(tx, phone);
          if (!isPanelRole(role)) {
            // QR yopiladi (rol qayta berilsa ham shu QR bilan kirib bo'lmaydi); audit.
            tx.set(ref, { status: QR_STATES.EXPIRED, expiredBy: 'role_lost', updatedAt: ts() }, { merge: true });
            if (x.watchId) tx.set(db.collection(QR_COL.WATCH).doc(x.watchId), { status: QR_STATES.EXPIRED }, { merge: true });
            sec.logEventInTx(tx, {
              phone, action: 'qr_consume_refused', result: 'QR_ADMIN_ROLE_REQUIRED', requestId: sid, channel,
              actor: 'web', note: `role:${role || 'none'}`,
            });
            return { ok: false, code: 'QR_ADMIN_ROLE_REQUIRED', target };
          }
        }
        // Ega 2026-11-29: user — 7, admin — 10 tagacha faol sessiya (har target alohida; eski hujjatlarda
        // target yo'q = 'user'). Oshsa — ENG ESKI(lar) shu tranzaksiyada yopiladi. Slot hujjati parallel
        // consume'larni ketma-ket qiladi (o'qishlar yozuvlardan oldin).
        const slotRef = db.collection(QR_COL.SLOTS).doc(`${phone}_${target}`);
        await tx.get(slotRef);
        const prevAll = await tx.get(db.collection(QR_COL.WEB_SESSIONS)
          .where('phone', '==', phone).where('status', '==', 'active').limit(QR_WEB.CONSUME_SCAN_LIMIT));
        const sameTarget = prevAll.docs.filter((d) => targetOf(d.data() || {}) === target);
        const nowMs = now();
        const max = maxSessionsFor(target);
        const plan = planSessionSlots(sameTarget.map((d) => ({
          id: d.id, createdAtMs: toMs((d.data() || {}).createdAt), expiresAtMs: toMs((d.data() || {}).expiresAt),
        })), nowMs, max);
        const byId = new Map(sameTarget.map((d) => [d.id, d]));
        for (const id of plan.expired) {
          tx.set(byId.get(id).ref, { status: 'expired', expiredBy: 'idle', updatedAt: ts() }, { merge: true });
          sec.logEventInTx(tx, { phone, action: 'qr_web_expired', result: 'idle', requestId: id, channel, actor: 'server' });
        }
        const prev = plan.evict.map((id) => byId.get(id));
        for (const d of prev) {
          tx.set(d.ref, {
            status: 'revoked', revokedBy: 'replaced_oldest', replacedBy: wsid, revokedAt: ts(), updatedAt: ts(),
          }, { merge: true });
          sec.logEventInTx(tx, {
            phone, action: 'qr_web_replaced', result: 'revoked', requestId: d.id, channel,
            actor: 'web', label: (d.data() || {}).browserLabel, note: `by:${wsid}|max:${max}`,
          });
        }
        tx.set(slotRef, {
          phone, target, active: plan.keep + 1, max, lastWebSessionId: wsid, updatedAt: ts(),
        });
        tx.set(ref, { status: QR_STATES.CONSUMED, consumedAt: ts(), webSessionId: wsid, updatedAt: ts() }, { merge: true });
        if (x.watchId) tx.set(db.collection(QR_COL.WATCH).doc(x.watchId), { status: QR_STATES.CONSUMED }, { merge: true });
        tx.set(db.collection(QR_COL.WEB_SESSIONS).doc(wsid), {
          phone,
          target,
          status: 'active',
          browserLabel: clip(x.browserLabel, 60),
          approxCity: clip(x.approxCity, 60),
          ipKey: clip(ipKey, 24),
          qrSessionId: sid,
          approverHashPrefix: clip(x.approverHashPrefix, 12),
          createdAt: ts(),
          lastActiveAt: ts(),
          updatedAt: ts(),
          expiresAt: tsAt(sessionExpiresAtMs),
        });
        sec.logEventInTx(tx, {
          phone, action: 'qr_consumed', result: 'web_session_created', requestId: wsid, channel,
          actor: 'web', label: x.browserLabel, city: x.approxCity, ipKey, note: `qr:${sid}`,
        });
        if (target === QR_TARGETS.ADMIN) {
          // 41-qoida: sezgir admin amali — kim, qachon, qaysi brauzer (IP/telefon fingerprint'i YO'Q).
          tx.set(db.collection('admin_audit').doc(), {
            kind: 'admin_qr_login', actor: phone, role, result: 'web_session_created',
            webSessionId: wsid, qrSessionId: sid, browserLabel: clip(x.browserLabel, 60),
            approxCity: clip(x.approxCity, 60), approverHashPrefix: clip(x.approverHashPrefix, 12), at: ts(),
          });
        }
        return { ok: true, phone, x, target, role, replaced: prev.length };
      });
      if (!out.ok) {
        if (out.badSecret) {
          await sec.logEvent({ phone: '', action: 'qr_consume_bad_secret', result: 'refused', requestId: sid, channel: 'qr_web', actor: 'web', ipKey });
        }
        log({ action: 'qr_consume', result: out.code, status: out.status || '', sid: sid.slice(0, 8), target: out.target || '' });
        const denied = out.code === 'QR_SESSION_INVALID' || out.code === 'QR_ADMIN_ROLE_REQUIRED';
        throw qrError(functions, denied ? 'permission-denied' : 'failed-precondition',
          out.code, out.status ? { status: out.status } : {});
      }
      const { phone, target } = out;

      let customToken = '';
      try {
        customToken = await createPhoneCustomToken(phone);
      } catch (e) {
        await db.collection(QR_COL.WEB_SESSIONS).doc(wsid).set({ status: 'failed', updatedAt: ts() }, { merge: true });
        if (target === QR_TARGETS.ADMIN) {
          await db.collection('admin_audit').add({
            kind: 'admin_qr_login', actor: phone, role: out.role, result: 'token_failed', webSessionId: wsid, qrSessionId: sid, at: ts(),
          }).catch(() => {});
        }
        log({ action: 'qr_consume', result: 'token_failed', sid: sid.slice(0, 8), err: String(e && e.message).slice(0, 120) });
        throw qrError(functions, 'internal', 'QR_TOKEN_FAILED');
      }
      const t = texts(target === QR_TARGETS.ADMIN ? 'admin_login' : 'web_login', {
        label: out.x.browserLabel, city: out.x.approxCity, at: deviceSecurity.tashkentTime(now()),
      });
      try {
        await notifyUserInApp({
          userId: phone, title: t.title, body: t.body, category: 'security',
          source: 'qr_web_login', dataType: 'qr_web_login', screen: 'news',
          extraNews: { i18n: t.i18n }, extraData: { webSessionId: wsid },
        });
      } catch (e) {
        log({ action: 'qr_notify', result: 'error', err: String(e && e.message).slice(0, 120) });
      }
      log({ action: 'qr_consume', result: 'ok', sid: sid.slice(0, 8), phoneTail: phone.slice(-4), replaced: out.replaced, target });
      return {
        customToken, phone, webSessionId: wsid, sessionExpiresAtMs, replacedSessions: out.replaced,
        heartbeatIntervalMs: QR_WEB.HEARTBEAT_INTERVAL_MS, idleTimeoutMs: QR_WEB.IDLE_TIMEOUT_MS,
        target, maxSessions: maxSessionsFor(target), ...(target === QR_TARGETS.ADMIN ? { role: out.role } : {}),
      };
    });

  /**
   * Web (ochiq vkladka): «tirikman». Auth (QR orqali olingan token) + o'z sessiya ID'si; sessiya
   * egasi = token telefoni. Faol va muddati o'tmagan bo'lsa — muddat suriladi; aks holda
   * QR_WEB_SESSION_INVALID (web darhol chiqadi). Jim qayta kirish (yangi token) BERILMAYDI.
   * Bosqich OFF — kill switch (web chiqadi).
   */
  exports.qrWebSessionHeartbeat = qrRegion()
    .runWith({ timeoutSeconds: 30, memory: '256MB' })
    .https.onCall(async (data, context) => {
      const phone = requirePhone(context);
      const wsid = String((data && data.webSessionId) || '').trim().toLowerCase();
      if (!WSID_RE.test(wsid)) throw qrError(functions, 'permission-denied', 'QR_WEB_SESSION_INVALID');
      const cfg = await loadConfig();
      if (normalizeStage(cfg) === 'off') {
        throw qrError(functions, 'failed-precondition', 'QR_LOGIN_DISABLED');
      }
      await rateLimit([{ id: `qh_s_${wsid}`, limit: QR_WEB.RATE_HEARTBEAT_PER_SESSION }]);
      const ref = db.collection(QR_COL.WEB_SESSIONS).doc(wsid);
      const res = await db.runTransaction(async (tx) => {
        const s = await tx.get(ref);
        const x = s.exists ? (s.data() || {}) : null;
        if (!x || canonicalUid(x.phone || '') !== phone) return { ok: false, reason: 'not_found' };
        if (x.status !== 'active') return { ok: false, reason: String(x.status || '') };
        const target = targetOf(x);
        const channel = channelOf(target);
        // Admin web: har heartbeat'da HOZIRGI panel roli (≤5 daq. ichida rol olib qo'yilsa — sessiya
        // yopiladi) va admin kalit (`adminEnabled: false` — barcha admin QR sessiyalari chiqadi).
        if (target === QR_TARGETS.ADMIN) {
          const role = await roleInTx(tx, phone);
          const reason = !adminTargetAllowed(cfg) ? 'admin_disabled' : (!isPanelRole(role) ? 'role_lost' : '');
          if (reason) {
            tx.set(ref, { status: 'revoked', revokedBy: reason, revokedAt: ts(), updatedAt: ts() }, { merge: true });
            sec.logEventInTx(tx, {
              phone, action: 'qr_web_revoked', result: reason, requestId: wsid, channel, actor: 'server',
              note: `role:${role || 'none'}`,
            });
            return { ok: false, reason };
          }
        }
        if (toMs(x.expiresAt) <= now()) {
          tx.set(ref, { status: 'expired', expiredBy: 'idle', updatedAt: ts() }, { merge: true });
          sec.logEventInTx(tx, {
            phone, action: 'qr_web_expired', result: 'idle', requestId: wsid, channel, actor: 'web',
          });
          return { ok: false, reason: 'idle' };
        }
        const exp = now() + QR_WEB.IDLE_TIMEOUT_MS;
        tx.set(ref, { lastActiveAt: ts(), updatedAt: ts(), expiresAt: tsAt(exp) }, { merge: true });
        return { ok: true, exp, target };
      });
      if (!res.ok) {
        log({ action: 'qr_heartbeat', result: res.reason, phoneTail: phone.slice(-4) });
        throw qrError(functions, 'permission-denied', 'QR_WEB_SESSION_INVALID', { reason: res.reason });
      }
      return { ok: true, expiresAtMs: res.exp, heartbeatIntervalMs: QR_WEB.HEARTBEAT_INTERVAL_MS, target: res.target };
    });

  /** Telefon (yoki web o'zi): faol web sessiyalar ro'yxati. OFF bosqichda ham (chiqish uchun). */
  exports.qrWebSessionsList = qrRegion()
    .runWith({ timeoutSeconds: 30, memory: '256MB' })
    .https.onCall(async (data, context) => {
      const phone = requirePhone(context);
      const cfg = await loadConfig();
      let canManage = false;
      const hash = String((data && data.deviceFingerprintHash) || '').trim().toLowerCase();
      if (isValidFingerprintHash(hash)) {
        const m = await boundDeviceMatch(phone, hash, deviceSecurity.cleanFingerprint(data && data.fingerprint));
        canManage = m.ok === true;
      }
      const snap = await db.collection(QR_COL.WEB_SESSIONS)
        .where('phone', '==', phone).where('status', '==', 'active').limit(QR_WEB.LIST_LIMIT).get();
      const nowMs = now();
      const items = snap.docs.map((d) => sessionItem(d.id, d.data() || {}, nowMs))
        .filter((i) => i.status === 'active')
        .sort((a, b) => b.lastActiveAtMs - a.lastActiveAtMs);
      return { enabled: stageAllows(cfg, phone), canManage, items };
    });

  /**
   * «Чиқиш». Ikki rejim:
   *  - telefon (auth + bog'langan qurilma): `webSessionId` yoki `all: true` → revoked + hisob refresh
   *    token'lari bekor (`reauthRequired` — telefon darhol o'z bog'lanishi bilan qayta kiradi);
   *  - web o'zi (`self: true` + `webSessionId`, auth — sessiya egasi telefoni): faqat shu sessiya
   *    revoked (token bekor qilinmaydi, web o'zi signOut qiladi).
   * Takroriy chaqiruv xavfsiz (revoked: 0).
   */
  exports.qrWebSessionRevoke = qrRegion()
    .runWith({ timeoutSeconds: 30, memory: '256MB' })
    .https.onCall(async (data, context) => {
      const wsidRaw = String((data && data.webSessionId) || '').trim().toLowerCase();
      const all = data && data.all === true;

      if (data && data.self === true) {
        const selfPhone = requirePhone(context);
        if (!WSID_RE.test(wsidRaw)) {
          throw qrError(functions, 'permission-denied', 'QR_WEB_SESSION_INVALID');
        }
        const ref = db.collection(QR_COL.WEB_SESSIONS).doc(wsidRaw);
        const res = await db.runTransaction(async (tx) => {
          const s = await tx.get(ref);
          const x = s.exists ? (s.data() || {}) : null;
          if (!x || canonicalUid(x.phone || '') !== selfPhone) return { ok: false };
          if (x.status !== 'active') return { ok: true, revoked: 0, phone: String(x.phone || '') };
          tx.set(ref, { status: 'revoked', revokedBy: 'web_self', revokedAt: ts(), updatedAt: ts() }, { merge: true });
          sec.logEventInTx(tx, {
            phone: String(x.phone || ''), action: 'qr_web_logout', result: 'revoked', requestId: wsidRaw,
            channel: 'qr_web', actor: 'web',
          });
          return { ok: true, revoked: 1, phone: String(x.phone || '') };
        });
        if (!res.ok) throw qrError(functions, 'permission-denied', 'QR_WEB_SESSION_INVALID');
        return { revoked: res.revoked, reauthRequired: false };
      }

      const phone = requirePhone(context);
      const hash = await requireBoundDevice(phone, data);
      if (!all && !WSID_RE.test(wsidRaw)) {
        throw new functions.https.HttpsError('invalid-argument', 'webSessionId');
      }
      let refs;
      if (all) {
        const snap = await db.collection(QR_COL.WEB_SESSIONS)
          .where('phone', '==', phone).where('status', '==', 'active').limit(50).get();
        refs = snap.docs.map((d) => d.ref);
      } else {
        refs = [db.collection(QR_COL.WEB_SESSIONS).doc(wsidRaw)];
      }
      let revoked = 0;
      for (const ref of refs) {
        const r = await db.runTransaction(async (tx) => {
          const s = await tx.get(ref);
          const x = s.exists ? (s.data() || {}) : null;
          if (!x) return 0;
          if (canonicalUid(x.phone || '') !== phone) return -1;
          if (x.status !== 'active') return 0;
          tx.set(ref, { status: 'revoked', revokedBy: 'phone', revokedAt: ts(), updatedAt: ts() }, { merge: true });
          sec.logEventInTx(tx, {
            phone, action: 'qr_web_revoked', result: 'revoked', hash, requestId: ref.id, channel: 'qr_web',
            actor: `phone:${phone}`, label: x.browserLabel,
          });
          return 1;
        });
        if (r === -1) throw new functions.https.HttpsError('permission-denied', 'Not your session');
        revoked += r;
      }
      // Qattiq chiqish: barcha refresh token'lar bekor (Firestore rules bekorni tekshirmaydi —
      // eski ID token ≤1 soat yashashi mumkin; web klient status'ni tinglab darhol chiqadi).
      let tokensRevoked = false;
      if (revoked > 0) tokensRevoked = await sec.revokeAccountSessions(phone);
      log({ action: 'qr_web_revoke', phoneTail: phone.slice(-4), revoked, all, tokensRevoked });
      return { revoked, reauthRequired: tokensRevoked };
    });
}

module.exports = {
  QR_WEB,
  QR_COL,
  QR_STATES,
  QR_PREFIX,
  QR_TARGETS,
  MESSAGES,
  qrMessagesFor,
  canTransitionQr,
  effectiveStatus,
  normalizeStage,
  stageAllows,
  normalizeTarget,
  targetOf,
  adminTargetAllowed,
  userDocIdsForPhone,
  maxSessionsFor,
  planSessionSlots,
  sha256Hex,
  secretMatches,
  qrPayloadFor,
  parseQrPayload,
  browserLabelFromUA,
  sessionItem,
  texts,
  attachQrWebLogin,
};
