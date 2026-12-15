'use strict';

/**
 * Функцияларнинг `maxInstances` чегаралари — ЯГОНА манба (эга 2026-12-06, «таклифингга розиман»).
 *
 * Сабаб: 2026-11-16…12-05 trigger чексиз цикли (кунига 18 млн гача чақирув). Ҳеч бир функцияда
 * maxInstances йўқ эди — цикл ёки навбат портлаши чексиз instance очиб пул ёқарди.
 *
 * Ишлатиш (ҳар чақирув ЯНГИ options объекти қайтаради; умумий/ўзгарувчан builder ЙЎҚ —
 * 4e17bb06 / f4b92f1f сабоғи: v1 `runWith` builder'ни ўзгартиради ва созлама бошқа функцияга юқади):
 *   v1:  functions.runWith(fnCaps.trigger()).firestore.document(…)
 *        functions.runWith(fnCaps.scheduler({ timeoutSeconds: 300 })).pubsub.schedule(…)
 *   v2:  onDocumentWritten(fnCaps.triggerV2({ document: '…', region: '…' }), handler)
 *
 * Қийматлар (functions/test/function_caps.test.js ҳар экспортни шу чегарага текширади):
 *   SCHEDULER  1  — жадвал (1-авлод, Cloud Scheduler → Pub/Sub). Ҳар тик ўзи ҳамма ишни қилади (sweeper);
 *                   устма-уст тиклар навбатда кутади (1-авлод event'лари «capacity бўлгунча сақланади» —
 *                   Google 1st gen max-instances ҳужжати). Орқада қолган тиклар (масалан тўлов тиклангандан
 *                   кейин) кетма-кет ўтади ёки кутиб ташланади — sweeper учун зарарсиз.
 *   TRIGGER    5  — 1-авлод Firestore trigger (concurrency 1). Портлашда event йўқолмайди, навбатда кутади.
 *   TRIGGER_V2 10 — 2-авлод енгил Firestore trigger (256 MiB, concurrency 1). `retry: false` билан 429 да
 *                   event қайта юборилиши UNKNOWN — шунинг учун кенгроқ (2-авлод сукути 100 эди).
 *   HEAVY_V2   3  — 2-авлод видео transcode (2–4 vCPU, 4 GiB, 540 с) — энг қиммат instance.
 *   HTTP       20 — оммавий onRequest (clipPage, shopPage, evStaticMap, Telegram webhook);
 *                   тўлса сўров 30 с кутиб 429 олади.
 * Callable'лар бу ерда ЙЎҚ (default codebase'да 479 та, чегарасиз): цикл манбаи эмас, фойдаланувчи
 * трафиги; чегара қўйиш алоҳида қарор (ҳар бир эълон қилиш жойини ўзгартириш керак).
 * Масштаб ўсса (1 млн user) — қийматлар шу ерда, мониторингга қараб оширилади.
 *
 * Иссиқ callable'лар (эга 2026-12-15, 3-тўлқин A3): 7 кунлик production логида энг кўп чақирилган бош экран
 * callable'лари `fnCaps.hotCallable(opts)` → `memory: '512MB'` (1-авлодда хотира билан CPU ҳам 2× — совуқ старт
 * ва иш тезроқ). maxInstances ҚЎШИЛМАЙДИ (юқоридаги callable қоидаси). minInstances'ли (доим уйғоқ) функцияга
 * ишлатилмайди — бўш турган instance нархи ҳам 2× бўлади (бу — алоҳида эга қарори).
 *   functions.runWith(fnCaps.hotCallable({ timeoutSeconds: 30 })).https.onCall(…)
 *
 * Тез жадваллар (оралиқ ≤ 15 дақ) эса `fnCaps.schedule(pubsub, schedule)` орқали эълон қилинади — эскирган
 * тик қоровули (эга 2026-12-06; scheduler_guard.js): тўлов/навбат тиқилишидан кейин эски тиклар ишламайди.
 *   functions.runWith(fnCaps.scheduler()).pubsub.schedule('every 1 minutes')        ← эски
 *   fnCaps.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 1 minutes') ← янги
 */

const schedulerGuard = require('./scheduler_guard');

const MAX_INSTANCES = Object.freeze({
  SCHEDULER: 1,
  TRIGGER: 5,
  TRIGGER_V2: 10,
  HEAVY_V2: 3,
  HTTP: 20,
  // эга 2026-12-15 Қ23 — истисно: агент цикли харажати. Фақат `assistantChat` (callable'лар сиёсатан чегарасиз;
  // бу ягона рухсат этилган истисно, function_caps.test.js рўйхати билан қулфланган).
  AI_AGENT_CALLABLE: 10,
});

/** Иссиқ callable хотираси (эга 2026-12-15): 256 MB (сукут) → 512 MB. */
const HOT_CALLABLE_MEMORY = '512MB';

/** Янги объект: `opts` (ўзгармайди) + `maxInstances`. Чегара доим шу модулдан — сайтдаги қиймат устидан ёзилади. */
function withCap(max) {
  return (opts) => ({ ...(opts || {}), maxInstances: max });
}

/** Янги объект: `opts` (ўзгармайди) + `memory: 512MB`. minInstances берилса — хато (бўш нарх 2×, эга қарори керак). */
function hotCallable(opts) {
  if (opts && Number(opts.minInstances) > 0) throw new Error('HOT_CALLABLE_WITH_MIN_INSTANCES');
  return { ...(opts || {}), memory: HOT_CALLABLE_MEMORY };
}

module.exports = {
  MAX_INSTANCES,
  HOT_CALLABLE_MEMORY,
  hotCallable,
  scheduler: withCap(MAX_INSTANCES.SCHEDULER),
  trigger: withCap(MAX_INSTANCES.TRIGGER),
  triggerV2: withCap(MAX_INSTANCES.TRIGGER_V2),
  heavyV2: withCap(MAX_INSTANCES.HEAVY_V2),
  http: withCap(MAX_INSTANCES.HTTP),
  /** эга 2026-12-15 Қ23 — истисно: агент цикли харажати (фақат assistantChat). */
  aiAgentCallable: withCap(MAX_INSTANCES.AI_AGENT_CALLABLE),
  /** Жадвал + эскирган тик қоровули: `fnCaps.schedule(builder.pubsub, 'every N minutes').onRun(…)`. */
  schedule: schedulerGuard.schedule,
};
