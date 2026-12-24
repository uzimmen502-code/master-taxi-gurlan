/* eslint-disable no-console */
// AVA оилавий тармоғи — қариндошлик ядроси (S1 §5, §6, §16 T-K1..T-K4). Соф тест (эмулятор керак эмас):
//   node test/tree_kinship_pure.test.js
// Олтин векторлар: test/fixtures/tree_kinship_golden.v1.json (кутилган натижалар spec бўйича қўлда чиқарилган).
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const K = require('../tree_kinship');
const TABLE = require('../tree_kinship_codes.json');
const GOLD = require('./fixtures/tree_kinship_golden.v1.json');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.message}`); }
};

// ---------- ёрдамчилар ----------
const DAY = 86400000;
const TZ = 5 * 3600000; // Тошкент (UTC+5) — сервер `birthDate` ярим туни
const tashkentMs = (iso) => { const [y, m, d] = iso.split('-').map(Number); return Date.UTC(y, m - 1, d) - TZ; };
const withOptions = (o) => (o ? { ...TABLE, options: { ...TABLE.options, ...o } } : TABLE);
const famNodes = (fam) => GOLD.families[fam].nodes;
const famRedirects = (fam) => GOLD.families[fam].redirects || {};
const graphOf = (fam, options, nodes) => K.buildGraph(nodes || famNodes(fam), famRedirects(fam), { table: withOptions(options) });
const rowStr = (r) => {
  let s = `${r.code} ${r.side} ${r.group} ${r.degree}`;
  if (r.alt && r.alt.length) s += ` alt=${r.alt.join(',')}`;
  if (r.half) s += ` half=${r.half}`;
  if (r.order) s += ` order=${r.order}`;
  if (r.pairId) s += ` pair=${r.pairId}`;
  if (r.alsoMother) s += ' alsoMother';
  return s;
};
const serial = (rows) => JSON.stringify([...rows.entries()]);
function mulberry32(a) {
  return function rnd() {
    a |= 0; a = (a + 0x6D2B79F5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
const shuffled = (arr, seed) => {
  const rnd = mulberry32(seed);
  const a = arr.map((x) => JSON.parse(JSON.stringify(x)));
  for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(rnd() * (i + 1)); [a[i], a[j]] = [a[j], a[i]]; }
  return a;
};
// Firestore Timestamp'га ўхшаш (Admin SDK: toMillis(), _seconds) — соф ядро I/O'сиз ўқий олиши керак.
const fakeTs = (ms) => ({ _seconds: Math.floor(ms / 1000), _nanoseconds: 0, toMillis: () => ms });
// Ихчам қатор (§4.3) → тўлиқ `tree_persons` ҳужжати (index.js майдон номлари).
function toFullDoc(n) {
  const d = { id: n.i, fullName: n.n || '', gender: n.g || '', fatherId: n.f || null, motherId: n.m || null, spouseId: n.s || null };
  if (n.b != null) d.birthDate = fakeTs(typeof n.b === 'string' ? tashkentMs(n.b) : n.b);
  if (n.by != null) d.birthYear = n.by;
  if (n.pm) d.pastMarriages = n.pm.map(([spouseId, status, endMs]) => ({ spouseId, status, endDate: endMs == null ? null : fakeTs(endMs) }));
  if (n.o) d.olderThanIds = n.o;
  if (n.y) d.youngerThanIds = n.y;
  if (n.d) d.isDeceased = true;
  if (n.p) d.isPlaceholder = true;
  if (n.c) d.claimedBy = n.c;
  return d;
}
const allEgos = (fam) => famNodes(fam).map((n) => n.i);
const FAMS = Object.keys(GOLD.families);

// ---------- T-K0 жадвал ----------
check('T-K0 жадвал: codesV=2 (12-24 younger_brother_wife), ENGINE_V=1, ҳар код томон/гуруҳ/даража тўғри ва гуруҳ рўйхатида; golden сарлавҳаси мос', () => {
  assert.strictEqual(K.ENGINE_V, 1);
  assert.strictEqual(TABLE.codesV, 2);
  assert.strictEqual(GOLD.engineV, K.ENGINE_V);
  assert.strictEqual(GOLD.codesV, TABLE.codesV);
  const v = K.validateTable(TABLE);
  assert.deepStrictEqual(v.errors, []);
  assert.strictEqual(v.ok, true);
  assert.deepStrictEqual(TABLE.sides, ['close', 'father', 'mother', 'spouse', 'other']);
  for (const [code, c] of Object.entries(TABLE.codes)) {
    assert.ok(typeof c.uz_Cyrl === 'string' && c.uz_Cyrl.length > 1, `${code} ёрлиқ`);
    assert.ok(/[А-Яа-яЎўҚқҒғҲҳ]/.test(c.uz_Cyrl), `${code} ёрлиқ кирилл`);
    assert.ok([0, 1, 2, 3, 4].includes(c.degree), `${code} даража`);
  }
  // K8 + spec §6 жадвали (асосий нуқталар)
  const deg = (c) => TABLE.codes[c].degree;
  assert.deepStrictEqual(['father', 'wife', 'son'].map(deg), [1, 1, 1]);
  assert.deepStrictEqual(['elder_brother', 'grandfather', 'grandson'].map(deg), [2, 2, 2]);
  assert.deepStrictEqual(['paternal_uncle', 'maternal_aunt', 'nephew', 'father_in_law', 'daughter_in_law', 'brother_wife', 'spouse_elder_brother'].map(deg), [3, 3, 3, 3, 3, 3, 3]);
  assert.deepStrictEqual(['stepfather', 'ex_wife', 'great_grandchild', 'paternal_uncle_child', 'co_parent_in_law', 'relative', 'unlinked'].map(deg), [4, 4, 4, 4, 4, 4, 4]);
  // Q2/Q3 сукутлари маълумот сифатида
  assert.strictEqual(TABLE.codes.brother_wife.group, 'children_in_law');
  assert.strictEqual(TABLE.codes.younger_brother_wife.group, 'children_in_law');
  assert.strictEqual(TABLE.codes.younger_brother_wife.degree, TABLE.codes.brother_wife.degree);
  // Эга 12-24 тузатиши: «Келин» битта ёрлиқ — ўғилнинг хотини ва уканинг хотини (код ва даража алоҳида).
  assert.strictEqual(TABLE.codes.younger_brother_wife.uz_Cyrl, TABLE.codes.daughter_in_law.uz_Cyrl);
  assert.strictEqual(TABLE.codes.younger_brother_wife.uz_Cyrl, 'Келин');
  assert.strictEqual(TABLE.codes.grandmother.side, 'line');
  assert.strictEqual(TABLE.codes.ex_spouse.side, 'close');
  assert.strictEqual(TABLE.codes.co_parent_in_law.side, 'other');
  assert.deepStrictEqual(TABLE.options, { bloodFirst: true, lateSpouseKinStays: true, exSpouseKinAsSpouseSide: false, inferGenderFromParentRole: false });
});

check('T-K0 жадвал валидатори бузуқ жадвални рад этади (номаълум томон, гуруҳ рўйхатда йўқ, даража, codesV, номаълум байроқ)', () => {
  const bad = (mut) => { const t = JSON.parse(JSON.stringify(TABLE)); mut(t); return K.validateTable(t); };
  assert.strictEqual(bad((t) => { t.codesV = '1'; }).ok, false);
  assert.strictEqual(bad((t) => { t.codes.father.side = 'nowhere'; }).ok, false);
  assert.strictEqual(bad((t) => { t.codes.father.group = 'amaki'; }).ok, false);
  assert.strictEqual(bad((t) => { t.codes.father.degree = 5; }).ok, false);
  assert.strictEqual(bad((t) => { delete t.codes.unlinked; }).ok, false, 'ядро чиқарадиган код жадвалда бўлиши шарт');
  assert.strictEqual(bad((t) => { t.options.evil = true; }).ok, false);
  assert.strictEqual(bad((t) => { t.codes.blood_relative.closeGroup = 'far'; }).ok, false);
  assert.strictEqual(bad((t) => { t.codes.wife.side = 'line'; t.codes.wife.group = 'far'; }).ok, false, "'line' фақат қон кодида");
  assert.strictEqual(bad((t) => { t.codes.son.side = 'partner'; t.codes.son.group = 'partner'; }).ok, false, "'partner' фақат pairId кодида");
  assert.strictEqual(bad((t) => { t.codes.self.degree = 1; }).ok, false);
  assert.throws(() => K.buildGraph([], {}, { table: JSON.parse(JSON.stringify({ ...TABLE, codesV: 0 })) }), /TREE_KINSHIP_TABLE_INVALID/);
});

check('T-K0 ядро соф: фақат жадвал JSON талаб қилинади; вақт/тасодиф/лог/I-O йўқ', () => {
  const src = fs.readFileSync(path.join(__dirname, '..', 'tree_kinship.js'), 'utf8');
  const reqs = [...src.matchAll(/require\(([^)]*)\)/g)].map((m) => m[1].trim());
  assert.deepStrictEqual(reqs, ["'./tree_kinship_codes.json'"]);
  for (const bad of ['Date.now(', 'new Date()', 'Math.random(', 'console.', 'process.', 'firebase', 'admin.']) {
    assert.ok(!src.includes(bad), `манбада ${bad}`);
  }
});

// ---------- Олтин векторлар: kinshipFrom ----------
for (const v of GOLD.kinship) {
  check(`${v.case} [${v.family}/${v.ego}${v.options ? ` ${JSON.stringify(v.options)}` : ''}]`, () => {
    const G = graphOf(v.family, v.options);
    const rows = K.kinshipFrom(G, v.ego);
    const got = {};
    for (const id of Object.keys(v.rows)) got[id] = rows.has(id) ? rowStr(rows.get(id)) : '(йўқ)';
    assert.deepStrictEqual(got, v.rows);
    if (v.exact) assert.deepStrictEqual([...rows.keys()].sort(), Object.keys(v.rows).sort());
  });
}

check('T-K3 оила статистикаси (лог учун; PII йўқ — фақат сонлар)', () => {
  for (const fam of FAMS) {
    const want = GOLD.families[fam].stats;
    if (!want) continue;
    const G = graphOf(fam);
    for (const [k, n] of Object.entries(want)) assert.strictEqual(G.stats[k], n, `${fam}.${k}`);
    for (const val of Object.values(G.stats)) assert.strictEqual(typeof val, 'number');
  }
});

// ---------- Инвариантлар (ҳамма оила × ҳамма ego × байроқ вариантлари) ----------
const VARIANTS = [null, { bloodFirst: false }, { lateSpouseKinStays: false }, { exSpouseKinAsSpouseSide: true }, { inferGenderFromParentRole: true }];
check('T-K2 инвариантлар: ҳар тугун бир марта, ego — self, код/томон/гуруҳ жадвалда, даража ≤ код даражаси, alt ≤ 2, pairId шериги', () => {
  let rowsChecked = 0;
  for (const variant of VARIANTS) {
    const table = withOptions(variant);
    for (const fam of FAMS) {
      const G = graphOf(fam, variant);
      for (const ego of allEgos(fam)) {
        const egoId = K.resolveId(G, ego);
        if (!egoId) continue; // эскирган (redirect қилинган) тугун
        const rows = K.kinshipFrom(G, ego);
        assert.strictEqual(rows.size, G.nodes.size, `${fam}/${ego} ҳар тугун бир марта`);
        assert.strictEqual(rows.get(egoId).code, 'self');
        assert.strictEqual(rows.get(egoId).degree, 0);
        for (const [id, r] of rows) {
          rowsChecked += 1;
          const where = `${fam}/${ego}→${id} ${rowStr(r)} ${JSON.stringify(variant)}`;
          assert.strictEqual(r.id, id, where);
          assert.ok(table.codes[r.code], `код ${where}`);
          assert.ok(table.sides.includes(r.side), `томон ${where}`);
          assert.ok(table.groups[r.side].includes(r.group), `гуруҳ ${where}`);
          assert.ok(r.degree <= table.codes[r.code].degree, `даража ${where}`);
          if (id !== egoId) assert.ok(r.degree >= 1, where);
          if (r.alt) {
            assert.ok(r.alt.length >= 1 && r.alt.length <= 2, where);
            assert.strictEqual(new Set(r.alt).size, r.alt.length, where);
            for (const a of r.alt) { assert.ok(table.codes[a], where); assert.notStrictEqual(a, r.code, where); }
          }
          if (r.pairId) {
            const p = rows.get(r.pairId);
            assert.ok(p, `шерик ${where}`);
            assert.strictEqual(r.side, p.side, `шерик томони ${where}`);
            assert.strictEqual(r.group, p.group, `шерик гуруҳи ${where}`);
          }
          if (r.alsoMother) assert.strictEqual(r.side, 'father', where);
          if (r.order) assert.ok(['elder', 'younger'].includes(r.order), where);
          if (r.half) assert.ok(['paternal', 'maternal'].includes(r.half), where);
        }
      }
    }
  }
  assert.ok(rowsChecked > 5000, `текширилган қаторлар: ${rowsChecked}`);
});

check('T-K4 даража симметрияси (§6): ҳар жуфт A→B даражаси = B→A (ҳамма оилалар, сукут ва ҳар бир байроқ варианти)', () => {
  let pairs = 0;
  for (const variant of VARIANTS) {
    for (const fam of FAMS) {
      const G = graphOf(fam, variant);
      const ids = [...G.nodes.keys()];
      const deg = new Map(ids.map((id) => [id, K.kinshipFrom(G, id)]));
      for (const a of ids) {
        for (const b of ids) {
          if (a >= b) continue;
          const ab = deg.get(a).get(b);
          const ba = deg.get(b).get(a);
          assert.strictEqual(ab.degree, ba.degree, `${fam} ${JSON.stringify(variant)}: ${a}→${b} ${rowStr(ab)} | ${b}→${a} ${rowStr(ba)}`);
          pairs += 1;
        }
      }
    }
  }
  assert.ok(pairs > 15000, `жуфтлар: ${pairs}`);
});

check('T-K3 кириш: бир id икки марта — кириш тартибига боғлиқ эмас (янги updatedAt); Map ҳам қабул қилинади', () => {
  const a = { i: 'X', g: 'male', f: 'P', u: 100 };
  const b = { i: 'X', g: 'female', f: 'P', u: 200 };
  const P = { i: 'P', g: 'male' };
  const G1 = K.buildGraph([P, a, b], null);
  const G2 = K.buildGraph([b, P, a], null);
  assert.strictEqual(G1.nodes.get('X').gender, 'female');
  assert.strictEqual(G2.nodes.get('X').gender, 'female');
  assert.strictEqual(G1.stats.duplicates, 1);
  const G3 = K.buildGraph(new Map([['P', P], ['X', b]]), null);
  assert.strictEqual(serial(K.kinshipFrom(G3, 'P')), serial(K.kinshipFrom(G1, 'P')));
  assert.throws(() => K.kinshipFrom({ nodes: new Map() }, 'P'), /TREE_KINSHIP_GRAPH_REQUIRED/);
});

check('T-K4 directRelation: эскирган (redirect қилинган) нусха рўйхатда бўлса ҳам тартибга боғлиқ эмас', () => {
  const I = { i: 'I', f: 'oldX' };
  const stale = { i: 'oldX', g: 'female' };
  const X = { i: 'X', g: 'male' };
  const red = { oldX: 'X' };
  assert.strictEqual(K.directRelation([I, stale, X], 'I', 'X', red), 'father');
  assert.strictEqual(K.directRelation([stale, X, I], 'I', 'oldX', red), 'father', 'эски id билан сўралса ҳам — жорий тугун');
  const kid = { i: 'K', g: 'male', f: 'oldX' };
  assert.strictEqual(K.directRelation([X, kid, stale], 'X', 'K', red), 'son');
  assert.strictEqual(K.directRelation([{ i: 'I', f: 'I' }, { i: 'X', f: 'I', g: 'male' }], 'I', 'X'), 'son', 'ўзига ота ташланади');
});

check('T-K3 детерминизм: кириш тартиби аралаштирилса ҳам натижа (Map тартиби билан) бир хил', () => {
  for (const fam of FAMS) {
    const base = graphOf(fam);
    for (let seed = 1; seed <= 3; seed++) {
      const G2 = graphOf(fam, null, shuffled(famNodes(fam), seed * 7919));
      for (const ego of allEgos(fam).slice(0, 12)) {
        assert.strictEqual(serial(K.kinshipFrom(G2, ego)), serial(K.kinshipFrom(base, ego)), `${fam}/${ego} seed ${seed}`);
      }
      const root = allEgos(fam)[0];
      assert.deepStrictEqual(K.generationsFrom(G2, root), K.generationsFrom(base, root), `${fam} авлодлар`);
    }
  }
});

check('T-K3 кириш шакллари: ихчам қатор (ISO сана), мс сана ва тўлиқ tree_persons ҳужжати (Timestamp) — бир хил натижа', () => {
  for (const fam of FAMS) {
    const compact = graphOf(fam);
    const msNodes = famNodes(fam).map((n) => (typeof n.b === 'string' ? { ...n, b: tashkentMs(n.b) } : n));
    const utcNodes = famNodes(fam).map((n) => (typeof n.b === 'string' ? { ...n, b: tashkentMs(n.b) + TZ } : n)); // UTC ярим туни (parseBirthDateValue)
    const full = graphOf(fam, null, famNodes(fam).map(toFullDoc));
    const ms = graphOf(fam, null, msNodes);
    const utc = graphOf(fam, null, utcNodes);
    for (const ego of allEgos(fam)) {
      const want = serial(K.kinshipFrom(compact, ego));
      assert.strictEqual(serial(K.kinshipFrom(full, ego)), want, `${fam}/${ego} тўлиқ ҳужжат`);
      assert.strictEqual(serial(K.kinshipFrom(ms, ego)), want, `${fam}/${ego} мс`);
      assert.strictEqual(serial(K.kinshipFrom(utc, ego)), want, `${fam}/${ego} UTC ярим туни`);
    }
  }
});

check('T-K1 қамров: жадвалдаги ҲАР код олтин векторларда камида бир марта асосий код сифатида чиқади', () => {
  const seen = new Set();
  for (const v of GOLD.kinship) {
    const rows = K.kinshipFrom(graphOf(v.family, v.options), v.ego);
    for (const r of rows.values()) seen.add(r.code);
  }
  const missing = Object.keys(TABLE.codes).filter((c) => !seen.has(c));
  assert.deepStrictEqual(missing, []);
});

check('T-K2 бўш ва бир тугунли компонент; йўқ ego — ҳамма unlinked, self йўқ', () => {
  const G0 = K.buildGraph([], {});
  assert.strictEqual(K.kinshipFrom(G0, 'x').size, 0);
  assert.deepStrictEqual(K.generationsFrom(G0, 'x'), []);
  const G1 = K.buildGraph([{ i: 'solo', g: 'male' }], null);
  const r1 = K.kinshipFrom(G1, 'solo');
  assert.deepStrictEqual([...r1.keys()], ['solo']);
  assert.strictEqual(rowStr(r1.get('solo')), 'self close self 0');
  assert.deepStrictEqual(K.generationsFrom(G1, 'solo'), [{ id: 'solo', gen: 0, parentIds: [], pairIds: [], isDescendant: true }]);
  const G2 = graphOf('S2');
  const miss = K.kinshipFrom(G2, 'nobody');
  assert.strictEqual(miss.size, G2.nodes.size);
  for (const r of miss.values()) assert.strictEqual(rowStr(r), 'unlinked other unlinked 4');
  assert.strictEqual(K.buildGraph(null, null).nodes.size, 0);
  assert.strictEqual(K.buildGraph([null, 7, { g: 'male' }, { i: '' }], null).nodes.size, 0, 'id йўқ ёзувлар ташланади');
});

check('T-K1 Q2 жойлашуви маълумотдан: жадвал ўзгарса натижа код ўзгармасдан ўзгаради', () => {
  const t = JSON.parse(JSON.stringify(TABLE));
  t.codes.brother_wife.group = 'brothers';
  t.codes.brother_wife.degree = 2;
  t.codes.grandfather.side = 'father';
  const G = K.buildGraph(famNodes('K1'), {}, { table: t });
  const rows = K.kinshipFrom(G, 'E');
  assert.strictEqual(rowStr(rows.get('EB1W')), 'brother_wife close brothers 2');
  assert.strictEqual(rowStr(rows.get('MF')), 'grandfather father grandparents 2');
  assert.strictEqual(rowStr(rows.get('MM')), 'grandmother mother grandparents 2', 'фақат ўзгарган код');
  assert.strictEqual(rowStr(rows.get('MFW2')), 'grandparent_spouse father grandparents 4 pair=MF', 'шерик қатори шерик билан бирга');
  // pairId'ли кодга қатъий томон/гуруҳ берилса — pairId сақланади, жойлашув жадвалдан (B·S ва S·B·S бир хил).
  const t2 = JSON.parse(JSON.stringify(TABLE));
  t2.codes.spouse_sibling_spouse.side = 'spouse';
  t2.codes.spouse_sibling_spouse.group = 'far';
  t2.codes.parent_sibling_spouse.side = 'father';
  t2.codes.parent_sibling_spouse.group = 'far';
  const r2 = K.kinshipFrom(K.buildGraph(famNodes('K1'), {}, { table: t2 }), 'E');
  assert.strictEqual(rowStr(r2.get('WBW')), 'spouse_sibling_spouse spouse far 4 pair=WB');
  assert.strictEqual(rowStr(r2.get('FBW')), 'parent_sibling_spouse father far 4 pair=FB');
  assert.strictEqual(rowStr(r2.get('MBW')), 'parent_sibling_spouse father far 4 pair=MB');
  assert.strictEqual(rowStr(r2.get('FSDH')), 'cousin_spouse father ammavachcha 4 pair=FSD', 'ўзгармаган код шерик билан');
});

// ---------- generationsFrom ----------
for (const c of GOLD.generations) {
  check(c.case, () => {
    const G = graphOf(c.family);
    const got = K.generationsFrom(G, c.root);
    const want = c.sameAs ? K.generationsFrom(G, c.sameAs) : c.rows;
    assert.deepStrictEqual(got, want);
    if (c.sameAs) assert.ok(got.length > 0);
  });
}

check('T-K4 generationsFrom K1 (FF): ҳар одам бир марта, авлодлар кетма-кет, жуфтлар ва ота-оналар кўринишда', () => {
  const G = graphOf('K1');
  const rows = K.generationsFrom(G, 'FF');
  const by = new Map(rows.map((r) => [r.id, r]));
  assert.strictEqual(by.size, rows.length, 'такрорсиз');
  assert.strictEqual(rows[0].id, 'FF');
  for (let i = 1; i < rows.length; i++) assert.ok(rows[i - 1].gen <= rows[i].gen, 'gen тартиби');
  for (const r of rows) {
    for (const p of r.parentIds) assert.ok(by.has(p), `${r.id} ота-онаси ${p}`);
    for (const p of r.pairIds) assert.ok(by.has(p), `${r.id} жуфти ${p}`);
    if (r.isDescendant && r.id !== 'FF') {
      assert.ok(r.parentIds.some((p) => by.get(p).isDescendant && by.get(p).gen === r.gen - 1), `${r.id} авлоди`);
    }
  }
  assert.deepStrictEqual(['F', 'FB', 'FS', 'FX'].map((id) => by.get(id).gen), [1, 1, 1, 1]);
  assert.deepStrictEqual(['E', 'EH', 'FBS', 'FSD'].map((id) => by.get(id).gen), [2, 2, 2, 2]);
  assert.strictEqual(by.get('ESSSSS').gen, 7, 'чуқур авлод (6+) ҳам');
  assert.strictEqual(by.get('LW').isDescendant, false);
  assert.strictEqual(by.get('LW').gen, 2, 'марҳум турмуш ўртоғи — жуфти авлодида');
  assert.deepStrictEqual(by.get('E').pairIds, ['W', 'LW', 'XW'], 'ҳозирги, марҳум, собиқ');
  assert.deepStrictEqual(by.get('F2').gen, 1, 'собиқ хотин (ярим ака онаси) кўринишда');
  assert.ok(!by.has('M') || by.get('M').isDescendant === false);
  assert.ok(!by.has('MF') && !by.has('U1') && !by.has('WF'), 'бегона оила ва боғланмаганлар йўқ');
});

// ---------- recipientsByDirection / birthdayAudience ----------
for (const c of GOLD.recipients) {
  check(c.case, () => {
    const G = graphOf(c.family);
    const opts = c.groups ? { groups: c.groups } : undefined;
    assert.deepStrictEqual(K.recipientsByDirection(G, c.ego, c.sides, opts), c.expect);
  });
}

check('T-K4 recipientsByDirection: олдиндан ҳисобланган rows билан бир хил; бўш томонлар — бўш', () => {
  const G = graphOf('K1');
  const rows = K.kinshipFrom(G, 'E');
  assert.deepStrictEqual(K.recipientsByDirection(G, 'E', ['mother'], { rows }), K.recipientsByDirection(G, 'E', ['mother']));
  assert.deepStrictEqual(K.recipientsByDirection(G, 'E', []), []);
  assert.deepStrictEqual(K.recipientsByDirection(G, 'nope', ['close']), []);
});

for (const c of GOLD.birthdayAudience) {
  check(c.case, () => {
    const G = graphOf(c.family);
    assert.deepStrictEqual(K.birthdayAudience(G, c.person, c.maxDegree), c.expect);
  });
}

check('T-K4 birthdayAudience симметрия: X P аудиториясида ⇔ X→P даражаси ≤ max (K1, ҳамма аккаунтли тириклар)', () => {
  const G = graphOf('K1');
  const people = [...G.nodes.keys()];
  for (const p of people) {
    for (const max of [1, 2, 3]) {
      const aud = K.birthdayAudience(G, p, max);
      for (const a of aud) {
        const back = K.kinshipFrom(G, a.nodeId).get(K.resolveId(G, p));
        assert.ok(back.degree <= max, `${p}←${a.nodeId}`);
        assert.strictEqual(back.degree, a.degree, `${p}↔${a.nodeId}`);
      }
    }
  }
  assert.deepStrictEqual(K.birthdayAudience(G, 'FB', 0), []);
  assert.deepStrictEqual(K.birthdayAudience(G, 'FB', 'x'), []);
});

// ---------- directRelation / compareAge ----------
for (const c of GOLD.directRelation) {
  check(`T-K4 directRelation: ${c.case}`, () => {
    assert.strictEqual(K.directRelation(c.nodes, c.from, c.to, c.redirects), c.expect);
  });
}

check('T-K4 directRelation: граф (buildGraph натижаси) ҳам қабул қилинади; натижа INVITE_RELATIONS ичида ёки null', () => {
  const G = graphOf('K1');
  const INVITE = ['spouse', 'father', 'mother', 'brother', 'sister', 'son', 'daughter'];
  assert.strictEqual(K.directRelation(G, 'E', 'F'), 'father');
  assert.strictEqual(K.directRelation(G, 'E', 'M'), 'mother');
  assert.strictEqual(K.directRelation(G, 'E', 'W'), 'spouse');
  assert.strictEqual(K.directRelation(G, 'E', 'ES'), 'son');
  assert.strictEqual(K.directRelation(G, 'E', 'EXC'), 'daughter');
  assert.strictEqual(K.directRelation(G, 'E', 'EH'), 'brother', 'ярим ака-ука = brother');
  assert.strictEqual(K.directRelation(G, 'E', 'EY'), 'sister');
  assert.strictEqual(K.directRelation(G, 'E', 'EX'), null, 'жинс номаълум');
  assert.strictEqual(K.directRelation(G, 'E', 'XW'), null, 'собиқ — бонус йўқ');
  assert.strictEqual(K.directRelation(G, 'E', 'LW'), null, 'марҳум (тугаган никоҳ)');
  assert.strictEqual(K.directRelation(G, 'E', 'FB'), null, 'амаки');
  for (const a of [...G.nodes.keys()]) {
    for (const b of ['E', 'F', 'W', 'ES']) {
      const r = K.directRelation(G, a, b);
      assert.ok(r === null || INVITE.includes(r), `${a}→${b} ${r}`);
    }
  }
});

for (const c of GOLD.compareAge) {
  check(`T-K2 compareAge ${c.family}: ${c.a} vs ${c.b} → ${c.expect}`, () => {
    assert.strictEqual(K.compareAge(graphOf(c.family), c.a, c.b), c.expect);
  });
}

check('T-K2 compareAge: сана кун аниқлигида (Тошкент ярим туни, UTC ярим туни, бошқа минтақа ярим туни — бир кун)', () => {
  const day = tashkentMs('1995-03-01');
  const mk = (b2) => K.buildGraph([
    { i: 'P', g: 'male' }, { i: 'A', f: 'P', g: 'male', b: day }, { i: 'B', f: 'P', g: 'male', b: b2 },
  ], null);
  assert.strictEqual(K.compareAge(mk(day + TZ), 'A', 'B'), 'same', 'UTC ярим туни');
  assert.strictEqual(K.compareAge(mk(day + TZ - 9 * 3600000), 'A', 'B'), 'same', 'UTC+9 ярим туни');
  assert.strictEqual(K.compareAge(mk(day + TZ + 5 * 3600000), 'A', 'B'), 'same', 'UTC-5 ярим туни');
  assert.strictEqual(K.compareAge(mk(day + DAY), 'A', 'B'), 'older', 'эртаси кун');
  assert.strictEqual(K.compareAge(mk(day - DAY), 'A', 'B'), 'younger', 'олдинги кун');
  // 31 декабрь / 1 январь чегараси: йил кун калитидан (Тошкент ярим туни UTC бўйича ўтган йил)
  const G = K.buildGraph([{ i: 'P', g: 'male' }, { i: 'A', f: 'P', b: tashkentMs('2000-01-01') }, { i: 'B', f: 'P', by: 1999 }], null);
  assert.strictEqual(K.compareAge(G, 'B', 'A'), 'older');
});

// ---------- Унумдорлик (§5.9: 2000 тугун < 200 мс) ----------
function synthFamily(target, seed) {
  const rnd = mulberry32(seed);
  const nodes = [];
  const mk = (o) => { const n = { i: `p${String(nodes.length).padStart(5, '0')}`, ...o }; nodes.push(n); return n; };
  const marry = (h, w) => { h.s = w.i; w.s = h.i; };
  let couples = [];
  for (let k = 0; k < 20; k++) {
    const h = mk({ g: 'male', by: 1880 + (k % 5) });
    const w = mk({ g: 'female', by: 1883 + (k % 5) });
    marry(h, w); couples.push([h, w]);
  }
  let year = 1880;
  while (nodes.length < target && couples.length) {
    year += 25;
    const kids = [];
    for (const [h, w] of couples) {
      const nk = 1 + Math.floor(rnd() * 4);
      const sibs = [];
      for (let c = 0; c < nk && nodes.length < target; c++) {
        const kid = mk({ g: rnd() < 0.5 ? 'male' : 'female', f: h.i, m: w.i });
        if (rnd() < 0.7) kid.by = year + Math.floor(rnd() * 12);
        else if (sibs.length && rnd() < 0.5) kid.o = [sibs[Math.floor(rnd() * sibs.length)].i];
        if (rnd() < 0.08) kid.d = 1;
        if (rnd() < 0.05) kid.g = '';
        if (rnd() < 0.3) kid.c = `u${kid.i}`;
        sibs.push(kid); kids.push(kid);
      }
    }
    const males = kids.filter((k) => k.g === 'male');
    const females = kids.filter((k) => k.g === 'female');
    for (const arr of [males, females]) for (let i = arr.length - 1; i > 0; i--) { const j = Math.floor(rnd() * (i + 1)); [arr[i], arr[j]] = [arr[j], arr[i]]; }
    couples = [];
    for (let j = 0; j < Math.min(males.length, females.length); j++) {
      const h = males[j]; const w = females[j];
      if (h.f === w.f || h.m === w.m) continue; // ака-сингил эмас (амакивачча-никоҳ бўлиши мумкин)
      marry(h, w); couples.push([h, w]);
    }
    for (const k of kids) {
      if (k.s || !k.g || nodes.length >= target || rnd() >= 0.55) continue;
      const sp = mk({ g: k.g === 'male' ? 'female' : 'male', by: year + Math.floor(rnd() * 12) });
      if (rnd() < 0.3 && nodes.length < target) { const spf = mk({ g: 'male' }); sp.f = spf.i; }
      marry(k, sp); couples.push(k.g === 'male' ? [k, sp] : [sp, k]);
    }
    for (const [h, w] of couples.slice()) {
      if (rnd() >= 0.06 || nodes.length >= target) continue;
      h.pm = [[w.i, 'divorced', null]]; w.pm = [[h.i, 'divorced', null]]; delete w.s;
      const w2 = mk({ g: 'female', by: year + 5 }); marry(h, w2); couples.push([h, w2]);
    }
  }
  return nodes;
}

check('T-K2 унумдорлик: 2000 тугун — buildGraph + kinshipFrom < 200 мс (медиана 5 та), generationsFrom ва ёрдамчилар ҳам', () => {
  const nodes = synthFamily(2000, 20261224);
  assert.strictEqual(nodes.length, 2000);
  const withParents = nodes.filter((n) => n.f && n.m);
  const egos = [withParents[Math.floor(withParents.length * 0.55)].i, withParents[withParents.length - 1].i, withParents[Math.floor(withParents.length * 0.3)].i];
  const times = [];
  let cold = null;
  let rowsSize = 0;
  for (let run = 0; run < 5; run++) {
    const t0 = process.hrtime.bigint();
    const G = K.buildGraph(nodes, {});
    const rows = K.kinshipFrom(G, egos[run % egos.length]);
    const ms = Number(process.hrtime.bigint() - t0) / 1e6;
    if (cold === null) cold = ms;
    times.push(ms);
    rowsSize = rows.size;
    assert.strictEqual(rows.size, 2000);
  }
  times.sort((a, b) => a - b);
  const median = times[2];
  const G = K.buildGraph(nodes, {});
  const t1 = process.hrtime.bigint();
  const gens = K.generationsFrom(G, nodes[0].i);
  const rec = K.recipientsByDirection(G, egos[0], ['close', 'father', 'mother', 'spouse', 'other']);
  const aud = K.birthdayAudience(G, egos[0], 4);
  const msHelpers = Number(process.hrtime.bigint() - t1) / 1e6;
  console.log(`      2000 тугун: cold ${cold.toFixed(1)} мс, медиана ${median.toFixed(1)} мс, max ${times[4].toFixed(1)} мс; ` +
    `generations+recipients+audience ${msHelpers.toFixed(1)} мс (gens ${gens.length}, rec ${rec.length}, aud ${aud.length}, rows ${rowsSize})`);
  assert.ok(median < 200, `медиана ${median} мс`);
  assert.ok(msHelpers < 600, `ёрдамчилар ${msHelpers} мс`);
  const st = K.buildGraph(nodes, {}).stats;
  assert.strictEqual(st.nodes, 2000);
});

const passed = results.filter(Boolean).length;
console.log(`\n${passed}/${results.length} passed`);
process.exit(passed === results.length ? 0 : 1);
