/**
 * functions/tools/deploy-firestore-rules.js — himoyalangan rules deploy (2026-12-14).
 *
 * Tarmoqsiz: Rules API va git — soxta (D-*); `findRulesVersion` / `makeGit` — vaqtinchalik haqiqiy git
 * repoda (G-*). Production'ga hech qanday chaqiruv yo'q.
 *
 * Qulflanadi: xom/eski fayl deploy qilinmaydi — yuboriladigan matn har doim build (izohsiz, stamp);
 * jonli manba shox tarixida bo'lmasa (app shoxi) RAD; commit/push qilinmagan manba RAD; standart dry-run
 * hech narsa yozmaydi; --apply faqat --expect-live-sha jonliga teng bo'lsa; yaratilgan ruleset build'ga
 * bayt-bayt teng bo'lmasa yoki release shu orada o'zgarsa PATCH yo'q; PATCH xatosida release qayta
 * o'qiladi; jonli bilan bir xil bo'lsa (Windows CRLF build'i ham) hech narsa qilinmaydi.
 *
 *   node test/deploy_firestore_rules.test.js
 */
'use strict';
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');
const {execFileSync} = require('child_process');
const D = require('../tools/deploy-firestore-rules');
const {build} = require('../tools/build_firestore_rules');

const sha256 = (s) => crypto.createHash('sha256').update(s).digest('hex');
const toCrlf = (s) => s.replace(/\r\n/g, '\n').replace(/\n/g, '\r\n');

const SRC_LIVE = [
  'rules_version = \'2\';',
  '// izoh: jonli versiya',
  'service cloud.firestore {',
  '  match /databases/{database}/documents {',
  '    match /a/{id} { allow read: if true; }',
  '  }',
  '}',
  '',
].join('\n');
const SRC_NEXT = SRC_LIVE.replace('    match /a/{id} { allow read: if true; }\n',
    '    match /a/{id} { allow read: if true; }\n    // yangi\n    match /settings/{d} { allow read: if d != \'assistant\'; }\n');
const BUILT_LIVE = build(SRC_LIVE);
const BUILT_NEXT = build(SRC_NEXT);
const LIVE_SHA = sha256(SRC_LIVE);
const HEAD = 'a'.repeat(40);
const LIVE_COMMIT = 'b'.repeat(40);
const RS = `projects/${D.PROJECT}/rulesets/`;
const LIVE_RS = `${RS}live-0001`;
const NEW_RS = `${RS}new-0002`;
const REL = `projects/${D.PROJECT}/releases/cloud.firestore`;

const results = [];
async function check(name, fn) {
  try {
    await fn();
    results.push(true);
    console.log(`PASS - ${name}`);
  } catch (e) {
    results.push(false);
    console.log(`FAIL - ${name} :: ${e.message}`);
  }
}
function eq(actual, expected, label) {
  const a = JSON.stringify(actual);
  const b = JSON.stringify(expected);
  if (a !== b) throw new Error(`${label}: ${a} ≠ ${b}`);
}
function ok(cond, label) {
  if (!cond) throw new Error(label);
}

/**
 * Soxta Rules API. o: {liveContent, tamperCreated, releaseMovesOnGet: n (n-chi release GET'ida boshqa
 * ruleset'ga o'tadi), patch: 'ok'|'lost' (qo'llanadi, javob 503)|'failed' (qo'llanmaydi, 503)}.
 */
function fakeApi(o = {}) {
  const calls = [];
  const bodies = {};
  const rulesets = new Map([[LIVE_RS, o.liveContent !== undefined ? o.liveContent : BUILT_LIVE]]);
  let release = {name: REL, rulesetName: LIVE_RS, updateTime: '2026-12-08T10:00:00Z'};
  let releaseGets = 0;
  const api = async (method, url, body) => {
    calls.push(`${method} ${url.replace(`${D.BASE}/`, '')}`);
    if (method === 'GET' && url === D.RELEASE_URL) {
      releaseGets++;
      if (o.releaseMovesOnGet === releaseGets) release = {...release, rulesetName: `${RS}someone-else`};
      return {...release};
    }
    if (method === 'GET' && url.startsWith(`${D.BASE}/${RS}`)) {
      const name = url.slice(D.BASE.length + 1);
      if (!rulesets.has(name)) throw Object.assign(new Error(`404 ${name}`), {status: 404});
      return {name, source: {files: [{name: 'firestore.rules', content: rulesets.get(name)}]}};
    }
    if (method === 'POST' && url === D.RULESETS_URL) {
      bodies.post = body;
      const content = body.source.files[0].content;
      rulesets.set(NEW_RS, o.tamperCreated ? `${content}// boshqa\n` : content);
      return {name: NEW_RS};
    }
    if (method === 'PATCH' && url === D.RELEASE_URL) {
      bodies.patch = body;
      if (o.patch === 'failed') throw Object.assign(new Error('503 UNAVAILABLE'), {status: 503});
      release = {...release, rulesetName: body.release.rulesetName, updateTime: '2026-12-14T12:00:00Z'};
      if (o.patch === 'lost') throw Object.assign(new Error('503 UNAVAILABLE'), {status: 503});
      return {...release};
    }
    throw new Error(`kutilmagan chaqiruv: ${method} ${url}`);
  };
  return {
    api, calls, bodies,
    writes: () => calls.filter((c) => !c.startsWith('GET ')),
    releaseNow: () => release.rulesetName,
  };
}

/** Soxta git. o: {dirty, notPushed, lineage: false, known: [[sha, {commit, variant}]]}. */
function fakeGit(o = {}) {
  const known = new Map([[LIVE_SHA, {commit: LIVE_COMMIT, variant: 'blob'}], ...(o.known || [])]);
  return {
    dirty: () => o.dirty || '',
    head: () => ({commit: HEAD, branch: 'feat/x-srv'}),
    remoteBranchesContaining: () => (o.notPushed ? [] : ['origin/feat/x-srv']),
    findRulesVersion: (sha) => (o.lineage === false ? null : known.get(sha) || null),
    rulesLog: () => 'cccccccc rules: yangi qoida',
  };
}

async function runCase(argv, {api, git = fakeGit(), src = SRC_NEXT}) {
  const lines = [];
  try {
    const res = await D.run(argv, {api: api.api, git, readSource: () => src, log: (l) => lines.push(l)});
    return {res, lines, out: lines.join('\n')};
  } catch (err) {
    return {err, lines, out: lines.join('\n')};
  }
}
const APPLY = ['--apply', '--expect-live-sha', LIVE_SHA];

/** Vaqtinchalik git repo (G-*): global sozlamalarga bog'liq bo'lmasin. */
function tmpGit(dir) {
  const env = {
    ...process.env,
    GIT_AUTHOR_NAME: 't', GIT_AUTHOR_EMAIL: 't@example.invalid',
    GIT_COMMITTER_NAME: 't', GIT_COMMITTER_EMAIL: 't@example.invalid',
  };
  const flags = ['-c', 'commit.gpgsign=false', '-c', 'core.autocrlf=false', '-c', 'core.hooksPath=.no-hooks',
    '-c', 'push.negotiate=false'];
  return (...args) => execFileSync('git', ['-C', dir, ...flags, ...args], {encoding: 'utf8', env}).trim();
}

async function main() {
  // ── D: oqim (soxta API + git) ───────────────────────────────────────
  await check('D1 dry-run (standart): faqat 2 ta GET, yozuv yo\'q; farq va --expect-live-sha buyrug\'i chiqadi', async () => {
    const api = fakeApi();
    const r = await runCase([], {api});
    ok(!r.err, r.err && r.err.message);
    eq(r.res.status, 'DRY_RUN', 'status');
    eq(r.res.liveSha, LIVE_SHA, 'liveSha');
    eq(api.calls, [`GET ${REL}`, `GET ${LIVE_RS}`], 'chaqiruvlar');
    ok(r.out.includes(`--apply --expect-live-sha ${LIVE_SHA}`), 'buyruq chiqmadi');
    ok(r.out.includes('+     match /settings/{d} { allow read: if d != \'assistant\'; }'), 'farq chiqmadi');
    ok(r.out.includes('cccccccc rules: yangi qoida'), 'commitlar ro\'yxati chiqmadi');
  });

  await check('D2 nasl: jonli manba shox tarixida yo\'q (app shoxi) → RULES_DEPLOY_LINEAGE_MISMATCH, --apply bilan ham yozuv yo\'q', async () => {
    for (const argv of [[], APPLY]) {
      const api = fakeApi();
      const r = await runCase(argv, {api, git: fakeGit({lineage: false})});
      eq(r.err && r.err.code, 'RULES_DEPLOY_LINEAGE_MISMATCH', `kod (${argv.join(' ') || 'dry-run'})`);
      eq(api.writes(), [], 'yozuvlar');
      ok(/Production o'zgarmadi/.test(r.err.message), 'xabarda production holati yo\'q');
    }
  });

  await check('D3 firestore.rules commit qilinmagan → RULES_DEPLOY_UNCOMMITTED, API chaqirilmaydi', async () => {
    const api = fakeApi();
    const r = await runCase(APPLY, {api, git: fakeGit({dirty: ' M firestore.rules'})});
    eq(r.err && r.err.code, 'RULES_DEPLOY_UNCOMMITTED', 'kod');
    eq(api.calls, [], 'chaqiruvlar');
  });

  await check('D4 HEAD push qilinmagan → RULES_DEPLOY_NOT_PUSHED, API chaqirilmaydi', async () => {
    const api = fakeApi();
    const r = await runCase(APPLY, {api, git: fakeGit({notPushed: true})});
    eq(r.err && r.err.code, 'RULES_DEPLOY_NOT_PUSHED', 'kod');
    eq(api.calls, [], 'chaqiruvlar');
  });

  await check('D5 --apply, --expect-live-sha\'siz → RULES_DEPLOY_EXPECT_REQUIRED, yozuv yo\'q', async () => {
    const api = fakeApi();
    const r = await runCase(['--apply'], {api});
    eq(r.err && r.err.code, 'RULES_DEPLOY_EXPECT_REQUIRED', 'kod');
    eq(api.writes(), [], 'yozuvlar');
  });

  await check('D6 --apply, --expect-live-sha jonliga teng emas → RULES_DEPLOY_LIVE_CHANGED, yozuv yo\'q', async () => {
    const api = fakeApi();
    const r = await runCase(['--apply', '--expect-live-sha', 'f'.repeat(64)], {api});
    eq(r.err && r.err.code, 'RULES_DEPLOY_LIVE_CHANGED', 'kod');
    eq(api.writes(), [], 'yozuvlar');
  });

  await check('D7 --apply to\'g\'ri: tartib, POST matni = build (izohsiz + stamp), PATCH → yangi ruleset, tekshiruv, rollback nomi', async () => {
    const api = fakeApi();
    const r = await runCase(APPLY, {api});
    ok(!r.err, r.err && r.err.message);
    eq(r.res, {status: 'APPLIED', previous: LIVE_RS, current: NEW_RS, nextSha: sha256(SRC_NEXT)}, 'natija');
    eq(api.calls, [
      `GET ${REL}`, `GET ${LIVE_RS}`,
      `POST projects/${D.PROJECT}/rulesets`, `GET ${NEW_RS}`, `GET ${REL}`,
      `PATCH ${REL}`,
      `GET ${REL}`, `GET ${NEW_RS}`,
    ], 'chaqiruvlar tartibi');
    const content = api.bodies.post.source.files[0].content;
    eq(api.bodies.post.source.files[0].name, 'firestore.rules', 'fayl nomi');
    ok(content === BUILT_NEXT, 'POST matni build emas');
    ok(content.startsWith(`// built from firestore.rules sha256:${sha256(SRC_NEXT)}\n`), 'stamp yo\'q');
    ok(!content.includes('// yangi') && !content.includes('// izoh'), 'izoh qolgan (xom matn yuborilgan)');
    eq(api.bodies.patch, {release: {name: REL, rulesetName: NEW_RS}, updateMask: 'rulesetName'}, 'PATCH tanasi');
    eq(api.releaseNow(), NEW_RS, 'release');
    ok(r.out.includes(`Rollback: PATCH ${D.RELEASE_URL}`) && r.out.includes(LIVE_RS), 'rollback chiqmadi');
  });

  await check('D8 yaratilgan ruleset build\'dan farq qilsa → RULES_DEPLOY_CREATED_MISMATCH, PATCH yo\'q', async () => {
    const api = fakeApi({tamperCreated: true});
    const r = await runCase(APPLY, {api});
    eq(r.err && r.err.code, 'RULES_DEPLOY_CREATED_MISMATCH', 'kod');
    ok(!api.calls.some((c) => c.startsWith('PATCH')), 'PATCH chaqirildi');
    eq(api.releaseNow(), LIVE_RS, 'release');
  });

  await check('D9 release shu orada o\'zgarsa → RULES_DEPLOY_RELEASE_CHANGED, PATCH yo\'q', async () => {
    const api = fakeApi({releaseMovesOnGet: 2});
    const r = await runCase(APPLY, {api});
    eq(r.err && r.err.code, 'RULES_DEPLOY_RELEASE_CHANGED', 'kod');
    ok(!api.calls.some((c) => c.startsWith('PATCH')), 'PATCH chaqirildi');
  });

  await check('D10 PATCH 503, lekin release yangilangan (javob yo\'qolgan) → qayta o\'qib APPLIED', async () => {
    const api = fakeApi({patch: 'lost'});
    const r = await runCase(APPLY, {api});
    ok(!r.err, r.err && r.err.message);
    eq(r.res.status, 'APPLIED', 'status');
    eq(api.calls.slice(5, 7), [`PATCH ${REL}`, `GET ${REL}`], 'PATCH\'dan keyin qayta o\'qish');
  });

  await check('D11 PATCH 503 va release eski → RULES_DEPLOY_PATCH_FAILED, «production o\'zgarmadi»', async () => {
    const api = fakeApi({patch: 'failed'});
    const r = await runCase(APPLY, {api});
    eq(r.err && r.err.code, 'RULES_DEPLOY_PATCH_FAILED', 'kod');
    ok(/production o'zgarmadi/.test(r.err.message), r.err.message);
    eq(api.releaseNow(), LIVE_RS, 'release');
  });

  await check('D12 jonli = build (qoidalar bir xil) → ALREADY_LIVE, --apply bilan ham yozuv yo\'q', async () => {
    const api = fakeApi();
    const r = await runCase(APPLY, {api, src: SRC_LIVE});
    ok(!r.err, r.err && r.err.message);
    eq(r.res.status, 'ALREADY_LIVE', 'status');
    eq(api.writes(), [], 'yozuvlar');
  });

  await check('D13 Windows (CRLF) build\'i jonli: stamp boshqa, qoidalar bir xil → nasl «crlf», ALREADY_LIVE', async () => {
    const liveCrlf = build(toCrlf(SRC_LIVE));
    const crlfSha = sha256(toCrlf(SRC_LIVE));
    ok(crlfSha !== LIVE_SHA && liveCrlf !== BUILT_LIVE, 'CRLF stamp LF bilan bir xil chiqdi');
    const api = fakeApi({liveContent: liveCrlf});
    const git = fakeGit({known: [[crlfSha, {commit: LIVE_COMMIT, variant: 'crlf'}]]});
    const r = await runCase(['--apply', '--expect-live-sha', crlfSha], {api, git, src: SRC_LIVE});
    ok(!r.err, r.err && r.err.message);
    eq(r.res.status, 'ALREADY_LIVE', 'status');
    ok(r.out.includes('(crlf)'), 'nasl varianti chiqmadi');
    eq(api.writes(), [], 'yozuvlar');
  });

  await check('D14 stamp\'siz (xom) jonli ruleset: xom matn xeshi tarixda — dry-run ishlaydi, solishtirish izohsiz tana bo\'yicha', async () => {
    const api = fakeApi({liveContent: SRC_LIVE});
    const r = await runCase([], {api});
    ok(!r.err, r.err && r.err.message);
    eq(r.res.status, 'DRY_RUN', 'status');
    ok(r.out.includes('stamp yo\'q'), 'stamp\'siz belgisi chiqmadi');
    const same = await runCase([], {api: fakeApi({liveContent: SRC_LIVE}), src: SRC_LIVE});
    eq(same.res && same.res.status, 'ALREADY_LIVE', 'xom jonli = build tanasi');
  });

  await check('D15 build 256 KB dan katta → RULES_DEPLOY_TOO_LARGE, API chaqirilmaydi', async () => {
    const big = 'rules_version = \'2\';\nservice cloud.firestore {\n  match /databases/{database}/documents {\n' +
        `    match /a/{id} { allow read: if request.auth.token.x == '${'x'.repeat(270000)}'; }\n  }\n}\n`;
    const api = fakeApi();
    const r = await runCase([], {api, src: big});
    eq(r.err && r.err.code, 'RULES_DEPLOY_TOO_LARGE', 'kod');
    eq(api.calls, [], 'chaqiruvlar');
  });

  await check('D16 argumentlar: noma\'lum bayroq / noto\'g\'ri sha rad; --help API\'siz', async () => {
    for (const argv of [['--force'], ['--expect-live-sha', 'abc'], ['--expect-live-sha'], ['--expect-live-sha', 'F'.repeat(64)]]) {
      let code = null;
      try {
        D.parseArgs(argv);
      } catch (e) {
        code = e.code;
      }
      eq(code, 'RULES_DEPLOY_BAD_ARGS', argv.join(' '));
    }
    const api = fakeApi();
    const r = await runCase(['--help'], {api});
    eq(r.res && r.res.status, 'HELP', 'help');
    eq(api.calls, [], 'chaqiruvlar');
  });

  await check('D17 makeApi: Bearer + x-goog-user-project sarlavhasi; xato xabarida token yo\'q', async () => {
    const TOKEN = 'ya29.SINOV-TOKENI-chiqmasin';
    const seen = [];
    const fetchImpl = async (url, init) => {
      seen.push({url, init});
      return init.method === 'GET' ?
        {ok: true, status: 200, text: async () => '{"rulesetName":"x"}'} :
        {ok: false, status: 403, text: async () => 'PERMISSION_DENIED'};
    };
    const api = D.makeApi(TOKEN, fetchImpl);
    eq(await api('GET', D.RELEASE_URL), {rulesetName: 'x'}, 'GET javobi');
    eq(seen[0].init.headers['x-goog-user-project'], D.PROJECT, 'x-goog-user-project');
    eq(seen[0].init.headers.Authorization, `Bearer ${TOKEN}`, 'Authorization');
    let msg = '';
    try {
      await api('POST', D.RULESETS_URL, {a: 1});
    } catch (e) {
      msg = e.message;
    }
    ok(msg.includes('403') && !msg.includes(TOKEN), `xato xabari: ${msg}`);
    eq(seen[1].init.body, '{"a":1}', 'POST tanasi');
  });

  await check('D18 yordamchilar: describeSource (stamp / xom / CRLF stamp qatori), lineDiff, rulesetContent', async () => {
    const s = D.describeSource(BUILT_NEXT);
    eq([s.sha, s.stamped], [sha256(SRC_NEXT), true], 'stamp');
    const crlfStamp = BUILT_NEXT.replace('\n', '\r\n');
    eq(D.describeSource(crlfStamp).sha, sha256(SRC_NEXT), 'stamp qatori \\r bilan');
    const raw = D.describeSource(SRC_NEXT);
    eq([raw.sha, raw.stamped, raw.body === BUILT_NEXT.slice(BUILT_NEXT.indexOf('\n') + 1)], [sha256(SRC_NEXT), false, true], 'xom');
    eq(D.lineDiff('a\nb\nb\n', 'a\nb\nc\n'), {added: ['c'], removed: ['b']}, 'lineDiff');
    let code = null;
    try {
      D.rulesetContent({name: 'r', source: {files: [{name: 'a.rules', content: 'x'}, {name: 'b.rules', content: 'y'}]}});
    } catch (e) {
      code = e.code;
    }
    eq(code, 'RULES_DEPLOY_BAD_RULESET', 'rulesetContent');
  });

  // ── G: haqiqiy git (vaqtinchalik repo) ──────────────────────────────
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'deploy-rules-test-'));
  try {
    const repo = path.join(tmp, 'repo');
    fs.mkdirSync(repo);
    const g = tmpGit(repo);
    const rulesPath = path.join(repo, 'firestore.rules');
    const commit = (text, msg) => {
      fs.writeFileSync(rulesPath, text);
      g('add', 'firestore.rules');
      g('commit', '-q', '-m', msg);
      return g('rev-parse', 'HEAD');
    };
    const V1 = 'v1 = 1;\n';
    const VS = 'v-side = 1;\n';
    const V3 = 'v3 = 1;\n';
    const V4 = 'v4 = 1;\n';
    g('init', '-q');
    const c1 = commit(V1, 'c1');
    const mainBranch = g('rev-parse', '--abbrev-ref', 'HEAD');
    g('checkout', '-q', '-b', 'side');
    const cs = commit(VS, 'side');
    g('checkout', '-q', mainBranch);
    commit(V3, 'c3');
    // Yon shoxdagi versiya birlashmada tashlab ketiladi (-s ours): standart soddalashtirish uni yashiradi.
    g('merge', '-q', '-s', 'ours', '--no-edit', 'side');
    const c4 = commit(V4, 'c4');

    await check('G1 findRulesVersion: LF blob, CRLF nusxa, yon shox versiyasi (--full-history) topiladi; begona xesh — null', async () => {
      eq(D.findRulesVersion(repo, sha256(V1)), {commit: c1, variant: 'blob'}, 'V1 (blob)');
      eq(D.findRulesVersion(repo, sha256(toCrlf(V4))), {commit: c4, variant: 'crlf'}, 'V4 (crlf)');
      const plain = g('log', '--format=%H', 'HEAD', '--', 'firestore.rules');
      ok(!plain.includes(cs), 'shart: standart git log yon shox commitini yashirishi kerak edi');
      eq(D.findRulesVersion(repo, sha256(VS)), {commit: cs, variant: 'blob'}, 'yon shox (full-history)');
      eq(D.findRulesVersion(repo, sha256('begona\n')), null, 'begona');
    });

    await check('G2 makeGit: dirty, remoteBranchesContaining (push\'dan oldin/keyin), rulesLog', async () => {
      const git = D.makeGit(repo);
      eq(git.dirty(), '', 'toza');
      fs.writeFileSync(rulesPath, 'v5 = 1;\n');
      ok(git.dirty().includes('firestore.rules'), 'o\'zgarish ko\'rinmadi');
      g('checkout', '--', 'firestore.rules');
      eq(git.dirty(), '', 'qaytarilgandan keyin toza');
      eq(git.head(), {commit: c4, branch: mainBranch}, 'head');
      eq(git.remoteBranchesContaining(c4), [], 'remote\'siz');
      const bare = path.join(tmp, 'remote.git');
      execFileSync('git', ['init', '-q', '--bare', bare]);
      g('remote', 'add', 'origin', bare);
      g('push', '-q', 'origin', `${mainBranch}:${mainBranch}`);
      eq(git.remoteBranchesContaining(c4), [`origin/${mainBranch}`], 'push\'dan keyin');
      const c5 = commit('v5 = 1;\n', 'c5');
      eq(git.remoteBranchesContaining(c5), [], 'yangi commit push qilinmagan');
      ok(git.rulesLog(c4).includes('c5') && !git.rulesLog(c4).includes('c3'), `rulesLog: ${git.rulesLog(c4)}`);
    });
  } finally {
    fs.rmSync(tmp, {recursive: true, force: true});
  }

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} deploy_firestore_rules checks passed.`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
