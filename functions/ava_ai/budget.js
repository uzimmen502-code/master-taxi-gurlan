'use strict';
/**
 * AVA AI — токен ҳисоби ва кунлик бюджет (эга 2026-12-15, С10 / Қ23; шартнома §5).
 *
 * Нарх: `settings/assistant.modelPrices` ({ [model]: { in, cachedIn, out } } — USD / 1 млн токен) сукут
 * қийматлар устидан. Сукут: developers.openai.com модел саҳифалари, 2026-12-15 ўқилган (нарх ўзгариши мумкин, §48).
 * Номаълум модел → gpt-6.1-terra нархи (қимматроғи — бюджет кам ҳисобланиб кетмасин).
 *
 * Ҳисоб БУТУН сонда (8-банд руҳида): нарх «микро-USD / 1 млн токен» бутун сонга ўгирилади, ҳар чақирув нархи
 * `ceil(Σ токен × нарх / 1e6)` микро-USD. Бюджет: `settings/assistant.dailyBudgetUsd` (сукут INTERNAL $3, С10),
 * сарф — `assistant_budget/{YYYY-MM-DD Тошкент}` (фақат сервер; rules'да мос қоида йўқ → мижозга ёпиқ).
 */

const DEFAULT_MODEL_PRICES = Object.freeze({
  'gpt-6.1-terra': Object.freeze({ in: 1.00, cachedIn: 0.05, out: 5.00 }),
  'gpt-6-luna': Object.freeze({ in: 0.10, cachedIn: 0.01, out: 0.50 }),
});
const FALLBACK_PRICE_MODEL = 'gpt-6.1-terra';
const DEFAULT_DAILY_BUDGET_USD = 3;
const MICRO = 1000000;

/** USD (каср) → микро-USD бутун; манфий/нотўғри → null. */
function usdToMicro(v) {
  const n = Number(v);
  if (!Number.isFinite(n) || n < 0) return null;
  return Math.round(n * MICRO);
}

function priceRow(p) {
  if (!p || typeof p !== 'object') return null;
  const inMicro = usdToMicro(p.in);
  const outMicro = usdToMicro(p.out);
  const cachedMicro = p.cachedIn == null ? inMicro : usdToMicro(p.cachedIn);
  if (inMicro == null || outMicro == null || cachedMicro == null) return null;
  return { inMicro, cachedMicro, outMicro };
}

/** Сукут + `settings/assistant.modelPrices` (нотўғри қатор эътиборсиз). → { model: {inMicro, cachedMicro, outMicro} } */
function normalizeModelPrices(raw) {
  const out = {};
  for (const [m, p] of Object.entries(DEFAULT_MODEL_PRICES)) out[m] = priceRow(p);
  if (raw && typeof raw === 'object' && !Array.isArray(raw)) {
    for (const [m, p] of Object.entries(raw)) {
      const model = String(m || '').trim();
      const row = priceRow(p);
      if (model && model.length <= 64 && row) out[model] = row;
    }
  }
  return out;
}

/** Кунлик бюджет (микро-USD). Йўқ/нотўғри → сукут $3. */
function dailyBudgetMicro(raw) {
  const v = usdToMicro(raw);
  return v == null ? DEFAULT_DAILY_BUDGET_USD * MICRO : v;
}

/** Битта чақирув нархи, микро-USD (бутун, юқорига яхлитланади). */
function costMicroUsd(prices, model, usage) {
  const p = prices[String(model || '')] || prices[FALLBACK_PRICE_MODEL];
  const inTok = Math.max(0, Math.trunc(Number(usage && usage.inputTokens) || 0));
  const cached = Math.min(inTok, Math.max(0, Math.trunc(Number(usage && usage.cachedTokens) || 0)));
  const outTok = Math.max(0, Math.trunc(Number(usage && usage.outputTokens) || 0));
  const total = (inTok - cached) * p.inMicro + cached * p.cachedMicro + outTok * p.outMicro;
  return Math.ceil(total / MICRO);
}

/** Бир иш (хабар ёки фон trigger) давомидаги барча чақирувлар йиғиндиси. */
function createMeter() {
  return { calls: 0, inputTokens: 0, cachedTokens: 0, outputTokens: 0, costMicroUsd: 0 };
}

function meterAdd(meter, prices, model, parsed) {
  if (!meter || !parsed) return meter;
  meter.calls += 1;
  meter.inputTokens += Math.max(0, Math.trunc(Number(parsed.inputTokens) || 0));
  meter.cachedTokens += Math.max(0, Math.trunc(Number(parsed.cachedTokens) || 0));
  meter.outputTokens += Math.max(0, Math.trunc(Number(parsed.outputTokens) || 0));
  meter.costMicroUsd += costMicroUsd(prices, model, parsed);
  return meter;
}

module.exports = {
  DEFAULT_MODEL_PRICES,
  FALLBACK_PRICE_MODEL,
  DEFAULT_DAILY_BUDGET_USD,
  normalizeModelPrices,
  dailyBudgetMicro,
  costMicroUsd,
  createMeter,
  meterAdd,
};
