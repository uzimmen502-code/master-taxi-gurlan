'use strict';

/**
 * «Birthday bonus» — йиллик туғилган кун бонуси (эга 2026-12-07, P0 хавфсизлик тузатиши).
 *
 * Аввал (index.js `grantBirthdayBonus`): dispatcher ҳам бера оларди, «бугун туғилган кунми» серверда
 * текширилмасди, сумма `settings/app.birthdayBonusAmount`дан — уни ҳар қандай панел роли (dispatcher ҳам)
 * клиентдан ёзарди, чек ва audit йўқ эди.
 *
 * Энди:
 *  - бериш — фақат admin/superadmin (`grantBirthdayBonus`);
 *  - бугун (Asia/Tashkent) фойдаланувчининг `birthDate` куни бўлиши шарт — админ экранидаги ойна билан бир хил
 *    (birthday_bonus_screen.dart `_birthdayColumns`: бериш фақат «Бугун» устунида, D0). Ойна `GRANT_WINDOW`да;
 *  - сумма — `settings/birthday_bonus` (версияли, ёзиш ФАҚАТ `adminSetBirthdayBonusAmount`, admin_audit — тарих).
 *    Ҳужжат йўқ бўлса — эски `settings/app.birthdayBonusAmount` (орқага мослик), у ҳам йўқ — 10 000 (эски сукут);
 *  - юқори чек `AMOUNT_CAP_UZS` = 10 000 (кодда аввал чек йўқ эди; олдинги сессия ёзуви бўйича эга топшириғи:
 *    «чек = жорий сумма» — жорий сукут 10 000). NEEDS CONFIRMATION: прод `settings/app.birthdayBonusAmount`
 *    10 000 дан катта бўлса, бериш рад этилади (`BIRTHDAY_BONUS_OVER_CAP`, fail-closed) — deploy'дан олдин эга
 *    админ экранидаги суммани текширсин. Пул жимгина ўзгармасин (8-банд); чекни ошириш — эга қарори ва deploy;
 *  - ҳар бериш — admin_audit; йилига бир марта (claim + wallet_idempotency, 21-банд).
 *
 * Пул — бутун сўм (8-банд).
 */

const { parseBirthDate } = require('./incentives');

const MODULE = 'birthday_bonus';
const SETTINGS_DOC = Object.freeze(['settings', 'birthday_bonus']);
const LEGACY_DOC = Object.freeze(['settings', 'app']);
const LEGACY_FIELD = 'birthdayBonusAmount';
const ADMIN_AUDIT = 'admin_audit';
const ADMIN_ROLES = Object.freeze(['admin', 'superadmin']);
/** Эски сукут (index.js `grantBirthdayBonus`, UserRepository.watchBirthdayBonusAmount) — 10 000 сўм. */
const DEFAULT_AMOUNT_UZS = 10000;
/** Юқори чек (сўм). Кодда аввал йўқ эди — эга топшириғи бўйича жорий сумма (10 000). Ўзгартириш — эга қарори. */
const AMOUNT_CAP_UZS = 10000;
/** Бериш ойнаси (Тошкент куни): туғилган кундан `daysBefore` кун олдин … `daysAfter` кун кейин. UI: фақат D0. */
const GRANT_WINDOW = Object.freeze({ daysBefore: 0, daysAfter: 0 });
const TASHKENT_OFFSET_MS = 5 * 3600 * 1000; // Ўзбекистонда ёзги вақт йўқ
const DAY_MS = 86400000;
const REASON_MAX = 300;

const MSG = Object.freeze({
  UNAUTHENTICATED: ['Илтимос, тизимга киринг.', 'Iltimos, tizimga kiring.', 'Пожалуйста, войдите в систему.'],
  PERMISSION_DENIED: ['Бу амал учун рухсат йўқ.', 'Bu amal uçun ruxsat yöq.', 'Нет доступа к этому действию.'],
  BIRTHDAY_BONUS_AMOUNT_INVALID: [
    'Сумма нотўғри: 0 дан чеккача бутун сўм бўлсин.',
    'Summa notöğri: 0 dan çekkaça butun söm bölsin.',
    'Неверная сумма: целое число сумов от 0 до лимита.',
  ],
  BIRTHDAY_BONUS_VERSION_CONFLICT: [
    'Суммани бошқа админ ўзгартирди. Саҳифани янгиланг.',
    'Summani boşqa admin özgartirdi. Sahifani yangilang.',
    'Сумму изменил другой админ. Обновите страницу.',
  ],
});
const messagesOf = (code) => {
  const m = MSG[code];
  return m ? { uz_Cyrl: m[0], uz_Latn: m[1], ru: m[2] } : null;
};

// ══════════════════════ ТОЗА ФУНКЦИЯЛАР (тестлар) ══════════════════════

/** Тошкент санаси {y, m, d}. */
function tashkentYmd(nowMs) {
  const t = new Date(nowMs + TASHKENT_OFFSET_MS);
  return { y: t.getUTCFullYear(), m: t.getUTCMonth() + 1, d: t.getUTCDate() };
}

/** Шу ойнинг ҳақиқий куни бормий (масалан 29.02 кабиса бўлмаган йилда йўқ). */
function validYmd(y, m, d) {
  const dt = new Date(Date.UTC(y, m - 1, d));
  return dt.getUTCFullYear() === y && dt.getUTCMonth() === m - 1 && dt.getUTCDate() === d;
}

/**
 * Бугун (Тошкент) туғилган кун ойнасидами. `birthDate` — илова форматлари (`YYYY-MM-DD` / `D.M.YYYY`,
 * incentives.parseBirthDate = formatters.dart parseBirthDate). Нотўғри/йўқ сана — false.
 * 29.02 — кабиса бўлмаган йилда йўқ кун: UI каби мос келмайди (сана ўйлаб топилмайди).
 * @returns {{ok: boolean, reason?: string, offsetDays?: number}} offsetDays: бугун − туғилган кун (кунлар)
 */
function birthdayWindowCheck(birthDate, nowMs, window = GRANT_WINDOW) {
  const born = parseBirthDate(birthDate);
  if (!born) return { ok: false, reason: 'BIRTHDATE_MISSING' };
  const today = tashkentYmd(nowMs);
  const todayUtc = Date.UTC(today.y, today.m - 1, today.d);
  let best = null;
  for (const y of [today.y - 1, today.y, today.y + 1]) {
    if (!validYmd(y, born.m, born.d)) continue;
    const off = Math.round((todayUtc - Date.UTC(y, born.m - 1, born.d)) / DAY_MS);
    if (best === null || Math.abs(off) < Math.abs(best)) best = off;
  }
  if (best === null) return { ok: false, reason: 'OUT_OF_WINDOW' };
  const ok = best >= -window.daysBefore && best <= window.daysAfter;
  return ok ? { ok: true, offsetDays: best } : { ok: false, reason: 'OUT_OF_WINDOW', offsetDays: best };
}

/** Сўм қиймати → бутун сон ёки null (эски ҳужжатда сон сатр/каср бўлиши мумкин). */
function toWholeUzs(raw) {
  if (Number.isInteger(raw)) return raw;
  const n = Math.trunc(Number(raw));
  return Number.isFinite(n) ? n : null;
}

/**
 * Самарали сумма: `settings/birthday_bonus` (версияли) → эски `settings/app.birthdayBonusAmount` → 10 000.
 * @returns {{amount: number|null, version: number, source: 'settings'|'legacy'|'default'}}
 */
function resolveBonusAmount(settingsData, legacyAppData) {
  const s = settingsData || null;
  if (s && s.amount != null) {
    return { amount: toWholeUzs(s.amount), version: Number.isInteger(s.version) ? s.version : 0, source: 'settings' };
  }
  const raw = (legacyAppData || {})[LEGACY_FIELD];
  if (raw != null) return { amount: toWholeUzs(raw), version: 0, source: 'legacy' };
  return { amount: DEFAULT_AMOUNT_UZS, version: 0, source: 'default' };
}

/** Бериш мумкинми (сумма бўйича): null — мумкин, акс ҳолда хато коди. */
function amountErrorOf(amount, cap = AMOUNT_CAP_UZS) {
  if (amount == null || !Number.isFinite(amount) || amount <= 0) return 'BIRTHDAY_BONUS_DISABLED';
  if (amount > cap) return 'BIRTHDAY_BONUS_OVER_CAP';
  return null;
}

/** Админ ёзадиган сумма: бутун, 0 (ўчирилган) … чек. */
function validAmountInput(v, cap = AMOUNT_CAP_UZS) {
  return Number.isSafeInteger(v) && v >= 0 && v <= cap;
}

// ══════════════════════ CALLABLE'ЛАР ══════════════════════

/**
 * @param {object} exportsObj `exports`
 * @param {object} deps { functions, db, admin, requireCallerRoles, requireCallerRole, financeGuards, settlementLedger,
 *   digits, userUid, nowMs? } — requireCallerRole ({uid, role}) ва financeGuards (finance_guards.js) — grant учун шарт.
 */
function attachBirthdayBonus(exportsObj, deps) {
  const { functions, db, admin, requireCallerRoles, requireCallerRole, financeGuards, settlementLedger, digits, userUid } = deps;
  if (typeof requireCallerRole !== 'function' || !financeGuards) {
    throw new Error('attachBirthdayBonus: requireCallerRole and financeGuards are required');
  }
  const HttpsError = functions.https.HttpsError;
  const FV = admin.firestore.FieldValue;
  const ts = () => FV.serverTimestamp();
  const now = () => (deps.nowMs ? deps.nowMs() : Date.now());
  const log = (o) => console.log(JSON.stringify({ module: MODULE, ...o }));
  const tail = (p) => String(p || '').slice(-4);
  const settingsRef = () => db.collection(SETTINGS_DOC[0]).doc(SETTINGS_DOC[1]);
  const legacyRef = () => db.collection(LEGACY_DOC[0]).doc(LEGACY_DOC[1]);
  const fail = (status, code, extra = {}) => {
    const messages = messagesOf(code);
    return new HttpsError(status, messages ? messages.uz_Cyrl : code, { code, ...(messages ? { messages } : {}), ...extra });
  };
  const requireAdmin = (context) => requireCallerRoles(context, ADMIN_ROLES, 'Admin role required');

  async function loadAmount(t) {
    const [s, legacy] = t
      ? [await t.get(settingsRef()), await t.get(legacyRef())]
      : await Promise.all([settingsRef().get(), legacyRef().get()]);
    return resolveBonusAmount(s.exists ? s.data() : null, legacy.exists ? legacy.data() : null);
  }

  /** Админ: бонус бериш (client Firestore patch ўрнига). Фақат admin/superadmin (dispatcher ЭМАС, эга 2026-12-07). */
  exportsObj.grantBirthdayBonus = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    // Ҳақиқий рол ҳам (журнал postedRole / audit actorRole учун, эга 2026-12-07 moliya tuzatishi).
    const { uid: adminUid, role: adminRole } = await requireCallerRole(context, ADMIN_ROLES, 'Admin role required');

    const uid = userUid(String((data && (data.uid || data.userPhone)) || ''));
    // Ega 2026-12-07: operator o'z hamyoniga tug'ilgan kun bonusini yozolmaydi (9/12 alias bilan).
    financeGuards.assertNotSelfOperation(context, uid, { action: 'grantBirthdayBonus', extraCallerIds: [adminUid] });
    const year = parseInt(String((data && data.year) ?? 0), 10);
    const clientAmount = parseInt(String((data && data.amount) ?? 0), 10);
    const operatorPhone = String((data && data.operatorPhone) || adminUid);

    // Йил — фақат жорий йил (Тошкент вақти): бир фойдаланувчига кўп йил учун бериб бўлмасин.
    const currentYear = tashkentYmd(now()).y;
    if (!Number.isFinite(year) || year !== currentYear) {
      throw new HttpsError('invalid-argument', 'BIRTHDAY_BONUS_YEAR_NOT_CURRENT', { currentYear });
    }

    // Сумма — сервер созламасидан (18-банд). Клиент `amount`и — фақат экран эскирмаганини текшириш учун.
    const pre = await loadAmount(null);
    const preErr = amountErrorOf(pre.amount);
    if (preErr) {
      log({ action: 'grantBirthdayBonus', result: 'refused', errorCode: preErr, userId: tail(uid), source: pre.source });
      throw new HttpsError('failed-precondition', preErr, { amount: pre.amount, cap: AMOUNT_CAP_UZS, source: pre.source });
    }
    if (Number.isFinite(clientAmount) && clientAmount > 0 && clientAmount !== pre.amount) {
      throw new HttpsError('failed-precondition', 'BIRTHDAY_BONUS_AMOUNT_CHANGED', { amount: pre.amount });
    }

    const userRef = db.collection('users').doc(uid);
    const claimRef = userRef.collection('birthday_bonus_claims').doc(String(year));
    const idemKey = `birthday_${uid}_${year}`;
    const idemRef = db.collection('wallet_idempotency').doc(idemKey);

    const existing = await idemRef.get();
    if (existing.exists) {
      return existing.data().result || { ok: true, duplicate: true };
    }

    let txDup = null;
    const out = await db.runTransaction(async (t) => {
      const idemSnap = await t.get(idemRef);
      if (idemSnap.exists) {
        txDup = idemSnap.data().result;
        return null;
      }
      const claimSnap = await t.get(claimRef);
      if (claimSnap.exists) {
        throw new HttpsError('already-exists', 'birthday_bonus_already_claimed');
      }
      const userSnap = await t.get(userRef);
      if (!userSnap.exists) {
        throw new HttpsError('not-found', 'USER_NOT_FOUND');
      }
      const u = userSnap.data() || {};
      // Сервер текшируви: бугун (Тошкент) — туғилган кун ойнаси (UI билан бир хил, D0).
      const win = birthdayWindowCheck(u.birthDate, now());
      if (!win.ok) {
        throw new HttpsError('failed-precondition', win.reason === 'BIRTHDATE_MISSING'
          ? 'BIRTHDAY_BONUS_NO_BIRTHDATE' : 'BIRTHDAY_BONUS_NOT_BIRTHDAY', { window: GRANT_WINDOW });
      }
      // Сумма транзакция ичида қайта ўқилади: шу пайтда админ ўзгартирган бўлса — эски сумма берилмайди.
      const cur = await loadAmount(t);
      const curErr = amountErrorOf(cur.amount);
      if (curErr) throw new HttpsError('failed-precondition', curErr, { amount: cur.amount, cap: AMOUNT_CAP_UZS });
      if (cur.amount !== pre.amount) throw new HttpsError('failed-precondition', 'BIRTHDAY_BONUS_AMOUNT_CHANGED', { amount: cur.amount });
      const amount = cur.amount;
      const prev = Number.isInteger(u.bonusBalance) ? u.bonusBalance : (Math.trunc(Number(u.bonusBalance)) || 0);
      const next = prev + amount;

      // Ledger ko'zgusi (READ fazasi) — claim/ledger yozuvlaridan OLDIN.
      const bonusCtx = await settlementLedger.prepareWalletPost(t, db, uid, { idempotencyKey: idemKey });
      // Журнал бор, idempotency ҳужжати йўқ — аномалия: пул иккинчи марта ёзилмасин (car_insurance каби рад).
      if (bonusCtx.jExists) {
        console.error(JSON.stringify({ module: MODULE, action: 'grantBirthdayBonus', result: 'refused', errorCode: 'JOURNAL_EXISTS', userId: tail(uid) }));
        throw new HttpsError('failed-precondition', 'birthday_bonus_already_claimed', { errorCode: 'JOURNAL_EXISTS' });
      }

      t.set(claimRef, {
        year,
        amount,
        amountVersion: cur.version,
        amountSource: cur.source,
        status: 'granted',
        operatorPhone: digits(operatorPhone),
        grantedBy: adminUid,
        createdAt: ts(),
      });
      // Ягона ёзиш йўли (W-1, settlement_ledger.walletPost): журнал (Dr admin_clearing / Cr passenger_credit) +
      // bonusBalance (мутлақ, шу транзакцияда ўқилган) + wallet_ledger/birthday_{year} (аввалги ID ва майдонлар).
      settlementLedger.walletPost(t, bonusCtx, {
        delta: amount,
        kind: 'birthday_bonus',
        refType: 'birthday_bonus',
        refId: String(year),
        meta: { module: 'loyalty', year },
        postedBy: adminUid,
        postedRole: adminRole,
        nextBalance: next,
        walletLedgerType: 'birthday_bonus',
        walletLedgerId: `birthday_${year}`,
        walletLedger: {
          module: 'loyalty',
          refType: 'birthday_bonus',
          refId: String(year),
          meta: { year, operatorPhone: digits(operatorPhone), note: 'Birthday bonus', amountVersion: cur.version },
          createdBy: adminUid,
        },
      });
      t.set(userRef, { birthdayBonusLastYear: year, updatedAt: ts() }, { merge: true });

      // 41-банд: ҳар бериш — admin_audit, ledger билан АЙНИ транзакцияда; ID = action+opId (create, ustidan yozish yo'q).
      // Bitta hujjat: finance_guards maydonlari (action/actorRole/opId) + birthday kind (birthday_bonus_grant).
      financeGuards.writeAuditInTx(t, {
        action: 'birthday_bonus', actor: adminUid, actorRole: adminRole, target: `users/${uid}`,
        amount, opId: idemKey,
        extra: { kind: 'birthday_bonus_grant', year, amountVersion: cur.version, amountSource: cur.source },
      });

      const result = { ok: true, credited: amount, year, uid };
      t.set(idemRef, { type: 'grantBirthdayBonus', result, createdAt: ts() });
      return result;
    });

    if (txDup) return txDup;
    log({ action: 'grantBirthdayBonus', result: 'ok', userId: tail(uid), actor: tail(adminUid), year, duration: Date.now() - started });
    return out;
  });

  /** Админ: жорий сумма, версия, чек (экран шуни кўрсатади). */
  exportsObj.adminGetBirthdayBonusSettings = functions.https.onCall(async (data, context) => {
    await requireAdmin(context);
    const cur = await loadAmount(null);
    return {
      ok: true,
      amount: cur.amount,
      version: cur.version,
      source: cur.source,
      cap: AMOUNT_CAP_UZS,
      defaultAmount: DEFAULT_AMOUNT_UZS,
      window: GRANT_WINDOW,
      blockedReason: amountErrorOf(cur.amount),
    };
  });

  /**
   * Админ: сумма — ЯГОНА ёзиш йўли. Версия текшируви (`expectedVersion`), чек, admin_audit (тарих, 41-банд).
   * data: { amount, expectedVersion?, reason? }
   */
  exportsObj.adminSetBirthdayBonusAmount = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const amount = data ? data.amount : undefined;
    if (!validAmountInput(amount)) {
      throw fail('invalid-argument', 'BIRTHDAY_BONUS_AMOUNT_INVALID', { cap: AMOUNT_CAP_UZS });
    }
    const expected = data && Number.isInteger(data.expectedVersion) ? data.expectedVersion : null;
    const reason = typeof (data && data.reason) === 'string' ? data.reason.trim().slice(0, REASON_MAX) : '';
    const out = await db.runTransaction(async (t) => {
      const cur = await loadAmount(t);
      if (expected != null && expected !== cur.version) {
        throw fail('failed-precondition', 'BIRTHDAY_BONUS_VERSION_CONFLICT', { version: cur.version });
      }
      if (cur.source === 'settings' && cur.amount === amount) return { changed: false, version: cur.version, amount };
      const version = cur.version + 1;
      t.set(settingsRef(), { amount, version, cap: AMOUNT_CAP_UZS, updatedAt: ts(), updatedBy: actor });
      t.set(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'birthday_bonus_amount',
        actor,
        target: `${SETTINGS_DOC.join('/')} v${version}`,
        before: { amount: cur.amount, version: cur.version, source: cur.source },
        after: { amount, version },
        reason,
        at: ts(),
      });
      return { changed: true, version, amount };
    });
    log({ action: 'adminSetBirthdayBonusAmount', result: 'ok', userId: tail(actor), ...out });
    return { ok: true, ...out };
  });
}

module.exports = {
  attachBirthdayBonus,
  // тоза (тестлар)
  tashkentYmd, birthdayWindowCheck, resolveBonusAmount, amountErrorOf, validAmountInput, toWholeUzs, messagesOf,
  DEFAULT_AMOUNT_UZS, AMOUNT_CAP_UZS, GRANT_WINDOW, SETTINGS_DOC, LEGACY_DOC, LEGACY_FIELD,
};
