'use strict';
/**
 * AVA AI воситаси `plan.compose` — БИТТА `plan` карточкаси (эга 2026-12-15). Янги коллекция ЙЎҚ: режа ҳолати хабардаги
 * карточкада (`cards[i].rows[j].state`, assistantCardResult). Эслатма / автоматик қадам ЙЎҚ (Қ15) — ҳар қадамни
 * фойдаланувчи ўзи босади.
 *
 * Қадам манбаи:
 *   - `tool_id` — шу ердаги рухсат этилган домен воситаси СЕРВЕРДА ишга туширилади ва унинг биринчи карточкасидаги
 *     амал/нишон олинади (нарх ва id — фақат сервер маълумотидан; модел амал ёки нарх ёза олмайди);
 *   - `target_id` + параметрлар — фақат шартнома нишонлари (contract.TARGETS), калитлар оқ рўйхатда, модули очиқ (FAIL-CLOSED);
 *   - иккаласи ҳам йўқ — матнли қадам (тугмасиз).
 */

const contract = require('../contract');
const C = require('../domain/common');
const { t } = require('../domain/texts');
const commerce = require('./commerce');

const MAX_STEPS = contract.LIMITS.maxRowsPerCard;
const MAX_TOOL_STEPS = 3;
/** Режа ичида рухсат этилган воситалар (фақат ўқиш/нарх; бекор қилиш ва бошқа L4 тайёрловчилар — йўқ). */
const PLAN_TOOLS = Object.freeze(['sm.search', 'wholesale.find', 'restaurant.find', 'intercity.drivers', 'holiday.basket_build']);
const TOOL_BY_ID = Object.freeze(Object.fromEntries(commerce.filter((d) => PLAN_TOOLS.includes(d.id)).map((d) => [d.id, d])));

function parseArgs(json) {
  if (typeof json !== 'string' || json.length > 2000) return null;
  try {
    const v = JSON.parse(json);
    return v && typeof v === 'object' && !Array.isArray(v) ? v : null;
  } catch (_) {
    return null;
  }
}

/** Воситанинг биринчи карточкасидан қатор учун амал/нишон/сумма. */
function stepFromCard(card) {
  if (!card) return {};
  const rows = Array.isArray(card.rows) ? card.rows : [];
  const first = rows[0] || {};
  return {
    action: card.action || first.action,
    target: card.target || first.target,
    amount: card.total && Number.isInteger(card.total.amount) ? card.total.amount : (Number.isInteger(first.amount) ? first.amount : undefined),
    subtitle: card.title,
    expiresAt: card.expiresAt,
  };
}

async function composePlan(ctx, args) {
  const lang = C.langOf(ctx.lang);
  const a = args || {};
  const steps = (Array.isArray(a.steps) ? a.steps : []).slice(0, MAX_STEPS);
  if (!steps.length) return { data: { ok: false, reason: 'steps_required' } };
  const rows = [];
  const out = [];
  let toolSteps = 0;
  let expiresAt = null;
  for (const [i, s] of steps.entries()) {
    const title = C.clip(s && s.title, 80);
    if (!title) { out.push({ step: i + 1, ok: false, reason: 'title_required' }); continue; }
    const row = { id: `s${i + 1}`, title };
    const info = { step: i + 1, title, ok: true, kind: 'text' };
    if (s.tool_id) {
      const def = TOOL_BY_ID[s.tool_id];
      const toolArgs = parseArgs(s.tool_args_json);
      if (!def || !toolArgs) { out.push({ ...info, ok: false, reason: 'tool_invalid' }); continue; }
      if (toolSteps >= MAX_TOOL_STEPS) { out.push({ ...info, ok: false, reason: 'too_many_tool_steps' }); continue; }
      toolSteps += 1;
      const open = (await Promise.all(def.modules.map((m) => C.aiModuleOpen(ctx, m)))).every(Boolean);
      if (!open) { out.push({ ...info, ok: false, reason: 'module_closed' }); continue; }
      let res;
      try {
        res = await def.handler(ctx, toolArgs);
      } catch (e) {
        C.logOf(ctx, { action: 'tool', tool: 'plan.compose', result: 'error', errorCode: 'STEP_TOOL_FAILED', step: i + 1, subTool: def.id });
        out.push({ ...info, ok: false, reason: 'tool_failed' });
        continue;
      }
      const st = stepFromCard(res && Array.isArray(res.cards) ? res.cards[0] : null);
      if (st.action) row.action = st.action;
      if (st.target) row.target = st.target;
      if (Number.isInteger(st.amount)) row.amount = st.amount;
      if (st.subtitle) row.subtitle = C.clip(st.subtitle, 80);
      if (Number.isFinite(st.expiresAt)) expiresAt = expiresAt == null ? st.expiresAt : Math.min(expiresAt, st.expiresAt);
      Object.assign(info, { kind: st.action ? 'action' : (st.target ? 'target' : 'text'), tool: def.id, toolOk: !!(res && res.data && res.data.ok), amount: Number.isInteger(st.amount) ? st.amount : null });
    } else if (s.target_id) {
      const tdef = contract.TARGETS[s.target_id];
      if (!tdef) { out.push({ ...info, ok: false, reason: 'target_unknown' }); continue; }
      const params = {};
      for (const p of (Array.isArray(s.target_params) ? s.target_params : [])) {
        if (p && typeof p.key === 'string') params[p.key] = typeof p.value === 'string' ? p.value : '';
      }
      let tg;
      try { tg = C.target(s.target_id, params); } catch (e) { out.push({ ...info, ok: false, reason: 'target_params_invalid' }); continue; }
      if (tdef.module && !(await C.aiModuleOpen(ctx, tdef.module))) { out.push({ ...info, ok: false, reason: 'module_closed' }); continue; }
      row.target = tg;
      info.kind = 'target';
      info.target = tg.id;
    }
    rows.push(row);
    out.push(info);
  }
  if (!rows.length) return { data: { ok: false, reason: 'no_valid_steps', steps: out } };
  const card = {
    id: 'plan',
    type: 'plan',
    module: null,
    title: C.clip(a.title, 80) || t(lang, 'plan_title'),
    rows,
    state: 'new',
  };
  if (expiresAt != null) card.expiresAt = expiresAt;
  C.logOf(ctx, { action: 'tool', tool: 'plan.compose', result: 'ok', uidHash: C.uidHash(C.canonOf(ctx)), steps: rows.length, toolSteps });
  return { data: { ok: true, steps: out }, cards: [card] };
}

module.exports = [
  {
    id: 'plan.compose',
    kind: 'plan',
    level: 4,
    modules: [],
    stageMin: 'public',
    description: 'Compose ONE step-by-step plan card (max 8 steps) for a multi-step goal (e.g. "birthday: basket, cake, taxi"). Each step is either a server tool run here (tool_id + tool_args_json, one of: ' + PLAN_TOOLS.join(', ') + ') whose card button becomes the step button, or an app screen (target_id + params), or plain text. No reminders or automatic steps; the user taps each step.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['title', 'steps'],
      properties: {
        title: { type: ['string', 'null'] },
        steps: {
          type: 'array',
          items: {
            type: 'object', additionalProperties: false, required: ['title', 'tool_id', 'tool_args_json', 'target_id', 'target_params'],
            properties: {
              title: { type: 'string', description: 'Short step text in the user\'s language.' },
              tool_id: { type: ['string', 'null'], enum: [...PLAN_TOOLS, null] },
              tool_args_json: { type: ['string', 'null'], description: 'JSON object with the tool arguments, or null.' },
              target_id: { type: ['string', 'null'], description: 'App screen id from the contract (e.g. "supermarket.home"), or null.' },
              target_params: {
                type: ['array', 'null'],
                items: { type: 'object', additionalProperties: false, required: ['key', 'value'], properties: { key: { type: 'string' }, value: { type: 'string' } } },
              },
            },
          },
        },
      },
    },
    handler: composePlan,
  },
];

Object.defineProperty(module.exports, '_test', { enumerable: false, value: { PLAN_TOOLS, stepFromCard, parseArgs, MAX_TOOL_STEPS } });
