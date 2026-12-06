'use strict';

/**
 * demand codebase функцияларининг `maxInstances` чегаралари (эга 2026-12-06, «таклифингга розиман»).
 *
 * Бу codebase алоҳида пакет сифатида deploy бўлади (`functions/` га require қилолмайди) — шунинг учун
 * қийматлар `functions/function_caps.js` дан нусха. Мослик тести: functions_demand/test/function_caps.test.js
 * (SCHEDULER ва TRIGGER иккала codebase'да бир хил бўлиши шарт).
 *
 * Ҳамма demand функциялари `index.js` даги `fn` орқали эълон қилинади — чегара ўша ерда, марказда
 * қўйилади (ҳар чақирув ЯНГИ builder + ЯНГИ options; 4e17bb06 / f4b92f1f сабоғи).
 *   SCHEDULER 1  — жадвал тозаловчилари (ҳар тик ҳамма ишни ўзи қилади; устма-уст тик навбатда кутади).
 *   TRIGGER   5  — 1-авлод Firestore trigger (портлашда event навбатда кутади, йўқолмайди).
 *   CALLABLE  50 — фойдаланувчи callable'лари (30 кунда ≤ 6 с; 16 фаол қурилма) — трафикни бўғмайди,
 *                  фақат суиистеъмол/хато цикл пулини чегаралайди.
 */
const MAX_INSTANCES = Object.freeze({
  SCHEDULER: 1,
  TRIGGER: 5,
  CALLABLE: 50,
});

module.exports = { MAX_INSTANCES };
