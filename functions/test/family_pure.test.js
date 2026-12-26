/* eslint-disable no-console */
// S5 «AVA оилавий тармоғи» — оилавий хабарлар ва робот соф қоидалари (спец S5 §4, §6, §7, §9; эга §17а/§17б CONFIRMED).
//   node test/family_pure.test.js
// Қулф: собиқ турмуш ўртоғи томони (C17, эга §17а-3), level ўтиши, туғилган кун жадвали 7/3/1/0 · 3/0 · 1/0 · карточка,
// «муҳим», close/all/off, bdDayOf, маросим 3/1/0, таҳрир push синфи, олувчига хабар тури, mute vs cancel, 19:30 куни,
// созлама валидацияси.
'use strict';
const assert = require('assert');
const K = require('../tree_kinship');
const F = require('../family_config');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.message}`); }
};
const TZ = 5 * 3600000;
const at = (iso, hh, mm) => { const [y, m, d] = iso.split('-').map(Number); return Date.UTC(y, m - 1, d, hh, mm) - TZ; };

// ── Оила: E (ego) — собиқ хотини X (фарзанди C), X'нинг отаси XF ва онаси XM, X'нинг янги эри XH;
//    ҳозирги хотини W, W'нинг онаси WM; E'нинг отаси F, укаси B.
const NODES = [
  { i: 'F', g: 'male', c: '998900000010' },
  { i: 'E', g: 'male', f: 'F', s: 'W', pm: [{ spouseId: 'X', status: 'divorced' }], c: '998900000001' },
  { i: 'B', g: 'male', f: 'F', c: '998900000002' },
  { i: 'X', g: 'female', f: 'XF', m: 'XM', s: 'XH', pm: [{ spouseId: 'E', status: 'divorced' }], c: '998900000003' },
  { i: 'XF', g: 'male', c: '998900000004' },
  { i: 'XM', g: 'female', c: '998900000005' },
  { i: 'XH', g: 'male', s: 'X', c: '998900000006' },
  { i: 'C', g: 'male', f: 'E', m: 'X', c: '998900000007' },
  { i: 'W', g: 'female', m: 'WM', s: 'E', c: '998900000008' },
  { i: 'WM', g: 'female', c: '998900000009' },
];

check('EX1 собиқ хотин, унинг ота-онаси ва янги эри — истисно; умумий фарзанд, ҳозирги хотин ва унинг онаси — қолади', () => {
  const G = K.buildGraph(NODES, null);
  const ex = K.exSpouseSideIds(G, 'E');
  assert.deepStrictEqual([...ex].sort(), ['X', 'XF', 'XH', 'XM']);
});
check('EX2 собиқ никоҳ йўқ — бўш тўплам; номаълум ego — бўш', () => {
  const G = K.buildGraph(NODES, null);
  assert.strictEqual(K.exSpouseSideIds(G, 'B').size, 0);
  assert.strictEqual(K.exSpouseSideIds(G, 'NOPE').size, 0);
});
check('EX3 болаларнинг нигоҳидан онаси (X) ва бобо-бувиси истисно ЭМАС (уларнинг собиқ никоҳи йўқ)', () => {
  const G = K.buildGraph(NODES, null);
  assert.strictEqual(K.exSpouseSideIds(G, 'C').size, 0);
});

check('L1 levelOf: row.level устун; йўқ — min(degree,4); бузуқ — 4', () => {
  assert.strictEqual(F.levelOf({ level: 2, degree: 4 }), 2);
  assert.strictEqual(F.levelOf({ degree: 1 }), 1);
  assert.strictEqual(F.levelOf({ degree: 3 }), 3);
  assert.strictEqual(F.levelOf({ degree: 4 }), 4);
  assert.strictEqual(F.levelOf({ degree: 6 }), 4);
  assert.strictEqual(F.levelOf({}), 4);
  assert.strictEqual(F.levelOf({ level: 9, degree: 2 }), 2);
});

const cfg = F.normalizeSettings(null);
const user = (o) => F.normalizeUserSettings(o || null);
const bd = (level, daysLeft, u, extra) => F.birthdayDecision({ level, daysLeft, cfg: extra || cfg, user: user(u), pinned: false });
check('BD1 1-даража: 7/3/1/0 push; 2,5,6,8 — йўқ (чегара)', () => {
  for (const d of [7, 3, 1, 0]) assert.deepStrictEqual(bd(1, d), { level: 1, push: true }, `d=${d}`);
  for (const d of [2, 4, 5, 6, 8]) assert.strictEqual(bd(1, d), null, `d=${d}`);
});
check('BD2 2-даража: 3/0; 3-даража: 1/0; бошқа кунлар — йўқ', () => {
  assert.deepStrictEqual(bd(2, 3), { level: 2, push: true });
  assert.deepStrictEqual(bd(2, 0), { level: 2, push: true });
  for (const d of [7, 1, 2]) assert.strictEqual(bd(2, d), null);
  assert.deepStrictEqual(bd(3, 1), { level: 3, push: true });
  assert.deepStrictEqual(bd(3, 0), { level: 3, push: true });
  for (const d of [7, 3, 2]) assert.strictEqual(bd(3, d), null);
});
check('BD3 4-даража: фақат ўша куни карточка, push ЙЎҚ; bdMode all ёки level4Push → D0 push', () => {
  assert.deepStrictEqual(bd(4, 0), { level: 4, push: false });
  assert.strictEqual(bd(4, 1), null);
  assert.deepStrictEqual(bd(4, 0, { bdMode: 'all' }), { level: 4, push: true });
  assert.deepStrictEqual(bd(4, 0, null, { ...cfg, level4Push: true }), { level: 4, push: true });
});
check('BD4 «муҳим» (pinned) — 4-даражадаги ҳам 1-даража жадвали', () => {
  assert.deepStrictEqual(F.birthdayDecision({ level: 4, pinned: true, daysLeft: 7, cfg, user: user() }), { level: 1, push: true });
});
check('BD5 close: 3-даража push йўқ (карточка қолади), 2-даража push; off: push йўқ, карточка қолади', () => {
  assert.deepStrictEqual(bd(3, 1, { bdMode: 'close' }), { level: 3, push: false });
  assert.deepStrictEqual(bd(2, 3, { bdMode: 'close' }), { level: 2, push: true });
  assert.deepStrictEqual(bd(1, 7, { bdMode: 'off' }), { level: 1, push: false });
});
check('BD6 bdDayOf:false — D0 push йўқ, D3 push бор', () => {
  assert.deepStrictEqual(bd(1, 0, { bdDayOf: false }), { level: 1, push: false });
  assert.deepStrictEqual(bd(1, 3, { bdDayOf: false }), { level: 1, push: true });
});
check('CR1 маросим 3/1/0 ҳамма олувчига; 2 ва 4 — йўқ; ceremonyMode off — йўқ', () => {
  for (const d of [3, 1, 0]) assert.deepStrictEqual(F.ceremonyDecision({ daysLeft: d, cfg, user: user() }), { push: true });
  for (const d of [2, 4, 7]) assert.strictEqual(F.ceremonyDecision({ daysLeft: d, cfg, user: user() }), null);
  assert.strictEqual(F.ceremonyDecision({ daysLeft: 1, cfg, user: user({ ceremonyMode: 'off' }) }), null);
});
check('CR2 remindOf: тўй/таъзия санали — ҳа; санасиз — йўқ; album — ҳеч қачон; birth/other санали — ҳа', () => {
  assert.strictEqual(F.remindOf('wedding', true), true);
  assert.strictEqual(F.remindOf('condolence', true), true);
  assert.strictEqual(F.remindOf('wedding', false), false);
  assert.strictEqual(F.remindOf('album', true), false);
  assert.strictEqual(F.remindOf('birth', true), true);
  assert.strictEqual(F.remindOf('other', false), false);
  assert.ok(F.CALM_TYPES.has('condolence') && !F.CALM_TYPES.has('wedding'));
});
check('ED1 таҳрир синфи: сана/вақт/манзил → normal; сарлавҳа/матн/муқова → none', () => {
  assert.strictEqual(F.editPushClass([{ field: 'eventAt' }]), 'normal');
  assert.strictEqual(F.editPushClass([{ field: 'place' }, { field: 'title' }]), 'normal');
  assert.strictEqual(F.editPushClass([{ field: 'timeKnown' }]), 'normal');
  assert.strictEqual(F.editPushClass([{ field: 'title' }, { field: 'text' }, { field: 'coverPath' }]), 'none');
  assert.strictEqual(F.editPushClass([]), 'none');
});
check('NK1 олувчига хабар тури: notifiedV 0 + update → new; cancel + 0 → юборилмайди', () => {
  assert.strictEqual(F.notifyKindFor('new', 0), 'new');
  assert.strictEqual(F.notifyKindFor('recipients_add', 0), 'new');
  assert.strictEqual(F.notifyKindFor('update', 0), 'new');
  assert.strictEqual(F.notifyKindFor('update', 1), 'changed');
  assert.strictEqual(F.notifyKindFor('cancel', 2), 'cancelled');
  assert.strictEqual(F.notifyKindFor('cancel', 0), null);
});
check('MU1 mute: msgPush:false → new/changed push йўқ, cancelled — барибир push', () => {
  assert.strictEqual(F.pushAllowed('new', { msgPush: false }), false);
  assert.strictEqual(F.pushAllowed('changed', { msgPush: false }), false);
  assert.strictEqual(F.pushAllowed('cancelled', { msgPush: false }), true);
  assert.strictEqual(F.pushAllowed('new', null), true);
});
check('SU1 тасдиқ хулосаси: 19:29 — бугун, 19:30 ва 23:59 — эрта; ойна 19:30…21:59', () => {
  assert.strictEqual(F.summaryDayFor(at('2026-12-24', 19, 29), cfg), '2026-12-24');
  assert.strictEqual(F.summaryDayFor(at('2026-12-24', 19, 30), cfg), '2026-12-25');
  assert.strictEqual(F.summaryDayFor(at('2026-12-31', 23, 59), cfg), '2027-01-01');
  assert.strictEqual(F.inSummaryWindow(at('2026-12-24', 19, 29), cfg), false);
  assert.strictEqual(F.inSummaryWindow(at('2026-12-24', 19, 30), cfg), true);
  assert.strictEqual(F.inSummaryWindow(at('2026-12-24', 22, 0), cfg), false);
});
check('RW1 робот push ойнаси 09:00…11:59 (pushHour 9)', () => {
  assert.strictEqual(F.inRobotPushWindow(at('2026-12-24', 8, 59), cfg), false);
  assert.strictEqual(F.inRobotPushWindow(at('2026-12-24', 9, 0), cfg), true);
  assert.strictEqual(F.inRobotPushWindow(at('2026-12-24', 11, 59), cfg), true);
  assert.strictEqual(F.inRobotPushWindow(at('2026-12-24', 12, 0), cfg), false);
});
check('ST1 созлама: ҳужжат йўқ = ҳамма OFF, сукут жадвали; бизнес-лимит (msgPerDay/maxRecipients) калити рад', () => {
  assert.deepStrictEqual(cfg.stages, { messages: 'off', albums: 'off', robotBirthdays: 'off', robotCeremonies: 'off' });
  assert.deepStrictEqual(cfg.levelOffsets, { 1: [7, 3, 1, 0], 2: [3, 0], 3: [1, 0], 4: [0] });
  assert.deepStrictEqual(cfg.limits, { photosPerMessage: 300, photosPerPerson: 50, messagesPerDayMax: 50 }); // §17в — 50
  const base = { stages: { messages: 'public', albums: 'pilot', robotBirthdays: 'internal', robotCeremonies: 'off' }, internalPhones: ['998900000001'], pilotDistrictIds: ['gurlan'] };
  assert.strictEqual(F.validateSettings(base).ok, true);
  assert.strictEqual(F.validateSettings({ ...base, limits: { msgPerDay: 10 } }).ok, false);
  // §17в (эга 2026-12-25): кунлик янги хабар чегараси — 1…1000, ихтиёрий (йўқ = 50).
  const lim = (m) => ({ ...base, limits: { photosPerMessage: 300, photosPerPerson: 50, ...(m === undefined ? {} : { messagesPerDayMax: m }) } });
  assert.strictEqual(F.validateSettings(lim(undefined)).ok, true);
  assert.strictEqual(F.validateSettings(lim(1)).ok, true);
  assert.strictEqual(F.validateSettings(lim(1000)).ok, true);
  assert.strictEqual(F.validateSettings(lim(0)).ok, false);
  assert.strictEqual(F.validateSettings(lim(1001)).ok, false);
  assert.strictEqual(F.validateSettings(lim(2.5)).ok, false);
  assert.strictEqual(F.normalizeSettings(lim(7)).limits.messagesPerDayMax, 7);
  assert.strictEqual(F.normalizeSettings(lim(0)).limits.messagesPerDayMax, 50);
  assert.ok(F.ERRORS.FAMILY_MSG_DAILY_LIMIT && F.messagesOf('FAMILY_MSG_DAILY_LIMIT').ru.length > 10);
  assert.strictEqual(F.validateSettings({ ...base, maxRecipients: 1000 }).ok, false);
  assert.strictEqual(F.validateSettings({ ...base, stages: { ...base.stages, messages: 'on' } }).ok, false);
  assert.strictEqual(F.validateSettings({ ...base, levelOffsets: { 1: [7, 7], 2: [3], 3: [1], 4: [0] } }).ok, false);
  assert.strictEqual(F.validateSettings({ ...base, pushHour: 12 }).ok, false);
});
check('ST2 stageAllows: internal — рўйхат; pilot — туман; public — ҳамма; off — ҳеч ким', () => {
  const c = F.normalizeSettings({ stages: { messages: 'internal', albums: 'pilot', robotBirthdays: 'public' }, internalPhones: ['998900000001'], pilotDistrictIds: ['gurlan'] });
  assert.strictEqual(F.stageAllows(c, 'messages', '998900000001', ''), true);
  assert.strictEqual(F.stageAllows(c, 'messages', '998900000002', 'gurlan'), false);
  assert.strictEqual(F.stageAllows(c, 'albums', '998900000002', 'gurlan'), true);
  assert.strictEqual(F.stageAllows(c, 'albums', '998900000002', 'urganch'), false);
  assert.strictEqual(F.stageAllows(c, 'robotBirthdays', '998900000002', ''), true);
  assert.strictEqual(F.stageAllows(c, 'robotCeremonies', '998900000001', ''), false);
});
check('US1 фойдаланувчи созламаси: номаълум калит/қиймат рад; pinned ≤ 50', () => {
  assert.strictEqual(F.validateUserPatch({ bdMode: 'close' }).ok, true);
  assert.strictEqual(F.validateUserPatch({ bdMode: 'never' }).ok, false);
  assert.strictEqual(F.validateUserPatch({ foo: 1 }).ok, false);
  assert.strictEqual(F.validateUserPatch({}).ok, false);
  assert.strictEqual(F.validateUserPatch({ pinnedNodeIds: Array.from({ length: 51 }, (_, i) => `n${i}`) }).ok, false);
  assert.deepStrictEqual(F.normalizeUserSettings(null), { bdMode: 'auto', bdDayOf: true, ceremonyMode: 'auto', msgPush: true, pinnedNodeIds: [] });
});
check('US2 setFamilySettings калити: илова `patch`, сервер `settings` — иккаласи қабул (эски ва янги иловалар)', () => {
  // Симптом: илова {patch} юборади, сервер data.settings ўқирди → ҳар доим FAMILY_SETTINGS_INVALID.
  assert.deepStrictEqual(F.userPatchInput({ patch: { msgPush: false } }), { msgPush: false });
  assert.deepStrictEqual(F.userPatchInput({ settings: { msgPush: false } }), { msgPush: false });
  assert.deepStrictEqual(F.userPatchInput({ settings: null, patch: { msgPush: false } }), { msgPush: false });
  assert.strictEqual(F.validateUserPatch(F.userPatchInput({ patch: { msgPush: false } })).ok, true);
  assert.strictEqual(F.validateUserPatch(F.userPatchInput({ patch: { msgPush: false } })).patch.msgPush, false);
  assert.strictEqual(F.validateUserPatch(F.userPatchInput({})).ok, false);
  assert.strictEqual(F.validateUserPatch(F.userPatchInput(null)).ok, false);
  assert.strictEqual(F.validateUserPatch(F.userPatchInput({ settings: 'x' })).ok, false);
  assert.strictEqual(F.validateUserPatch(F.userPatchInput({ patch: 'x' })).ok, false);
});
check('ER1 ҳамма хато кодида 3 тил бўш эмас', () => {
  for (const [k, v] of Object.entries(F.ERRORS)) {
    assert.ok(v[1] && v[2] && v[3], k);
    assert.notStrictEqual(v[1], v[2], `${k} uz_Latn = uz_Cyrl`);
  }
});

const passed = results.filter(Boolean).length;
console.log(`\n${passed}/${results.length} passed`);
process.exit(passed === results.length ? 0 : 1);
