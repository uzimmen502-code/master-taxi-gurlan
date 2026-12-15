'use strict';
/**
 * AVA AI — агент цикли (эга 2026-12-15, С3 / С6 / Қ18; шартнома §0, §5).
 *
 * OpenAI Responses API, `store: false`. Функция чақириш шакли (developers.openai.com, «Function calling» ва
 * «Reasoning» қўлланмалари, 2026-12-15 ўқилди):
 *   tools: [{ type:'function', name, description, parameters, strict }]
 *   жавоб: output[] ичида { type:'function_call', id, call_id, name, arguments(JSON матн) }
 *   натижа: кейинги сўров input'ига ОЛДИНГИ output'нинг БАРЧА элементлари (reasoning — encrypted_content билан,
 *           function_call) + ҳар call учун { type:'function_call_output', call_id, output } қўшилади.
 *   store:false (stateless) — reasoning элементида encrypted_content бор; `include: ['reasoning.encrypted_content']`
 *   ҳам қабул қилинади (мослик учун юборамиз, фақат reasoning модели бўлса).
 *
 * Чегаралар: ≤ 3 модел айланиши, ≤ 5 асбоб чақируви / хабар (contract LIMITS). Охирги айланишда ёки асбоб
 * лимити тугаганда `tool_choice: 'none'` — модел жавоб ёзади. Ҳар function_call'га албатта output берилади
 * (лимитдан ортиғига — хато объекти), акс ҳолда API кейинги сўровни рад этади.
 *
 * Сервер агенти ҲЕЧ ҚАЧОН буюртма/пул/бекор callable'ини чақирмайди ва фойдаланувчи номидан ёзмайди: асбоблар фақат
 * ўқийди ва карточка таклиф қилади; ижро — иловада, фойдаланувчи тугма босгач, ўз токени билан.
 * Кимлик ФАҚАТ токендан (`ctx.uid`); модел аргументидаги uid/phone ташланади. Моделга қайтадиган `data` дан
 * телефон, манзил матни, карта рақами, координаталар олиб ташланади (С6).
 */

const C = require('./contract');
const { sanitizeCards } = require('./cards');

const MAX_TOOL_OUTPUT_CHARS = 6000;
const TOOL_TIMEOUT_MS = 10000;
/** Модел аргументидан ташланадиган кимлик калитлари (§5: кимлик фақат токендан). */
const IDENTITY_ARG_KEYS = Object.freeze(new Set([
  'uid', 'userId', 'user_id', 'phone', 'phoneNumber', 'userPhone', 'callerPhone', 'ownerPhone', 'customerPhone',
]));
/** PII калитлари — моделга юборилмайди (С6). */
const PII_KEY_RE = /(phone|address|street|house|landmark|mahalla|passport|cardnumber|card_number|^pan$|^cvv$|^lat$|^lng$|^lon$|latitude|longitude|^location$|^coords?$)/i;
const PHONE_IN_TEXT_RE = /(?:\+?998[\s-]?)?\(?\d{2}\)?[\s-]?\d{3}[\s-]?\d{2}[\s-]?\d{2}\b/g;
const CARD_IN_TEXT_RE = /\b(?:\d[ -]?){15,18}\d\b/g;

/** Матн ичидаги телефон/карта рақамларини яшириш. */
function redactText(s) {
  return String(s)
    .replace(CARD_IN_TEXT_RE, '[hidden]')
    .replace(PHONE_IN_TEXT_RE, (m) => (m.replace(/\D/g, '').length >= 9 ? '[hidden]' : m));
}

/** Рекурсив PII тозалаш (С6): PII калитлари ташланади, матндаги рақамлар яширилади, 998XXXXXXXXX сонлари ташланади. */
function stripPii(v, depth = 0) {
  if (depth > 6) return null;
  if (v == null) return v;
  if (typeof v === 'string') return redactText(v);
  if (typeof v === 'number') {
    return Number.isSafeInteger(v) && /^998\d{9}$/.test(String(v)) ? null : v;
  }
  if (typeof v === 'boolean') return v;
  if (Array.isArray(v)) return v.slice(0, 50).map((x) => stripPii(x, depth + 1));
  if (typeof v === 'object') {
    const out = {};
    for (const [k, x] of Object.entries(v)) {
      if (PII_KEY_RE.test(k)) continue;
      out[k] = stripPii(x, depth + 1);
    }
    return out;
  }
  return null;
}

/** Асбоб натижасидаги id'лар (калит `id`, `...Id`, `...Ids`) — `ava.open` манба текшируви учун (§5 «ids exist»). */
function collectIds(v, into, depth = 0) {
  if (depth > 6 || v == null || typeof v !== 'object') return into;
  if (Array.isArray(v)) {
    for (const x of v.slice(0, 100)) collectIds(x, into, depth + 1);
    return into;
  }
  for (const [k, x] of Object.entries(v)) {
    const idKey = k === 'id' || /Id$/.test(k) || /Ids$/.test(k);
    if (idKey && (typeof x === 'string' || typeof x === 'number')) {
      const s = String(x).trim();
      if (/^[A-Za-z0-9_-]{1,128}$/.test(s)) into.add(s);
    } else if (idKey && Array.isArray(x)) {
      for (const y of x) if (typeof y === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(y)) into.add(y);
    } else {
      collectIds(x, into, depth + 1);
    }
  }
  return into;
}

function parseArgs(raw) {
  if (raw == null || raw === '') return {};
  let obj = raw;
  if (typeof raw === 'string') {
    try { obj = JSON.parse(raw); } catch (_) { return null; }
  }
  if (!obj || typeof obj !== 'object' || Array.isArray(obj)) return null;
  const out = {};
  for (const [k, v] of Object.entries(obj)) {
    if (!IDENTITY_ARG_KEYS.has(k)) out[k] = v;
  }
  return out;
}

function withTimeout(promise, ms) {
  let timer;
  return Promise.race([
    promise,
    new Promise((_, reject) => { timer = setTimeout(() => reject(Object.assign(new Error('timeout'), { code: 'TOOL_TIMEOUT' })), ms); }),
  ]).finally(() => clearTimeout(timer));
}

function capOutput(obj) {
  const s = JSON.stringify(obj);
  if (s.length <= MAX_TOOL_OUTPUT_CHARS) return s;
  return JSON.stringify({ ok: obj.ok, truncated: true, data: s.slice(0, MAX_TOOL_OUTPUT_CHARS - 200) });
}

/**
 * Битта function_call'ни бажариш. Хато ҳеч қачон циклни йиқитмайди — моделга тузилмали хато қайтади.
 * state: { cards, seenIds, toolIds, dropped }
 */
async function executeToolCall(call, { byName, ctx, state, isModuleOpen, nowMs, log }) {
  const tool = byName.get(call.name);
  if (!tool) return capOutput({ ok: false, error: 'UNKNOWN_TOOL' });
  state.toolIds.push(tool.id);
  const args = parseArgs(call.arguments);
  if (!args) return capOutput({ ok: false, error: 'BAD_ARGUMENTS' });
  const t0 = Date.now();
  let res;
  try {
    res = await withTimeout(Promise.resolve().then(() => tool.handler(ctx, args)), TOOL_TIMEOUT_MS);
  } catch (e) {
    const code = e && typeof e.code === 'string' && /^[A-Z][A-Z0-9_]{2,47}$/.test(e.code) ? e.code : 'TOOL_FAILED';
    if (log) log({ action: 'aiTool', tool: tool.id, result: 'error', errorCode: code, durationMs: Date.now() - t0 });
    return capOutput({ ok: false, error: code });
  }
  const r = res && typeof res === 'object' ? res : {};
  collectIds(r.data, state.seenIds);
  const { cards, dropped } = sanitizeCards(r.cards, {
    isModuleOpen,
    nowMs,
    requireExpiresAt: tool.kind === 'quote',
    startIndex: state.cards.length,
  });
  for (const c of cards) {
    state.cards.push(c);
    if (c.target) collectIds(c.target.params, state.seenIds);
    for (const row of c.rows || []) if (row.target) collectIds(row.target.params, state.seenIds);
  }
  if (dropped.length) {
    state.dropped.push(...dropped.map((d) => ({ tool: tool.id, ...d })));
    if (log) log({ action: 'aiCardDropped', tool: tool.id, result: 'dropped', errors: dropped.map((d) => d.error) });
  }
  if (log) log({ action: 'aiTool', tool: tool.id, result: 'ok', cards: cards.length, durationMs: Date.now() - t0 });
  const out = { ok: true, data: stripPii(r.data === undefined ? null : r.data) };
  if (cards.length) out.cardsShown = cards.map((c) => ({ id: c.id, type: c.type, title: c.title }));
  if (dropped.length) out.cardsRejected = dropped.length;
  return capOutput(out);
}

/**
 * Агент цикли.
 * @param {object} p
 *   callModel(body, timeoutMs) → { text, functionCalls:[{call_id,name,arguments}], output:[], webSearches }
 *   baseBody — { model, instructions, max_output_tokens, store:false, reasoning?, include? } (tools/input'сиз)
 *   input — тарих + фойдаланувчи хабари (Responses input элементлари)
 *   tools — шу сўровга рухсат этилган асбоблар; extraTools — масалан [{type:'web_search'}]
 *   ctx — асбоблар учун (§5); isModuleOpen — fail-closed харита; deadlineMs — бутун навбат муддати (Date.now() асосида)
 * @returns {Promise<{text, cards, rounds, toolCalls, toolIds, webSearches, dropped, stoppedBy}>}
 */
async function runAgentLoop(p) {
  const { toOpenAiTools } = require('./registry');
  const limits = { maxRounds: C.LIMITS.maxRounds, maxToolCalls: C.LIMITS.maxToolCalls, ...(p.limits || {}) };
  const { defs, byName } = toOpenAiTools(p.tools);
  const toolsParam = [...defs, ...(p.extraTools || [])];
  const input = [...p.input];
  const state = { cards: [], seenIds: p.ctx.seenIds || new Set(), toolIds: [], dropped: [] };
  p.ctx.seenIds = state.seenIds;
  const minRoundMs = p.minRoundMs || 8000;
  let rounds = 0;
  let toolCalls = 0;
  let webSearches = 0;
  let lastText = '';
  let stoppedBy = 'answer';

  while (rounds < limits.maxRounds) {
    const remaining = (p.deadlineMs || Infinity) - Date.now();
    if (remaining < minRoundMs) {
      stoppedBy = 'deadline';
      break;
    }
    rounds += 1;
    const lastRound = rounds >= limits.maxRounds || toolCalls >= limits.maxToolCalls;
    const body = { ...p.baseBody, input };
    if (toolsParam.length) {
      body.tools = toolsParam;
      body.tool_choice = lastRound ? 'none' : 'auto';
    }
    const resp = await p.callModel(body, Math.min(p.timeoutMs || remaining, remaining));
    webSearches += resp.webSearches || 0;
    if (resp.text) lastText = resp.text;
    const calls = lastRound ? [] : (resp.functionCalls || []);
    if (!calls.length) {
      stoppedBy = 'answer';
      break;
    }
    // Олдинги output (reasoning + function_call + бўлса message) айнан қайтарилади (stateless, store:false).
    input.push(...(resp.output || []));
    for (const call of calls) {
      let output;
      if (toolCalls >= limits.maxToolCalls) {
        output = capOutput({ ok: false, error: 'TOOL_CALL_LIMIT' });
      } else {
        toolCalls += 1;
        output = await executeToolCall(call, {
          byName, ctx: p.ctx, state, isModuleOpen: p.isModuleOpen, nowMs: p.ctx.now, log: p.log,
        });
      }
      input.push({ type: 'function_call_output', call_id: call.call_id, output });
    }
    if (rounds >= limits.maxRounds) stoppedBy = 'rounds';
  }
  return {
    text: lastText,
    cards: state.cards,
    rounds,
    toolCalls,
    toolIds: state.toolIds,
    webSearches,
    dropped: state.dropped,
    stoppedBy,
  };
}

module.exports = {
  MAX_TOOL_OUTPUT_CHARS,
  IDENTITY_ARG_KEYS,
  stripPii,
  redactText,
  collectIds,
  parseArgs,
  executeToolCall,
  runAgentLoop,
};
