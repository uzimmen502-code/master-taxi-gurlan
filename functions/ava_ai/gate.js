'use strict';
/**
 * AVA AI — модул дарвозаси, FAIL-CLOSED (эга 2026-12-15, Қ18; шартнома §5).
 *
 * `module_gate.moduleOpenFor` бошқа чақирувчилар учун FAIL-OPEN (CONFIG_MISSING / CONFIG_READ_FAILED → очиқ) —
 * у ЎЗГАРМАЙДИ (functions_demand'даги байтма-байт нусхаси ва паритет тести ҳам). AI йўли учун шу ўрам:
 * конфиг йўқ ёки ўқиб бўлмаса → модул ЁПИҚ.
 *
 * `openWhenUnset` — илова `kModulesOpenWhenUnset` (service_module_config.dart) нусхаси: созлама ҳеч қайси қатламда
 * бўлмаса очиқ ({'car_insurance'}). Бу fail-open эмас — илова билан бир хил маҳсулот қоидаси.
 * Ўқишлар: module_gate кэши (60 с) — биринчи чақирувда ≤3, кейингилари кэшдан; `users` қайта ўқилмайди (geo берилади).
 */

const moduleGate = require('../module_gate');

const FAIL_CLOSED_REASONS = new Set(['CONFIG_MISSING', 'CONFIG_READ_FAILED']);
const OPEN_WHEN_UNSET = new Set(['car_insurance']);

/** Битта модул, FAIL-CLOSED. → { open, status, reason } */
async function moduleOpenStrict(db, moduleId, uid, opts = {}) {
  const r = await moduleGate.moduleOpenFor(db, moduleId, uid, {
    ...opts,
    openWhenUnset: OPEN_WHEN_UNSET.has(moduleId),
  });
  if (FAIL_CLOSED_REASONS.has(r.reason)) return { open: false, status: r.status, reason: r.reason };
  return r;
}

/**
 * Бир нечта модул ҳолати (кетма-кет — биринчиси кэшни иситади). Конфиг хатоси биринчи модулда чиқса —
 * ҳаммаси ёпиқ (қолганини ўқимаймиз).
 * @returns {Promise<{open: Map<string, boolean>, failClosed: string|null}>}
 */
async function moduleOpenMap(db, uid, moduleIds, { geo, activeDistrictId, nowMs } = {}) {
  const open = new Map();
  const ids = [...new Set((moduleIds || []).filter((m) => typeof m === 'string' && m))];
  let failClosed = null;
  for (const id of ids) {
    if (failClosed) { open.set(id, false); continue; }
    let r;
    try {
      r = await moduleOpenStrict(db, id, uid, { geo, activeDistrictId, nowMs });
    } catch (e) {
      r = { open: false, reason: 'CONFIG_READ_FAILED' };
    }
    open.set(id, r.open === true);
    if (FAIL_CLOSED_REASONS.has(r.reason)) failClosed = r.reason;
  }
  if (failClosed) {
    console.warn(JSON.stringify({
      module: 'assistant', severity: 'WARNING', action: 'aiModuleGate', result: 'fail_closed', errorCode: failClosed,
    }));
  }
  return { open, failClosed };
}

module.exports = {
  FAIL_CLOSED_REASONS,
  OPEN_WHEN_UNSET,
  moduleOpenStrict,
  moduleOpenMap,
};
