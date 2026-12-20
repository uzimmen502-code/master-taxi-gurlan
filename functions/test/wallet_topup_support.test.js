/**
 * Ҳамённи тўлдириш ёрдамчилари — `functions/wallet_topup_support.js`.
 *
 *   npm run test:wallet-topup-support   (functions/ ичидан)
 */
'use strict';
const assert = require('assert');
const {cardIsValid, topUpReadiness, makeFinanceNotifier, parseDepositPayload, sanitizePendingAmount, cardLast4, makeCardChangeNotifier,
  withdrawBirthDateOk, WITHDRAW_BIRTH_DATE_CODE, WITHDRAW_BIRTH_DATE_MESSAGES,
  AMOUNT_STATE_TTL_MS, isAmountState, amountStateActive, isBotCommand} = require('../wallet_topup_support');
const { hasBirthDate } = require('../birthday_prompt');

const results = [];
function check(name, pass) {
  results.push({name, pass});
  console.log(`${pass ? '  ok  ' : ' FAIL '} ${name}`);
}
async function checkAsync(name, fn) {
  try { await fn(); check(name, true); } catch (e) { console.log(`       ${e.message}`); check(name, false); }
}

// Ega 2026-11-29: pul yechish uchun tug'ilgan sana — qoida birthday_prompt.hasBirthDate bilan BIR XIL.
{
  const samples = [undefined, null, '', '   ', '1990-01-01', '01.02.1990', 'x', { seconds: 1 }];
  const parity = samples.every((v) => withdrawBirthDateOk({ birthDate: v }) === hasBirthDate(v));
  const kyc = withdrawBirthDateOk({ birthDate: '', payoutKycVerified: true }) === true
      && withdrawBirthDateOk({ birthDate: '', payoutKycVerified: 'true' }) === false
      && withdrawBirthDateOk(null) === false && withdrawBirthDateOk(undefined) === false;
  const msgs = WITHDRAW_BIRTH_DATE_CODE === 'KYC_BIRTH_DATE_REQUIRED'
      && ['uz_Cyrl', 'uz_Latn', 'ru'].every((l) => typeof WITHDRAW_BIRTH_DATE_MESSAGES[l] === 'string' && WITHDRAW_BIRTH_DATE_MESSAGES[l])
      && !/['ʻʼ‘’]/.test(WITHDRAW_BIRTH_DATE_MESSAGES.uz_Latn);
  check('withdrawBirthDateOk: hasBirthDate bilan parity', parity);
  check('withdrawBirthDateOk: payoutKycVerified === true istisnosi (satr emas)', kyc);
  check('KYC_BIRTH_DATE_REQUIRED: 3 tilda matn, uz_Latn apostrofsiz', msgs);
}

// ── карта ──
check('Луна: тўғри 16 рақамли карта', cardIsValid('4111111111111111') && cardIsValid('4111 1111 1111 1111') && cardIsValid('4111-1111-1111-1111'));
check('Луна: бир рақами хато — рад', !cardIsValid('4111111111111112'));
check('16 рақам эмас (қисқа/узун/ҳарф) — рад', !cardIsValid('411111111111111') && !cardIsValid('41111111111111111') && !cardIsValid('41111111111111ab') && !cardIsValid(''));
check('null/undefined/рақам — йиқилмайди', cardIsValid(null) === false && cardIsValid(undefined) === false && cardIsValid(4111111111111111) === true);

// ── иловадан суммали ҳавола ──
check('deposit_150000 → 150000; бошқа шакллар → 0',
    parseDepositPayload('deposit_150000') === 150000 && parseDepositPayload(' deposit_5 ') === 5 &&
    ['deposit_', 'deposit_abc', 'deposit_-5', 'deposit_1.5', 'link_123456', 'deposit_1234567890', '', null, undefined, 'xdeposit_5']
        .every((p) => parseDepositPayload(p) === 0));
check('кутилаётган сумма: бутун, 1..max; чегарада ўтади, ошса/нотўғри — 0',
    sanitizePendingAmount(150000, 500000) === 150000 && sanitizePendingAmount(500000, 500000) === 500000 &&
    sanitizePendingAmount(500001, 500000) === 0 && sanitizePendingAmount(0, 500000) === 0 &&
    sanitizePendingAmount(-1, 500000) === 0 && sanitizePendingAmount(1.5, 500000) === 0 &&
    sanitizePendingAmount('150000', 500000) === 150000 && sanitizePendingAmount('abc', 500000) === 0 &&
    sanitizePendingAmount(undefined, 500000) === 0 && sanitizePendingAmount(null, 500000) === 0);
// ── «сумма кутилмоқда» ҳолати (эга 2026-12-20, батч 153) ──
{
  const now = 1_800_000_000_000;
  const ts = (ms) => ({ toMillis: () => ms });
  check('AMOUNT_STATE_TTL_MS = 15 дақиқа', AMOUNT_STATE_TTL_MS === 15 * 60 * 1000);
  check('isAmountState: deposit_amount/withdraw_amount — ҳа; чек кутиш ва бўш — йўқ',
      isAmountState('deposit_amount') && isAmountState('withdraw_amount') &&
      !isAmountState('deposit_receipt') && !isAmountState('') && !isAmountState(undefined));
  check('amountStateActive: муддат ичида (Timestamp ва мс) — ҳа; чегарада — ҳа',
      amountStateActive({ expect: 'deposit_amount', updatedAt: ts(now - 60 * 1000) }, now) &&
      amountStateActive({ expect: 'withdraw_amount', updatedAt: now - AMOUNT_STATE_TTL_MS }, now));
  check('amountStateActive: эскирган / вақтсиз / келажакда / бошқа ҳолат — йўқ',
      !amountStateActive({ expect: 'deposit_amount', updatedAt: ts(now - AMOUNT_STATE_TTL_MS - 1) }, now) &&
      !amountStateActive({ expect: 'deposit_amount' }, now) &&
      !amountStateActive({ expect: 'deposit_amount', updatedAt: ts(now + 10 * 60 * 1000) }, now) &&
      !amountStateActive({ expect: 'deposit_receipt', updatedAt: ts(now) }, now) &&
      !amountStateActive(null, now) && !amountStateActive(undefined, now));
  check('isBotCommand: «/start link_123456», « /link 1» — ҳа; «150000», бўш — йўқ',
      isBotCommand('/start link_123456') && isBotCommand('  /link 1') &&
      !isBotCommand('150000') && !isBotCommand('') && !isBotCommand(null));
}
// ── карта ўзгариши ──
check('cardLast4: охирги 4 рақам; қисқа/бўш/нотўғри — бўш',
    cardLast4('4111 1111 1111 4821') === '4821' && cardLast4('8600000000000007') === '0007' &&
    cardLast4('12') === '' && cardLast4('') === '' && cardLast4(null) === '' && cardLast4(undefined) === '');
// ── тайёрлик ──
const OK = '4111111111111111';
check('тайёр: бот ёқиқ ва карта тўғри', JSON.stringify(topUpReadiness({enabled: true, depositCardNumber: OK})) === JSON.stringify({ready: true, reason: 'ok'}));
check('бот ўчиқ — тайёр эмас', JSON.stringify(topUpReadiness({enabled: false, depositCardNumber: OK})) === JSON.stringify({ready: false, reason: 'bot_disabled'}));
check('карта йўқ/бўш/бўшлиқ — тайёр эмас',
    ['', '   ', undefined].every((c) => JSON.stringify(topUpReadiness({enabled: true, depositCardNumber: c})) === JSON.stringify({ready: false, reason: 'card_missing'})));
check('нотўғри (Луна) карта БЛОКЛАМАЙДИ, лекин сабаб айтилади (production узилмасин)',
    JSON.stringify(topUpReadiness({enabled: true, depositCardNumber: '8600000000000001'})) === JSON.stringify({ready: true, reason: 'card_invalid'}));
check('созлама йўқ (бўш ҳужжат) — карта йўқ', topUpReadiness({}).reason === 'card_missing' && topUpReadiness(null).reason === 'card_missing');

// ── молияга хабар ──
function fakeDb(users) {
  return {
    collection(name) {
      assert.strictEqual(name, 'users');
      return {
        where(field, op, roles) {
          assert.strictEqual(field, 'role');
          assert.strictEqual(op, 'in');
          return {
            limit: (n) => ({
              get: async () => {
                const docs = users.filter((u) => roles.includes(u.role)).slice(0, n)
                    .map((u) => ({id: u.id, data: () => u}));
                return {docs, size: docs.length};
              },
            }),
          };
        },
      };
    },
  };
}

(async () => {
  const USERS = [
    {id: '998905000001', role: 'finance', telegramId: '111'},
    {id: '998905000002', role: 'superadmin'},
    {id: '998901000001', role: 'user', telegramId: '999'},
    {id: '998905000003', role: 'dispatcher', telegramId: '888'},
  ];

  await checkAsync('чек: фақат finance ва superadmin; Telegram фақат боғланганга', async () => {
    const inApp = [];
    const tg = [];
    const notify = makeFinanceNotifier({
      db: fakeDb(USERS),
      notifyUserInApp: async (m) => { inApp.push(m); },
      sendTelegram: async (chat, text) => { tg.push({chat, text}); },
    });
    const r = await notify({kind: 'topup', requestId: 'REQ1234567890', amount: 150000});
    assert.deepStrictEqual(inApp.map((m) => m.userId).sort(), ['998905000001', '998905000002']);
    assert.strictEqual(r.notified, 2);
    assert.deepStrictEqual(tg.map((t) => t.chat), ['111']);
    assert.ok(tg[0].text.includes('150'), 'сумма матнда');
    assert.ok(tg[0].text.includes('REQ1234567890'), 'сўров ID матнда');
    assert.strictEqual(inApp[0].extraData.kind, 'topup');
    assert.strictEqual(inApp[0].source, 'wallet_finance_queue');
  });

  await checkAsync('хабарда телефон ва карта рақами ЙЎҚ (фақат сумма ва ID)', async () => {
    const inApp = [];
    const tg = [];
    const notify = makeFinanceNotifier({
      db: fakeDb(USERS),
      notifyUserInApp: async (m) => { inApp.push(m); },
      sendTelegram: async (chat, text) => { tg.push(text); },
    });
    await notify({kind: 'withdraw', requestId: 'W-1', amount: 20000});
    const all = JSON.stringify([inApp, tg]);
    assert.ok(!/998901000001/.test(all), 'фойдаланувчи телефони чиқмаслиги керак');
    assert.ok(!/\d{16}/.test(all), 'карта рақами чиқмаслиги керак');
    assert.strictEqual(inApp[0].dataType, 'wallet_finance_queue');
    assert.ok(/ечиш/i.test(inApp[0].title));
  });

  await checkAsync('битта қабул қилувчининг хатоси қолганларга таъсир қилмайди', async () => {
    const ok = [];
    const notify = makeFinanceNotifier({
      db: fakeDb(USERS),
      notifyUserInApp: async (m) => {
        if (m.userId === '998905000001') throw new Error('fcm down');
        ok.push(m.userId);
      },
      sendTelegram: async () => { throw new Error('tg down'); },
    });
    const r = await notify({kind: 'topup', requestId: 'X', amount: 1});
    assert.deepStrictEqual(ok, ['998905000002']);
    assert.strictEqual(r.notified, 1);
  });

  await checkAsync('молия ходими йўқ — йиқилмайди', async () => {
    const notify = makeFinanceNotifier({db: fakeDb([{id: '1', role: 'user'}]), notifyUserInApp: async () => {}, sendTelegram: async () => {}});
    const r = await notify({kind: 'topup', requestId: 'X', amount: 1});
    assert.deepStrictEqual(r, {notified: 0, recipients: 0});
  });

  await checkAsync('Telegram йўқ (sendTelegram берилмаган) — фақат иловада', async () => {
    const inApp = [];
    const notify = makeFinanceNotifier({db: fakeDb(USERS), notifyUserInApp: async (m) => { inApp.push(m); }});
    await notify({kind: 'topup', requestId: 'X', amount: 1});
    assert.strictEqual(inApp.length, 2);
  });

  const failed = results.filter((r) => !r.pass);
  console.log(`\n${results.length - failed.length}/${results.length} passed`);
  process.exit(failed.length ? 1 : 0);
})();
