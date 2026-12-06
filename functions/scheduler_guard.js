'use strict';

// Жадвал (1-авлод: Cloud Scheduler → Pub/Sub) учун ЭСКИРГАН ТИК ҚОРОВУЛИ — ягона манба
// (эга 2026-12-06: «буни тизимга қўшиб даврий нагрузкадан келиб чиқиб тозалашни ёқиб қўйсак»).
//
// Сабаб (2026-12-06 инцидент): ~16 соатлик тўлов узилишида Pub/Sub ~11 000 та жадвал тикини сақлаб турди
// (expirePendingTrips, escalateDeliveryFailed, releaseStaleReservations ~900 тадан). Тўлов тиклангач (08:00Z)
// ҳаммаси бирданига етказилди → «aborted after waiting too long for an available instance», us-central1
// callable'лари ~55 дақиқа 503 қайтарди. Бу тозаловчилар ҳолатга асосланган ва идемпотент (ҳар тик ҳамма ишни
// ўзи қилади, ҳеч бир handler тик вақтини ўқимайди) — 900 та эски тикни ишлатиш маъносиз.
//
// Қоида:
//  - Фақат ТЕЗ жадваллар қўриқланади: кетма-кет тиклар оралиғи ≤ 15 дақиқа. Оралиқ жадвал сатридан ўқилади:
//    "every N minutes" ёки 5 майдонли cron'нинг минут майдони (юлдузча = 1 дақ, юлдузча/N = N дақ;
//    масалан birthdayPromptDaily "юлдузча/10 8-19 * * *" = 10 дақ). Кунлик/соатлик ва бошқа узун жадваллар
//    ҚЎРИҚЛАНМАЙДИ — камида бир марта ишлаши шарт, навбати 1–2 хабар.
//  - Тик вақти `context.timestamp` (firebase-functions v1 EventContext: event вақти, RFC 3339; Pub/Sub'да —
//    хабар нашр вақти) ҳозирдан max(3 × оралиқ, 5 дақиқа) дан КЎПРОҚ эски бўлса — иш бажарилмайди, `null`
//    қайтади (бир неча мс). Чегарага тенг ёки янгироқ → ишлайди. Вақт йўқ/ўқилмайди (`.run({})` тестлар,
//    эмулятор) → ишлайди (fail-open: қоровул ҳеч қачон шубҳада ишни тўхтатмайди).
//  - Ўчириш deploy'сиз: `server_config/scheduler_guard` { enabled: false } (firestore.rules'да match йўқ =
//    фақат Admin SDK). Ҳужжат/майдон йўқ ёки ўқиб бўлмади → ЁҚИҚ (default ON). Ихтиёрий `intervalMultiplier`
//    (≥ 3) ва `minStaleSec` (≥ 300) чегарани фақат ОШИРА олади: хато созлама тозаловчиларни тўхтатмасин.
//    Ҳужжат фақат тик (сукут чегараси бўйича) эскирганда ўқилади, instance'да 60 с кэш — янги тикларга
//    қўшимча Firestore ўқиш йўқ; 900 тиклик навбатга бир неча ўқиш.
//  - Кузатув (log спами йўқ): instance'да биринчи ўтказишда, кейин ҳар 100 тада ёки дақиқада бир марта ва янги
//    тик келганда қолдиқ — битта структурали қатор
//    { module:'scheduler_guard', action:'schedulerStaleSkip', fn, schedule, skipped, totalSkipped,
//      oldestAgeSec, newestAgeSec, thresholdSec }.
//
// Ишлатиш (ҳар чақирув ЯНГИ builder; умумий/ўзгарувчан builder ЙЎҚ — 4e17bb06 / f4b92f1f сабоғи):
//   functions/:        exports.x = fnCaps.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 1 minutes')
//                        .timeZone('Asia/Tashkent').onRun(async () => { … });
//   functions_demand/: `fn.pubsub` / `fn.runWith(o).pubsub` ўзи шу орқали ўтади (index.js, `fnWith`).
// Қайтган cloud function'да `__staleTickGuard` белгиси (enumerable эмас) — реестр тести ҳар тез жадвал
// экспорти қоровулдан ўтганини шу орқали текширади (functions/test/scheduler_guard.test.js,
// functions_demand/test/scheduler_guard.test.js).
//
// Бу файл иккала codebase'да БАЙТМА-БАЙТ бир хил: functions/scheduler_guard.js ↔
// functions_demand/core/scheduler_guard.js (codebase'лар бир-бирини require қилолмайди; тест текширади).

const CONFIG_DOC = Object.freeze(['server_config', 'scheduler_guard']);
/** Қўриқланадиган энг узун оралиқ (с): 15 дақиқа. */
const MAX_GUARDED_INTERVAL_SEC = 15 * 60;
const DEFAULT_CONFIG = Object.freeze({ enabled: true, intervalMultiplier: 3, minStaleSec: 5 * 60 });
/** Созлама юқори чегаралари (хато катта қиймат — амалда «ўчирилган»дан фарқсиз, лекин чексиз эмас). */
const CONFIG_CEILING = Object.freeze({ intervalMultiplier: 1000, minStaleSec: 7 * 24 * 3600 });
const CONFIG_TTL_MS = 60 * 1000;
const LOG_EVERY_SKIPS = 100;
const LOG_EVERY_MS = 60 * 1000;
const MARK = '__staleTickGuard';
const DAY_SEC = 24 * 3600;
const WEEKDAY = '(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|mon|tue|wed|thu|fri|sat|sun)';
const RE_EVERY = /^every (\d+) (minutes?|mins?|hours?)(?: from \d{1,2}:\d{2} to \d{1,2}:\d{2}| synchronized)?$/;
const RE_EVERY_DAY = /^every day \d{1,2}:\d{2}$/;
const RE_EVERY_WEEKDAY = new RegExp(`^every ${WEEKDAY}(?:,${WEEKDAY})* \\d{1,2}:\\d{2}$`);
const RE_CRON_STEP = /^(?:\*|\d{1,2}(?:-\d{1,2})?)\/(\d{1,2})$/;

/**
 * Жадвал сатридан кетма-кет тиклар оралиғи (сония); номаълум шакл → null (қўриқланмайди).
 * Cron (5 майдон) учун минут майдони ҳал қилади: соат/кун чекловлари фаол ойна ичидаги оралиқни ўзгартирмайди;
 * битта минут рақами — соатига бир марта ёки камроқ (≥ 3600 с).
 */
function scheduleIntervalSec(schedule) {
  if (typeof schedule !== 'string') return null;
  const s = schedule.trim().toLowerCase().replace(/\s+/g, ' ');
  const m = RE_EVERY.exec(s);
  if (m) {
    const n = Number(m[1]);
    if (!Number.isSafeInteger(n) || n < 1) return null;
    return m[2].startsWith('h') ? n * 3600 : n * 60;
  }
  if (RE_EVERY_DAY.test(s) || RE_EVERY_WEEKDAY.test(s)) return DAY_SEC; // кунига 1 марта ёки камроқ
  const f = s.split(' ');
  if (f.length !== 5) return null;
  const minute = f[0];
  if (minute === '*') return 60;
  const step = RE_CRON_STEP.exec(minute);
  if (step) {
    const n = Number(step[1]);
    return n >= 1 && n <= 59 ? n * 60 : null;
  }
  if (/^\d{1,2}$/.test(minute) && Number(minute) <= 59) return 3600;
  return null; // рўйхат ("0,30") ва ҳ.к. — номаълум
}

/** Қўриқланадиган (тез) жадвал оралиғи (с) ёки null. */
function guardedIntervalSec(schedule) {
  const sec = scheduleIntervalSec(schedule);
  return sec !== null && sec <= MAX_GUARDED_INTERVAL_SEC ? sec : null;
}

/** Тик шундан (с) КЎПРОҚ эски бўлса — ўтказилади: max(multiplier × оралиқ, minStaleSec). */
function staleAfterSec(intervalSec, config) {
  const c = config || DEFAULT_CONFIG;
  return Math.max(c.intervalMultiplier * intervalSec, c.minStaleSec);
}

/** Тик ёши (мс) `context.timestamp` дан; йўқ/ўқилмайди → null (иш бажарилади). */
function tickAgeMs(context, nowMs) {
  const ts = context && typeof context === 'object' ? context.timestamp : undefined;
  if (typeof ts !== 'string' || ts === '') return null;
  const t = Date.parse(ts);
  return Number.isFinite(t) ? nowMs - t : null;
}

/** `server_config/scheduler_guard` → меъёрланган созлама. Фақат аниқ `enabled: false` ўчиради. */
function normalizeConfig(raw) {
  const d = raw && typeof raw === 'object' ? raw : {};
  const raise = (v, floor, ceiling) => (typeof v === 'number' && Number.isFinite(v)
    ? Math.min(Math.max(v, floor), ceiling) : floor);
  return Object.freeze({
    enabled: d.enabled !== false,
    intervalMultiplier: raise(d.intervalMultiplier, DEFAULT_CONFIG.intervalMultiplier, CONFIG_CEILING.intervalMultiplier),
    minStaleSec: raise(d.minStaleSec, DEFAULT_CONFIG.minStaleSec, CONFIG_CEILING.minStaleSec),
  });
}

async function defaultLoadConfig() {
  // Кеч require: модул тестларда firebase-admin'сиз юкланади; ишлаш вақтида index.js initializeApp() қилган.
  // eslint-disable-next-line global-require
  const admin = require('firebase-admin');
  const snap = await admin.firestore().collection(CONFIG_DOC[0]).doc(CONFIG_DOC[1]).get();
  return snap.exists ? snap.data() : null;
}

function defaultLog(entry) {
  const line = JSON.stringify({ module: 'scheduler_guard', ...entry });
  if (entry && entry.severity === 'WARNING') console.warn(line);
  else console.log(line);
}

/** 1-авлод янги runtime'ларда K_SERVICE / FUNCTION_TARGET = функция номи (ҳар instance битта функция). */
function defaultFnName() {
  return process.env.K_SERVICE || process.env.FUNCTION_TARGET || process.env.FUNCTION_NAME || 'unknown';
}

/**
 * Қоровул нусхаси. Тестлар `loadConfig`, `now`, `log`, `fnName` ни алмаштиради; ишлаб чиқаришда модулнинг
 * умумий нусхаси (пастда) ишлатилади. Умумий ҳолат фақат созлама кэши (битта ҳужжат — ҳамма функцияга бир хил);
 * ўтказиш ҳисоблагичи ҳар `wrap` да алоҳида, builder ҳар `schedule` чақирувида ЯНГИ.
 */
function createSchedulerGuard(deps) {
  const d = deps || {};
  const loadConfig = d.loadConfig || defaultLoadConfig;
  const now = d.now || Date.now;
  const log = d.log || defaultLog;
  const fnName = d.fnName || defaultFnName;
  let cachedConfig = null;
  let cachedUntil = 0;

  async function currentConfig() {
    if (cachedConfig && now() < cachedUntil) return cachedConfig;
    let cfg;
    try {
      cfg = normalizeConfig(await loadConfig());
    } catch (e) {
      cfg = normalizeConfig(null); // ўқиб бўлмади → сукут (ЁҚИҚ)
      log({
        severity: 'WARNING', action: 'schedulerStaleGuardConfig', result: 'failed',
        errorCode: 'SCHEDULER_GUARD_CONFIG_READ_FAILED', fn: fnName(),
        message: String((e && e.message) || e).slice(0, 160),
      });
    }
    cachedConfig = cfg;
    cachedUntil = now() + CONFIG_TTL_MS;
    return cfg;
  }

  /** onRun handler'ини ўрайди. Тез бўлмаган жадвал → handler'нинг ЎЗИ (ўзгаришсиз). */
  function wrap(schedule, handler) {
    if (typeof handler !== 'function') throw new TypeError('scheduler_guard: onRun handler функция бўлиши керак');
    const intervalSec = guardedIntervalSec(schedule);
    if (intervalSec === null) return handler;
    const defaultLimitMs = staleAfterSec(intervalSec, DEFAULT_CONFIG) * 1000;
    const stats = { pending: 0, total: 0, oldestMs: 0, newestMs: 0, thresholdSec: 0, lastLogAt: 0 };

    const flush = () => {
      if (stats.pending === 0) return;
      log({
        action: 'schedulerStaleSkip', result: 'skipped', fn: fnName(), schedule, intervalSec,
        thresholdSec: stats.thresholdSec, skipped: stats.pending, totalSkipped: stats.total,
        oldestAgeSec: Math.round(stats.oldestMs / 1000), newestAgeSec: Math.round(stats.newestMs / 1000),
      });
      stats.pending = 0;
      stats.lastLogAt = now();
    };
    const recordSkip = (ageMs, thresholdSec) => {
      stats.oldestMs = stats.pending === 0 ? ageMs : Math.max(stats.oldestMs, ageMs);
      stats.newestMs = stats.pending === 0 ? ageMs : Math.min(stats.newestMs, ageMs);
      stats.pending += 1;
      stats.total += 1;
      stats.thresholdSec = thresholdSec;
      if (stats.total === 1 || stats.pending >= LOG_EVERY_SKIPS || now() - stats.lastLogAt >= LOG_EVERY_MS) flush();
    };

    return function staleTickGuard(...args) {
      const ageMs = tickAgeMs(args[0], now());
      if (ageMs === null || ageMs <= defaultLimitMs) {
        flush();
        return handler.apply(this, args);
      }
      return currentConfig().then((cfg) => {
        const thresholdSec = staleAfterSec(intervalSec, cfg);
        if (!cfg.enabled || ageMs <= thresholdSec * 1000) {
          flush();
          return handler.apply(this, args);
        }
        recordSkip(ageMs, thresholdSec);
        return null;
      });
    };
  }

  /**
   * `pubsub.schedule(schedule)` + қоровул. `.timeZone()` / `.retryConfig()` / `.onRun()` асл builder'га
   * узатилади; қайтган cloud function'га `__staleTickGuard` белгиси қўйилади.
   */
  function schedule(pubsub, scheduleStr) {
    if (!pubsub || typeof pubsub.schedule !== 'function') throw new TypeError('scheduler_guard: pubsub builder керак');
    let builder = pubsub.schedule(scheduleStr);
    const intervalSec = guardedIntervalSec(scheduleStr);
    const thin = Object.freeze({
      timeZone(tz) { builder = builder.timeZone(tz); return thin; },
      retryConfig(cfg) { builder = builder.retryConfig(cfg); return thin; },
      onRun(handler) {
        const cf = builder.onRun(wrap(scheduleStr, handler));
        if (cf && (typeof cf === 'function' || typeof cf === 'object')) {
          Object.defineProperty(cf, MARK, {
            value: Object.freeze({
              schedule: scheduleStr,
              guarded: intervalSec !== null,
              intervalSec,
              staleAfterSec: intervalSec === null ? null : staleAfterSec(intervalSec, DEFAULT_CONFIG),
            }),
            enumerable: false,
            configurable: true,
          });
        }
        return cf;
      },
    });
    return thin;
  }

  /** Pub/Sub builder'ни ўрайди: `.schedule()` қоровулдан ўтади, `.topic()` ўзгаришсиз. */
  function pubsub(ps) {
    return Object.freeze({
      schedule: (s) => schedule(ps, s),
      topic: (...a) => ps.topic(...a),
    });
  }

  return Object.freeze({ wrap, schedule, pubsub });
}

const shared = createSchedulerGuard();

module.exports = {
  CONFIG_DOC,
  CONFIG_TTL_MS,
  DEFAULT_CONFIG,
  LOG_EVERY_MS,
  LOG_EVERY_SKIPS,
  MARK,
  MAX_GUARDED_INTERVAL_SEC,
  createSchedulerGuard,
  guardedIntervalSec,
  normalizeConfig,
  scheduleIntervalSec,
  staleAfterSec,
  tickAgeMs,
  pubsub: shared.pubsub,
  schedule: shared.schedule,
  wrap: shared.wrap,
};
