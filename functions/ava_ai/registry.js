'use strict';
/**
 * AVA AI — асбоблар реестри (эга 2026-12-15; шартнома §5).
 *
 * `functions/ava_ai/tools/*.js` даги ҲАР файл автоматик юкланади (умумий index йўқ — қўшни агентлар ўз файлини
 * қўшади). Файл асбоб таърифлари МАССИВИНИ экспорт қилади (`{ tools: [...] }` ҳам қабул). Таъриф:
 *   { id, kind: read|quote|navigate|prepare|call|plan, level: 0-4, modules: [moduleId], stageMin: internal|pilot|public,
 *     description, parameters (JSON schema, type: object), handler: async (ctx, args) => ({ data, cards? }) }
 * Нотўғри таъриф ёки юкланмаган файл — ўтказиб юборилади + лог (бошқа функцияларнинг совуқ стартини йиқитмасин).
 * Юклаш кечиктирилган (lazy, биринчи агент сўровида): index.js 600+ функцияни бир файлдан юклайди, асбоблар фақат
 * агентга керак.
 *
 * Сўров учун саралаш: (1) асбоб `stageMin` ≤ фойдаланувчи аудиторияси (stage.js), (2) `modules` дан камида биттаси
 * фойдаланувчининг фаол туманида ОЧИҚ (fail-closed); `modules: []` — модулсиз асбоб (масалан ava.open).
 * Ҳар асбоб натижасини ўзи ҳам модул бўйича саралайди (`ctx.isModuleOpen`).
 */

const fs = require('fs');
const path = require('path');
const { toolVisibleFor } = require('./stage');

const TOOLS_DIR = path.join(__dirname, 'tools');
const KINDS = Object.freeze(['read', 'quote', 'navigate', 'prepare', 'call', 'plan']);
const STAGE_MINS = Object.freeze(['internal', 'pilot', 'public']);
const TOOL_ID_RE = /^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$/;
const MODULE_ID_RE = /^[a-z0-9_]{1,40}$/;

/** OpenAI функция номи `^[a-zA-Z0-9_-]{1,64}$` — нуқта мумкин эмас: `ava.open` → `ava__open`. */
function toolNameFor(id) {
  return String(id).replace(/\./g, '__');
}

/** Таъриф тўғрими. → null ёки хато коди. */
function validateToolDef(def) {
  if (!def || typeof def !== 'object') return 'NOT_OBJECT';
  if (typeof def.id !== 'string' || !TOOL_ID_RE.test(def.id)) return 'ID';
  if (toolNameFor(def.id).length > 64) return 'ID_TOO_LONG';
  if (!KINDS.includes(def.kind)) return 'KIND';
  if (!Number.isInteger(def.level) || def.level < 0 || def.level > 4) return 'LEVEL';
  if (!Array.isArray(def.modules) || !def.modules.every((m) => typeof m === 'string' && MODULE_ID_RE.test(m))) return 'MODULES';
  if (!STAGE_MINS.includes(def.stageMin)) return 'STAGE_MIN';
  if (typeof def.description !== 'string' || !def.description.trim() || def.description.length > 1024) return 'DESCRIPTION';
  if (!def.parameters || typeof def.parameters !== 'object' || def.parameters.type !== 'object') return 'PARAMETERS';
  if (typeof def.handler !== 'function') return 'HANDLER';
  return null;
}

function logRegistry(fields) {
  console.error(JSON.stringify({ module: 'assistant', action: 'aiToolRegistry', ...fields }));
}

/**
 * Папкадаги асбобларни юклаш. → { tools: [def], errors: [{file, id?, errorCode}] }. id такрорланса — биринчиси
 * (файл номи алифбо тартибида) қолади.
 */
function loadToolsFrom(dir) {
  const tools = [];
  const errors = [];
  const seen = new Set();
  let files = [];
  try {
    files = fs.readdirSync(dir).filter((f) => f.endsWith('.js')).sort();
  } catch (e) {
    errors.push({ file: '', errorCode: 'TOOLS_DIR_UNREADABLE' });
    return { tools, errors };
  }
  for (const file of files) {
    let exported;
    try {
      exported = require(path.join(dir, file));
    } catch (e) {
      errors.push({ file, errorCode: 'TOOL_FILE_LOAD_FAILED', message: String((e && e.message) || e).slice(0, 160) });
      continue;
    }
    const list = Array.isArray(exported) ? exported : (exported && Array.isArray(exported.tools) ? exported.tools : null);
    if (!list) {
      errors.push({ file, errorCode: 'TOOL_FILE_NO_ARRAY' });
      continue;
    }
    for (const def of list) {
      const err = validateToolDef(def);
      if (err) {
        errors.push({ file, id: def && typeof def.id === 'string' ? def.id.slice(0, 64) : null, errorCode: `TOOL_DEF_${err}` });
        continue;
      }
      if (seen.has(def.id)) {
        errors.push({ file, id: def.id, errorCode: 'TOOL_DUPLICATE_ID' });
        continue;
      }
      seen.add(def.id);
      tools.push(Object.freeze({ ...def, modules: Object.freeze([...def.modules]) }));
    }
  }
  return { tools, errors };
}

let cached = null;

/** Инстанс кэши (стандарт папка). */
function allTools() {
  if (!cached) {
    cached = loadToolsFrom(TOOLS_DIR);
    for (const e of cached.errors) logRegistry({ result: 'skipped', ...e });
  }
  return cached.tools;
}

/** Фақат тестлар учун. */
function resetCache() {
  cached = null;
}

/** Шу сўровга рухсат этилган асбоблар. */
function availableTools(tools, { audience, isModuleOpen }) {
  return (tools || []).filter((t) => {
    if (!toolVisibleFor(t, audience)) return false;
    if (!t.modules.length) return true;
    return t.modules.some((m) => typeof isModuleOpen === 'function' && isModuleOpen(m) === true);
  });
}

/** Responses API `tools` таърифлари + ном → асбоб харитаси. `strict: false` — қўшни схемалар strict шартига мос бўлмаслиги мумкин. */
function toOpenAiTools(tools) {
  const byName = new Map();
  const defs = [];
  for (const t of tools || []) {
    const name = toolNameFor(t.id);
    if (byName.has(name)) continue;
    byName.set(name, t);
    defs.push({
      type: 'function',
      name,
      description: t.description,
      parameters: t.parameters,
      strict: false,
    });
  }
  return { defs, byName };
}

module.exports = {
  TOOLS_DIR,
  KINDS,
  STAGE_MINS,
  toolNameFor,
  validateToolDef,
  loadToolsFrom,
  allTools,
  resetCache,
  availableTools,
  toOpenAiTools,
};
