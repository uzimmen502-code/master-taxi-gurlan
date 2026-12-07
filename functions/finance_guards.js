/**
 * Moliya amallari himoyasi (ega 2026-12-07, admin audit P1 «cashExchange/walletToCash»):
 *
 *  1) O'Z hamyoni/hisobi bo'yicha amal TAQIQ: operator (finance/superadmin/admin/dispatcher) o'ziga pul
 *     yozolmaydi, o'zidan yecholmaydi, o'z to'lov arizasini hal qilolmaydi. Taqqoslash — auth token
 *     telefoni (va raqamli auth.uid) bilan, 9/12 xonali aliaslar bir xil hisob (901234567 == 998901234567).
 *  2) `admin_audit` yozuvi ledger posti bilan AYNI tranzaksiyada (41-band): actor, actorRole, action,
 *     target, amount, opId, reason. Hujjat ID deterministik (`fin_<action>_<opId>`) va `create` — qayta
 *     chaqiruv ikkinchi audit yozmaydi, mavjud yozuv ustidan yozilmaydi (16-band).
 *  3) Katta summa uchun IKKINCHI TASDIQ (maker–checker, telegram_wallet_bot.js ariza/ko'rib chiqish
 *     naqshi asosida): chegara `settings/anomaly_settings.financeSecondApprovalThreshold` (butun so'm,
 *     8-band). Rules: hujjatning boshqa maydonlarini superadmin yozadi, lekin SHU maydonni mijozdan
 *     hech kim (superadmin ham) yozmaydi — faqat server/Admin SDK (firestore.rules, settings bloki).
 *       - maydon YO'Q yoki null  → ikkinchi tasdiq yo'q (avvalgi xatti-harakat);
 *       - musbat butun son N     → amount > N bo'lsa `finance_approvals/{kind}_{opId}` (pending),
 *                                  amount == N — darhol bajariladi;
 *       - boshqa qiymat (0, manfiy, kasr, matn) → XATO SOZLAMA: xavfsiz tomonga — har qanday summa
 *         ikkinchi tasdiqqa tushadi (log: FINANCE_APPROVAL_THRESHOLD_INVALID).
 *     Tasdiqlovchi: finance/superadmin, boshlagan xodimdan BOSHQA va maqsad hisob egasi EMAS.
 *     `finance_approvals` — rules'da match yo'q = mijozga yopiq; faqat CF.
 *
 * Pul HECH QACHON float emas (8-band): summalar Number.isSafeInteger.
 */
'use strict';

const AUDIT_COL = 'admin_audit';
const APPROVALS_COL = 'finance_approvals';
const THRESHOLD_DOC = 'settings/anomaly_settings';
const THRESHOLD_FIELD = 'financeSecondApprovalThreshold';
/** Tasdiq «ijarasi» (wallet bot REVIEW_LEASE_MS kabi): shu vaqt ichida rad etib bo'lmaydi. */
const APPROVAL_LEASE_MS = 2 * 60 * 1000;

/** Foydalanuvchiga (admin panel) ko'rinadigan matnlar — 3 til (uz_Cyrl / uz_Latn / ru). */
const MESSAGES = Object.freeze({
  FINANCE_SELF_OPERATION_FORBIDDEN: {
    uz_Cyrl: 'Ўз ҳамёнингиз ёки ҳисобингиз бўйича амал бажара олмайсиз. Буни бошқа молия ходими бажарсин.',
    uz_Latn: 'Öz hamyoningiz yoki hisobingiz böyiça amal bajara olmaysiz. Buni boşqa moliya xodimi bajarsin.',
    ru: 'Нельзя проводить операцию со своим кошельком или счётом. Её должен выполнить другой сотрудник финансов.',
  },
  FINANCE_APPROVER_SAME_AS_INITIATOR: {
    uz_Cyrl: 'Ўзингиз бошлаган амални ўзингиз тасдиқлай олмайсиз. Иккинчи молия ходими тасдиқласин.',
    uz_Latn: 'Özingiz boşlagan amalni özingiz tasdiqlay olmaysiz. Ikkinçi moliya xodimi tasdiqlasin.',
    ru: 'Нельзя подтвердить операцию, которую вы сами начали. Нужно подтверждение второго сотрудника финансов.',
  },
  FINANCE_APPROVAL_PENDING: {
    uz_Cyrl: 'Сумма чегарадан катта: иккинчи молия ходими тасдиқлагандан кейин бажарилади.',
    uz_Latn: 'Summa çegaradan katta: ikkinçi moliya xodimi tasdiqlagandan keyin bajariladi.',
    ru: 'Сумма выше порога: операция выполнится после подтверждения второго сотрудника финансов.',
  },
  FINANCE_APPROVAL_NOT_FOUND: {
    uz_Cyrl: 'Тасдиқ сўрови топилмади.',
    uz_Latn: 'Tasdiq sörovi topilmadi.',
    ru: 'Запрос на подтверждение не найден.',
  },
  FINANCE_APPROVAL_NOT_PENDING: {
    uz_Cyrl: 'Бу сўров аллақачон кўриб чиқилган.',
    uz_Latn: 'Bu sörov allaqaçon körib çiqilgan.',
    ru: 'Этот запрос уже рассмотрен.',
  },
  FINANCE_APPROVAL_REJECTED: {
    uz_Cyrl: 'Бу амал иккинчи ходим томонидан рад этилган. Янги амал очинг.',
    uz_Latn: 'Bu amal ikkinçi xodim tomonidan rad etilgan. Yangi amal oçing.',
    ru: 'Эта операция отклонена вторым сотрудником. Создайте новую операцию.',
  },
  FINANCE_APPROVAL_IN_PROGRESS: {
    uz_Cyrl: 'Сўров ҳозир тасдиқланмоқда. Бироздан кейин қайта уриниб кўринг.',
    uz_Latn: 'Sörov hozir tasdiqlanmoqda. Birozdan keyin qayta urinib köring.',
    ru: 'Запрос сейчас подтверждается. Повторите попытку чуть позже.',
  },
  FINANCE_APPROVAL_PARTIAL: {
    uz_Cyrl: 'Амал қисман бажарилган — уни рад этиб бўлмайди, тасдиқлаб якунланг.',
    uz_Latn: 'Amal qisman bajarilgan — uni rad etib bölmaydi, tasdiqlab yakunlang.',
    ru: 'Операция выполнена частично — отклонить нельзя, подтвердите её для завершения.',
  },
  FINANCE_OPID_CONFLICT: {
    uz_Cyrl: 'Бу амал рақами бошқа маълумот билан ишлатилган. Ойнани ёпиб, қайта очинг.',
    uz_Latn: 'Bu amal raqami boşqa ma\'lumot bilan işlatilgan. Oynani yopib, qayta oçing.',
    ru: 'Этот номер операции уже использован с другими данными. Закройте окно и откройте заново.',
  },
});

function digitsOf(v) {
  return String(v == null ? '' : v).replace(/\D/g, '');
}

/** Bitta hisobning barcha ko'rinishlari: 12 xonali (998…) va 9 xonali alias. */
function accountKeys(v) {
  const d = digitsOf(v);
  const out = new Set();
  if (d.length < 9) return out;
  out.add(d);
  if (d.length === 9) out.add(`998${d}`);
  if (d.length === 12 && d.startsWith('998')) out.add(d.slice(3));
  return out;
}

function sameAccount(a, b) {
  const A = accountKeys(a);
  if (!A.size) return false;
  for (const k of accountKeys(b)) {
    if (A.has(k)) return true;
  }
  return false;
}

/**
 * Chaqiruvchining identifikatorlari — FAQAT auth token'dan (mijoz yuborgan `adminPhone` emas, 18-band):
 * token telefoni + auth.uid (faqat sof raqam bo'lsa — tasodifiy Firebase uid'dagi raqamlar hisobga olinmaydi).
 */
function callerIdsOf(context) {
  const a = context && context.auth;
  if (!a) return [];
  const out = [];
  const phone = a.token && a.token.phone_number;
  if (phone) out.push(String(phone));
  if (a.uid && /^\+?\d{9,15}$/.test(String(a.uid))) out.push(String(a.uid));
  return out;
}

function isSelfOperation(context, target, extraCallerIds = []) {
  return [...callerIdsOf(context), ...extraCallerIds].some((c) => sameAccount(c, target));
}

/** Chegara qiymatini tahlil (sof funksiya — testlanadi). */
function parseThreshold(raw) {
  if (raw === undefined || raw === null) return { active: false, value: null, invalid: false };
  if (typeof raw === 'number' && Number.isSafeInteger(raw) && raw > 0) {
    return { active: true, value: raw, invalid: false };
  }
  // Xato sozlama — xavfsiz tomonga: har qanday musbat summa ikkinchi tasdiqqa tushadi.
  return { active: true, value: 0, invalid: true };
}

function requiresSecondApproval(threshold, amount) {
  return !!(threshold && threshold.active) && amount > threshold.value;
}

/** Firestore hujjat ID'si uchun xavfsiz qism (`/` taqiqlangan). */
function idPart(v) {
  return String(v == null ? '' : v).replace(/\//g, '_').slice(0, 400);
}

function approvalIdOf(kind, opId) {
  return `${idPart(kind)}_${idPart(opId)}`;
}

function auditIdOf(action, opId) {
  return `fin_${idPart(action)}_${idPart(opId)}`;
}

function cleanReason(v) {
  return String(v == null ? '' : v).trim().slice(0, 300);
}

function makeFinanceGuards({ functions, db, admin }) {
  const ts = () => admin.firestore.FieldValue.serverTimestamp();

  function fail(code, grpc = 'permission-denied', extra = {}) {
    const messages = MESSAGES[code] || null;
    return new functions.https.HttpsError(
        grpc,
        messages ? messages.uz_Cyrl : code,
        { errorCode: code, ...(messages ? { messages } : {}), ...extra });
  }

  /** O'z hisobi bo'yicha amal — rad (`permission-denied`, FINANCE_SELF_OPERATION_FORBIDDEN). */
  function assertNotSelfOperation(context, target, { action = '', extraCallerIds = [] } = {}) {
    if (!isSelfOperation(context, target, extraCallerIds)) return;
    console.warn(JSON.stringify({
      action, result: 'rejected', errorCode: 'FINANCE_SELF_OPERATION_FORBIDDEN',
    }));
    throw fail('FINANCE_SELF_OPERATION_FORBIDDEN');
  }

  async function loadThreshold() {
    const snap = await db.doc(THRESHOLD_DOC).get();
    const raw = snap.exists ? (snap.data() || {})[THRESHOLD_FIELD] : undefined;
    const t = parseThreshold(raw);
    if (t.invalid) {
      console.error(JSON.stringify({
        action: 'financeThreshold', result: 'invalid', errorCode: 'FINANCE_APPROVAL_THRESHOLD_INVALID',
        valueType: typeof raw,
      }));
    }
    return t;
  }

  /**
   * admin_audit — tranzaksiya ICHIDA (ledger posti bilan atomar). `create`: shu ID mavjud bo'lsa
   * tranzaksiya yiqiladi (ustidan yozish yo'q). Chaqiruvchi faqat birinchi postda chaqiradi
   * (postEntry.onCommit idempotent qaytishda ishlamaydi).
   */
  function writeAuditInTx(tx, {
    action, actor, actorRole, target, amount, opId, reason = '', extra = {},
  }) {
    tx.create(db.collection(AUDIT_COL).doc(auditIdOf(action, opId)), {
      kind: 'finance_operation',
      action,
      actor: String(actor || ''),
      actorRole: String(actorRole || ''),
      target: String(target || ''),
      amount: Number.isSafeInteger(amount) ? amount : 0,
      opId: String(opId || ''),
      reason: cleanReason(reason),
      ...extra,
      at: ts(),
    });
  }

  /**
   * Ikkinchi tasdiq so'rovini yaratadi (idempotent: ID = kind_opId). Jurnal kaliti allaqachon bor bo'lsa
   * (amal oldin chegarasiz bajarilgan) — `alreadyPosted`, chaqiruvchi oddiy (idempotent) yo'lga o'tadi.
   */
  async function requestApproval({
    kind, action, opId, target, amount, initiator, initiatorRole, reason, threshold, journalKeys,
    params = null,
  }) {
    const approvalId = approvalIdOf(kind, opId);
    const ref = db.collection(APPROVALS_COL).doc(approvalId);
    const jRefs = (journalKeys || []).map((k) => db.collection('journal_entries').doc(k));
    return db.runTransaction(async (tx) => {
      const jSnaps = await Promise.all(jRefs.map((r) => tx.get(r)));
      if (jSnaps.some((s) => s.exists)) return { alreadyPosted: true, approvalId };
      const snap = await tx.get(ref);
      if (snap.exists) {
        const d = snap.data() || {};
        if (d.kind !== kind || d.target !== target || d.amount !== amount) {
          throw fail('FINANCE_OPID_CONFLICT', 'already-exists');
        }
        if (d.status === 'rejected') throw fail('FINANCE_APPROVAL_REJECTED', 'failed-precondition', { approvalId });
        return { approvalId, status: d.status, idempotent: true, threshold: d.threshold };
      }
      tx.create(ref, {
        kind,
        action,
        opId,
        target,
        amount,
        initiator,
        initiatorRole,
        reason: cleanReason(reason),
        threshold: threshold.value,
        thresholdInvalid: !!threshold.invalid,
        // Bajarish uchun qo'shimcha parametrlar (masalan requestId, dateKey) — faqat server yozadi.
        params: params && typeof params === 'object' ? params : {},
        status: 'pending',
        createdAt: ts(),
        updatedAt: ts(),
      });
      writeAuditInTx(tx, {
        action: `${action}_approval_requested`,
        actor: initiator,
        actorRole: initiatorRole,
        target,
        amount,
        opId,
        reason,
        extra: { approvalId, threshold: threshold.value },
      });
      return { approvalId, status: 'pending', idempotent: false, threshold: threshold.value };
    });
  }

  /**
   * Tasdiqlovchi so'rovni «egallaydi» (wallet bot claimRequest naqshi): holat `pending` qoladi, faqat
   * `processingBy/At` ijarasi qo'yiladi. Tekshiruvlar: boshlagan ≠ tasdiqlovchi, tasdiqlovchi ≠ maqsad.
   * Qaytaradi: { done } (allaqachon tasdiqlangan) | { approval }.
   */
  async function claimApproval({ approvalId, approverUid, context }) {
    const ref = db.collection(APPROVALS_COL).doc(String(approvalId || ''));
    return db.runTransaction(async (tx) => {
      const s = await tx.get(ref);
      if (!s.exists) throw fail('FINANCE_APPROVAL_NOT_FOUND', 'not-found');
      const a = { id: s.id, ...(s.data() || {}) };
      if (sameAccount(a.initiator, approverUid) || isSelfOperation(context, a.initiator)) {
        throw fail('FINANCE_APPROVER_SAME_AS_INITIATOR');
      }
      if (sameAccount(a.target, approverUid) || isSelfOperation(context, a.target)) {
        throw fail('FINANCE_SELF_OPERATION_FORBIDDEN');
      }
      if (a.status === 'approved') return { done: true, approval: a };
      if (a.status !== 'pending') throw fail('FINANCE_APPROVAL_NOT_PENDING', 'failed-precondition');
      const at = a.processingAt && a.processingAt.toMillis ? a.processingAt.toMillis() : 0;
      if (at && at + APPROVAL_LEASE_MS > Date.now() && !sameAccount(a.processingBy, approverUid)) {
        throw fail('FINANCE_APPROVAL_IN_PROGRESS', 'failed-precondition');
      }
      tx.update(ref, { processingBy: approverUid, processingAt: admin.firestore.Timestamp.now() });
      return { approval: a };
    });
  }

  /** postEntry.precheck uchun: so'rov hali `pending` va shu tasdiqlovchi egallagan. */
  async function assertApprovalClaimedInTx(tx, approvalId, approverUid) {
    const s = await tx.get(db.collection(APPROVALS_COL).doc(approvalId));
    const a = s.exists ? (s.data() || {}) : {};
    if (!s.exists || a.status !== 'pending' || !sameAccount(a.processingBy, approverUid)) {
      throw fail('FINANCE_APPROVAL_NOT_PENDING', 'failed-precondition');
    }
    return a;
  }

  /** postEntry.onCommit uchun: so'rov `approved` (ledger posti bilan atomar). */
  function markApprovedInTx(tx, approvalId, approverUid, approverRole) {
    tx.update(db.collection(APPROVALS_COL).doc(approvalId), {
      status: 'approved',
      approvedBy: approverUid,
      approverRole,
      approvedAt: ts(),
      updatedAt: ts(),
      processingAt: admin.firestore.FieldValue.delete(),
      processingBy: admin.firestore.FieldValue.delete(),
    });
  }

  async function releaseApproval(approvalId) {
    await db.collection(APPROVALS_COL).doc(approvalId).set({
      processingAt: admin.firestore.FieldValue.delete(),
      processingBy: admin.firestore.FieldValue.delete(),
    }, { merge: true }).catch(() => {});
  }

  /**
   * Rad etish: faqat `pending`, ijara tugagan, va hech bir jurnal kaliti hali yozilmagan (qisman bajarilgan
   * amal rad etilmaydi — tasdiqlab yakunlanadi). Audit — AYNI tranzaksiyada.
   */
  async function rejectApproval({ approvalId, approverUid, approverRole, context, reason, journalKeysOf }) {
    const ref = db.collection(APPROVALS_COL).doc(String(approvalId || ''));
    return db.runTransaction(async (tx) => {
      const s = await tx.get(ref);
      if (!s.exists) throw fail('FINANCE_APPROVAL_NOT_FOUND', 'not-found');
      const a = s.data() || {};
      if (sameAccount(a.initiator, approverUid) || isSelfOperation(context, a.initiator)) {
        throw fail('FINANCE_APPROVER_SAME_AS_INITIATOR');
      }
      if (sameAccount(a.target, approverUid) || isSelfOperation(context, a.target)) {
        throw fail('FINANCE_SELF_OPERATION_FORBIDDEN');
      }
      if (a.status === 'rejected') return { status: 'rejected', idempotent: true };
      if (a.status !== 'pending') throw fail('FINANCE_APPROVAL_NOT_PENDING', 'failed-precondition');
      const at = a.processingAt && a.processingAt.toMillis ? a.processingAt.toMillis() : 0;
      if (at && at + APPROVAL_LEASE_MS > Date.now()) {
        throw fail('FINANCE_APPROVAL_IN_PROGRESS', 'failed-precondition');
      }
      const keys = (typeof journalKeysOf === 'function') ? journalKeysOf(a) : [];
      const jSnaps = await Promise.all(keys.map((k) => tx.get(db.collection('journal_entries').doc(k))));
      if (jSnaps.some((j) => j.exists)) throw fail('FINANCE_APPROVAL_PARTIAL', 'failed-precondition');
      tx.update(ref, {
        status: 'rejected',
        rejectedBy: approverUid,
        rejecterRole: approverRole,
        rejectReason: cleanReason(reason),
        rejectedAt: ts(),
        updatedAt: ts(),
      });
      writeAuditInTx(tx, {
        action: `${a.action}_approval_rejected`,
        actor: approverUid,
        actorRole: approverRole,
        target: a.target,
        amount: a.amount,
        opId: a.opId,
        reason,
        extra: { approvalId: s.id, initiator: a.initiator },
      });
      return { status: 'rejected', idempotent: false };
    });
  }

  /** Navbat (admin panel): kutilayotgan so'rovlar. Indeks talab qilmaydi — saralash xotirada. */
  async function listApprovals({ status = 'pending', limit = 50 } = {}) {
    const st = ['pending', 'approved', 'rejected'].includes(status) ? status : 'pending';
    const lim = Math.min(Math.max(Math.trunc(Number(limit) || 50), 1), 100);
    const snap = await db.collection(APPROVALS_COL).where('status', '==', st).limit(lim).get();
    const ms = (v) => (v && v.toMillis ? v.toMillis() : 0);
    return snap.docs
        .map((d) => ({ id: d.id, ...(d.data() || {}) }))
        .sort((x, y) => ms(y.createdAt) - ms(x.createdAt))
        .map((a) => ({
          id: a.id,
          kind: a.kind,
          action: a.action,
          opId: a.opId,
          target: a.target,
          amount: a.amount,
          initiator: a.initiator,
          initiatorRole: a.initiatorRole,
          reason: a.reason || '',
          threshold: a.threshold,
          params: a.params || {},
          status: a.status,
          createdAtMs: ms(a.createdAt),
          approvedBy: a.approvedBy || '',
          rejectedBy: a.rejectedBy || '',
          rejectReason: a.rejectReason || '',
        }));
  }

  return {
    fail,
    assertNotSelfOperation,
    loadThreshold,
    writeAuditInTx,
    requestApproval,
    claimApproval,
    assertApprovalClaimedInTx,
    markApprovedInTx,
    releaseApproval,
    rejectApproval,
    listApprovals,
  };
}

module.exports = {
  AUDIT_COL,
  APPROVALS_COL,
  THRESHOLD_DOC,
  THRESHOLD_FIELD,
  APPROVAL_LEASE_MS,
  MESSAGES,
  accountKeys,
  sameAccount,
  callerIdsOf,
  isSelfOperation,
  parseThreshold,
  requiresSecondApproval,
  approvalIdOf,
  auditIdOf,
  makeFinanceGuards,
};
