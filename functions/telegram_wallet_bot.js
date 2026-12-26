/**
 * AVA Zona — Telegram Wallet Bot (Phase 0)
 * Docs: docs/telegram_wallet_bot_architecture.md
 *
 * Bot = UI only. Money via Settlement Ledger (cashExchange / walletToCash).
 */
'use strict';

const crypto = require('crypto');
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const {
  cardIsValid, topUpReadiness, makeFinanceNotifier, sweepExpiredTopUps,
  parseDepositPayload, sanitizePendingAmount, makeCardChangeNotifier, cardLast4,
  isAmountState, amountStateActive, isBotCommand,
  withdrawBirthDateOk, WITHDRAW_BIRTH_DATE_CODE, WITHDRAW_BIRTH_DATE_MESSAGES,
} = require('./wallet_topup_support');
// Telefon tasdig'i bot matnlari (3 til), ega 2026-12-06.
const { BOT_TEXTS: PHONE_BOT_TEXTS } = require('./phone_verification');

const TOPUP_COL = 'wallet_topup_requests';
const WITHDRAW_COL = 'wallet_withdraw_requests';
const LINK_COL = 'telegram_links';
const CODE_COL = 'telegram_link_codes';
const SESSION_COL = 'telegram_bot_sessions';
const SETTINGS_DOC = 'settings/wallet_bot';

const DEFAULT_MAX_TOPUP = 500000;
const DEFAULT_DAILY_TOPUP = 1000000;
const DEFAULT_MAX_WITHDRAW = 500000;
/** Админ танлайдиган ечиш авто-лимитлари (сўм). */
const WITHDRAW_AUTO_LIMITS = [20000, 50000, 100000];
const DEFAULT_WITHDRAW_AUTO_LIMIT = 20000;
const LINK_TTL_MS = 10 * 60 * 1000;
const REQUEST_TTL_MS = 24 * 60 * 60 * 1000;
/**
 * Bog'lash kodini taxmin qilish chegarasi (hamyon auditi Y-9): 6 xonali
 * kod, 10 daqiqa — chegarasiz urinish begona hamyonni bog'lashga yo'l
 * ochardi. Hisoblagich alohida, faqat server yozadigan hujjatda (sessiya
 * `clearSession` bilan o'chiriladi). PROPOSED qiymatlar.
 */
const LINK_ATTEMPTS_COL = 'telegram_link_attempts';
const LINK_MAX_FAILS = 5;
const LINK_FAIL_WINDOW_MS = 15 * 60 * 1000;
/** `createTelegramLinkCode({purpose})` — raqamni tasdiqlash uchun bog'lash (ega 2026-12-06). */
const PHONE_VERIFY_PURPOSE = 'phone_verify';

/** Sirni vaqtga bog'liq bo'lmagan taqqoslash. */
function safeEqual(a, b) {
  const x = Buffer.from(String(a || ''));
  const y = Buffer.from(String(b || ''));
  return x.length > 0 && x.length === y.length && crypto.timingSafeEqual(x, y);
}

function normalizeWithdrawAutoLimit(v) {
  const n = Math.trunc(Number(v) || 0);
  return WITHDRAW_AUTO_LIMITS.includes(n) ? n : DEFAULT_WITHDRAW_AUTO_LIMIT;
}

function attachTelegramWalletBot(exports, deps) {
  const {
    functions,
    db,
    admin,
    settlementLedger,
    requireCallerRoles,
    canonicalUid,
    notifyUserInApp,
    isIdentifiedUser,
    assertNotDeviceTrustLimited,
    // Telefon tasdig'i (ega 2026-12-06, phone_verification.js): «контакт улашиш» → phoneVerified.
    phoneGate,
    // Moliya himoyasi (ega 2026-12-07): { uid, role } — audit uchun haqiqiy rol.
    requireCallerRole,
    // Ikkinchi tasdiq (ega 2026-12-07): index.js umumiy mexanizmi (finance_approvals).
    maybeRequestFinanceApproval,
    registerFinanceApprovalKind,
  } = deps;
  // O'z hisobi bo'yicha amal taqiq + admin_audit tranzaksiyada (ega 2026-12-07, functions/finance_guards.js).
  const financeGuardsLib = require('./finance_guards');
  const financeGuards = financeGuardsLib.makeFinanceGuards({ functions, db, admin });

  // Бот токени ва webhook сири — Secret Manager'дан (`runWith({secrets})`
  // орқали боғланади, `process.env` дан ўқилади). Илгари иккови ҳам
  // `functions/.env` да эди, яъни ҳар деплойда ОЧИҚ МАТНДА функциянинг
  // environment variable'ига ёзиларди ва `gcloud functions describe`
  // чиқишида кўринарди.
  //
  // `TELEGRAM_WALLET_BOT_USERNAME` махфий ЭМАС (ботнинг оммавий номи) —
  // у `.env` да қолади ва ҳеч қандай боғлаш талаб қилмайди.
  const TG_BOT_SECRETS = ['TELEGRAM_WALLET_BOT_TOKEN'];
  const TG_WEBHOOK_SECRETS = [
    'TELEGRAM_WALLET_BOT_TOKEN',
    'TELEGRAM_WALLET_WEBHOOK_SECRET',
  ];

  function tgConfig() {
    return {
      token: String(process.env.TELEGRAM_WALLET_BOT_TOKEN || '').trim(),
      username: String(process.env.TELEGRAM_WALLET_BOT_USERNAME || '')
          .trim()
          .replace(/^@/, ''),
      secret: String(process.env.TELEGRAM_WALLET_WEBHOOK_SECRET || '').trim(),
    };
  }

  async function loadBotSettings() {
    const snap = await db.doc(SETTINGS_DOC).get();
    const d = snap.exists ? (snap.data() || {}) : {};
    return {
      enabled: d.enabled !== false,
      depositCardNumber: String(d.depositCardNumber || '').trim(),
      depositCardFirstName: String(d.depositCardFirstName || '').trim(),
      depositCardLastName: String(d.depositCardLastName || '').trim(),
      // Legacy single field — used if first/last empty.
      depositCardHolder: String(d.depositCardHolder || '').trim(),
      depositInstructions: String(d.depositInstructions || '').trim(),
      maxTopUp: Math.trunc(Number(d.maxTopUp) || DEFAULT_MAX_TOPUP),
      dailyTopUpLimit: Math.trunc(Number(d.dailyTopUpLimit) || DEFAULT_DAILY_TOPUP),
      maxWithdraw: Math.trunc(Number(d.maxWithdraw) || DEFAULT_MAX_WITHDRAW),
      // Ҳар доим `manual` — сақланган қиймат `auto` бўлса ҳам (ҳамён аудити
      // 2026-10-07, K-2; эга қарори 2026-10-08). Авто тўлдириш чек расмини
      // текширмай пул ёзарди; авто ечиш KYC/лимит/pending текширувисиз эди.
      // Автоматлаштириш фақат тўлов провайдери тасдиғи (webhook) билан.
      topUpApproveMode: 'manual',
      withdrawApproveMode: 'manual',
      withdrawAutoLimit: normalizeWithdrawAutoLimit(d.withdrawAutoLimit),
    };
  }

  async function creditTopUpRequest({
    requestId, req, callerUid, callerRole = '', auto = false, approval = null, approverNote = '',
  }) {
    const amount = Math.trunc(Number(req.amount || 0));
    const uid = canonicalUid(req.uid);
    const tgChat = req.telegramChatId || req.telegramUserId;
    if (!uid || amount <= 0) {
      throw new Error('So\'rov buzilgan');
    }
    const opId = `topup_${requestId}`;
    await runCashExchangeInternal({
      callerUid,
      userUid12: uid,
      amount,
      opId,
      // Qo'lda tasdiq — admin_audit ledger posti bilan AYNI tx (ega 2026-12-07, 41-band).
      audit: auto ? null : {
        action: 'wallet_topup_approve', actor: callerUid, actorRole: callerRole,
        target: uid, amount, opId, extra: { requestId, ...approvalAuditExtra(approval, approverNote) },
      },
      approval,
      approverRole: callerRole,
      meta: {
        topupRequestId: requestId,
        channel: 'telegram_card_manual',
        approveMode: auto ? 'auto' : 'manual',
      },
    });

    const ref = db.collection(TOPUP_COL).doc(requestId);
    await ref.set({
      status: 'credited',
      reviewedBy: callerUid,
      reviewedAt: admin.firestore.FieldValue.serverTimestamp(),
      creditedAt: admin.firestore.FieldValue.serverTimestamp(),
      ledgerOpId: opId,
      approveMode: auto ? 'auto' : 'manual',
    }, { merge: true });

    if (tgChat) {
      await tgSend(tgChat,
          `✅ Ҳисобга <b>+${amount}</b> сўм тушди.\nСўров: <code>${requestId}</code>` +
          (auto ? '\n(авто тасдиқ)' : ''));
    }
    try {
      await notifyUserInApp({
        userId: uid,
        title: 'Ҳисоб тўлдирилди',
        body: `+${amount} сўм (Telegram)`,
        category: 'wallet',
        source: 'wallet_telegram_topup',
        dataType: 'wallet_topup_credited',
        screen: 'wallet',
        extraData: { requestId, amount: String(amount) },
      });
    } catch (_) { /* ignore */ }

    const userSnap = await db.collection('users').doc(uid).get();
    const bonusBalance = userSnap.exists
        ? (parseInt(String((userSnap.data() || {}).bonusBalance ?? 0), 10) || 0)
        : 0;
    return { ok: true, status: 'credited', amount, bonusBalance };
  }

  async function tgApi(method, body) {
    const { token } = tgConfig();
    if (!token) throw new Error('Telegram wallet bot token not configured');
    const res = await fetch(`https://api.telegram.org/bot${token}/${method}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body || {}),
    });
    const json = await res.json();
    if (!json.ok) {
      console.error('tgApi', method, json);
      throw new Error(json.description || 'telegram api error');
    }
    return json.result;
  }

  async function tgSend(chatId, text, extra = {}) {
    try {
      await tgApi('sendMessage', {
        chat_id: chatId,
        text: String(text || '').slice(0, 4000),
        parse_mode: 'HTML',
        ...extra,
      });
    } catch (e) {
      console.error('tgSend:', e.message || e);
    }
  }

  // Молия навбатига сигнал (2026-10-18): чек/ечиш аризаси келганда молия ва
  // супер-админга хабар. Аввал сигнал йўқ эди — навбатни ўзи очиб кузатиш керак.
  const notifyFinanceQueueRaw = makeFinanceNotifier({
    db, notifyUserInApp, sendTelegram: tgSend,
  });
  const notifyCardChangedRaw = makeCardChangeNotifier({
    db, notifyUserInApp, sendTelegram: tgSend,
  });

  /** Хато асосий оқимни (чек қабул қилиш, ариза яратиш) ҲЕЧ ҚАЧОН бузмайди. */
  async function notifyFinanceQueue(args) {
    try {
      await notifyFinanceQueueRaw(args);
    } catch (e) {
      console.error('notifyFinanceQueue', e.message || e);
    }
  }

  async function resolveUidByTelegram(tgId) {
    const id = String(tgId || '').trim();
    if (!id) return null;
    const snap = await db.collection(LINK_COL).doc(id).get();
    if (!snap.exists) return null;
    const d = snap.data() || {};
    if (d.status && d.status !== 'active') return null;
    return canonicalUid(d.uid);
  }

  async function getSession(tgId) {
    const snap = await db.collection(SESSION_COL).doc(String(tgId)).get();
    return snap.exists ? (snap.data() || {}) : {};
  }

  async function setSession(tgId, patch) {
    await db.collection(SESSION_COL).doc(String(tgId)).set({
      ...patch,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
  }

  async function clearSession(tgId) {
    await db.collection(SESSION_COL).doc(String(tgId)).delete().catch(() => {});
  }

  /** Фақат «сумма кутилмоқда» белгисини олиб ташлайди (чек кутиш ва бошқа майдонлар тегилмайди). */
  async function clearAmountState(tgId) {
    await db.collection(SESSION_COL).doc(String(tgId)).set({
      expect: admin.firestore.FieldValue.delete(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true }).catch(() => {});
  }

  async function sumCreditedTopUpsToday(uid) {
    const start = new Date();
    start.setHours(0, 0, 0, 0);
    const snap = await db.collection(TOPUP_COL)
        .where('uid', '==', uid)
        .where('status', '==', 'credited')
        .limit(200)
        .get();
    let sum = 0;
    const startMs = start.getTime();
    snap.forEach((doc) => {
      const x = doc.data() || {};
      const t = x.creditedAt && x.creditedAt.toMillis ? x.creditedAt.toMillis() : 0;
      if (t && t < startMs) return;
      sum += parseInt(String(x.amount ?? 0), 10) || 0;
    });
    return sum;
  }

  async function runCashExchangeInternal({
    callerUid, userUid12, amount, opId, meta = {}, audit = null, approval = null, approverRole = '',
  }) {
    const pcAcc = settlementLedger.passengerCreditAccount(userUid12);
    // Ikkinchi tasdiq yo'li: har ikki postda so'rov shu tasdiqlovchi egallagan `pending` ekani tekshiriladi;
    // `approved` — foydalanuvchi hamyoniga yozuvchi (2-) post bilan AYNI tx.
    const precheck = approval
      ? (tx) => financeGuards.assertApprovalClaimedInTx(tx, approval.id, callerUid)
      : null;
    await settlementLedger.postEntry(db, {
      idempotencyKey: `cashExchange_in:${opId}`,
      kind: 'cash_in',
      refType: 'cash_exchange',
      refId: opId,
      postedBy: callerUid,
      postedRole: 'finance',
      legs: [
        { account: 'admin_cash', dr: amount },
        { account: 'admin_clearing', cr: amount },
      ],
    }, {
      mirrorBonus: false,
      meta: { userUid: userUid12, amount, step: 'cash_in', ...meta },
      precheck,
    });

    await settlementLedger.postEntry(db, {
      idempotencyKey: `cashExchange_wallet:${opId}`,
      kind: 'cash_to_wallet',
      refType: 'cash_exchange',
      refId: opId,
      postedBy: callerUid,
      postedRole: 'finance',
      legs: [
        { account: 'admin_clearing', dr: amount },
        { account: pcAcc, cr: amount },
      ],
    }, {
      mirrorBonus: true,
      walletLedgerType: 'cash_to_wallet',
      meta: {
        userUid: userUid12,
        amount,
        step: 'cash_to_wallet',
        source: 'telegram',
        ...meta,
      },
      precheck,
      onCommit: (audit || approval) ? (tx) => {
        if (audit) financeGuards.writeAuditInTx(tx, audit);
        if (approval) financeGuards.markApprovedInTx(tx, approval.id, callerUid, approverRole);
      } : null,
    });
  }

  async function runWalletToCashInternal({
    callerUid, userUid12, amount, opId, meta = {}, audit = null, approval = null, approverRole = '',
  }) {
    const pcAcc = settlementLedger.passengerCreditAccount(userUid12);
    await settlementLedger.postEntry(db, {
      idempotencyKey: `walletToCash:${opId}`,
      kind: 'wallet_to_cash',
      refType: 'wallet_to_cash',
      refId: opId,
      postedBy: callerUid,
      postedRole: 'finance',
      legs: [
        { account: pcAcc, dr: amount },
        { account: 'admin_cash', cr: amount },
      ],
    }, {
      mirrorBonus: true,
      walletLedgerType: 'wallet_to_cash',
      meta: { userUid: userUid12, amount, source: 'telegram', ...meta },
      assert: ({ accounts }) => {
        const pc = accounts.get(pcAcc);
        if (pc && pc.next < 0) {
          throw new functions.https.HttpsError(
              'failed-precondition',
              'Hisobda yetarli emas (manfiy taqiqlangan)');
        }
      },
      precheck: approval
        ? (tx) => financeGuards.assertApprovalClaimedInTx(tx, approval.id, callerUid)
        : null,
      onCommit: (audit || approval) ? (tx) => {
        if (audit) financeGuards.writeAuditInTx(tx, audit);
        if (approval) financeGuards.markApprovedInTx(tx, approval.id, callerUid, approverRole);
      } : null,
    });
  }

  /** Ikkinchi tasdiq yo'li audit qo'shimchasi (index.js financeApprovalAuditExtra bilan bir xil shakl). */
  function approvalAuditExtra(approval, approverNote) {
    if (!approval) return {};
    return {
      approvalId: approval.id,
      initiator: String(approval.initiator || ''),
      initiatorRole: String(approval.initiatorRole || ''),
      ...(approverNote ? { approverNote: String(approverNote).trim().slice(0, 300) } : {}),
    };
  }

  /** Ikkinchi tasdiq: so'rov allaqachon bajarilgan (credited/paid) — tasdiqni `approved` qilib yopish. */
  async function closeApprovalAsDone(approval, approverUid, approverRole) {
    await db.runTransaction(async (tx) => {
      await financeGuards.assertApprovalClaimedInTx(tx, approval.id, approverUid);
      financeGuards.markApprovedInTx(tx, approval.id, approverUid, approverRole);
    });
  }

  function shouldAutoApproveWithdraw(settings, amount) {
    return settings.withdrawApproveMode === 'auto'
        && amount > 0
        && amount <= settings.withdrawAutoLimit;
  }

  /** pending → approved/paid + walletToCash (manual yoki auto). */
  async function approveWithdrawInternal({
    requestId, req, callerUid, callerRole = '', markPaid = false, auto = false,
    approval = null, approverNote = '',
  }) {
    const amount = Math.trunc(Number(req.amount || 0));
    const uid = canonicalUid(req.uid);
    const tgChat = req.telegramChatId || req.telegramUserId;
    if (!uid || amount <= 0) {
      throw new Error('So\'rov buzilgan');
    }
    // Yangi qurilma tasdiqlanganidan 24 s — admin/avto tasdiqda ham pul chiqmaydi (ega 2026-11-28).
    await assertNotDeviceTrustLimited(uid);
    const opId = `withdraw_${requestId}`;
    await runWalletToCashInternal({
      callerUid,
      userUid12: uid,
      amount,
      opId,
      // Qo'lda tasdiq — admin_audit ledger posti bilan AYNI tx (ega 2026-12-07, 41-band).
      audit: auto ? null : {
        action: 'wallet_withdraw_approve', actor: callerUid, actorRole: callerRole,
        target: uid, amount, opId,
        extra: { requestId, markPaid: !!markPaid, ...approvalAuditExtra(approval, approverNote) },
      },
      approval,
      approverRole: callerRole,
      meta: {
        withdrawRequestId: requestId,
        channel: req.source || 'telegram',
        approveMode: auto ? 'auto' : 'manual',
      },
    });

    const ref = db.collection(WITHDRAW_COL).doc(requestId);
    await ref.set({
      status: markPaid ? 'paid' : 'approved',
      reviewedBy: callerUid,
      reviewedAt: admin.firestore.FieldValue.serverTimestamp(),
      ledgerOpId: opId,
      approveMode: auto ? 'auto' : 'manual',
      ...(markPaid
        ? {
          paidAt: admin.firestore.FieldValue.serverTimestamp(),
          paidBy: callerUid,
        }
        : {}),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });

    if (tgChat) {
      await tgSend(tgChat, markPaid
          ? `💸 Қолдиқни қайтариш тасдиқланди ва тўланди: <b>${amount}</b> сўм.`
          : (`✅ Қолдиқни қайтариш тасдиқланди: <b>${amount}</b> сўм. Тўлов йўналтирилади.`
              + (auto ? '\n(авто тасдиқ)' : '')));
    }
    try {
      await notifyUserInApp({
        userId: uid,
        title: 'Қайтариш тасдиқланди',
        body: `${amount} сўм` + (auto ? ' (авто)' : ''),
        category: 'wallet',
        source: auto ? 'wallet_withdraw_auto' : 'wallet_withdraw',
        dataType: 'wallet_withdraw_approved',
        screen: 'wallet',
        extraData: { requestId },
      });
    } catch (_) { /* ignore */ }

    return { ok: true, status: markPaid ? 'paid' : 'approved', amount, auto };
  }

  async function maybeAutoApproveWithdraw(requestId, settings) {
    if (!settings || settings.withdrawApproveMode !== 'auto') return null;
    const snap = await db.collection(WITHDRAW_COL).doc(requestId).get();
    if (!snap.exists) return null;
    const req = snap.data() || {};
    if (req.status !== 'pending') return null;
    const amount = Math.trunc(Number(req.amount || 0));
    if (!shouldAutoApproveWithdraw(settings, amount)) return null;
    try {
      return await approveWithdrawInternal({
        requestId,
        req,
        callerUid: 'wallet_withdraw_auto',
        markPaid: false,
        auto: true,
      });
    } catch (e) {
      console.error('auto withdraw approve failed', requestId, e);
      return null;
    }
  }

  async function downloadTelegramFileToStorage(fileId, storagePath) {
    const { token } = tgConfig();
    const file = await tgApi('getFile', { file_id: fileId });
    const filePath = file.file_path;
    if (!filePath) throw new Error('no file_path');
    const url = `https://api.telegram.org/file/bot${token}/${filePath}`;
    const res = await fetch(url);
    if (!res.ok) throw new Error(`download failed ${res.status}`);
    const buf = Buffer.from(await res.arrayBuffer());
    const bucket = admin.storage().bucket();
    const contentType = filePath.toLowerCase().endsWith('.png')
        ? 'image/png'
        : 'image/jpeg';
    const f = bucket.file(storagePath);
    await f.save(buf, { contentType, metadata: { cacheControl: 'private' } });
    return storagePath;
  }

  // ─── Callable: create link code (from Flutter app) ───────────────
  exports.createTelegramLinkCode = functions.https.onCall(async (data, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Auth required');
    }
    const tokenPhone = String(
        (context.auth.token && context.auth.token.phone_number) || '')
        .replace(/\D/g, '');
    // Token'da telefon bo'lmasa (anonim sessiya) — rad: aks holda klient
    // yuborgan begona raqam uchun kod olinib, Telegram o'sha odamning
    // hamyoniga bog'lanardi.
    if (!tokenPhone) {
      throw new functions.https.HttpsError(
          'permission-denied', 'Telefon bilan kiring');
    }
    const uid = canonicalUid(
        (data && (data.phone || data.userPhone)) || tokenPhone);
    if (!uid || uid.length < 12) {
      throw new functions.https.HttpsError('invalid-argument', 'phone kerak');
    }
    // Faqat o'z telefoni uchun kod.
    const tokenUid = canonicalUid(tokenPhone);
    if (tokenUid !== uid) {
      throw new functions.https.HttpsError(
          'permission-denied', 'Faqat o\'z raqamingiz');
    }
    if (!(await isIdentifiedUser(uid))) {
      throw new functions.https.HttpsError(
          'failed-precondition', 'Avval ilovada ro\'yxatdan o\'ting');
    }
    // Invalidate previous unused codes for this uid (best-effort).
    const old = await db.collection(CODE_COL)
        .where('uid', '==', uid)
        .where('used', '==', false)
        .limit(10)
        .get();
    const batch = db.batch();
    old.forEach((d) => batch.update(d.ref, { used: true, revoked: true }));
    await batch.commit().catch(() => {});

    let code = '';
    for (let i = 0; i < 8; i++) {
      // Kriptografik tasodif (Math.random oldindan aytilishi mumkin).
      code = String(crypto.randomInt(100000, 1000000));
      const exists = await db.collection(CODE_COL).doc(code).get();
      if (!exists.exists) break;
    }
    const expiresAt = admin.firestore.Timestamp.fromMillis(Date.now() + LINK_TTL_MS);
    // Иловада танланган тўлдириш суммаси: боғлангач бот шу суммага сўров
    // очади (биринчи марта кирганда ҳам бир босишда). Нотўғри бўлса —
    // эътиборсиз, боғлаш йўли бузилмайди.
    const pendingAmount = sanitizePendingAmount(
        data && data.amount, (await loadBotSettings()).maxTopUp);
    // «Рақамни Telegram орқали тасдиқлаш» (эга 2026-12-06): мавжуд боғлаш йўли ўзи — боғлангач бот
    // «Рақамни юбориш» (request_contact) тугмасини беради. Бошқа қиймат — эътиборсиз (одатий боғлаш).
    const purpose = data && data.purpose === PHONE_VERIFY_PURPOSE ? PHONE_VERIFY_PURPOSE : '';
    await db.collection(CODE_COL).doc(code).set({
      uid,
      used: false,
      ...(pendingAmount ? { pendingTopUpAmount: pendingAmount } : {}),
      ...(purpose ? { purpose } : {}),
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      expiresAt,
    });
    const { username } = tgConfig();
    return {
      ok: true,
      code,
      expiresInSec: Math.floor(LINK_TTL_MS / 1000),
      botUsername: username || null,
      deepLink: username ? `https://t.me/${username}?start=link_${code}` : null,
      ...(purpose ? { purpose } : {}),
    };
  });

  // ─── Callable: app withdraw request (own wallet → cash via admin) ─
  // Авто-тасдиқда фойдаланувчига Telegram'да хабар юборилади
  // (`maybeAutoApproveWithdraw` → `approveWithdrawInternal` → `tgSend`).
  exports.requestWalletWithdraw = functions
      .runWith({secrets: TG_BOT_SECRETS})
      .https.onCall(async (data, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Auth required');
    }
    const tokenPhone = String(
        (context.auth.token && context.auth.token.phone_number) || '')
        .replace(/\D/g, '');
    // Anonim sessiya begona raqam hamyonidan yechish so'rovini yubora
    // olmasin — faqat token telefoni egasi.
    if (!tokenPhone) {
      throw new functions.https.HttpsError(
          'permission-denied', 'Telefon bilan kiring');
    }
    const uid = canonicalUid(
        (data && (data.phone || data.userPhone)) || tokenPhone);
    if (!uid || uid.length < 12) {
      throw new functions.https.HttpsError('invalid-argument', 'phone kerak');
    }
    const tokenUid = canonicalUid(tokenPhone);
    if (tokenUid !== uid) {
      throw new functions.https.HttpsError(
          'permission-denied', 'Faqat o\'z raqamingiz');
    }
    if (!(await isIdentifiedUser(uid))) {
      throw new functions.https.HttpsError(
          'failed-precondition', 'Avval ilovada ro\'yxatdan o\'ting');
    }
    if (typeof assertNotDeviceTrustLimited === 'function') {
      await assertNotDeviceTrustLimited(uid);
    }
    // Ega 2026-12-06: darvoza yoqilsa pul yechish — faqat Telegram orqali tasdiqlangan raqam bilan
    // (`PHONE_NOT_VERIFIED`; `message` lotincha «Pul…» — eski APK ham tushunarli ko'rsatadi).
    if (phoneGate) {
      await phoneGate.assertVerifiedFor(uid, 'requestWalletWithdraw', { variant: 'withdraw' });
    }

    const settings = await loadBotSettings();
    const amount = Math.trunc(Number((data && data.amount) || 0));
    if (amount <= 0 || amount > settings.maxWithdraw) {
      throw new functions.https.HttpsError(
          'invalid-argument',
          `Сумма 1…${settings.maxWithdraw} оралиғида бўлсин`);
    }

    const card = String((data && data.payoutCardNumber) || '')
        .replace(/\D/g, '');
    const holder = String((data && data.payoutCardHolder) || '')
        .trim()
        .slice(0, 80);
    if (card.length < 16 || card.length > 19 || !holder) {
      throw new functions.https.HttpsError(
          'invalid-argument', 'Карта рақами ва эгаси керак');
    }

    const userSnap = await db.collection('users').doc(uid).get();
    // Эга 2026-11-29: туғилган санасиз ариза ЭРТА рад этилади (аввал текширув фақат эски `confirmPayout`да
    // эди — жорий ечиш оқимида умуман йўқ эди). Матн лотинча ва «Pul…» билан бошланади: эски APK уни
    // «пул ечиб бўлмади» деб кўрсатади (кирилл = «кутилаётган ариза бор» деб нотўғри талқин қилинарди).
    if (!withdrawBirthDateOk(userSnap.exists ? userSnap.data() : null)) {
      throw new functions.https.HttpsError(
          'failed-precondition',
          WITHDRAW_BIRTH_DATE_MESSAGES.uz_Latn,
          { code: WITHDRAW_BIRTH_DATE_CODE, messages: WITHDRAW_BIRTH_DATE_MESSAGES });
    }
    const bal = userSnap.exists
        ? (parseInt(String((userSnap.data() || {}).bonusBalance ?? 0), 10) || 0)
        : 0;
    if (amount > bal) {
      throw new functions.https.HttpsError(
          'failed-precondition', `Yetarli emas. Баланс: ${bal} сўм`);
    }

    const pending = await db.collection(WITHDRAW_COL)
        .where('uid', '==', uid)
        .where('status', '==', 'pending')
        .limit(1)
        .get();
    if (!pending.empty) {
      throw new functions.https.HttpsError(
          'failed-precondition',
          'Аллақачон кутилаётган қайтариш аризаси бор');
    }

    const ref = db.collection(WITHDRAW_COL).doc();
    await ref.set({
      uid,
      amount,
      currency: 'UZS',
      status: 'pending',
      source: 'app',
      payoutCardNumber: card,
      payoutCardHolder: holder,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });

    const autoRes = await maybeAutoApproveWithdraw(ref.id, settings);
    if (autoRes && autoRes.ok) {
      return {
        ok: true,
        requestId: ref.id,
        amount,
        status: autoRes.status,
        auto: true,
      };
    }

    try {
      await notifyUserInApp({
        userId: uid,
        title: 'Қайтариш аризаси',
        body: `${amount} сўм — админ текширувида`,
        category: 'wallet',
        source: 'wallet_app_withdraw',
        dataType: 'wallet_withdraw_pending',
        screen: 'wallet',
        extraData: { requestId: ref.id },
      });
    } catch (_) { /* ignore */ }
    await notifyFinanceQueue({ kind: 'withdraw', requestId: ref.id, amount });

    return { ok: true, requestId: ref.id, amount, status: 'pending' };
  });

  /**
   * Фойдаланувчи ботга боришдан ОЛДИН: тўлдириш ишлайдими. Бот ўчиқ ёки
   * депозит картаси йўқ/нотўғри бўлса — иловада тушунарли хабар (аввал бот
   * «Карта ҳали созланмаган» дерди — фойдаланувчи кўп вақт сарфлаб келарди).
   * Карта рақами ЧИҚАРИЛМАЙДИ — фақат ҳолат ва лимитлар.
   */
  exports.getWalletTopUpStatus = functions.https.onCall(async (data, context) => {
    if (!context.auth) {
      throw new functions.https.HttpsError('unauthenticated', 'Auth required');
    }
    const settings = await loadBotSettings();
    const r = topUpReadiness(settings);
    return {
      ok: true,
      ready: r.ready,
      reason: r.reason,
      maxTopUp: settings.maxTopUp,
      dailyTopUpLimit: settings.dailyTopUpLimit,
    };
  });

  // ─── Callable: bot settings ──────────────────────────────────────
  exports.adminGetWalletBotSettings = functions.https.onCall(async (data, context) => {
    await requireCallerRoles(
        context, ['superadmin', 'finance'], 'Finance role required');
    const settings = await loadBotSettings();
    const { username } = tgConfig();
    return { ok: true, settings, botUsername: username || null };
  });

  exports.adminSetWalletBotSettings = functions.https.onCall(async (data, context) => {
    const caller = await requireCallerRoles(
        context, ['superadmin', 'finance'], 'Finance role required');
    const patch = {};
    if (data && typeof data.enabled === 'boolean') patch.enabled = data.enabled;
    if (data && data.depositCardNumber != null) {
      patch.depositCardNumber = String(data.depositCardNumber).replace(/\s+/g, '');
      // Бўш — карта олиб ташланади (тўлдириш «созланмаган» бўлади); бўш эмас —
      // 16 рақам ва Луна текшируви: хато рақам фойдаланувчи пулини нотўғри
      // картага йўналтирарди.
      if (patch.depositCardNumber && !cardIsValid(patch.depositCardNumber)) {
        throw new functions.https.HttpsError(
            'invalid-argument',
            'Karta raqami noto\'g\'ri (16 raqam)',
            { errorCode: 'CARD_INVALID' });
      }
    }
    if (data && data.depositCardFirstName != null) {
      patch.depositCardFirstName =
          String(data.depositCardFirstName).trim().slice(0, 40);
    }
    if (data && data.depositCardLastName != null) {
      patch.depositCardLastName =
          String(data.depositCardLastName).trim().slice(0, 40);
    }
    if (data && (data.depositCardFirstName != null || data.depositCardLastName != null)) {
      const cur = await loadBotSettings();
      const first = String(
          data.depositCardFirstName != null
            ? data.depositCardFirstName
            : cur.depositCardFirstName).trim().slice(0, 40);
      const last = String(
          data.depositCardLastName != null
            ? data.depositCardLastName
            : cur.depositCardLastName).trim().slice(0, 40);
      patch.depositCardHolder = [first, last].filter(Boolean).join(' ').slice(0, 80);
    } else if (data && data.depositCardHolder != null) {
      patch.depositCardHolder = String(data.depositCardHolder).trim().slice(0, 80);
    }
    if (data && data.depositInstructions != null) {
      patch.depositInstructions = String(data.depositInstructions).trim().slice(0, 500);
    }
    if (data && data.maxTopUp != null) {
      patch.maxTopUp = Math.max(1000, Math.trunc(Number(data.maxTopUp) || DEFAULT_MAX_TOPUP));
    }
    if (data && data.dailyTopUpLimit != null) {
      patch.dailyTopUpLimit = Math.max(
          1000, Math.trunc(Number(data.dailyTopUpLimit) || DEFAULT_DAILY_TOPUP));
    }
    if (data && data.maxWithdraw != null) {
      patch.maxWithdraw = Math.max(
          1000, Math.trunc(Number(data.maxWithdraw) || DEFAULT_MAX_WITHDRAW));
    }
    // Авто режим ўчирилган (K-2) — `auto` сўралса рад, жимгина эмас.
    for (const key of ['topUpApproveMode', 'withdrawApproveMode']) {
      if (data && data[key] != null) {
        if (String(data[key]).toLowerCase() === 'auto') {
          throw new functions.https.HttpsError(
              'invalid-argument',
              'Avto tasdiq o\'chirilgan — faqat qo\'lda tasdiq',
              { errorCode: 'AUTO_MODE_DISABLED', field: key });
        }
        patch[key] = 'manual';
      }
    }
    if (data && data.withdrawAutoLimit != null) {
      patch.withdrawAutoLimit = normalizeWithdrawAutoLimit(data.withdrawAutoLimit);
    }
    const prev = await loadBotSettings();
    patch.updatedAt = admin.firestore.FieldValue.serverTimestamp();
    patch.updatedBy = caller;
    // 41-банд: ким, қачон, нима ўзгарди — созлама билан АЙНИ batch'да.
    // Карта рақами log/audit'га ёзилмайди — фақат ўзгаргани белгиланади.
    const changed = {};
    for (const [k, v] of Object.entries(patch)) {
      if (k === 'updatedAt' || k === 'updatedBy') continue;
      if (prev[k] === v) continue;
      changed[k] = k === 'depositCardNumber'
        ? { changed: true }
        : { from: prev[k] === undefined ? null : prev[k], to: v };
    }
    const batch = db.batch();
    batch.set(db.doc(SETTINGS_DOC), patch, { merge: true });
    if (Object.keys(changed).length) {
      batch.set(db.collection('admin_audit').doc(), {
        kind: 'wallet_bot_settings',
        actor: caller,
        changed,
        at: admin.firestore.FieldValue.serverTimestamp(),
      });
    }
    await batch.commit();

    // Карта ўзгарди — молия ходимларига дарҳол огоҳлантириш (тасодифий ёки
    // ёвуз алмаштиришни бошқа ходимлар кўрсин). Хато созламани БУЗМАЙДИ.
    if (changed.depositCardNumber) {
      try {
        const actorDoc = await db.collection('users').doc(caller).get();
        const a = actorDoc.exists ? (actorDoc.data() || {}) : {};
        const actor = [String(a.name || '').trim(), a.role ? `(${a.role})` : ''].filter(Boolean).join(' ');
        await notifyCardChangedRaw({
          oldCard: prev.depositCardNumber,
          newCard: patch.depositCardNumber,
          actor: actor || `…${String(caller).slice(-4)}`,
        });
      } catch (e) {
        console.error('notifyCardChanged', e.message || e);
      }
    }
    return { ok: true, settings: await loadBotSettings() };
  });

  // ─── Callable: admin review top-up ───────────────────────────────
  exports.adminReviewWalletTopUp = functions
      .runWith({secrets: TG_BOT_SECRETS})
      .https.onCall(async (data, context) => {
    const { uid: callerUid, role: callerRole } = await requireCallerRole(
        context, ['superadmin', 'finance'], 'Finance role required');
    const requestId = String((data && data.requestId) || '').trim();
    const accept = !!(data && (data.accept === true || data.approve === true));
    const rejectReason = String((data && data.rejectReason) || '').trim().slice(0, 200);
    if (!requestId) {
      throw new functions.https.HttpsError('invalid-argument', 'requestId kerak');
    }

    const ref = db.collection(TOPUP_COL).doc(requestId);
    const snap = await ref.get();
    if (!snap.exists) {
      throw new functions.https.HttpsError('not-found', 'So\'rov topilmadi');
    }
    assertNotSelfReview(context, callerUid, snap.data() || {}, 'topup');
    const claim = await claimRequest(ref, {
      openStatus: 'awaiting_review',
      doneStatuses: ['credited'],
      accept,
      callerUid,
      rejectAudit: {
        action: 'wallet_topup_reject', actor: callerUid, actorRole: callerRole,
        opId: `topup_${requestId}`, reason: rejectReason, extra: { requestId },
      },
      rejectPatch: {
        status: 'rejected',
        rejectReason: rejectReason || 'Rad etildi',
        reviewedBy: callerUid,
        reviewedAt: admin.firestore.FieldValue.serverTimestamp(),
      },
    });
    const req = claim.req;
    if (claim.done) {
      return { ok: true, status: req.status, idempotent: true };
    }

    const amount = Math.trunc(Number(req.amount || 0));
    const uid = canonicalUid(req.uid);
    const tgChat = req.telegramChatId || req.telegramUserId;

    if (claim.rejected) {
      if (tgChat) {
        await tgSend(tgChat,
            `❌ Тўлдириш рад этилди (${amount} сўм).\n${rejectReason || ''}`.trim());
      }
      try {
        await notifyUserInApp({
          userId: uid,
          title: 'Тўлдириш рад этилди',
          body: rejectReason || `${amount} сўм`,
          category: 'wallet',
          source: 'wallet_telegram_topup',
          dataType: 'wallet_topup_rejected',
          screen: 'wallet',
          extraData: { requestId },
        });
      } catch (_) { /* ignore */ }
      return { ok: true, status: 'rejected' };
    }

    try {
      // Ikkinchi tasdiq (ega 2026-12-07): summa chegaradan katta — finance_approvals pending, pul yo'q.
      const pending = await maybeRequestFinanceApproval({
        kind: 'walletTopUp', action: 'wallet_topup_approve', opId: `topup_${requestId}`,
        userUid12: uid, amount, callerUid, callerRole, reason: '', params: { requestId },
      });
      if (pending) {
        await releaseClaim(ref);
        return pending;
      }
      return await creditTopUpRequest({
        requestId,
        req,
        callerUid,
        callerRole,
        auto: false,
      });
    } catch (e) {
      // Kredit yozilmadi — so'rov qayta ko'rib chiqishga qaytadi.
      await releaseClaim(ref);
      throw e;
    }
  });

  // ─── Ikkinchi tasdiq bajaruvchilari (adminDecideFinanceApproval chaqiradi; ega 2026-12-07) ───
  // Tasdiqlovchi so'rov ijarasini oladi (parallel rad etish bilan poyga yo'q), so'rov ma'lumoti tasdiq
  // bilan mos ekanini tekshiradi, keyin pul yozuvi + audit + `approved` bitta tx da.
  function assertApprovalMatchesRequest(approval, req) {
    if (canonicalUid(req.uid) !== approval.target || Math.trunc(Number(req.amount || 0)) !== approval.amount) {
      throw financeGuards.fail('FINANCE_OPID_CONFLICT', 'failed-precondition');
    }
  }

  registerFinanceApprovalKind('walletTopUp', {
    journalKeys: (opId) => [`cashExchange_in:${opId}`, `cashExchange_wallet:${opId}`],
    run: async ({ actorUid, actorRole, approval, approverNote }) => {
      const requestId = String((approval.params || {}).requestId || '');
      const ref = db.collection(TOPUP_COL).doc(requestId);
      const claim = await claimRequest(ref, {
        openStatus: 'awaiting_review', doneStatuses: ['credited'], accept: true, callerUid: actorUid,
      });
      if (claim.done) {
        await closeApprovalAsDone(approval, actorUid, actorRole);
        return { idempotent: true };
      }
      try {
        assertApprovalMatchesRequest(approval, claim.req);
        await creditTopUpRequest({
          requestId, req: claim.req, callerUid: actorUid, callerRole: actorRole, auto: false,
          approval, approverNote,
        });
      } catch (e) {
        await releaseClaim(ref);
        throw e;
      }
      return { idempotent: false };
    },
  });

  registerFinanceApprovalKind('walletWithdraw', {
    journalKeys: (opId) => [`walletToCash:${opId}`],
    run: async ({ actorUid, actorRole, approval, approverNote }) => {
      const params = approval.params || {};
      const requestId = String(params.requestId || '');
      const ref = db.collection(WITHDRAW_COL).doc(requestId);
      const claim = await claimRequest(ref, {
        openStatus: 'pending', doneStatuses: ['approved', 'paid'], accept: true, callerUid: actorUid,
      });
      if (claim.done) {
        await closeApprovalAsDone(approval, actorUid, actorRole);
        return { idempotent: true };
      }
      try {
        assertApprovalMatchesRequest(approval, claim.req);
        await approveWithdrawInternal({
          requestId, req: claim.req, callerUid: actorUid, callerRole: actorRole,
          markPaid: params.markPaid === true, auto: false, approval, approverNote,
        });
      } catch (e) {
        await releaseClaim(ref);
        throw e;
      }
      return { idempotent: false };
    },
  });

  registerFinanceApprovalKind('walletWithdrawPaid', {
    // Jurnal yozuvi yo'q (pul ledger'dan approve paytida chiqqan) — holat approved → paid.
    journalKeys: () => [],
    run: async ({ actorUid, actorRole, approval, approverNote }) => {
      const requestId = String((approval.params || {}).requestId || '');
      const ref = db.collection(WITHDRAW_COL).doc(requestId);
      const out = await db.runTransaction(async (tx) => {
        await financeGuards.assertApprovalClaimedInTx(tx, approval.id, actorUid);
        const s = await tx.get(ref);
        const cur = s.exists ? (s.data() || {}) : {};
        if (cur.status === 'paid') {
          financeGuards.markApprovedInTx(tx, approval.id, actorUid, actorRole);
          return { idempotent: true };
        }
        if (cur.status !== 'approved') {
          throw new functions.https.HttpsError('failed-precondition', `Holat: ${cur.status || 'yo\'q'}`);
        }
        assertApprovalMatchesRequest(approval, cur);
        tx.set(ref, {
          status: 'paid',
          paidAt: admin.firestore.FieldValue.serverTimestamp(),
          paidBy: actorUid,
        }, { merge: true });
        financeGuards.writeAuditInTx(tx, {
          action: 'wallet_withdraw_mark_paid', actor: actorUid, actorRole,
          target: canonicalUid(cur.uid), amount: Math.trunc(Number(cur.amount || 0)),
          opId: `withdraw_${requestId}`, extra: { requestId, ...approvalAuditExtra(approval, approverNote) },
        });
        financeGuards.markApprovedInTx(tx, approval.id, actorUid, actorRole);
        return { idempotent: false, tgChat: cur.telegramChatId || cur.telegramUserId, amount: cur.amount };
      });
      if (!out.idempotent && out.tgChat) {
        try {
          await tgSend(out.tgChat, `💸 Қолдиқ қайтарилди: <b>${Math.trunc(Number(out.amount || 0))}</b> сўм.`);
        } catch (_) { /* ignore */ }
      }
      return { idempotent: out.idempotent };
    },
  });

  /**
   * Maker–checker (hamyon auditi Y-9): xodim o'z so'rovini o'zi ko'rib chiqa olmaydi (o'z hamyoniga
   * pulsiz kredit / o'z kartasiga yechish). Ega 2026-12-07 («admin o'z hisobi bo'yicha moliya amalini
   * bajarolmaydi»): avvalgi PROPOSED `superadmin` istisnosi OLIB TASHLANDI — superadmin ham rad etiladi.
   * Taqqoslash token telefoni + uid bo'yicha, 9/12 xonali alias bilan (finance_guards.isSelfOperation).
   * errorCode `SELF_REVIEW_FORBIDDEN` (admin panel bilan moslik) + 3 tilli `messages`.
   */
  function assertNotSelfReview(context, callerUid, req, kind) {
    if (!financeGuardsLib.isSelfOperation(context, req.uid, [callerUid])) return;
    const messages = financeGuardsLib.MESSAGES.FINANCE_SELF_OPERATION_FORBIDDEN;
    console.warn(JSON.stringify({
      action: `walletReview_${kind}`, result: 'rejected', errorCode: 'SELF_REVIEW_FORBIDDEN',
    }));
    throw new functions.https.HttpsError(
        'permission-denied', messages.uz_Cyrl, { errorCode: 'SELF_REVIEW_FORBIDDEN', messages });
  }

  /** Tasdiq jarayoni «ijarasi»: shu vaqt ichida so'rovni rad etib bo'lmaydi. */
  const REVIEW_LEASE_MS = 2 * 60 * 1000;

  /**
   * So'rovni tranzaksiyada «egallash» (hamyon auditi Y-9): avval holat
   * tranzaksiyadan tashqarida o'qilib alohida yozilardi — parallel tasdiq
   * va rad etishda so'rov `rejected` bo'lib qolar, pul esa yozilardi.
   * Holat O'ZGARMAYDI (admin navbati `awaiting_review`/`pending` bo'yicha
   * so'raydi) — tasdiq faqat `processingAt` ijarasini qo'yadi; ijara
   * davomida rad etish mumkin emas. Funksiya yarim yo'lda to'xtasa ijara
   * o'zi tugaydi; qayta tasdiq — ledger kalitlari idempotent.
   */
  async function claimRequest(ref, {
    openStatus, doneStatuses, accept, callerUid, rejectPatch, rejectAudit = null,
  }) {
    return db.runTransaction(async (tx) => {
      const s = await tx.get(ref);
      if (!s.exists) throw new functions.https.HttpsError('not-found', 'So\'rov topilmadi');
      const r = s.data() || {};
      if (doneStatuses.includes(r.status)) return { done: true, req: r };
      if (r.status !== openStatus) {
        throw new functions.https.HttpsError('failed-precondition', `Holat: ${r.status}`);
      }
      if (!accept) {
        const at = r.processingAt && r.processingAt.toMillis ? r.processingAt.toMillis() : 0;
        if (at && at + REVIEW_LEASE_MS > Date.now()) {
          throw new functions.https.HttpsError(
              'failed-precondition', 'So\'rov hozir tasdiqlanmoqda',
              { errorCode: 'REQUEST_IN_PROGRESS' });
        }
        tx.set(ref, rejectPatch, { merge: true });
        // admin_audit — holat o'zgarishi bilan AYNI tx (ega 2026-12-07, 41-band); summa/egasi tx ichidagi o'qishdan.
        if (rejectAudit) {
          financeGuards.writeAuditInTx(tx, {
            ...rejectAudit,
            target: canonicalUid(r.uid),
            amount: Math.trunc(Number(r.amount || 0)),
          });
        }
        return { rejected: true, req: r };
      }
      tx.set(ref, {
        processingBy: callerUid,
        processingAt: admin.firestore.Timestamp.now(),
      }, { merge: true });
      return { req: r };
    });
  }

  /** Tasdiq muvaffaqiyatsiz — ijara olib tashlanadi (rad etish mumkin bo'ladi). */
  async function releaseClaim(ref) {
    await ref.set({
      processingAt: admin.firestore.FieldValue.delete(),
      processingBy: admin.firestore.FieldValue.delete(),
    }, { merge: true }).catch(() => {});
  }

  // ─── Callable: admin review withdraw ─────────────────────────────
  exports.adminReviewWalletWithdraw = functions
      .runWith({secrets: TG_BOT_SECRETS})
      .https.onCall(async (data, context) => {
    const { uid: callerUid, role: callerRole } = await requireCallerRole(
        context, ['superadmin', 'finance'], 'Finance role required');
    const requestId = String((data && data.requestId) || '').trim();
    const accept = !!(data && (data.accept === true || data.approve === true));
    const rejectReason = String((data && data.rejectReason) || '').trim().slice(0, 200);
    const markPaid = !!(data && data.markPaid === true);
    if (!requestId) {
      throw new functions.https.HttpsError('invalid-argument', 'requestId kerak');
    }

    const ref = db.collection(WITHDRAW_COL).doc(requestId);
    const snap = await ref.get();
    if (!snap.exists) {
      throw new functions.https.HttpsError('not-found', 'So\'rov topilmadi');
    }
    const req = snap.data() || {};
    const amount = Math.trunc(Number(req.amount || 0));
    const uid = canonicalUid(req.uid);
    const tgChat = req.telegramChatId || req.telegramUserId;
    assertNotSelfReview(context, callerUid, req, 'withdraw');

    if (req.status === 'paid' || req.status === 'approved') {
      if (markPaid && req.status === 'approved') {
        // Ikkinchi tasdiq (ega 2026-12-07): «тўланди» (pul kartaga chiqadi) — summa chegaradan katta bo'lsa pending.
        const pendingPaid = await maybeRequestFinanceApproval({
          kind: 'walletWithdrawPaid', action: 'wallet_withdraw_mark_paid', opId: `withdraw_paid_${requestId}`,
          userUid12: uid, amount, callerUid, callerRole, reason: '', params: { requestId },
        });
        if (pendingPaid) return pendingPaid;
        // approved → paid + admin_audit AYNI tx (ega 2026-12-07, 41-band); qayta chaqiruv — ikkinchi audit yo'q.
        const marked = await db.runTransaction(async (tx) => {
          const s = await tx.get(ref);
          const cur = s.exists ? (s.data() || {}) : {};
          if (cur.status !== 'approved') return false;
          tx.set(ref, {
            status: 'paid',
            paidAt: admin.firestore.FieldValue.serverTimestamp(),
            paidBy: callerUid,
          }, { merge: true });
          financeGuards.writeAuditInTx(tx, {
            action: 'wallet_withdraw_mark_paid', actor: callerUid, actorRole: callerRole,
            target: canonicalUid(cur.uid), amount: Math.trunc(Number(cur.amount || 0)),
            opId: `withdraw_${requestId}`, extra: { requestId },
          });
          return true;
        });
        if (!marked) return { ok: true, status: 'paid', idempotent: true };
        if (tgChat) {
          await tgSend(tgChat, `💸 Қолдиқ қайтарилди: <b>${amount}</b> сўм.`);
        }
        return { ok: true, status: 'paid' };
      }
      return { ok: true, status: req.status, idempotent: true };
    }

    const claim = await claimRequest(ref, {
      openStatus: 'pending',
      doneStatuses: ['approved', 'paid'],
      accept,
      callerUid,
      rejectAudit: {
        action: 'wallet_withdraw_reject', actor: callerUid, actorRole: callerRole,
        opId: `withdraw_${requestId}`, reason: rejectReason, extra: { requestId },
      },
      rejectPatch: {
        status: 'rejected',
        rejectReason: rejectReason || 'Rad etildi',
        reviewedBy: callerUid,
        reviewedAt: admin.firestore.FieldValue.serverTimestamp(),
      },
    });
    if (claim.done) {
      return { ok: true, status: claim.req.status, idempotent: true };
    }

    if (claim.rejected) {
      if (tgChat) {
        await tgSend(tgChat,
            `❌ Қайтариш аризаси рад этилди (${amount} сўм).\n${rejectReason || ''}`.trim());
      }
      try {
        await notifyUserInApp({
          userId: uid,
          title: 'Қайтариш рад этилди',
          body: `${amount} сўм. ${rejectReason || ''}`.trim(),
          category: 'wallet',
          source: 'wallet_withdraw',
          dataType: 'wallet_withdraw_rejected',
          screen: 'wallet',
          extraData: { requestId },
        });
      } catch (_) { /* ignore */ }
      return { ok: true, status: 'rejected' };
    }

    try {
      // Ikkinchi tasdiq (ega 2026-12-07): summa chegaradan katta — finance_approvals pending, pul yo'q.
      const pending = await maybeRequestFinanceApproval({
        kind: 'walletWithdraw', action: 'wallet_withdraw_approve', opId: `withdraw_${requestId}`,
        userUid12: uid, amount, callerUid, callerRole, reason: '', params: { requestId, markPaid },
      });
      if (pending) {
        await releaseClaim(ref);
        return pending;
      }
      return await approveWithdrawInternal({
        requestId,
        req: claim.req,
        callerUid,
        callerRole,
        markPaid,
        auto: false,
      });
    } catch (e) {
      // Masalan hamyon yetmaydi — so'rov qayta ko'rib chiqishga qaytadi.
      await releaseClaim(ref);
      throw e;
    }
  });

  // ─── Callable: signed receipt URL ────────────────────────────────
  exports.getWalletTopUpReceiptUrl = functions.https.onCall(async (data, context) => {
    await requireCallerRoles(
        context, ['superadmin', 'finance'], 'Finance role required');
    const requestId = String((data && data.requestId) || '').trim();
    if (!requestId) {
      throw new functions.https.HttpsError('invalid-argument', 'requestId kerak');
    }
    const snap = await db.collection(TOPUP_COL).doc(requestId).get();
    if (!snap.exists) {
      throw new functions.https.HttpsError('not-found', 'So\'rov topilmadi');
    }
    const path = String((snap.data() || {}).receiptStoragePath || '').trim();
    if (!path) {
      throw new functions.https.HttpsError('failed-precondition', 'Chek yo\'q');
    }
    const file = admin.storage().bucket().file(path);
    const [url] = await file.getSignedUrl({
      action: 'read',
      expires: Date.now() + 15 * 60 * 1000,
    });
    return { ok: true, url, expiresInSec: 900 };
  });

  // ─── Telefon raqamini tasdiqlash (ega 2026-12-06, phone_verification.js) ─
  /** «Рақамни юбориш» — Telegram `request_contact` tugmasi (faqat O'Z raqamini yuboradi). */
  async function askPhoneContact(chatId) {
    const T = PHONE_BOT_TEXTS;
    await tgSend(chatId, T.ask, {
      reply_markup: {
        keyboard: [[{ text: T.button, request_contact: true }]],
        resize_keyboard: true,
        one_time_keyboard: true,
      },
    });
  }

  /**
   * `message.contact` → tasdiq (contact.user_id === from.id, raqam = bog'langan AVA hisob raqami).
   * Javob 3 tilda; tugma yopiladi. Mantiq va idempotentlik — `phoneGate.markVerifiedByTelegram`.
   */
  async function handleContact(chatId, tgUser, contact) {
    const T = PHONE_BOT_TEXTS;
    const remove = { reply_markup: { remove_keyboard: true } };
    if (!phoneGate) {
      await tgSend(chatId, '⏸', remove);
      return;
    }
    const linkedUid = await resolveUidByTelegram(tgUser.id);
    const res = await phoneGate.markVerifiedByTelegram({ contact, fromId: tgUser.id, linkedUid: linkedUid || '' });
    if (res.ok) {
      await tgSend(chatId, res.duplicate ? T.already : T.ok, remove);
      if (!res.duplicate) {
        try {
          await notifyUserInApp({
            userId: res.uid,
            title: '✅ Рақам тасдиқланди',
            body: 'Рақамингиз Telegram орқали тасдиқланди.',
            category: 'security',
            source: 'phone_verification',
            dataType: 'phone_verified',
            screen: 'news',
            extraNews: {
              i18n: {
                uz_Cyrl: { title: '✅ Рақам тасдиқланди', body: 'Рақамингиз Telegram орқали тасдиқланди.' },
                uz_Latn: { title: '✅ Raqam tasdiqlandi', body: 'Raqamingiz Telegram orqali tasdiqlandi.' },
                ru: { title: '✅ Номер подтверждён', body: 'Ваш номер подтверждён через Telegram.' },
              },
            },
          });
        } catch (_) { /* xabar asosiy oqimni buzmaydi */ }
      }
      return;
    }
    await tgSend(chatId, T[res.code] || T.CONTACT_NOT_OWN, remove);
  }

  // ─── Bot command handlers ────────────────────────────────────────
  async function cmdStart(chatId, tgUser, startPayload) {
    const settings = await loadBotSettings();
    if (!settings.enabled) {
      await tgSend(chatId, '⏸ Ҳисоб-китоб боти вақтинча ўчиқ.');
      return;
    }
    if (startPayload && String(startPayload).startsWith('link_')) {
      const code = String(startPayload).slice(5);
      await cmdLink(chatId, tgUser, code);
      return;
    }
    // Аллақачон боғланган фойдаланувчи: `?start=verify` — дарҳол «Рақамни юбориш».
    if (startPayload && String(startPayload) === 'verify') {
      if (!(await resolveUidByTelegram(tgUser.id))) {
        await tgSend(chatId, PHONE_BOT_TEXTS.TELEGRAM_NOT_LINKED);
        return;
      }
      await askPhoneContact(chatId);
      return;
    }
    // Иловадан суммали ҳавола: `deposit_150000` — сумма бот томонидан барибир
    // лимитлар бўйича текширилади (`createTopUpRequest`).
    const depositAmount = parseDepositPayload(startPayload);
    if (depositAmount) {
      const depUid = await resolveUidByTelegram(tgUser.id);
      if (!depUid) {
        await tgSend(chatId,
            'Аввал ҳисобни боғланг: иловада Ҳисоб-китоб → «Ҳисобни тўлдириш» тугмасини босинг.');
        return;
      }
      await startDeposit(chatId, tgUser, depUid, depositAmount, settings);
      return;
    }
    const uid = await resolveUidByTelegram(tgUser.id);
    if (!uid) {
      await tgSend(chatId,
          '👋 <b>AVA ҳисоб-китоб боти</b>\n\n' +
          'Иловадаги Ҳисоб-китоб → «Ҳисобни тўлдириш» тугмасини босинг.\n' +
          'Бот ўзи боғланади. Қўлда: <code>/link 123456</code>');
      return;
    }
    await tgSend(chatId,
        '✅ Аккаунт боғланган.\n\n' +
        'Командалар:\n' +
        '/deposit — ҳисобни тўлдириш\n' +
        '/withdraw — қолдиқни қайтариш аризаси\n' +
        '/balance — баланс\n' +
        '/history — тариx\n' +
        '/status — охирги сўров\n' +
        '/verify — рақамни тасдиқлаш\n' +
        '/cancel — бекор қилиш\n' +
        '/support — ёрдам');
  }

  /** Faol qulf tugash vaqti (ms) yoki 0. */
  async function linkLockedUntil(tgId) {
    const s = await db.collection(LINK_ATTEMPTS_COL).doc(tgId).get();
    if (!s.exists) return 0;
    const d = s.data() || {};
    const start = d.windowStart && d.windowStart.toMillis ? d.windowStart.toMillis() : 0;
    const until = start + LINK_FAIL_WINDOW_MS;
    return (Number(d.fails) || 0) >= LINK_MAX_FAILS && until > Date.now() ? until : 0;
  }

  async function recordLinkFail(tgId, reason) {
    const ref = db.collection(LINK_ATTEMPTS_COL).doc(tgId);
    await db.runTransaction(async (tx) => {
      const s = await tx.get(ref);
      const d = s.exists ? (s.data() || {}) : {};
      const start = d.windowStart && d.windowStart.toMillis ? d.windowStart.toMillis() : 0;
      const fresh = !start || start + LINK_FAIL_WINDOW_MS <= Date.now();
      tx.set(ref, {
        fails: fresh ? 1 : (Number(d.fails) || 0) + 1,
        windowStart: fresh ? admin.firestore.Timestamp.now() : d.windowStart,
        lastReason: reason,
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
    });
    console.warn(JSON.stringify({ action: 'telegramLink', result: 'refused', errorCode: reason }));
  }

  async function cmdLink(chatId, tgUser, codeRaw) {
    const code = String(codeRaw || '').replace(/\D/g, '');
    if (code.length !== 6) {
      await tgSend(chatId, 'Формат: <code>/link 123456</code>');
      return;
    }
    const tgId = String(tgUser.id);
    // Hamyon auditi Y-9: urinishlar chegarasi (kodni taxmin qilib begona
    // hamyonni bog'lash).
    const lockedUntil = await linkLockedUntil(tgId);
    if (lockedUntil) {
      const mins = Math.max(1, Math.ceil((lockedUntil - Date.now()) / 60000));
      await tgSend(chatId, `⏳ Жуда кўп нотўғри уриниш. ${mins} дақиқадан кейин қайта уриниб кўринг.`);
      return;
    }
    const ref = db.collection(CODE_COL).doc(code);
    const linkRef = db.collection(LINK_COL).doc(tgId);
    // Kod tranzaksiyada ishlatiladi — bitta kod ikki Telegram'ga bog'lanmaydi.
    const res = await db.runTransaction(async (tx) => {
      const [snap, existing] = await Promise.all([tx.get(ref), tx.get(linkRef)]);
      if (!snap.exists) return { fail: 'LINK_CODE_NOT_FOUND' };
      const d = snap.data() || {};
      const pending = { pendingAmount: Number(d.pendingTopUpAmount) || 0, purpose: String(d.purpose || '') };
      if (d.used) {
        // Идемпотент (эга 2026-12-20): ўша Telegram ўша кодни ҚАЙТА юборди (икки марта босиш, Telegram webhook'ни
        // қайта юбориши) — хато эмас ва уриниш ҳисобига кирмайди; боғланиш қайта ёзилмайди, сўров такрорланмайди.
        if (!d.revoked && String(d.telegramUserId || '') === tgId) {
          return { uid: canonicalUid(d.uid), ...pending, repeat: true };
        }
        return { fail: 'LINK_CODE_USED' };
      }
      const exp = d.expiresAt && d.expiresAt.toMillis ? d.expiresAt.toMillis() : 0;
      if (exp && exp < Date.now()) return { fail: 'LINK_CODE_EXPIRED' };
      const uid = canonicalUid(d.uid);
      // One telegram → one uid
      if (existing.exists) {
        const oldUid = canonicalUid((existing.data() || {}).uid);
        if (oldUid && oldUid !== uid) return { otherWallet: true };
      }
      tx.set(ref, {
        used: true,
        usedAt: admin.firestore.FieldValue.serverTimestamp(),
        telegramUserId: tgId,
      }, { merge: true });
      return { uid, ...pending };
    });
    if (res.fail) {
      await recordLinkFail(tgId, res.fail);
      const msg = {
        LINK_CODE_NOT_FOUND: '❌ Код топилмади.',
        LINK_CODE_USED: '❌ Код аллақачон ишлатилган.',
        LINK_CODE_EXPIRED: '❌ Код муддати ўтган. Иловадан янги код олинг.',
      }[res.fail];
      await tgSend(chatId, msg);
      return;
    }
    if (res.otherWallet) {
      await tgSend(chatId,
          '❌ Бу Telegram бошқа ҳисобга боғланган. Админга мурожаат қилинг.');
      return;
    }
    const uid = res.uid;
    if (res.repeat) {
      // Ўша код такрор: боғланиш ҳали шу Telegram'да фаол бўлса — давом (сумма бўлса мавжуд очиқ сўров қайта
      // кўрсатилади, `startDeposit` ўзи идемпотент); орада бекор қилинган бўлса — одатий «ишлатилган» жавоби.
      if ((await resolveUidByTelegram(tgId)) !== uid) {
        await tgSend(chatId, '❌ Код аллақачон ишлатилган.');
        return;
      }
      console.log(JSON.stringify({ action: 'telegramLink', result: 'repeat_ignored' }));
    } else {
      await writeLink(tgId, tgUser, uid);
    }

    // «Рақамни Telegram орқали тасдиқлаш» (эга 2026-12-06): боғлангач — «Рақамни юбориш» тугмаси.
    if (res.purpose === PHONE_VERIFY_PURPOSE) {
      await tgSend(chatId, `✅ Боғланди: <code>+${uid}</code>`);
      await askPhoneContact(chatId);
      return;
    }
    // Иловада сумма танланган бўлса — боғлангач дарҳол шу суммага сўров.
    if (res.pendingAmount > 0) {
      await tgSend(chatId, `✅ Боғланди: <code>+${uid}</code>`);
      await startDeposit(chatId, tgUser, uid, res.pendingAmount, await loadBotSettings());
      return;
    }
    await tgSend(chatId,
        `✅ Боғланди: <code>+${uid}</code>\nЭнди /deposit орқали тўлдиришингиз мумкин.`);
  }

  /** Муваффақиятли боғлаш ёзуви: уринишлар ҳисоби тозаланади, шу uid'нинг бошқа Telegram'лари бекор қилинади. */
  async function writeLink(tgId, tgUser, uid) {
    await db.collection(LINK_ATTEMPTS_COL).doc(tgId).delete().catch(() => {});

    // One uid → preferably one telegram (revoke old)
    const otherLinks = await db.collection(LINK_COL)
        .where('uid', '==', uid)
        .where('status', '==', 'active')
        .limit(5)
        .get();
    const batch = db.batch();
    otherLinks.forEach((doc) => {
      if (doc.id !== tgId) {
        batch.set(doc.ref, {
          status: 'revoked',
          revokedAt: admin.firestore.FieldValue.serverTimestamp(),
        }, { merge: true });
      }
    });
    batch.set(db.collection(LINK_COL).doc(tgId), {
      uid,
      status: 'active',
      telegramUsername: tgUser.username || '',
      linkedAt: admin.firestore.FieldValue.serverTimestamp(),
      linkedBy: 'bot',
    }, { merge: true });
    batch.set(db.collection('users').doc(uid), {
      telegramId: tgId,
      telegramUsername: tgUser.username || '',
      telegramLinkedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    await batch.commit();
  }

  async function cmdBalance(chatId, tgUser) {
    const uid = await resolveUidByTelegram(tgUser.id);
    if (!uid) {
      await tgSend(chatId, 'Аввал /link билан боғланг.');
      return;
    }
    const snap = await db.collection('users').doc(uid).get();
    const bal = snap.exists
        ? (parseInt(String((snap.data() || {}).bonusBalance ?? 0), 10) || 0)
        : 0;
    await tgSend(chatId, `💼 Баланс: <b>${bal.toLocaleString('uz-UZ')}</b> сўм`);
  }

  async function cmdHistory(chatId, tgUser) {
    const uid = await resolveUidByTelegram(tgUser.id);
    if (!uid) {
      await tgSend(chatId, 'Аввал /link билан боғланг.');
      return;
    }
    const snap = await db.collection('users').doc(uid)
        .collection('wallet_ledger')
        .orderBy('createdAt', 'desc')
        .limit(5)
        .get();
    if (snap.empty) {
      await tgSend(chatId, 'Тариx бўш.');
      return;
    }
    const lines = [];
    snap.forEach((doc) => {
      const x = doc.data() || {};
      const amt = parseInt(String(x.amount ?? 0), 10) || 0;
      const sign = amt >= 0 ? '+' : '';
      lines.push(`• ${x.type || 'op'}: ${sign}${amt}`);
    });
    await tgSend(chatId, '📋 Охирги операциялар:\n' + lines.join('\n'));
  }

  async function cmdDepositStart(chatId, tgUser, amountRaw) {
    const settings = await loadBotSettings();
    if (!settings.enabled) {
      await tgSend(chatId, '⏸ Бот ўчиқ.');
      return;
    }
    const uid = await resolveUidByTelegram(tgUser.id);
    if (!uid) {
      await tgSend(chatId, 'Аввал /link билан боғланг.');
      return;
    }
    if (!settings.depositCardNumber) {
      await tgSend(chatId, '⚠️ Карта ҳали созланмаган. Админга мурожаат қилинг.');
      return;
    }

    let amount = Math.trunc(Number(String(amountRaw || '').replace(/\D/g, '')) || 0);
    if (!amount) {
      await setSession(tgUser.id, { expect: 'deposit_amount' });
      await tgSend(chatId,
          `💵 Суммани юборинг (макс ${settings.maxTopUp.toLocaleString('uz-UZ')} сўм):`);
      return;
    }
    await createTopUpRequest(chatId, tgUser, uid, amount, settings);
  }

  async function createTopUpRequest(chatId, tgUser, uid, amount, settings) {
    if (!Number.isInteger(amount) || amount <= 0) {
      await tgSend(chatId, 'Сумма нотўғри.');
      return;
    }
    if (amount > settings.maxTopUp) {
      await tgSend(chatId, `Макс бир сўров: ${settings.maxTopUp} сўм`);
      return;
    }
    const spent = await sumCreditedTopUpsToday(uid);
    if (spent + amount > settings.dailyTopUpLimit) {
      await tgSend(chatId,
          `Кунлик лимит: ${settings.dailyTopUpLimit} сўм (бугун ${spent})`);
      return;
    }

    const ref = db.collection(TOPUP_COL).doc();
    const expiresAt = admin.firestore.Timestamp.fromMillis(Date.now() + REQUEST_TTL_MS);
    await ref.set({
      uid,
      telegramUserId: String(tgUser.id),
      telegramChatId: String(chatId),
      telegramUsername: tgUser.username || '',
      amount,
      currency: 'UZS',
      channel: 'telegram_card_manual',
      // Қайси картага тўлаш айтилгани (охирги 4 рақам): карта алмашса молия
      // чекни тўғри картага солиштира олади.
      depositCardLast4: cardLast4(settings.depositCardNumber),
      status: 'awaiting_transfer',
      source: 'telegram',
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      expiresAt,
    });

    await setSession(tgUser.id, {
      expect: 'deposit_receipt',
      topupRequestId: ref.id,
      amount,
    });

    await tgSend(chatId, topUpInstructions(ref.id, amount, settings));
  }

  /** «Картага ўтказинг, чек юборинг» хабари (янги ва қайта кўрсатиш учун битта матн). */
  function topUpInstructions(requestId, amount, settings) {
    const card = settings.depositCardNumber;
    const holderName = [settings.depositCardFirstName, settings.depositCardLastName]
        .filter(Boolean)
        .join(' ')
        || settings.depositCardHolder;
    const holder = holderName ? `\nОлувчи: <b>${holderName}</b>` : '';
    const hint = settings.depositInstructions ? `\n\n${settings.depositInstructions}` : '';
    return `💳 <b>Тўлдириш сўрови</b>\n` +
        `Сумма: <b>${amount.toLocaleString('uz-UZ')}</b> сўм\n` +
        `ID: <code>${requestId}</code>\n\n` +
        `Карта: <code>${card}</code>${holder}${hint}\n\n` +
        `Пул ўтказгач, <b>чек расмини</b> шу чатга юборинг.`;
  }

  /**
   * Иловадан келган суммали тўлдириш (`start=deposit_N` ёки боғлаш билан бирга).
   * `/deposit`дан фарқи: ҳолат/карта текширилади ва ТАКРОР босилса янги сўров
   * очилмайди — шу суммали очиқ сўров қайта кўрсатилади (икки марта босиш
   * иккита сўров яратмасин).
   */
  async function startDeposit(chatId, tgUser, uid, amount, settings) {
    if (!settings.enabled) {
      await tgSend(chatId, '⏸ Бот ўчиқ.');
      return;
    }
    if (!settings.depositCardNumber) {
      await tgSend(chatId, '⚠️ Карта ҳали созланмаган. Админга мурожаат қилинг.');
      return;
    }
    const open = await db.collection(TOPUP_COL)
        .where('uid', '==', uid)
        .where('status', '==', 'awaiting_transfer')
        .limit(5)
        .get();
    const now = Date.now();
    const same = open.docs.find((d) => {
      const x = d.data() || {};
      const exp = x.expiresAt && x.expiresAt.toMillis ? x.expiresAt.toMillis() : 0;
      return Math.trunc(Number(x.amount) || 0) === amount && exp > now;
    });
    if (same) {
      await setSession(tgUser.id, {
        expect: 'deposit_receipt', topupRequestId: same.id, amount,
      });
      await tgSend(chatId, topUpInstructions(same.id, amount, settings));
      return;
    }
    await createTopUpRequest(chatId, tgUser, uid, amount, settings);
  }

  async function handleDepositReceipt(chatId, tgUser, photoSizes) {
    const session = await getSession(tgUser.id);
    if (session.expect !== 'deposit_receipt' || !session.topupRequestId) {
      await tgSend(chatId, 'Аввал /deposit билан сўров яратинг.');
      return;
    }
    const requestId = session.topupRequestId;
    const ref = db.collection(TOPUP_COL).doc(requestId);
    const snap = await ref.get();
    if (!snap.exists) {
      await clearSession(tgUser.id);
      await tgSend(chatId, 'Сўров топилмади. Қайта /deposit қилинг.');
      return;
    }
    const req = snap.data() || {};
    // `expired` ҲАМ қабул қилинади: sweeper 24 соатдан кейин сўровни ёпади,
    // лекин фойдаланувчи пулни ўз вақтида ўтказиб, чекни кечроқ юбориши мумкин.
    // Рад этсак — пул ўтган, ҳамёнга тушмаган бўлади. Чек молия текширувига
    // тушади (банк кўчирмаси билан солиштирилади), яъни хавф йўқ.
    if (req.status !== 'awaiting_transfer' && req.status !== 'expired') {
      await tgSend(chatId, `Сўров ҳолати: ${req.status}`);
      return;
    }

    const best = photoSizes[photoSizes.length - 1];
    const storagePath = `topup_receipts/${req.uid}/${requestId}.jpg`;
    try {
      await downloadTelegramFileToStorage(best.file_id, storagePath);
    } catch (e) {
      console.error('receipt upload', e);
      await tgSend(chatId, 'Чекни юклаб бўлмади. Қайта юборинг.');
      return;
    }

    await ref.set({
      status: 'awaiting_review',
      receiptStoragePath: storagePath,
      receiptUploadedAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    await clearSession(tgUser.id);

    const settings = await loadBotSettings();
    if (settings.topUpApproveMode === 'auto') {
      try {
        // Refresh req with receipt path for audit.
        const fresh = (await ref.get()).data() || req;
        await creditTopUpRequest({
          requestId,
          req: fresh,
          callerUid: 'telegram_bot_auto',
          auto: true,
        });
        return;
      } catch (e) {
        console.error('auto topUp credit failed', e);
        await tgSend(chatId,
            '📎 Чек қабул қилинди, лекин авто тасдиқда хато.\n' +
            'Админ қўлда текширади. /status');
        return;
      }
    }

    await tgSend(chatId,
        '📎 Чек қабул қилинди. Админ текширгач ҳисобга тушади.\n' +
        `/status — ҳолатни кўриш`);
    await notifyFinanceQueue({ kind: 'topup', requestId, amount: req.amount });
  }

  async function cmdWithdraw(chatId, tgUser, amountRaw) {
    const settings = await loadBotSettings();
    const uid = await resolveUidByTelegram(tgUser.id);
    if (!uid) {
      await tgSend(chatId, 'Аввал /link билан боғланг.');
      return;
    }
    let amount = Math.trunc(Number(String(amountRaw || '').replace(/\D/g, '')) || 0);
    if (!amount) {
      await setSession(tgUser.id, { expect: 'withdraw_amount' });
      await tgSend(chatId,
          `💸 Қайтариладиган суммани юборинг (макс ${settings.maxWithdraw.toLocaleString('uz-UZ')}):`);
      return;
    }
    await createWithdrawRequest(chatId, tgUser, uid, amount, settings);
  }

  async function createWithdrawRequest(chatId, tgUser, uid, amount, settings) {
    if (amount <= 0 || amount > settings.maxWithdraw) {
      await tgSend(chatId, `Сумма 1…${settings.maxWithdraw} оралиғида бўлсин.`);
      return;
    }
    const userSnap = await db.collection('users').doc(uid).get();
    // Эга 2026-11-29: Telegram йўли ҳам илова билан бир хил — туғилган санасиз ариза яратилмайди.
    if (!withdrawBirthDateOk(userSnap.exists ? userSnap.data() : null)) {
      await tgSend(chatId,
          `🎂 ${WITHDRAW_BIRTH_DATE_MESSAGES.uz_Cyrl} (AVA иловаси → Профил).`);
      return;
    }
    const bal = userSnap.exists
        ? (parseInt(String((userSnap.data() || {}).bonusBalance ?? 0), 10) || 0)
        : 0;
    if (amount > bal) {
      await tgSend(chatId, `Yetarli emas. Баланс: ${bal} сўм`);
      return;
    }
    // Avval Telegram yo'li qurilma cheklovini tekshirmasdi (ega 2026-11-28).
    try {
      await assertNotDeviceTrustLimited(uid);
    } catch (e) {
      await tgSend(chatId,
          '⏳ Янги қурилма тасдиқланганига 24 соат бўлмади — қолдиқни қайтариш вақтинча ёпиқ.');
      return;
    }
    // Ilova bilan bir xil darvoza (ega 2026-12-06): tasdiqlanmagan raqam — avval «Рақамни юбориш».
    if (phoneGate) {
      const pv = await phoneGate.statusFor(uid);
      if (pv.gated && !pv.verified) {
        console.warn(JSON.stringify({ action: 'telegramWithdraw', result: 'refused', errorCode: 'PHONE_NOT_VERIFIED' }));
        await askPhoneContact(chatId);
        return;
      }
    }

    const ref = db.collection(WITHDRAW_COL).doc();
    await ref.set({
      uid,
      telegramUserId: String(tgUser.id),
      telegramChatId: String(chatId),
      amount,
      currency: 'UZS',
      status: 'pending',
      source: 'telegram',
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    await clearSession(tgUser.id);

    const autoRes = await maybeAutoApproveWithdraw(ref.id, settings);
    if (autoRes && autoRes.ok) {
      return;
    }

    const autoHint = settings.withdrawApproveMode === 'auto'
        ? `\n(Авто лимит: ${settings.withdrawAutoLimit.toLocaleString('uz-UZ')} сўм — ортиқча сумма админ текширувида)`
        : '';
    await tgSend(chatId,
        `📤 Қайтариш аризаси қабул қилинди.\n` +
        `Сумма: <b>${amount}</b> сўм\n` +
        `ID: <code>${ref.id}</code>\n` +
        `Админ тасдиғидан кейин тўланади.` + autoHint);
    await notifyFinanceQueue({ kind: 'withdraw', requestId: ref.id, amount });
  }

  async function cmdStatus(chatId, tgUser) {
    const uid = await resolveUidByTelegram(tgUser.id);
    if (!uid) {
      await tgSend(chatId, 'Аввал /link билан боғланг.');
      return;
    }
    const top = await db.collection(TOPUP_COL)
        .where('uid', '==', uid)
        .orderBy('createdAt', 'desc')
        .limit(1)
        .get();
    const wd = await db.collection(WITHDRAW_COL)
        .where('uid', '==', uid)
        .orderBy('createdAt', 'desc')
        .limit(1)
        .get();
    const lines = [];
    if (!top.empty) {
      const x = top.docs[0].data();
      lines.push(`Тўлдириш: ${x.status} · ${x.amount} сўм · ${top.docs[0].id}`);
    }
    if (!wd.empty) {
      const x = wd.docs[0].data();
      lines.push(`Қайтариш: ${x.status} · ${x.amount} сўм · ${wd.docs[0].id}`);
    }
    await tgSend(chatId, lines.length ? lines.join('\n') : 'Сўров йўқ.');
  }

  async function cmdCancel(chatId, tgUser) {
    const uid = await resolveUidByTelegram(tgUser.id);
    await clearSession(tgUser.id);
    if (!uid) {
      await tgSend(chatId, 'Сессия тозаланди.');
      return;
    }
    const pending = await db.collection(TOPUP_COL)
        .where('uid', '==', uid)
        .where('status', '==', 'awaiting_transfer')
        .limit(5)
        .get();
    const batch = db.batch();
    pending.forEach((d) => {
      batch.set(d.ref, {
        status: 'cancelled',
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      }, { merge: true });
    });
    await batch.commit();
    await tgSend(chatId, 'Бекор қилинди.');
  }

  async function cmdSupport(chatId) {
    await tgSend(chatId,
        '🆘 Ёрдам: AVA Zona иловасидаги чат қўллаб-қувватлашга ёзинг.\n' +
        'Ёки админ телефон орқали боғланинг.');
  }

  async function handleTextMessage(chatId, tgUser, text) {
    const t = String(text || '').trim();
    let session = await getSession(tgUser.id);
    const settings = await loadBotSettings();

    // «Сумма кутилмоқда» (эга 2026-12-20, батч 153): команда — масалан иловадан `/start link_<код>` — ҲЕЧ ҚАЧОН сумма
    // деб ўқилмайди (аввал кодга тенг сохта тўлдириш сўрови очиларди); муддати ўтган ҳолат (AMOUNT_STATE_TTL_MS) —
    // эътиборсиз. Иккала ҳолатда белги командани бажаришдан ОЛДИН тозаланади.
    if (isAmountState(session.expect) && (isBotCommand(t) || !amountStateActive(session, Date.now()))) {
      console.log(JSON.stringify({
        action: 'walletBotAmountState', result: 'cleared',
        reason: isBotCommand(t) ? 'command' : 'expired', state: session.expect,
      }));
      await clearAmountState(tgUser.id);
      session = { ...session, expect: undefined };
    }

    if (session.expect === 'deposit_amount') {
      const amount = Math.trunc(Number(t.replace(/\D/g, '')) || 0);
      const uid = await resolveUidByTelegram(tgUser.id);
      if (!uid) {
        await tgSend(chatId, 'Аввал /link.');
        return;
      }
      await createTopUpRequest(chatId, tgUser, uid, amount, settings);
      return;
    }
    if (session.expect === 'withdraw_amount') {
      const amount = Math.trunc(Number(t.replace(/\D/g, '')) || 0);
      const uid = await resolveUidByTelegram(tgUser.id);
      if (!uid) {
        await tgSend(chatId, 'Аввал /link.');
        return;
      }
      await createWithdrawRequest(chatId, tgUser, uid, amount, settings);
      return;
    }

    if (t.startsWith('/')) {
      const [cmd, ...rest] = t.split(/\s+/);
      const arg = rest.join(' ').trim();
      const c = cmd.split('@')[0].toLowerCase();
      switch (c) {
        case '/start':
          await cmdStart(chatId, tgUser, arg);
          break;
        case '/link':
          await cmdLink(chatId, tgUser, arg);
          break;
        case '/deposit':
          await cmdDepositStart(chatId, tgUser, arg);
          break;
        case '/withdraw':
          await cmdWithdraw(chatId, tgUser, arg);
          break;
        case '/balance':
          await cmdBalance(chatId, tgUser);
          break;
        case '/history':
          await cmdHistory(chatId, tgUser);
          break;
        case '/status':
          await cmdStatus(chatId, tgUser);
          break;
        case '/cancel':
          await cmdCancel(chatId, tgUser);
          break;
        case '/support':
          await cmdSupport(chatId);
          break;
        case '/verify':
          await cmdStart(chatId, tgUser, 'verify');
          break;
        case '/help':
          await cmdStart(chatId, tgUser, '');
          break;
        default:
          await tgSend(chatId, 'Номаълум команда. /help');
      }
      return;
    }

    await tgSend(chatId, 'Командалар: /help');
  }

  async function processUpdate(update) {
    const msg = update.message || update.edited_message;
    if (!msg || !msg.chat || !msg.from) return;
    const chatId = msg.chat.id;
    const tgUser = msg.from;

    // «Рақамни юбориш» (request_contact) — телефон тасдиғи (эга 2026-12-06).
    if (msg.contact) {
      await handleContact(chatId, tgUser, msg.contact);
      return;
    }
    if (msg.photo && msg.photo.length) {
      await handleDepositReceipt(chatId, tgUser, msg.photo);
      return;
    }
    if (msg.document && msg.document.mime_type &&
        String(msg.document.mime_type).startsWith('image/')) {
      await handleDepositReceipt(chatId, tgUser, [{
        file_id: msg.document.file_id,
      }]);
      return;
    }
    if (msg.text) {
      await handleTextMessage(chatId, tgUser, msg.text);
    }
  }

  /**
   * Чек келмаган тўлдириш сўровларини ёпади (ҳар соат). Мантиқ ва хавфсизлик
   * изоҳи: `sweepExpiredTopUps` (wallet_topup_support.js).
   */
  exports.walletTopUpExpirySweep = functions
      .runWith(fnCaps.scheduler({ timeoutSeconds: 300 }))
      .pubsub.schedule('17 * * * *')
      .timeZone('Asia/Tashkent')
      .onRun(async () => {
        const started = Date.now();
        try {
          const res = await sweepExpiredTopUps({ db, admin, ttlMs: REQUEST_TTL_MS });
          console.log(JSON.stringify({
            action: 'walletTopUpExpirySweep', result: 'ok', ...res, duration: Date.now() - started,
          }));
        } catch (e) {
          console.error(JSON.stringify({
            action: 'walletTopUpExpirySweep', result: 'error',
            errorCode: 'TOPUP_SWEEP_FAILED', message: String((e && e.message) || e),
            duration: Date.now() - started,
          }));
          throw e;
        }
        return null;
      });

  // ─── HTTP webhook ────────────────────────────────────────────────
  exports.telegramWalletBotWebhook = functions
      .runWith(fnCaps.http({secrets: TG_WEBHOOK_SECRETS}))
      .https.onRequest(async (req, res) => {
    if (req.method !== 'POST') {
      res.status(405).send('POST only');
      return;
    }
    const { token, secret } = tgConfig();
    if (!token) {
      res.status(503).send('bot not configured');
      return;
    }
    // Hamyon auditi Y-9: sir bo'sh bo'lsa tekshiruv O'CHARDI (fail-open) —
    // istalgan odam `from.id` ni soxtalashtirib /withdraw /history qila
    // olardi. Endi sir majburiy (Secret Manager'da bor — deploy shuni talab
    // qiladi); yo'q bo'lsa webhook ishlamaydi va log'da ko'rinadi.
    if (!secret) {
      console.error(JSON.stringify({
        action: 'telegramWalletBotWebhook', result: 'refused', errorCode: 'WEBHOOK_SECRET_MISSING',
      }));
      res.status(503).send('webhook not configured');
      return;
    }
    const h = String(req.get('x-telegram-bot-api-secret-token') || '');
    const q = String((req.query && req.query.key) || '');
    const headerOk = safeEqual(h, secret);
    if (!headerOk && !safeEqual(q, secret)) {
      res.status(403).send('forbidden');
      return;
    }
    if (!headerOk) {
      // `?key=` URL'da — so'rov log'iga tushadi. setWebhook'ni faqat
      // `secret_token` bilan qayta ro'yxatdan o'tkazish kerak (sir log'da yo'q).
      console.warn(JSON.stringify({
        action: 'telegramWalletBotWebhook', result: 'accepted', errorCode: 'WEBHOOK_SECRET_IN_URL',
      }));
    }
    try {
      await processUpdate(req.body || {});
      res.status(200).send('ok');
    } catch (e) {
      console.error('telegramWalletBotWebhook', e);
      res.status(200).send('ok'); // avoid telegram retries storm on logic bugs
    }
  });
}

module.exports = { attachTelegramWalletBot };
