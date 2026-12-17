'use strict';
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)

/**
 * «AVA ёрдамчиси» — илова ичидаги AI чат (В-1, OpenAI API орқали).
 *
 * Custom GPT йўли ёпилди (OpenAI 2026-09: шахсий аккаунтларда GPT яратиш
 * йўқ, 2026-12-11 дан GPT'лар ишламайди) — шунинг учун ёрдамчи Cloud
 * Function орқали тўғридан-тўғри OpenAI Responses API'га уланади.
 *
 * Тарифлар:
 *   - Бепул: кунига `freeDailyLimit` хабар (default 10), web search йўқ.
 *   - Pro (пакет ҳамёндан сотиб олинади): `proDailyLimit` юмшоқ чегара
 *     (default 300 — суиистеъмолдан ҳимоя, фойдаланувчи сезмайди) +
 *     web search кунига `proWebSearchDailyLimit` (default 10).
 *
 * ChatGPT каби (эга талаби, 2026-09-22):
 *   - Суҳбатлар алоҳида сақланади, автоматик сарлавҳа, «Янги суҳбат»
 *     эскисини ўчирмайди; фойдаланувчи ўзи ўчириши/қайта номлаши мумкин.
 *   - 365 кун сақлаш: ҳар ҳужжатда `expiresAt` + Firestore TTL сиёсати
 *     (`assistant_conversations`, `assistant_messages` collection group).
 *   - Хотира: ҳар жавобдан кейин фонда (`onAssistantMessageCreated`)
 *     арзон модель суҳбатдан фойдаланувчи ҳақидаги доимий фактларни
 *     ажратади → `assistant_memory`; кейинги ҳар суҳбатда prompt'га қўшилади.
 *
 * Firestore:
 *   settings/assistant                                  — конфиг (админ)
 *   users/{uid}.assistantPaidUntil                      — Pro муддати
 *   users/{uid}/assistant_usage/{YYYY-MM-DD}            — кунлик ҳисоблагич
 *   users/{uid}/assistant_conversations/{convId}        — суҳбат (title …)
 *     …/assistant_messages/{id}                         — хабарлар
 *   users/{uid}/assistant_memory/{id}                   — хотира фактлари
 *   users/{uid}/assistant_packages/{idem}               — сотиб олинган пакетлар
 *   wallet_idempotency/{idem}                           — debitForOrder билан бир хил
 *
 * Plus (эга 2026-11-17, иккинчи қарор): 25 000 сўм = тўлов пайтидан 10 КУН (`d10` пакети);
 * доимий Plus сотилмайди. Plus'га «Нарх қидириш» ҳам киради (price_search.js).
 *
 * Callables: assistantGetStatus, assistantChat, assistantBuyPackage,
 *   assistantPriceSearch, assistantDeleteConversation,
 *   assistantRenameConversation, assistantDeleteMemory,
 *   assistantCardResult (AI агенти карточка натижаси, эга 2026-12-15).
 *   Trigger: onAssistantMessageCreated.
 *
 * AI агенти (эга 2026-12-15, docs/ava_ai_contract_v1.md): `cardsVersion ≥ 1` + `settings/assistant.agentStage`
 * рухсат берса — асбоблар цикли (functions/ava_ai/), карточкалар хабар ҳужжатида `cards`. Акс ҳолда аввалги йўл.
 *   assistant_budget/{YYYY-MM-DD}                       — кунлик AI сарфи (фақат сервер)
 *
 * API калити: Secret Manager → `OPENAI_API_KEY`, функцияга `runWith({
 * secrets })` орқали боғланади ва `process.env` дан ўқилади. Илгари у
 * `functions/.env` да эди — у ердан калит ҳар деплойда ОЧИҚ МАТНДА
 * функциянинг environment variable'ига ёзиларди.
 */

const {
  DEFAULT_SYSTEM_PROMPT,
  TITLE_PROMPT,
  MEMORY_PROMPT,
  CYRILLIC_FIX_PROMPT,
  AGENT_PROMPT,
  agentContextBlock,
  servicesBlock,
} = require('./assistant_prompt');
// AVA AI агент қатлами (эга 2026-12-15, С1–С10 / Қ1–Қ24; docs/ava_ai_contract_v1.md). Асбоблар реестри
// (`ava_ai/tools/*.js`) фақат биринчи агент сўровида юкланади (lazy).
const aiContract = require('./ava_ai/contract');
const aiI18n = require('./ava_ai/i18n');
const aiBudget = require('./ava_ai/budget');
const aiStage = require('./ava_ai/stage');
const aiGate = require('./ava_ai/gate');
const aiAgent = require('./ava_ai/agent');
const { cleanText: aiCleanText } = require('./ava_ai/cards');
const { activeDistrictFrom } = require('./module_gate');

const OPENAI_RESPONSES_URL = 'https://api.openai.com/v1/responses';
const TASHKENT_OFFSET_MS = 5 * 60 * 60 * 1000;
const DAY_MS = 24 * 60 * 60 * 1000;
/** Агент навбатининг умумий муддати (функция тайм-аути 120 с; ёзиш учун захира). */
const AGENT_TURN_BUDGET_MS = 100 * 1000;
/** Хотира фактлари муддати (эга 2026-12-15, С6): 180 кун, `assistant_memory.expiresAt` + TTL сиёсати. */
const MEMORY_RETENTION_DAYS = 180;

const ASSISTANT_DEFAULTS = {
  enabled: true,
  // gpt-5-mini OpenAI'да 2026-12-11 да ўчирилди (404 → чат 503). Расмий
  // ўрни gpt-6.1-terra (эга С1, 2026-12-15). settings/assistant.model устун.
  model: 'gpt-6.1-terra',
  reasoningEffort: 'low',
  // Сарлавҳа/хотира/кирилл — арзон, reasoning'сиз. gpt-4.1-mini 2027-01-14 да
  // ўчади; расмий ўрни gpt-6-luna (эга С1, 2026-12-15).
  utilityModel: 'gpt-6-luna',
  utilityReasoningEffort: 'none',
  freeDailyLimit: 10,
  proDailyLimit: 300,
  proWebSearchDailyLimit: 10,
  perMinuteLimit: 8,
  maxHistoryMessages: 20,
  maxInputChars: 4000,
  maxOutputTokens: 2000,
  requestTimeoutMs: 90 * 1000,
  retentionDays: 365,
  maxMemoryFacts: 60,
  // Хотира ажратиш — ҳар N-чи фойдаланувчи хабаридан кейин (эга 2026-12-15, С6: 1 → 5).
  memoryEveryNMessages: 5,
  // Пакетсиз доимий Pro (эга/синов рақамлари). `settings/assistant.freeProPhones`
  // массиви билан кенгайтирилади (998… рақамли формат).
  freeProPhones: ['998912778777'],
  // Эга қарори (2026-11-17, CONFIRMED; шу куннинг ўзида 24 соат → 10 кун): БУТУН AVA AI Plus
  // (чат + нарх қидируви) = 25 000 сўм тўлов пайтидан 10 КУН; фаол бўлганда сотиб олинса — жорий тугаш
  // вақтидан узаяди (assistantBuyPackage мантиғи ўзгармаган). Доимий Plus
  // (аввалги `once`, 3650 кун, 2026-09-22) ЭНДИ СОТИЛМАЙДИ. settings/assistant.packages
  // бўлса — у устун (2026-11-17 prod'да ҳужжат йўқ эди).
  packages: [
    // Янги id (day эмас): 24 соатлик пакет билан адаштирилмасин (ledger refId/assistant_packages да аниқ).
    { id: 'd10', days: 10, price: 25000, promo: false, oneTime: false },
  ],
  // «Нарх қидириш» (эга 2026-11-17): settings/assistant.priceSearchStage
  // off | internal (priceSearchTesterIds + freeProPhones) | public; йўқ → off.
  priceSearchStage: 'off',
  priceSearchDailyLimit: 30,
  priceSearchFetchLimit: 60,
};

/**
 * Янги илова муддатли пакет матнини (кунлар сервердаги пакетдан) кўрсатади — pass_v3. Ўтиш даврида
 * pass_v2 (24 соат матнли веб) ҳам қабул: харидор кўпроқ олади (10 кун), зарарсиз. Ack ЙЎҚ («доимий»
 * матнли эски APK) — рад.
 */
const PRICING_ACK = 'pass_v3';
const PRICING_ACKS_ACCEPTED = ['pass_v2', 'pass_v3'];
const PRICE_SEARCH_STAGES = ['off', 'internal', 'public'];

/** Тошкент вақти бўйича кун калити (`YYYY-MM-DD`). */
function tashkentDayKey(nowMs = Date.now()) {
  return new Date(nowMs + TASHKENT_OFFSET_MS).toISOString().slice(0, 10);
}

/** Минут калити — тезлик чегараси учун. */
function minuteKey(nowMs = Date.now()) {
  return Math.floor(nowMs / 60000);
}

function intOr(v, def) {
  const n = parseInt(String(v ?? ''), 10);
  return Number.isFinite(n) && n >= 0 ? n : def;
}

function normalizePackages(raw) {
  if (!Array.isArray(raw)) return ASSISTANT_DEFAULTS.packages;
  const out = [];
  for (const p of raw) {
    if (!p || typeof p !== 'object') continue;
    const id = String(p.id || '').trim();
    const days = intOr(p.days, 0);
    const price = intOr(p.price, 0);
    if (!id || days <= 0 || price <= 0) continue;
    out.push({ id, days, price, promo: !!p.promo, oneTime: !!p.oneTime });
  }
  return out.length ? out : ASSISTANT_DEFAULTS.packages;
}

function tsToMs(v) {
  if (!v) return 0;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (v instanceof Date) return v.getTime();
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
}

/**
 * OpenAI Responses API жавобидан матн, web_search сони, функция чақирувлари (агент, 2026-12-15) ва токенлар.
 * `output` — хом элементлар (агент кейинги айланишда айнан қайтаради: reasoning + function_call).
 */
function parseResponsesOutput(json) {
  const output = Array.isArray(json && json.output) ? json.output : [];
  let text = '';
  let webSearches = 0;
  const functionCalls = [];
  for (const item of output) {
    if (!item || typeof item !== 'object') continue;
    if (item.type === 'web_search_call') {
      webSearches += 1;
      continue;
    }
    if (item.type === 'function_call') {
      functionCalls.push({
        call_id: String(item.call_id || ''),
        name: String(item.name || ''),
        arguments: typeof item.arguments === 'string' ? item.arguments : '',
      });
      continue;
    }
    if (item.type === 'message' && Array.isArray(item.content)) {
      for (const part of item.content) {
        if (part && part.type === 'output_text' && typeof part.text === 'string') {
          text += part.text;
        }
      }
    }
  }
  const usage = (json && json.usage) || {};
  const details = usage.input_tokens_details || {};
  return {
    text: text.trim(),
    webSearches,
    inputTokens: intOr(usage.input_tokens, 0),
    cachedTokens: intOr(details.cached_tokens, 0),
    outputTokens: intOr(usage.output_tokens, 0),
    functionCalls,
    output,
  };
}

/**
 * Ёзув аниқлаш: код блоклари, inline код ва URL'ларсиз матнда кирилл ва
 * лотин ҳарфлар улуши. `{ cyr, lat }` — 0..1 (ҳарфлар ичида).
 */
function scriptRatio(text) {
  const stripped = String(text || '')
    .replace(/```[\s\S]*?```/g, ' ')
    .replace(/`[^`\n]*`/g, ' ')
    .replace(/https?:\/\/\S+/g, ' ');
  const cyr = (stripped.match(/[Ѐ-ӿ]/g) || []).length;
  const lat = (stripped.match(/[A-Za-z]/g) || []).length;
  const total = cyr + lat;
  if (!total) return { cyr: 0, lat: 0 };
  return { cyr: cyr / total, lat: lat / total };
}

/**
 * Фойдаланувчи кириллда ёзган, жавоб эса асосан лотинда (модель баъзан
 * ўзбек лотинига "сирғалиб" кетади) — транслитерация керакми?
 */
function needsCyrillicFix(userText, replyText) {
  const u = scriptRatio(userText);
  if (u.cyr < 0.3) return false; // фойдаланувчи кирилл ёзмаган
  // Жавобда кичик ҳарф билан бошланган лотин сўзлар (бренд номлари одатда
  // катта ҳарф: Python, JavaScript) кирилл сўзлардан кўп бўлса — сирғалган.
  const stripped = String(replyText || '')
    .replace(/```[\s\S]*?```/g, ' ')
    .replace(/`[^`\n]*`/g, ' ')
    .replace(/https?:\/\/\S+/g, ' ');
  const latWords = (stripped.match(/(^|[^A-Za-zЀ-ӿ])[a-z][a-z'‘’ʻ]+/g) || []).length;
  const cyrWords = (stripped.match(/[Ѐ-ӿ]+/g) || []).length;
  return latWords >= 5 && latWords > cyrWords;
}

/** Сарлавҳа фолбэки — биринчи хабардан 6 сўз. */
function fallbackTitle(text) {
  const words = String(text || '').replace(/\s+/g, ' ').trim().split(' ');
  const t = words.slice(0, 6).join(' ');
  return (t.length > 48 ? `${t.slice(0, 45)}…` : t) || 'Янги суҳбат';
}

/** Хотира JSON'ини хавфсиз ўқиш ({"facts": [...]}). */
function parseMemoryFacts(text) {
  try {
    const m = String(text || '').match(/\{[\s\S]*\}/);
    if (!m) return [];
    const obj = JSON.parse(m[0]);
    if (!Array.isArray(obj.facts)) return [];
    return obj.facts
      .map((f) => String(f || '').replace(/\s+/g, ' ').trim())
      .filter((f) => f.length >= 3 && f.length <= 200)
      .slice(0, 4);
  } catch (_) {
    return [];
  }
}

/**
 * Reasoning моделлари (gpt-5…gpt-9, o1/o3…) учун `{ effort }`; бошқаларига
 * (gpt-4.1 каби) null — улар `reasoning` майдонини рад этади. Аввал фақат
 * /^(gpt-5|o\d)/ эди: gpt-6 номлари тушиб қолиб, effort сукут (medium)
 * бўларди ва max_output_tokens'ни reasoning еб қўярди (2026-12-15).
 */
function reasoningParam(model, effort) {
  const e = String(effort || '').trim();
  if (!e || !/^(gpt-[5-9]|o\d)/.test(String(model || ''))) return null;
  return { effort: e };
}

/** `body` + reasoning (модел reasoning'ли бўлса). */
function withReasoning(body, effort) {
  const reasoning = reasoningParam(body.model, effort);
  return reasoning ? { ...body, reasoning } : body;
}

/**
 * Агент учун ихтиёрий сўров майдонлари (шартнома §1; эски APK ҳеч бирини юбормайди). Нотўғри шакл — хато эмас,
 * эътиборсиз (эски/бузуқ мижоз оддий чатда қолади). `activeDistrictId` фақат модул дарвозаси учун.
 */
function parseAgentRequest(data) {
  const d = data || {};
  const v = d.cardsVersion;
  const cardsVersion = Number.isSafeInteger(v) && v > 0 && v <= 1000 ? v : 0;
  const ctx = d.context && typeof d.context === 'object' && !Array.isArray(d.context) ? d.context : {};
  const mod = String(ctx.module == null ? '' : ctx.module).trim();
  return {
    cardsVersion,
    wantsCards: cardsVersion >= aiContract.CARDS_VERSION,
    lang: aiI18n.normLang(d.lang),
    context: {
      module: /^[a-z0-9_]{1,40}$/.test(mod) ? mod : null,
      subject: aiCleanText(typeof ctx.subject === 'string' ? ctx.subject : '', 80) || null,
      activeDistrictId: activeDistrictFrom(ctx.activeDistrictId) || null,
    },
  };
}

/**
 * Суҳбат тарихи → Responses input. Агент режимида ёрдамчи хабаридаги карточкалар ҲОЛАТИ қисқа белги билан
 * қўшилади («done» кўринмагунча модел «бажарилди» демасин); карточка payload'и ва асбоб натижаси ЮБОРИЛМАЙДИ.
 */
function historyToInput(history, withCardStates) {
  const input = [];
  for (const m of history || []) {
    const role = m.role === 'assistant' ? 'assistant' : 'user';
    let text = String(m.text || '').trim();
    if (!text) continue;
    if (withCardStates && role === 'assistant' && Array.isArray(m.cards) && m.cards.length) {
      const marks = m.cards
        .filter((c) => c && typeof c === 'object')
        .slice(0, aiContract.LIMITS.maxCardsPerMessage)
        .map((c) => `[карточка: ${aiCleanText(c.title, 60)} — ${aiContract.CARD_STATES.includes(c.state) ? c.state : 'new'}]`);
      if (marks.length) text = `${text}\n${marks.join(' ')}`;
    }
    input.push({ role, content: text });
  }
  return input;
}

/** Сарлавҳа/хотира учун суҳбат матни: ФАҚАТ `role` + `text` (карточка, асбоб натижаси — ЙЎҚ; С6). */
function memoryTranscript(history) {
  return (history || [])
    .map((h) => `${h.role === 'assistant' ? 'Ёрдамчи' : 'Фойдаланувчи'}: ${String(h.text || '').slice(0, 1200)}`)
    .join('\n\n');
}

/** Хотира факти амалдами: `expiresAt` бўлса — ундан; эски (expiresAt'сиз) — createdAt + 180 кун (TTL улгурмаса ҳам). */
function memoryFactAlive(fact, nowMs) {
  const exp = tsToMs(fact && fact.expiresAt);
  if (exp) return exp > nowMs;
  const created = tsToMs(fact && fact.createdAt);
  return !created || created + MEMORY_RETENTION_DAYS * DAY_MS > nowMs;
}

function attachAssistant(exportsObj, deps) {
  const { functions, db, admin, callerPhone, canonicalUid, settlementLedger } = deps;
  const { HttpsError } = functions.https;
  const FieldValue = admin.firestore.FieldValue;
  const Timestamp = admin.firestore.Timestamp;

  function requireUid(context) {
    if (!context || !context.auth) {
      throw new HttpsError('unauthenticated', 'Login required');
    }
    const uid = canonicalUid(callerPhone(context));
    if (!uid || uid.length < 9) {
      throw new HttpsError('permission-denied', 'Phone required');
    }
    return uid;
  }

  async function loadConfig() {
    let raw = {};
    try {
      const snap = await db.collection('settings').doc('assistant').get();
      raw = snap.exists ? (snap.data() || {}) : {};
    } catch (e) {
      console.error('assistant: settings/assistant read failed', e);
    }
    const D = ASSISTANT_DEFAULTS;
    const cfg = {
      enabled: raw.enabled === undefined ? D.enabled : !!raw.enabled,
      model: String(raw.model || D.model).trim() || D.model,
      reasoningEffort: String(raw.reasoningEffort || D.reasoningEffort).trim(),
      utilityModel: String(raw.utilityModel || D.utilityModel).trim() || D.utilityModel,
      utilityReasoningEffort: String(raw.utilityReasoningEffort || D.utilityReasoningEffort).trim(),
      freeDailyLimit: intOr(raw.freeDailyLimit, D.freeDailyLimit),
      proDailyLimit: intOr(raw.proDailyLimit, D.proDailyLimit),
      proWebSearchDailyLimit: intOr(raw.proWebSearchDailyLimit, D.proWebSearchDailyLimit),
      perMinuteLimit: intOr(raw.perMinuteLimit, D.perMinuteLimit),
      maxHistoryMessages: intOr(raw.maxHistoryMessages, D.maxHistoryMessages),
      maxInputChars: intOr(raw.maxInputChars, D.maxInputChars),
      maxOutputTokens: intOr(raw.maxOutputTokens, D.maxOutputTokens),
      requestTimeoutMs: D.requestTimeoutMs,
      retentionDays: intOr(raw.retentionDays, D.retentionDays) || D.retentionDays,
      maxMemoryFacts: intOr(raw.maxMemoryFacts, D.maxMemoryFacts),
      memoryEveryNMessages: intOr(raw.memoryEveryNMessages, D.memoryEveryNMessages) || 1,
      packages: normalizePackages(raw.packages),
      freeProPhones: new Set([
        ...D.freeProPhones,
        ...(Array.isArray(raw.freeProPhones)
          ? raw.freeProPhones.map((p) => String(p || '').replace(/\D/g, '')).filter(Boolean)
          : []),
      ]),
      priceSearchStage: PRICE_SEARCH_STAGES.includes(String(raw.priceSearchStage || '').trim().toLowerCase())
        ? String(raw.priceSearchStage).trim().toLowerCase() : D.priceSearchStage,
      priceSearchTesterIds: new Set(Array.isArray(raw.priceSearchTesterIds)
        ? raw.priceSearchTesterIds.map((p) => canonicalUid(String(p || '').replace(/\D/g, ''))).filter(Boolean)
        : []),
      priceSearchDailyLimit: intOr(raw.priceSearchDailyLimit, D.priceSearchDailyLimit),
      priceSearchFetchLimit: intOr(raw.priceSearchFetchLimit, D.priceSearchFetchLimit) || D.priceSearchFetchLimit,
      systemPrompt: String(raw.systemPrompt || '').trim() || DEFAULT_SYSTEM_PROMPT,
      extraKnowledge: String(raw.extraKnowledge || '').trim(),
      // AVA AI агенти (эга 2026-12-15): босқич (сукут off), нархлар, кунлик бюджет (сукут $3).
      agent: aiStage.normalizeAgentConfig(raw, canonicalUid),
      modelPrices: aiBudget.normalizeModelPrices(raw.modelPrices),
      dailyBudgetMicro: aiBudget.dailyBudgetMicro(raw.dailyBudgetUsd),
    };
    if (cfg.extraKnowledge) {
      cfg.systemPrompt = `${cfg.systemPrompt}\n\n=== ҚЎШИМЧА МАЪЛУМОТ ===\n${cfg.extraKnowledge}`;
    }
    return cfg;
  }

  const userRef = (uid) => db.collection('users').doc(uid);
  const usageRef = (uid, dayKey) => userRef(uid).collection('assistant_usage').doc(dayKey);
  const convsCol = (uid) => userRef(uid).collection('assistant_conversations');
  const msgsCol = (uid, convId) => convsCol(uid).doc(convId).collection('assistant_messages');
  const memoryCol = (uid) => userRef(uid).collection('assistant_memory');
  const expiresAtFor = (cfg, nowMs) => Timestamp.fromMillis(nowMs + cfg.retentionDays * DAY_MS);
  // Кунлик AI сарфи — фақат сервер (rules'да мос қоида йўқ → мижозга ёпиқ; эга 2026-12-15, С10).
  const budgetRef = (dayKey) => db.collection('assistant_budget').doc(dayKey);

  /** Шу иш (хабар / фон) токенлари ва нархи → `assistant_usage` + `assistant_budget` (batch ёки tx ичида). */
  function addSpendToBatch(batch, uid, dayKey, meter, extraUsage) {
    const inc = (n) => FieldValue.increment(n);
    batch.set(usageRef(uid, dayKey), {
      inputTokens: inc(meter.inputTokens),
      outputTokens: inc(meter.outputTokens),
      cachedTokens: inc(meter.cachedTokens),
      costMicroUsd: inc(meter.costMicroUsd),
      ...(extraUsage || {}),
      updatedAt: FieldValue.serverTimestamp(),
    }, { merge: true });
    batch.set(budgetRef(dayKey), {
      calls: inc(meter.calls),
      inputTokens: inc(meter.inputTokens),
      outputTokens: inc(meter.outputTokens),
      cachedTokens: inc(meter.cachedTokens),
      costMicroUsd: inc(meter.costMicroUsd),
      updatedAt: FieldValue.serverTimestamp(),
    }, { merge: true });
  }

  /** Хато йўлида ҳам сарф йўқолмасин (ҳақиқатан тўланган токенлар). Хато — фақат лог. */
  async function recordSpend(uid, dayKey, meter) {
    if (!meter || !meter.calls) return;
    try {
      const batch = db.batch();
      addSpendToBatch(batch, uid, dayKey, meter);
      await batch.commit();
    } catch (e) {
      console.error(JSON.stringify({
        module: 'assistant', action: 'recordSpend', result: 'error', errorCode: 'SPEND_WRITE_FAILED',
      }));
    }
  }

  const newMeter = (cfg) => Object.assign(aiBudget.createMeter(), { prices: cfg.modelPrices });

  /**
   * Агент шу фойдаланувчига очиқми (босқич + тестчи + пилот ПРОФИЛ тумани). Профил тумани фақат `pilot`да керак —
   * бошқа босқичларда `service_areas` ўқилмайди.
   */
  async function agentAccessFor(cfg, uid, userData) {
    const stage = cfg.agent.agentStage;
    const district = stage === 'pilot' ? await aiStage.profileDistrictOf(db, userData) : '';
    return aiStage.agentAccess(cfg.agent, uid, district);
  }

  /** Pro: пакет муддати ўтмаган ёки рақам `freeProPhones` рўйхатида. */
  function isPro(cfg, uid, userData, nowMs) {
    if (cfg.freeProPhones.has(uid)) return true;
    return tsToMs((userData || {}).assistantPaidUntil) > nowMs;
  }

  /** «Нарх қидириш» босқичи шу фойдаланувчига очиқми (Plus алоҳида текширилади). */
  function priceSearchStageAllows(cfg, uid) {
    if (cfg.priceSearchStage === 'public') return true;
    if (cfg.priceSearchStage === 'internal') {
      return cfg.priceSearchTesterIds.has(uid) || cfg.freeProPhones.has(uid);
    }
    return false;
  }

  /**
   * Клиентга қайтариладиган ҳолат (лимит/Pro/пакетлар/баланс). [agent] берилса — `agent: {enabled, stage}`
   * (шартнома §1; assistantGetStatus ва cardsVersion ≥ 1 жавоби). Эски йўлда берилмайди — жавоб ўзгармайди.
   */
  function buildStatus(cfg, uid, userData, usageData, nowMs, agent) {
    const paidUntilMs = tsToMs((userData || {}).assistantPaidUntil);
    const pro = isPro(cfg, uid, userData, nowMs);
    const u = usageData || {};
    return {
      ...(agent ? { agent: { enabled: agent.enabled === true, stage: agent.stage } } : {}),
      priceSearch: {
        enabled: priceSearchStageAllows(cfg, uid),
        dailyLimit: cfg.priceSearchDailyLimit,
        usedToday: intOr(u.priceSearches, 0),
      },
      enabled: cfg.enabled,
      pro,
      // Доимий Pro (freeProPhones) — муддат йўқ, клиент "Pro фаол" деб кўрсатади.
      paidUntil: paidUntilMs > nowMs ? paidUntilMs : null,
      unlimited: cfg.freeProPhones.has(uid),
      usedToday: intOr(u.messages, 0),
      dailyLimit: pro ? cfg.proDailyLimit : cfg.freeDailyLimit,
      freeDailyLimit: cfg.freeDailyLimit,
      webSearchesToday: intOr(u.webSearches, 0),
      webSearchLimit: pro ? cfg.proWebSearchDailyLimit : 0,
      balance: intOr((userData || {}).bonusBalance, 0),
      packages: cfg.packages,
      dayKey: tashkentDayKey(nowMs),
    };
  }

  /**
   * Умумий OpenAI Responses чақируви. `quiet` — трigger'да throw ўрнига null. [meter] (ихтиёрий) — муваффақиятли
   * ҳар чақирув токен/нархи шу ҳисобга (эга 2026-12-15: фон чақирувлари ҳам бюджетга).
   */
  async function openAiResponses(body, timeoutMs, quiet = false, meter = null) {
    const apiKey = String(process.env.OPENAI_API_KEY || '').trim();
    if (!apiKey) {
      console.error(
          'assistant: OPENAI_API_KEY yo\'q — Secret Manager\'da bormi va ' +
          'funksiyaga runWith({secrets}) orqali bog\'langanmi tekshiring');
      if (quiet) return null;
      throw new HttpsError('failed-precondition', 'api_key_missing');
    }
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    let res;
    try {
      res = await fetch(OPENAI_RESPONSES_URL, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${apiKey}`,
        },
        body: JSON.stringify(body),
        signal: controller.signal,
      });
    } catch (e) {
      console.error('assistant: OpenAI request failed', e && e.message);
      if (quiet) return null;
      throw new HttpsError('unavailable', 'upstream_unavailable');
    } finally {
      clearTimeout(timer);
    }
    let json = null;
    try {
      json = await res.json();
    } catch (_) {
      json = null;
    }
    if (!res.ok) {
      const msg = json && json.error && json.error.message;
      console.error(`assistant: OpenAI HTTP ${res.status}: ${msg || ''}`);
      if (quiet) return null;
      if (res.status === 429) throw new HttpsError('unavailable', 'upstream_rate_limited');
      if (res.status === 401) throw new HttpsError('failed-precondition', 'api_key_invalid');
      throw new HttpsError('unavailable', 'upstream_error');
    }
    const parsed = parseResponsesOutput(json);
    if (meter) aiBudget.meterAdd(meter, meter.prices, body.model, parsed);
    return parsed;
  }

  /**
   * Ёзув назорати: кирилл саволга лотин жавоб — арзон модель кириллга ўгиради (Markdown/код/URL/бренд ўзгармайди).
   * Хато бўлса — асл жавоб. → { text, inputTokens, outputTokens } (қўшимча токенлар).
   */
  async function maybeCyrillicFix(cfg, userText, text, meter) {
    if (!needsCyrillicFix(userText, text)) return null;
    const fixed = await openAiResponses(withReasoning({
      model: cfg.utilityModel,
      instructions: CYRILLIC_FIX_PROMPT,
      input: text,
      max_output_tokens: Math.max(cfg.maxOutputTokens, 2000),
      store: false,
    }, cfg.utilityReasoningEffort), 45000, true, meter);
    if (fixed && fixed.text && scriptRatio(fixed.text).cyr >= 0.5) {
      console.log('assistant: reply transliterated to Cyrillic');
      return fixed;
    }
    return null;
  }

  async function callOpenAi(cfg, systemPrompt, history, userText, allowWebSearch, meter = null) {
    const input = [];
    for (const m of history) {
      const role = m.role === 'assistant' ? 'assistant' : 'user';
      const text = String(m.text || '').trim();
      if (!text) continue;
      input.push({ role, content: text });
    }
    input.push({ role: 'user', content: userText });

    const body = {
      model: cfg.model,
      instructions: systemPrompt,
      input,
      max_output_tokens: cfg.maxOutputTokens,
      store: false,
    };
    // Reasoning моделлар — effort паст бўлса тез ва арзон;
    // max_output_tokens reasoning токенларини ҳам қамрайди.
    const reasoning = reasoningParam(cfg.model, cfg.reasoningEffort);
    if (reasoning) body.reasoning = reasoning;
    if (allowWebSearch) {
      body.tools = [{ type: 'web_search' }];
      body.tool_choice = 'auto';
    }
    const parsed = await openAiResponses(body, cfg.requestTimeoutMs, false, meter);
    if (!parsed.text) {
      console.error('assistant: empty output');
      throw new HttpsError('unavailable', 'empty_reply');
    }
    const fixed = await maybeCyrillicFix(cfg, userText, parsed.text, meter);
    if (fixed) {
      parsed.text = fixed.text;
      parsed.inputTokens += fixed.inputTokens;
      parsed.outputTokens += fixed.outputTokens;
    }
    return parsed;
  }

  /**
   * Агент йўли (эга 2026-12-15): асбоблар цикли (ava_ai/agent.js). Карточкалар сервер текширувчисидан ўтган.
   * → { text, cards, webSearches, rounds, toolCalls, toolIds }
   */
  async function callAgent(cfg, ag, instructions, history, userText, allowWebSearch, meter, log) {
    const baseBody = withReasoning({
      model: cfg.model,
      instructions,
      max_output_tokens: cfg.maxOutputTokens,
      store: false,
    }, cfg.reasoningEffort);
    // store:false — reasoning элементлари encrypted_content билан қайтарилади (мослик учун include ҳам).
    if (baseBody.reasoning) baseBody.include = ['reasoning.encrypted_content'];
    const input = [...historyToInput(history, true), { role: 'user', content: userText }];
    const loop = await aiAgent.runAgentLoop({
      callModel: (body, timeoutMs) => openAiResponses(body, timeoutMs, false, meter),
      baseBody,
      input,
      tools: ag.tools,
      extraTools: allowWebSearch ? [{ type: 'web_search' }] : [],
      ctx: ag.ctx,
      isModuleOpen: ag.isModuleOpen,
      deadlineMs: ag.startedAt + AGENT_TURN_BUDGET_MS,
      timeoutMs: cfg.requestTimeoutMs,
      log,
    });
    let text = loop.text;
    if (!text && loop.cards.length) text = aiI18n.t(ag.ctx.lang, 'reply_cards_fallback');
    if (!text) {
      console.error('assistant: empty output (agent)');
      throw new HttpsError('unavailable', 'empty_reply');
    }
    const fixed = await maybeCyrillicFix(cfg, userText, text, meter);
    if (fixed) text = fixed.text;
    return { ...loop, text };
  }

  /** Хотира фактлари → prompt бўлими (бўш бўлса ''). Муддати ўтган факт (С6, 180 кун) — TTL улгурмаса ҳам олинмайди. */
  async function loadMemoryBlock(cfg, uid) {
    if (cfg.maxMemoryFacts <= 0) return '';
    const snap = await memoryCol(uid)
      .orderBy('createdAt', 'desc')
      .limit(cfg.maxMemoryFacts)
      .get();
    if (snap.empty) return '';
    const nowMs = Date.now();
    const lines = snap.docs
      .filter((d) => memoryFactAlive(d.data() || {}, nowMs))
      .map((d) => String((d.data() || {}).text || '').trim())
      .filter(Boolean)
      .reverse()
      .map((t) => `- ${t}`);
    if (!lines.length) return '';
    return `\n\n=== ФОЙДАЛАНУВЧИ ҲАҚИДА ЭСДА ТУТИЛГАНЛАР (аввалги суҳбатлардан) ===\n${lines.join('\n')}`;
  }

  // ---------------------------------------------------------------------
  // assistantGetStatus
  // ---------------------------------------------------------------------
  exportsObj.assistantGetStatus = functions.https.onCall(async (data, context) => {
    // Эга 2026-12-17 («кўрсатилаверсин»): меҳмон (аноним сессия, телефонсиз) — ФАҚАТ сервер калити (`enabled`):
    // илова «AVA AI» киришларини калит ёқиқ бўлса меҳмонга ҳам кўрсатади, босилса рўйхатдан ўтиш варақаси.
    // Шахсий маълумот, лимит, пакет, агент йўқ; чат ва бошқа callable'лар аввалгидек телефон талаб қилади.
    // Тизимга кирмаган (auth йўқ) — аввалгидек `unauthenticated`.
    if (context && context.auth) {
      const guestUid = canonicalUid(callerPhone(context));
      if (!guestUid || guestUid.length < 9) {
        const cfg = await loadConfig();
        return { enabled: cfg.enabled, guest: true };
      }
    }
    const uid = requireUid(context);
    const nowMs = Date.now();
    const cfg = await loadConfig();
    const [userSnap, usageSnap] = await Promise.all([
      userRef(uid).get(),
      usageRef(uid, tashkentDayKey(nowMs)).get(),
    ]);
    // `agent` (шартнома §1): эски APK бу майдонни эътиборсиз қолдиради.
    const agent = await agentAccessFor(cfg, uid, userSnap.data());
    return buildStatus(cfg, uid, userSnap.data(), usageSnap.data(), nowMs, agent);
  });

  /**
   * Агент тайёрлови (эга 2026-12-15): босқич → кунлик бюджет → модул дарвозаси (FAIL-CLOSED) → асбоблар.
   * Агент ишламаса → null (оддий чат). `info` — status учун {enabled, stage}; `reason` — лог учун.
   */
  async function prepareAgent(cfg, uid, userData, req, nowMs, dayKey, requestId) {
    const access = await agentAccessFor(cfg, uid, userData);
    const info = { enabled: access.enabled, stage: access.stage };
    if (!access.enabled) return { info, agent: null, reason: 'AGENT_STAGE_OFF' };
    let spent;
    try {
      const b = await budgetRef(dayKey).get();
      spent = intOr(b.exists ? (b.data() || {}).costMicroUsd : 0, 0);
    } catch (e) {
      spent = Infinity; // ўқиб бўлмаса — асбобсиз (хавфсиз томон)
    }
    if (spent >= cfg.dailyBudgetMicro) return { info, agent: null, reason: 'AI_BUDGET_EXCEEDED' };
    const registry = require('./ava_ai/registry');
    const tools = registry.allTools();
    const moduleIds = [
      ...Object.values(aiContract.TARGETS).map((x) => x.module),
      ...Object.values(aiContract.ACTIONS).map((x) => x.module),
      ...Object.keys(aiI18n.MODULE_NAMES),
      ...tools.flatMap((x) => x.modules),
    ].filter(Boolean);
    const u = userData || {};
    const { open } = await aiGate.moduleOpenMap(db, uid, moduleIds, {
      geo: { districtId: String(u.districtId || ''), serviceAreaId: String(u.serviceAreaId || '') },
      activeDistrictId: req.context.activeDistrictId,
      nowMs,
    });
    const isModuleOpen = (m) => open.get(m) === true;
    const avail = registry.availableTools(tools, { audience: access.audience, isModuleOpen });
    if (!avail.length) return { info, agent: null, reason: 'AI_NO_TOOLS' };
    const openNames = Object.keys(aiI18n.MODULE_NAMES)
      .filter(isModuleOpen)
      .map((m) => aiI18n.moduleName(m, 'uz_Cyrl'));
    const uidHash = require('./price_search').uidHash(uid);
    const ctx = {
      db,
      uid,
      phone: uid, // канон телефон = uid; моделга ҲЕЧ ҚАЧОН юборилмайди
      districtId: req.context.activeDistrictId || String(u.districtId || '') || null,
      cfg,
      lang: req.lang,
      now: nowMs,
      log: (fields) => console.log(JSON.stringify({ module: 'assistant', requestId, uidHash, ...fields })),
      quota: { maxRounds: aiContract.LIMITS.maxRounds, maxToolCalls: aiContract.LIMITS.maxToolCalls },
      isModuleOpen,
      seenIds: new Set(),
    };
    return { info, agent: { tools: avail, ctx, isModuleOpen, openNames }, reason: null };
  }

  // ---------------------------------------------------------------------
  // assistantChat — { text, conversationId?, cardsVersion?, context?, lang? } → { reply, conversationId, …, cards? }
  // Агент режими ФАҚАТ cardsVersion ≥ 1 ВА босқич рухсат берса; акс ҳолда — аввалги йўл (эски APK).
  // ---------------------------------------------------------------------
  exportsObj.assistantChat = functions
    // `secrets` — калит Secret Manager'дан келади. Илгари у
    // `functions/.env` орқали ОЧИҚ МАТНДА environment variable бўлиб
    // деплой қилинарди (қаранг: [openAiResponses] изоҳи).
    // maxInstances 10 — эга 2026-12-15 Қ23 — истисно: агент цикли харажати (callable'лар сиёсатан чегарасиз).
    .runWith(fnCaps.aiAgentCallable({
      timeoutSeconds: 120,
      memory: '256MB',
      secrets: ['OPENAI_API_KEY'],
    }))
    .https.onCall(async (data, context) => {
      const t0 = Date.now();
      const requestId = require('crypto').randomUUID();
      const uid = requireUid(context);
      const uidHash = require('./price_search').uidHash(uid);
      const req = parseAgentRequest(data);
      let meter = null;
      let mode = 'plain';
      let toolIds = [];
      let rounds = 0;
      // Битта навбат — битта structured лог (шартнома §5, 24-банд). Телефон йўқ — uidHash.
      const turnLog = (result, errorCode) => console.log(JSON.stringify({
        module: 'assistant', action: 'assistantChat', requestId, uidHash, mode,
        tools: toolIds, rounds,
        inTok: meter ? meter.inputTokens : 0,
        outTok: meter ? meter.outputTokens : 0,
        costMicroUsd: meter ? meter.costMicroUsd : 0,
        durationMs: Date.now() - t0, result, errorCode: errorCode || null,
      }));
      const cfg = await loadConfig();
      meter = newMeter(cfg);
      if (!cfg.enabled) {
        throw new HttpsError('unavailable', 'assistant_disabled');
      }

      const text = String((data && data.text) || '').trim();
      if (!text) {
        throw new HttpsError('invalid-argument', 'text required');
      }
      if (text.length > cfg.maxInputChars) {
        throw new HttpsError('invalid-argument', 'text_too_long');
      }
      let convId = String((data && data.conversationId) || '').trim();
      if (convId && !/^[A-Za-z0-9_-]{1,64}$/.test(convId)) {
        throw new HttpsError('invalid-argument', 'conversationId');
      }

      const nowMs = Date.now();
      const dayKey = tashkentDayKey(nowMs);
      const minKey = minuteKey(nowMs);
      const uRef = usageRef(uid, dayKey);

      // 0) Суҳбат: мавжуд (эгалик текширилади) ёки янги — лимит ҳисобидан
      //    ОЛДИН, топилмаса хабар сарфланмасин.
      let convRef;
      let convData = null;
      if (convId) {
        convRef = convsCol(uid).doc(convId);
        const convSnap = await convRef.get();
        if (!convSnap.exists) {
          throw new HttpsError('not-found', 'conversation_not_found');
        }
        convData = convSnap.data() || {};
      } else {
        convRef = convsCol(uid).doc();
        convId = convRef.id;
      }

      // 1) Лимитни текшириш + хабарни олдиндан ҳисоблаш (транзакция —
      //    параллел сўровлар лимитдан ошиб кетмасин).
      const gate = await db.runTransaction(async (t) => {
        const [userSnap, usageSnap] = await Promise.all([t.get(userRef(uid)), t.get(uRef)]);
        if (!userSnap.exists) {
          throw new HttpsError('not-found', 'user not found');
        }
        const userData = userSnap.data() || {};
        const usage = usageSnap.exists ? (usageSnap.data() || {}) : {};
        const pro = isPro(cfg, uid, userData, nowMs);
        const used = intOr(usage.messages, 0);
        const dailyLimit = pro ? cfg.proDailyLimit : cfg.freeDailyLimit;
        if (used >= dailyLimit) {
          throw new HttpsError('resource-exhausted', 'daily_limit', {
            reason: 'daily_limit',
            pro,
            usedToday: used,
            dailyLimit,
          });
        }
        const sameMinute = intOr(usage.minuteKey, 0) === minKey;
        const minuteCount = sameMinute ? intOr(usage.minuteCount, 0) : 0;
        if (minuteCount >= cfg.perMinuteLimit) {
          throw new HttpsError('resource-exhausted', 'too_fast', { reason: 'too_fast' });
        }
        const webSearchesToday = intOr(usage.webSearches, 0);
        const allowWebSearch = pro && webSearchesToday < cfg.proWebSearchDailyLimit;

        t.set(uRef, {
          messages: used + 1,
          minuteKey: minKey,
          minuteCount: minuteCount + 1,
          lastAt: FieldValue.serverTimestamp(),
          pro,
        }, { merge: true });

        return { userData, usage, pro, allowWebSearch };
      });

      // 2) Суҳбат тарихи (охирги N хабар, хронологик) + хотира.
      let history = [];
      if (convData && cfg.maxHistoryMessages > 0) {
        const histSnap = await msgsCol(uid, convId)
          .orderBy('createdAt', 'desc')
          .limit(cfg.maxHistoryMessages)
          .get();
        history = histSnap.docs.map((d) => d.data() || {}).reverse();
      }
      let memoryBlock = '';
      try {
        memoryBlock = await loadMemoryBlock(cfg, uid);
      } catch (e) {
        console.error('assistant: memory load failed', e);
      }

      // 3) Агент (фақат cardsVersion ≥ 1): босқич, бюджет, дарвоза, асбоблар. Йўқ бўлса — оддий йўл.
      let prep = null;
      if (req.wantsCards) {
        try {
          prep = await prepareAgent(cfg, uid, gate.userData, req, nowMs, dayKey, requestId);
        } catch (e) {
          console.error(JSON.stringify({
            module: 'assistant', action: 'prepareAgent', requestId, uidHash, result: 'error', errorCode: 'AGENT_PREPARE_FAILED',
            message: String((e && e.message) || e).slice(0, 160),
          }));
          prep = { info: { enabled: false, stage: cfg.agent.agentStage }, agent: null, reason: 'AGENT_PREPARE_FAILED' };
        }
      }
      const ag = prep && prep.agent;
      if (ag) ag.startedAt = t0; // навбат муддати функция бошидан (тайм-аут 120 с)

      // 4) OpenAI. Хато бўлса — олдиндан ҳисобланган хабарни қайтарамиз (бир хабар = 1 ҳисоб, С3).
      let reply;
      try {
        if (ag) {
          mode = 'agent';
          const instructions = [
            cfg.systemPrompt + memoryBlock,
            AGENT_PROMPT,
            servicesBlock(ag.openNames),
            agentContextBlock({
              lang: req.lang,
              moduleName: req.context.module ? aiI18n.moduleName(req.context.module, 'uz_Cyrl') : null,
              subject: req.context.subject,
            }),
          ].join('\n\n');
          reply = await callAgent(cfg, ag, instructions, history, text, gate.allowWebSearch, meter, ag.ctx.log);
          toolIds = reply.toolIds;
          rounds = reply.rounds;
        } else {
          rounds = 1;
          reply = await callOpenAi(
            cfg, cfg.systemPrompt + memoryBlock, history, text, gate.allowWebSearch, meter);
        }
      } catch (e) {
        await uRef.set({ messages: FieldValue.increment(-1) }, { merge: true })
          .catch((err) => console.error('assistant: usage refund failed', err));
        await recordSpend(uid, dayKey, meter);
        turnLog('error', (e && e.message) || 'UNKNOWN');
        throw e;
      }
      const cards = ag ? reply.cards : [];

      // 5) Ёзиш: суҳбат (янги бўлса — фолбэк сарлавҳа, trigger яхшилайди),
      //    2 та хабар, ҳисоблагич.
      const expiresAt = expiresAtFor(cfg, nowMs);
      const batch = db.batch();
      const userMsgRef = msgsCol(uid, convId).doc();
      const botMsgRef = msgsCol(uid, convId).doc();
      const userMsgCount = intOr(convData && convData.userMessageCount, 0) + 1;
      batch.set(userMsgRef, {
        role: 'user',
        text,
        createdAt: Timestamp.fromMillis(nowMs),
        expiresAt,
      });
      batch.set(botMsgRef, {
        role: 'assistant',
        text: reply.text,
        createdAt: Timestamp.fromMillis(nowMs + 1),
        expiresAt,
        model: cfg.model,
        webSearches: reply.webSearches,
        // Trigger учун: сарлавҳа керакми, хотира ажратиш вақти келдими.
        userMessageCount: userMsgCount,
        needsTitle: !convData,
        // Текширилган карточкалар (шартнома §1, §2) — ҳолатини assistantCardResult янгилайди.
        ...(cards.length ? { cards, cardsVersion: aiContract.CARDS_VERSION } : {}),
      });
      const convUpdate = {
        updatedAt: Timestamp.fromMillis(nowMs + 1),
        lastMessageAt: Timestamp.fromMillis(nowMs + 1),
        lastText: reply.text.slice(0, 140),
        messageCount: FieldValue.increment(2),
        userMessageCount: userMsgCount,
        expiresAt,
      };
      if (!convData) {
        Object.assign(convUpdate, {
          title: fallbackTitle(text),
          titleAuto: true,
          createdAt: Timestamp.fromMillis(nowMs),
        });
      }
      batch.set(convRef, convUpdate, { merge: true });
      // Токенлар — шу навбатдаги БАРЧА чақирувлар (агент айланишлари + кирилл тузатиш) → usage + кунлик бюджет.
      addSpendToBatch(batch, uid, dayKey, meter, {
        webSearches: FieldValue.increment(reply.webSearches),
        ...(ag ? { agentMessages: FieldValue.increment(1), toolCalls: FieldValue.increment(reply.toolCalls || 0) } : {}),
      });
      await batch.commit();
      turnLog('ok', prep && !ag ? prep.reason : null);

      const usageAfter = {
        ...gate.usage,
        messages: intOr(gate.usage.messages, 0) + 1,
        webSearches: intOr(gate.usage.webSearches, 0) + reply.webSearches,
      };
      return {
        ok: true,
        reply: reply.text,
        conversationId: convId,
        messageId: botMsgRef.id,
        webSearches: reply.webSearches,
        status: buildStatus(cfg, uid, gate.userData, usageAfter, nowMs, req.wantsCards ? prep && prep.info : null),
        ...(req.wantsCards ? { cards, cardsVersion: aiContract.CARDS_VERSION } : {}),
      };
    });

  // ---------------------------------------------------------------------
  // assistantCardResult — илова карточка амалини мавжуд callable орқали бажаргач натижани ёзади (шартнома §1).
  // { conversationId, messageId, cardId, rowId?, result: done|failed|cancelled, refId?, errorCode? } → { ok, state }
  // Фақат ЎЗ ҳужжати (йўл токендаги uid'дан); транзакция; new → done|failed|cancelled, failed → done,
  // cancelled → done; done — якуний; такрор (худди шу натижа) — no-op (идемпотент). Нотўғри ўтиш → { ok:false, state }.
  // ---------------------------------------------------------------------
  exportsObj.assistantCardResult = functions.https.onCall(async (data, context) => {
    const t0 = Date.now();
    const uid = requireUid(context);
    const d = data || {};
    const convId = requireConvId(d);
    const messageId = String(d.messageId || '').trim();
    if (!/^[A-Za-z0-9_-]{1,64}$/.test(messageId)) throw new HttpsError('invalid-argument', 'messageId');
    const cardId = String(d.cardId || '');
    if (!aiContract.LIMITS.cardIdRe.test(cardId)) throw new HttpsError('invalid-argument', 'cardId');
    const rowId = d.rowId == null || d.rowId === '' ? null : String(d.rowId);
    if (rowId !== null && !aiContract.LIMITS.cardIdRe.test(rowId)) throw new HttpsError('invalid-argument', 'rowId');
    const result = String(d.result || '');
    if (!['done', 'failed', 'cancelled'].includes(result)) throw new HttpsError('invalid-argument', 'result');
    const refId = d.refId == null || d.refId === '' ? null : String(d.refId);
    if (refId !== null && !aiContract.LIMITS.refIdRe.test(refId)) throw new HttpsError('invalid-argument', 'refId');
    const errorCode = d.errorCode == null ? null
      : (String(d.errorCode).replace(/[^A-Za-z0-9_.-]/g, '').slice(0, 64) || null);
    const ref = msgsCol(uid, convId).doc(messageId);
    const out = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      if (!snap.exists) throw new HttpsError('not-found', 'message_not_found');
      const m = snap.data() || {};
      const cards = Array.isArray(m.cards) ? m.cards.map((c) => (c && typeof c === 'object' ? { ...c } : c)) : [];
      const ci = cards.findIndex((c) => c && c.id === cardId);
      if (ci < 0) throw new HttpsError('not-found', 'card_not_found');
      let holder = cards[ci];
      if (rowId !== null) {
        const rows = Array.isArray(holder.rows) ? holder.rows.map((r) => (r && typeof r === 'object' ? { ...r } : r)) : [];
        const ri = rows.findIndex((r) => r && r.id === rowId);
        if (ri < 0) throw new HttpsError('not-found', 'row_not_found');
        holder.rows = rows;
        holder = rows[ri];
      }
      const from = aiContract.CARD_STATES.includes(holder.state) ? holder.state : 'new';
      if (from === result) return { ok: true, state: from, changed: false };
      // cancelled → done (эга 2026-12-15, лид): prefill checkout'дан чиқиб, кейин шу карточкадан якунлаш мумкин.
      const allowed = from === 'new' || (result === 'done' && (from === 'failed' || from === 'cancelled'));
      if (!allowed) return { ok: false, state: from, changed: false };
      holder.state = result;
      holder.stateAt = Date.now();
      if (refId !== null) holder.refId = refId;
      if (result === 'failed' && errorCode) holder.errorCode = errorCode;
      else delete holder.errorCode;
      t.set(ref, { cards }, { merge: true });
      return { ok: true, state: result, changed: true };
    });
    console.log(JSON.stringify({
      module: 'assistant', action: 'assistantCardResult', uidHash: require('./price_search').uidHash(uid),
      cardId, rowId, result: out.ok ? (out.changed ? 'ok' : 'noop') : 'invalid_transition', state: out.state,
      errorCode: out.ok ? null : 'CARD_INVALID_TRANSITION', durationMs: Date.now() - t0,
    }));
    return { ok: out.ok, state: out.state };
  });

  // ---------------------------------------------------------------------
  // onAssistantMessageCreated — фонда: сарлавҳа (биринчи жавобда) ва
  // хотира (ҳар N-чи фойдаланувчи хабарида). Фойдаланувчи кутмайди.
  // ---------------------------------------------------------------------
  exportsObj.onAssistantMessageCreated = functions
    .runWith(fnCaps.trigger({
      timeoutSeconds: 60,
      memory: '256MB',
      secrets: ['OPENAI_API_KEY'],
    }))
    .firestore
    .document('users/{uid}/assistant_conversations/{convId}/assistant_messages/{msgId}')
    .onCreate(async (snap, ctx) => {
      const m = snap.data() || {};
      if (m.role !== 'assistant') return null;
      const { uid, convId } = ctx.params;
      const cfg = await loadConfig();
      const userCount = intOr(m.userMessageCount, 0);
      const wantTitle = m.needsTitle === true;
      const wantMemory = cfg.maxMemoryFacts > 0
        && userCount > 0 && userCount % cfg.memoryEveryNMessages === 0;
      if (!wantTitle && !wantMemory) return null;

      // Охирги 8 хабар (сарлавҳа ва хотира учун етарли контекст). ФАҚАТ матн: карточка payload'и ва асбоб
      // натижалари хотирага тушмайди (эга 2026-12-15, С6) — улар хабар матнида йўқ.
      const histSnap = await msgsCol(uid, convId)
        .orderBy('createdAt', 'desc')
        .limit(8)
        .get();
      const history = histSnap.docs.map((d) => d.data() || {}).reverse();
      const transcript = memoryTranscript(history);
      // Фон чақирувлари токенлари ҳам usage + кунлик бюджетга (аудит камчилиги, эга 2026-12-15).
      const meter = newMeter(cfg);

      const jobs = [];
      if (wantTitle) {
        jobs.push((async () => {
          const out = await openAiResponses(withReasoning({
            model: cfg.utilityModel,
            instructions: TITLE_PROMPT,
            input: transcript,
            max_output_tokens: 40,
            store: false,
          }, cfg.utilityReasoningEffort), 20000, true, meter);
          const title = out && out.text
            ? out.text.replace(/^["'«»\s]+|["'«»\s.]+$/g, '').replace(/\s+/g, ' ').slice(0, 60)
            : '';
          if (!title) return;
          // Фойдаланувчи қўлда номлаган бўлса (titleAuto=false) — тегмаймиз.
          const convRef = convsCol(uid).doc(convId);
          await db.runTransaction(async (t) => {
            const c = await t.get(convRef);
            if (!c.exists || (c.data() || {}).titleAuto === false) return;
            t.set(convRef, { title, titleAuto: true }, { merge: true });
          });
        })().catch((e) => console.error('assistant: title failed', e)));
      }

      if (wantMemory) {
        jobs.push((async () => {
          const memSnap = await memoryCol(uid)
            .orderBy('createdAt', 'desc')
            .limit(cfg.maxMemoryFacts)
            .get();
          const existing = memSnap.docs.map((d) => String((d.data() || {}).text || ''));
          const out = await openAiResponses(withReasoning({
            model: cfg.utilityModel,
            instructions: MEMORY_PROMPT,
            input: `МАВЖУД ХОТИРА:\n${existing.length ? existing.map((e) => `- ${e}`).join('\n') : '(бўш)'}\n\nСУҲБАТ:\n${transcript}`,
            max_output_tokens: 300,
            store: false,
          }, cfg.utilityReasoningEffort), 25000, true, meter);
          const facts = out ? parseMemoryFacts(out.text) : [];
          if (!facts.length) return;
          const lower = new Set(existing.map((e) => e.toLowerCase()));
          const batch = db.batch();
          let added = 0;
          // С6: 180 кун (TTL сиёсати `assistant_memory.expiresAt`, collection group — эга C босқичида ёқади).
          const factExpiresAt = Timestamp.fromMillis(Date.now() + MEMORY_RETENTION_DAYS * DAY_MS);
          for (const f of facts) {
            if (lower.has(f.toLowerCase())) continue;
            batch.set(memoryCol(uid).doc(), {
              text: f,
              sourceConversationId: convId,
              createdAt: FieldValue.serverTimestamp(),
              expiresAt: factExpiresAt,
            });
            added += 1;
          }
          if (added) await batch.commit();
          // Чегарадан ошса — энг эскиларини ўчирамиз.
          const total = existing.length + added;
          if (total > cfg.maxMemoryFacts) {
            const old = await memoryCol(uid)
              .orderBy('createdAt', 'asc')
              .limit(total - cfg.maxMemoryFacts)
              .get();
            const del = db.batch();
            old.docs.forEach((d) => del.delete(d.ref));
            await del.commit();
          }
        })().catch((e) => console.error('assistant: memory failed', e)));
      }
      await Promise.all(jobs);
      await recordSpend(uid, tashkentDayKey(Date.now()), meter);
      return null;
    });

  // ---------------------------------------------------------------------
  // assistantBuyPackage — ҳамёндан (bonusBalance) ечиб Pro муддатини узайтиради.
  // debitForOrder билан бир хил идемпотентлик + settlement ledger кўзгуси.
  // ---------------------------------------------------------------------
  exportsObj.assistantBuyPackage = functions.https.onCall(async (data, context) => {
    const uid = requireUid(context);
    const cfg = await loadConfig();
    const packageId = String((data && data.packageId) || '').trim();
    const idempotencyKey = String((data && data.idempotencyKey) || '').trim();
    if (!idempotencyKey) {
      throw new HttpsError('invalid-argument', 'idempotencyKey required');
    }
    const pkg = cfg.packages.find((p) => p.id === packageId);
    if (!pkg) {
      throw new HttpsError('invalid-argument', 'unknown_package');
    }
    // Эски илова (2026-11-17 гача) варақасида «бир марталик / доимий Plus» матни бор — у муддатли (10 кунлик)
    // пакетни нотўғри матн билан сотиб олмасин (истеъмолчи алданмасин). Янги илова `pricingAck` юборади.
    if (!pkg.oneTime && !PRICING_ACKS_ACCEPTED.includes(String((data && data.pricingAck) || ''))) {
      throw new HttpsError('failed-precondition', 'app_update_required', { reason: 'app_update_required' });
    }

    const idemKey = `assistant_pkg_${uid}_${idempotencyKey}`;
    const idemRef = db.collection('wallet_idempotency').doc(idemKey);
    const existing = await idemRef.get();
    if (existing.exists) {
      return existing.data().result || { ok: true, duplicate: true };
    }

    const uRef = userRef(uid);
    const ledgerRef = uRef.collection('wallet_ledger').doc();
    const pkgRef = uRef.collection('assistant_packages').doc(idempotencyKey);

    const result = await db.runTransaction(async (t) => {
      const idemSnap = await t.get(idemRef);
      if (idemSnap.exists) {
        return idemSnap.data().result || { ok: true, duplicate: true };
      }
      const userSnap = await t.get(uRef);
      if (!userSnap.exists) {
        throw new HttpsError('not-found', 'user not found');
      }
      const ud = userSnap.data() || {};
      const prev = intOr(ud.bonusBalance, 0);
      if (prev < pkg.price) {
        throw new HttpsError('failed-precondition', 'insufficient_balance', {
          reason: 'insufficient_balance',
          balance: prev,
          price: pkg.price,
        });
      }
      const nowMs = Date.now();
      const currentUntil = tsToMs(ud.assistantPaidUntil);
      const base = currentUntil > nowMs ? currentUntil : nowMs;
      const newUntilMs = base + pkg.days * DAY_MS;
      const newUntil = Timestamp.fromMillis(newUntilMs);

      // Ledger ko'zgusi (READ fazasi).
      const bonusCtx = await settlementLedger.prepareBonusInTx(t, db, uid, {
        idempotencyKey: idemKey,
      });

      t.set(uRef, {
        bonusBalance: prev - pkg.price,
        assistantPaidUntil: newUntil,
        balanceUpdatedAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      }, { merge: true });

      t.set(ledgerRef, {
        type: 'purchase_debit',
        amount: -pkg.price,
        module: 'assistant',
        refType: 'assistant_package',
        refId: pkg.id,
        meta: { days: pkg.days, packageId: pkg.id, note: 'AVA ёрдамчиси Plus' },
        createdAt: FieldValue.serverTimestamp(),
        createdBy: uid,
      });

      t.set(pkgRef, {
        packageId: pkg.id,
        days: pkg.days,
        price: pkg.price,
        paidFrom: Timestamp.fromMillis(base),
        paidUntil: newUntil,
        createdAt: FieldValue.serverTimestamp(),
      });

      // Ledger ko'zgusi (WRITE fazasi) — Dr passenger_credit / Cr admin_clearing.
      settlementLedger.commitBonusInTx(t, bonusCtx, {
        delta: -pkg.price,
        kind: 'purchase_debit',
        refType: 'assistant_package',
        refId: pkg.id,
        meta: { module: 'assistant', days: pkg.days },
        postedBy: uid,
        postedRole: 'user',
      });

      const out = {
        ok: true,
        debited: pkg.price,
        days: pkg.days,
        paidUntil: newUntilMs,
        balance: prev - pkg.price,
      };
      t.set(idemRef, {
        type: 'assistantBuyPackage',
        result: out,
        createdAt: FieldValue.serverTimestamp(),
      });
      return out;
    });

    return result;
  });

  // ---------------------------------------------------------------------
  // assistantPriceSearch — «Ақлли нарх қидируви» (эга 2026-11-17). Фақат Plus;
  // босқич settings/assistant.priceSearchStage; кунлик чегара. Ҳисоб — price_search.js.
  // data: { query, districtId, lat?, lng?, includeSupermarket? } → { offers, partial, counts, supermarketStatus, … }
  // ---------------------------------------------------------------------
  const priceSearchLib = require('./price_search');
  const priceSearch = priceSearchLib.createPriceSearch({ db });
  exportsObj.assistantPriceSearch = functions
    .runWith({ timeoutSeconds: 60, memory: '256MB' })
    .https.onCall(async (data, context) => {
      const t0 = Date.now();
      const requestId = require('crypto').randomUUID();
      const uid = requireUid(context);
      const log = (fields) => console.log(JSON.stringify({
        module: 'price_search', action: 'assistantPriceSearch', requestId,
        uidHash: priceSearchLib.uidHash(uid), durationMs: Date.now() - t0, ...fields,
      }));
      const deny = (code, reason, details = {}) => {
        log({ result: 'denied', errorCode: reason });
        return new HttpsError(code, reason, { reason, requestId, ...details });
      };
      const cfg = await loadConfig();
      if (!cfg.enabled || !priceSearchStageAllows(cfg, uid)) {
        throw deny('failed-precondition', 'price_search_off');
      }
      const query = String((data && data.query) || '').trim();
      if (query.length < 2 || query.length > priceSearchLib.MAX_QUERY_CHARS) {
        throw deny('invalid-argument', 'query_too_short');
      }
      const districtId = String((data && data.districtId) || '').trim();
      if (!/^[A-Za-z0-9_-]{1,64}$/.test(districtId)) {
        throw deny('invalid-argument', 'location_required');
      }
      const lat = typeof (data && data.lat) === 'number' ? data.lat : null;
      const lng = typeof (data && data.lng) === 'number' ? data.lng : null;

      const nowMs = Date.now();
      const uRef = usageRef(uid, tashkentDayKey(nowMs));
      // Plus + кунлик чегара — транзакцияда (параллел сўровлар чегарадан ошмасин, 22-қоида).
      await db.runTransaction(async (t) => {
        const [userSnap, usageSnap] = await Promise.all([t.get(userRef(uid)), t.get(uRef)]);
        const userData = userSnap.exists ? (userSnap.data() || {}) : {};
        if (!isPro(cfg, uid, userData, nowMs)) {
          throw deny('permission-denied', 'plus_required');
        }
        const used = intOr((usageSnap.exists ? usageSnap.data() : {}).priceSearches, 0);
        if (used >= cfg.priceSearchDailyLimit) {
          throw deny('resource-exhausted', 'price_search_limit', { dailyLimit: cfg.priceSearchDailyLimit });
        }
        t.set(uRef, { priceSearches: used + 1, lastAt: FieldValue.serverTimestamp() }, { merge: true });
      });

      try {
        const r = await priceSearch.search({
          query,
          buyer: { districtId, lat, lng },
          fetchLimit: cfg.priceSearchFetchLimit,
          // AVA Супермаркет (эга 2026-12-18) — фақат янги илова сўраса (эски APK SM таклифини очолмайди).
          includeSupermarket: data && data.includeSupermarket === true,
          uid,
        });
        log({
          result: 'ok', errorCode: null, partial: r.partial, ...r.counts,
          zoneTariffVersion: r.zoneTariffVersion, zoneTariffActive: r.zoneTariffActive, supermarketStatus: r.supermarketStatus,
        });
        return { ok: true, requestId, ...r };
      } catch (e) {
        // Ҳисоблагич қайтарилади — фойдаланувчи хатоси учун сўров «сарфланмасин».
        await uRef.set({ priceSearches: FieldValue.increment(-1) }, { merge: true })
          .catch((err) => console.error('price_search: usage refund failed', err && err.message));
        if (e && e.reason && e.code === 'invalid-argument') throw deny('invalid-argument', e.reason);
        log({ result: 'error', errorCode: 'PRICE_SEARCH_FAILED', message: String((e && e.message) || e).slice(0, 160) });
        throw new HttpsError('unavailable', 'price_search_failed', { reason: 'price_search_failed', requestId });
      }
    });

  // ---------------------------------------------------------------------
  // Суҳбатни бошқариш — фақат эга, атайлаб (ChatGPT каби).
  // ---------------------------------------------------------------------
  function requireConvId(data) {
    const id = String((data && data.conversationId) || '').trim();
    if (!/^[A-Za-z0-9_-]{1,64}$/.test(id)) {
      throw new HttpsError('invalid-argument', 'conversationId');
    }
    return id;
  }

  exportsObj.assistantDeleteConversation = functions.https.onCall(async (data, context) => {
    const uid = requireUid(context);
    const convId = requireConvId(data);
    const convRef = convsCol(uid).doc(convId);
    let deleted = 0;
    // Хабарлар ТЎЛИҚ тугагунча ўчирилади (S5, аудит 2026-12-07): аввал 20 × 400 = 8000 тадан кейин тўхтаб,
    // ота ҳужжат барибир ўчирилар эди — қолган хабарлар эгасиз (UI'да кўринмайдиган, лекин сақланадиган)
    // бўлиб қоларди. Ота ҳужжат фақат хабарлар тугагач ўчади: узилиш/тайм-аут бўлса суҳбат рўйхатда
    // қолади ва қайта ўчириш давом эттиради (эгасиз хабар қолмайди).
    // eslint-disable-next-line no-constant-condition
    while (true) {
      const snap = await msgsCol(uid, convId).limit(400).get();
      if (snap.empty) break;
      const batch = db.batch();
      snap.docs.forEach((d) => batch.delete(d.ref));
      await batch.commit();
      deleted += snap.size;
      if (snap.size < 400) break;
    }
    await convRef.delete();
    return { ok: true, deleted };
  });

  exportsObj.assistantRenameConversation = functions.https.onCall(async (data, context) => {
    const uid = requireUid(context);
    const convId = requireConvId(data);
    const title = String((data && data.title) || '').replace(/\s+/g, ' ').trim().slice(0, 80);
    if (!title) {
      throw new HttpsError('invalid-argument', 'title required');
    }
    const convRef = convsCol(uid).doc(convId);
    const snap = await convRef.get();
    if (!snap.exists) {
      throw new HttpsError('not-found', 'conversation_not_found');
    }
    await convRef.set({ title, titleAuto: false }, { merge: true });
    return { ok: true, title };
  });

  exportsObj.assistantDeleteMemory = functions.https.onCall(async (data, context) => {
    const uid = requireUid(context);
    const id = String((data && data.memoryId) || '').trim();
    if (id === '*') {
      const snap = await memoryCol(uid).limit(400).get();
      const batch = db.batch();
      snap.docs.forEach((d) => batch.delete(d.ref));
      await batch.commit();
      return { ok: true, deleted: snap.size };
    }
    if (!/^[A-Za-z0-9_-]{1,64}$/.test(id)) {
      throw new HttpsError('invalid-argument', 'memoryId');
    }
    await memoryCol(uid).doc(id).delete();
    return { ok: true, deleted: 1 };
  });
}

module.exports = {
  attachAssistant,
  ASSISTANT_DEFAULTS,
  PRICING_ACK,
  PRICING_ACKS_ACCEPTED,
  tashkentDayKey,
  parseResponsesOutput,
  normalizePackages,
  parseMemoryFacts,
  fallbackTitle,
  scriptRatio,
  needsCyrillicFix,
  reasoningParam,
  parseAgentRequest,
  historyToInput,
  memoryTranscript,
  memoryFactAlive,
  MEMORY_RETENTION_DAYS,
};
