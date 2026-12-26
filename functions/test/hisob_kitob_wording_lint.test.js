/**
 * «Ҳисоб-китоб» луғати — линт. Emulator керак эмас.
 *
 *   node functions/test/hisob_kitob_wording_lint.test.js
 *
 * Эга 2026-12-25/26: фойдаланувчига кўринадиган матнларда «ҳамён / hamyon / кошелёк» ёзилмайди —
 * бўлим «Ҳисоб-китоб», бирлик «ҳисоб» (рус.: «Расчёты» / «баланс»), пул ечиш — «қолдиқни қайтариш».
 * Бу тест деплой қилинадиган коддаги МАТН сатрларини (изоҳ эмас) текширади: `functions/` ва
 * `functions_demand/` (улгуржи ва жўнатма хабарлари).
 *
 * `ALLOW` — фақат ходимлар кўрадиган жойлар (админ панелдаги «Telegram ҳамён» менюси ва молия
 * огоҳлантиришлари; админ панел матнлари ҳали ўзгартирилмаган) ва роботга эски номни тушунтирувчи бир сатр.
 * Рўйхат ФАҚАТ ҚИСҚАРАДИ: янги жой пайдо бўлса — FAIL; жой камайса — FAIL «рўйхатни камайтиринг».
 */
'use strict';
const fs = require('fs');
const path = require('path');
const assert = require('assert');

const ROOT = path.join(__dirname, '..');
const SKIP_DIRS = new Set(['node_modules', 'test', 'tools', '.git', 'lib']);
const OLD_WORDS = /ҳамён|hamyon|кошел/i;

/** Файл → эски сўзли матн сатрлари сони (ходимларга кўринадиган). */
const ALLOW = {
  'assistant_prompt.js': 1, // «эски номи "Ҳамён"» — робот эски сўзни тушуниши учун
  'finance_guards.js': 3, // молия ходими хатоси (админ панел)
  'index.js': 1, // «Аномалия (кошелёк)» — админ Telegram огоҳлантириши
  'wallet_invariants.js': 2, // молия ходимларига огоҳлантириш
  'wallet_topup_support.js': 2, // «Админ → Молия → Telegram ҳамён» — админ панел менюси номи
};

function walk(dir, acc) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (SKIP_DIRS.has(e.name)) continue;
    const p = path.join(dir, e.name);
    if (e.isDirectory()) walk(p, acc);
    else if (e.name.endsWith('.js')) acc.push(p);
  }
  return acc;
}

/** Сатрнинг изоҳ бўлмаган қисмида эски сўз борми (блок/сатр изоҳлари ташланади). */
function scanFile(file) {
  const lines = fs.readFileSync(file, 'utf8').split(/\r?\n/);
  const hits = [];
  let inBlock = false;
  for (let i = 0; i < lines.length; i += 1) {
    const t = lines[i].trim();
    let isComment = false;
    if (inBlock) {
      isComment = true;
      if (t.includes('*/')) inBlock = false;
    } else if (t.startsWith('/*')) {
      isComment = true;
      if (!t.includes('*/')) inBlock = true;
    } else if (t.startsWith('//') || t.startsWith('*')) {
      isComment = true;
    }
    if (isComment) continue;
    let code = lines[i];
    const cut = code.search(/(^|[^:'"`])\/\/ /);
    if (cut >= 0) code = code.slice(0, cut + 1);
    if (OLD_WORDS.test(code)) hits.push(i + 1);
  }
  return hits;
}

const results = [];
function check(name, fn) {
  try {
    fn();
    console.log(`  ✓ ${name}`);
    results.push(true);
  } catch (e) {
    console.log(`  ✗ ${name}\n    ${e.message}`);
    results.push(false);
  }
}

const actual = {};
for (const f of walk(ROOT, [])) {
  const hits = scanFile(f);
  if (hits.length) actual[path.relative(ROOT, f).replace(/\\/g, '/')] = hits;
}
// Иккинчи кодбаза: functions_demand (репода ёнма-ён туради; йўқ бўлса — ўтказиб юборилади).
const DEMAND_ROOT = path.join(ROOT, '..', 'functions_demand');
if (fs.existsSync(DEMAND_ROOT)) {
  for (const f of walk(DEMAND_ROOT, [])) {
    const hits = scanFile(f);
    if (hits.length) actual['functions_demand/' + path.relative(DEMAND_ROOT, f).replace(/\\/g, '/')] = hits;
  }
}

check('H1 рўйхатдан ташқари файлда «ҳамён / hamyon / кошелёк» матни йўқ', () => {
  const extra = Object.keys(actual).filter((f) => !(f in ALLOW));
  assert.deepStrictEqual(extra.map((f) => `${f}:${actual[f].join(',')}`), []);
});

check('H2 рўйхатдаги файлларда жойлар сони ўзгармаган (кўпайса — тузатинг, камайса — рўйхатни камайтиринг)', () => {
  for (const [f, n] of Object.entries(ALLOW)) {
    const got = (actual[f] || []).length;
    assert.strictEqual(got, n, `${f}: кутилган ${n}, топилди ${got} (сатрлар: ${(actual[f] || []).join(',')})`);
  }
});

check('H3 асосий матнлар янги луғатда (push, хато, робот карточкаси)', () => {
  const i18n = require('../ava_ai/i18n');
  assert.strictEqual(i18n.t('uz_Cyrl', 'wallet_title'), 'Ҳисоб-китоб');
  assert.strictEqual(i18n.t('uz_Latn', 'wallet_title'), 'Hisob-kitob');
  assert.strictEqual(i18n.t('ru', 'wallet_title'), 'Расчёты');
  const { WITHDRAW_BIRTH_DATE_MESSAGES: m } = require('../wallet_topup_support');
  assert.strictEqual(m.uz_Cyrl, 'Қолдиқни қайтариш учун туғилган кунингизни киритинг');
  assert.strictEqual(m.ru, 'Для возврата остатка укажите дату рождения');
});

check('H4 қолдиқни қайтариш хатолари лотинча: кириллсиз, «Avval»/«Yetarli» билан бошланмайди (эски APK)', () => {
  const { WITHDRAW_BIRTH_DATE_MESSAGES: m } = require('../wallet_topup_support');
  const pv = require('../phone_verification');
  for (const s of [m.uz_Latn, pv.messagesFor('withdraw').uz_Latn]) {
    assert.ok(!/[\u0400-\u04FF]/.test(s), s);
    assert.ok(!/^(Avval|Yetarli)/.test(s), s);
  }
});

const passed = results.filter(Boolean).length;
console.log(`\n${passed} passed, ${results.length - passed} failed`);
process.exit(results.length - passed ? 1 : 0);
