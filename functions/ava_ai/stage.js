'use strict';
/**
 * AVA AI агенти — ёйиш босқичи (эга 2026-12-15, С9; шартнома §1, §5).
 *
 * `settings/assistant.agentStage` off | internal | pilot | public (йўқ/нотаниш → off) + `agentTesterIds`
 * (телефонлар) + `agentPilotDistrictIds` (туман id). `priceSearchStage` намунаси.
 *   off      — ҳеч ким (тестчи ҳам);
 *   internal — фақат тестчилар;
 *   pilot    — тестчилар + ПРОФИЛ тумани пилот рўйхатида бўлганлар;
 *   public   — ҳамма.
 * Пилот аъзолиги ПРОФИЛ туманидан (`users.districtId`, бўлмаса `service_areas/{serviceAreaId}.districtId`), тепадаги
 * фаол тумандан ЭМАС: фаол туманни фойдаланувчи ўзи танлайди (у фақат модул дарвозаси учун, шартнома §1).
 *
 * Асбоб `stageMin` (INFERRED, шартномада изоҳ йўқ — ҳисоботда): асбобнинг ўз ёйиш даражаси. Фойдаланувчи «аудитория»си:
 * тестчи → internal, пилот туман → pilot, қолган → public. Асбоб кўринади, агар аудитория имтиёзи ≥ stageMin:
 *   stageMin 'internal' → фақат тестчилар; 'pilot' → тестчилар + пилот; 'public' → агент ёқилган ҳамма.
 */

const { AGENT_STAGES } = require('./contract');

const ID_RE = /^[A-Za-z0-9_-]{1,64}$/;
const PRIVILEGE = Object.freeze({ public: 1, pilot: 2, internal: 3 });

/** settings/assistant → агент босқичи созламаси. [canonicalUid] — телефон → uid (index.js нусхаси). */
function normalizeAgentConfig(raw, canonicalUid) {
  const r = raw || {};
  const st = String(r.agentStage || '').trim().toLowerCase();
  const canon = typeof canonicalUid === 'function' ? canonicalUid : (v) => v;
  return {
    agentStage: AGENT_STAGES.includes(st) ? st : 'off',
    agentTesterIds: new Set(Array.isArray(r.agentTesterIds)
      ? r.agentTesterIds.map((p) => canon(String(p || '').replace(/\D/g, ''))).filter(Boolean)
      : []),
    agentPilotDistrictIds: new Set(Array.isArray(r.agentPilotDistrictIds)
      ? r.agentPilotDistrictIds.map((d) => String(d || '').trim()).filter((d) => ID_RE.test(d))
      : []),
  };
}

/**
 * Шу фойдаланувчига агент очиқми. → { enabled, stage (умумий босқич), audience: 'internal'|'pilot'|'public'|null }
 */
function agentAccess(agentCfg, uid, profileDistrictId) {
  const stage = agentCfg.agentStage;
  const tester = agentCfg.agentTesterIds.has(uid);
  const pilot = !!profileDistrictId && agentCfg.agentPilotDistrictIds.has(profileDistrictId);
  let enabled = false;
  if (stage === 'internal') enabled = tester;
  else if (stage === 'pilot') enabled = tester || pilot;
  else if (stage === 'public') enabled = true;
  let audience = null;
  if (enabled) audience = tester ? 'internal' : (pilot ? 'pilot' : 'public');
  return { enabled, stage, audience };
}

/** Асбоб шу аудиторияга кўринадими (юқоридаги жадвал). */
function toolVisibleFor(tool, audience) {
  const need = PRIVILEGE[tool && tool.stageMin];
  const have = PRIVILEGE[audience];
  return !!need && !!have && have >= need;
}

/**
 * Профил тумани: `users.districtId`; бўлмаса `service_areas/{serviceAreaId}.districtId` (1 ўқиш). Хато → ''.
 */
async function profileDistrictOf(db, userData) {
  const u = userData || {};
  const d = String(u.districtId || '').trim();
  if (ID_RE.test(d)) return d;
  const area = String(u.serviceAreaId || '').trim();
  if (!ID_RE.test(area)) return '';
  try {
    const snap = await db.collection('service_areas').doc(area).get();
    const v = String((snap.exists && (snap.data() || {}).districtId) || '').trim();
    return ID_RE.test(v) ? v : '';
  } catch (e) {
    console.warn(JSON.stringify({
      module: 'assistant', action: 'profileDistrictOf', result: 'error', errorCode: 'SERVICE_AREA_READ_FAILED',
    }));
    return '';
  }
}

module.exports = {
  PRIVILEGE,
  normalizeAgentConfig,
  agentAccess,
  toolVisibleFor,
  profileDistrictOf,
};
