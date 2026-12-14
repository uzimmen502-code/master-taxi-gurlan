#!/usr/bin/env node
/**
 * Firestore rules deploy — FAQAT izohsiz build'dan, himoyalar bilan (ega qarori 2026-11-01; skript 2026-12-14).
 *
 * Nega qayta yozildi: avvalgi versiya repodagi XOM `firestore.rules`ni yuborib, darhol
 * `releases/cloud.firestore`ni almashtirardi — build yo'q, jonli nima ekani va yaratilgan ruleset
 * tekshirilmasdi. srv shoxlarida xom fayl 256 KB dan katta (API rad etadi); app shoxlarida (2026-10-16
 * bo'linishidan beri muzlagan nusxa, ~218 KB) esa 2 oylik eski qoidalarni jimgina production'ga yuborardi
 * (rules deploy'i sabab bo'lgan uzilish: docs/vazifalar.md, 2026-09-27).
 *
 * Endi (docs/reliz_1128b_reja_uz.md 3a REST retsepti):
 *   0. `firestore.rules` commit qilingan, HEAD esa biror remote shoxda bo'lishi shart.
 *   1. build: tools/build_firestore_rules.js `build()` (izohsiz, ≤ 256 KB).
 *   2. Jonli release va ruleset FAQAT o'qiladi.
 *   3. Nasl: jonli ruleset manbasi (1-qatordagi `sha256`, stamp bo'lmasa — xom matn xeshi) HEAD
 *      tarixidagi biror `firestore.rules` versiyasiga (blob, LF yoki CRLF nusxa) teng bo'lishi shart.
 *      Aks holda bu shox jonlidan boshqa naslda yoki orqada (masalan app shoxi) — RAD.
 *      CRLF: Windows checkout'ida stamp CRLF matn xeshi (2026-11-27 jonli 4dc7f65f… = 2f51b761 CRLF).
 *   4. Standart — dry-run: hisobot, hech narsa yozilmaydi. Jonli bilan bir xil bo'lsa — hech narsa qilinmaydi.
 *   5. `--apply --expect-live-sha <64 hex>` (jonli manba xeshi aynan shu bo'lsa): ruleset yaratish →
 *      qayta o'qib build bilan bayt-bayt solishtirish → release o'zgarmaganini qayta tekshirish → PATCH
 *      (xato bo'lsa release qayta o'qiladi) → release yangi ruleset'ga ishora qilishi va matni build'ga
 *      tengligi tekshiriladi. Rollback uchun oldingi ruleset nomi chiqariladi.
 *
 * Deploy — C bosqichi: egasining alohida, aniq ruxsati bilan (docs/ava_system_guard_3_3_uz.md, 2-bo'lim).
 * Rules — HAR DOIM alohida buyruq, functions bilan birga emas.
 *
 * Ishlatish (repo ildizidan yoki istalgan joydan — yo'llar skriptga nisbatan):
 *   node functions/tools/deploy-firestore-rules.js                                    # dry-run
 *   node functions/tools/deploy-firestore-rules.js --apply --expect-live-sha <hex>    # deploy
 * SSL muammosi bo'lsa: node --use-system-ca functions/tools/deploy-firestore-rules.js ...
 *
 * Token (log'ga chiqmaydi): GCLOUD_ACCESS_TOKEN → functions/service-account.json → `gcloud auth print-access-token`.
 * Chiqish kodi: 0 — dry-run / bir xil / deploy OK; 1 — rad yoki xato (xabarda production holati yoziladi).
 * Test: functions/test/deploy_firestore_rules.test.js
 */
'use strict';
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const {execFileSync, execSync, spawnSync} = require('child_process');
const {build, strip} = require('./build_firestore_rules');

const PROJECT = 'master-taxi-gurlan';
const BASE = 'https://firebaserules.googleapis.com/v1';
const RELEASE_NAME = `projects/${PROJECT}/releases/cloud.firestore`;
const RELEASE_URL = `${BASE}/${RELEASE_NAME}`;
const RULESETS_URL = `${BASE}/projects/${PROJECT}/rulesets`;
const LIMIT_BYTES = 256 * 1024;
const RULES_FILE = 'firestore.rules';
const STAMP_RE = /^\/\/ built from firestore\.rules sha256:([0-9a-f]{64})$/;
const ROOT = path.join(__dirname, '..', '..');
const DIFF_PREVIEW_LINES = 60;

const USAGE = [
  'node functions/tools/deploy-firestore-rules.js                                  # dry-run (faqat o\'qiydi)',
  'node functions/tools/deploy-firestore-rules.js --apply --expect-live-sha <hex>  # deploy (C bosqichi)',
].join('\n');

/** To'xtash: `code` — ichki diagnostika kodi (25-band), xabar — operator uchun. */
class DeployStop extends Error {
  constructor(code, message) {
    super(message);
    this.code = code;
  }
}

const sha256 = (s) => crypto.createHash('sha256').update(s).digest('hex');
const short = (s) => String(s || '').slice(0, 8);

function parseArgs(argv) {
  const opts = {apply: false, expectLiveSha: null, help: false};
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--apply') {
      opts.apply = true;
    } else if (a === '--expect-live-sha') {
      const v = argv[++i];
      if (!v || !/^[0-9a-f]{64}$/.test(v)) {
        throw new DeployStop('RULES_DEPLOY_BAD_ARGS', '--expect-live-sha qiymati 64 ta kichik hex belgi bo\'lishi kerak');
      }
      opts.expectLiveSha = v;
    } else if (a === '-h' || a === '--help') {
      opts.help = true;
    } else {
      throw new DeployStop('RULES_DEPLOY_BAD_ARGS', `noma'lum argument: ${a}\n${USAGE}`);
    }
  }
  return opts;
}

/** Ruleset'dagi `firestore.rules` matni (yagona fayl bo'lsa — o'sha). */
function rulesetContent(rs) {
  const files = (rs && rs.source && rs.source.files) || [];
  const f = files.find((x) => x && x.name === RULES_FILE) || (files.length === 1 ? files[0] : null);
  if (!f || typeof f.content !== 'string') {
    throw new DeployStop('RULES_DEPLOY_BAD_RULESET', `${(rs && rs.name) || 'ruleset'}: ${RULES_FILE} matni topilmadi`);
  }
  return f.content;
}

/**
 * Manba identifikatori. Stamp bor (build chiqishi) — {sha: stampdagi xesh, body: qolgan qism};
 * stamp yo'q (xom deploy) — {sha: matn xeshi, body: strip(matn)}. `body` — izohsiz qoidalar, solishtirish uchun.
 */
function describeSource(content) {
  const nl = content.indexOf('\n');
  const first = (nl < 0 ? content : content.slice(0, nl)).replace(/\r$/, '');
  const m = STAMP_RE.exec(first);
  if (m) return {sha: m[1], stamped: true, body: content.slice(nl + 1)};
  return {sha: sha256(content), stamped: false, body: strip(content)};
}

/** Qatorlar to'plami bo'yicha taxminiy farq (ko'chirilgan qator farq sanalmaydi). */
function lineDiff(before, after) {
  const left = new Map();
  for (const l of before.split('\n')) left.set(l, (left.get(l) || 0) + 1);
  const added = [];
  for (const l of after.split('\n')) {
    const c = left.get(l) || 0;
    if (c > 0) left.set(l, c - 1);
    else added.push(l);
  }
  const removed = [];
  for (const [l, c] of left) for (let i = 0; i < c; i++) removed.push(l);
  return {added, removed};
}

/**
 * HEAD tarixida (`--full-history`: yon shoxlarda kiritilgan versiyalar ham) `firestore.rules`ning
 * sha256 bo'yicha `sha`ga teng versiyasini qidiradi: blob o'zi, LF ga keltirilgani yoki CRLF nusxasi.
 * Topilsa {commit (eng yangisi), variant}, aks holda null.
 */
function findRulesVersion(root, sha) {
  const git = (args, opts) => spawnSync('git', ['-C', root, ...args], {maxBuffer: 1 << 30, ...opts});
  const log = git(['log', '--full-history', '--format=%H', 'HEAD', '--', RULES_FILE], {encoding: 'utf8'});
  if (log.status !== 0) throw new Error(`git log: ${log.stderr}`);
  const commits = log.stdout.split('\n').filter(Boolean);
  if (!commits.length) return null;
  const check = git(['cat-file', '--batch-check'], {
    input: commits.map((c) => `${c}:${RULES_FILE}\n`).join(''), encoding: 'utf8',
  });
  if (check.status !== 0) throw new Error(`git cat-file --batch-check: ${check.stderr}`);
  const commitOfBlob = new Map(); // blob → eng yangi commit (git log tartibi)
  check.stdout.split('\n').forEach((line, i) => {
    const m = /^([0-9a-f]{40,64}) blob \d+$/.exec(line);
    if (m && i < commits.length && !commitOfBlob.has(m[1])) commitOfBlob.set(m[1], commits[i]);
  });
  const blobs = [...commitOfBlob.keys()];
  if (!blobs.length) return null;
  const batch = git(['cat-file', '--batch'], {input: blobs.map((b) => `${b}\n`).join('')});
  if (batch.status !== 0) throw new Error(`git cat-file --batch: ${batch.stderr}`);
  const buf = batch.stdout;
  let off = 0;
  for (const blob of blobs) {
    const nl = buf.indexOf(10, off);
    const hdr = buf.slice(off, nl).toString('utf8');
    const m = /^([0-9a-f]+) blob (\d+)$/.exec(hdr);
    if (!m || m[1] !== blob) throw new Error(`git cat-file: kutilmagan javob: ${hdr}`);
    const size = Number(m[2]);
    const raw = buf.slice(nl + 1, nl + 1 + size).toString('utf8');
    off = nl + 1 + size + 1;
    const lf = raw.replace(/\r\n/g, '\n');
    const variants = {blob: raw, lf, crlf: lf.replace(/\n/g, '\r\n')};
    for (const [variant, text] of Object.entries(variants)) {
      if (sha256(text) === sha) return {commit: commitOfBlob.get(blob), variant};
    }
  }
  return null;
}

/** Haqiqiy git (repo: `root`). Testda soxta obyekt beriladi. */
function makeGit(root = ROOT) {
  const run = (args) => execFileSync('git', ['-C', root, ...args], {encoding: 'utf8', maxBuffer: 1 << 26});
  return {
    dirty: () => run(['status', '--porcelain', '--', RULES_FILE]).trim(),
    head: () => ({
      commit: run(['rev-parse', 'HEAD']).trim(),
      branch: run(['rev-parse', '--abbrev-ref', 'HEAD']).trim(),
    }),
    remoteBranchesContaining: (commit) => run(['branch', '-r', '--contains', commit])
        .split('\n').map((s) => s.trim()).filter(Boolean),
    findRulesVersion: (sha) => findRulesVersion(root, sha),
    rulesLog: (from) => run(['log', '--oneline', '--full-history', `${from}..HEAD`, '--', RULES_FILE]).trim(),
  };
}

/**
 * Asosiy oqim. deps: {api(method, url, body), git, readSource(), log(line)} — testda soxtalari.
 * Qaytaradi: {status: 'HELP'|'ALREADY_LIVE'|'DRY_RUN'|'APPLIED', ...}; to'xtasa DeployStop otadi.
 */
async function run(argv, deps) {
  const {api, git, readSource, log} = deps;
  const opts = parseArgs(argv);
  if (opts.help) {
    log(USAGE);
    return {status: 'HELP'};
  }

  // 0. Manba — faqat tarixdagi (commit + push qilingan) versiya.
  const dirty = git.dirty();
  if (dirty) {
    throw new DeployStop('RULES_DEPLOY_UNCOMMITTED',
        `${RULES_FILE}'da commit qilinmagan o'zgarish bor (${dirty}) — avval commit + push. Production o'zgarmadi.`);
  }
  const head = git.head();
  const remotes = git.remoteBranchesContaining(head.commit);
  if (!remotes.length) {
    throw new DeployStop('RULES_DEPLOY_NOT_PUSHED',
        `HEAD ${short(head.commit)} (${head.branch}) hech bir remote shoxda yo'q — avval push. Production o'zgarmadi.`);
  }
  log(`HEAD: ${short(head.commit)} (${head.branch}); remote: ${remotes.slice(0, 3).join(', ')}`);

  // 1. Build (izohsiz, ≤ 256 KB).
  const built = build(readSource());
  const bytes = Buffer.byteLength(built, 'utf8');
  if (bytes > LIMIT_BYTES) {
    throw new DeployStop('RULES_DEPLOY_TOO_LARGE', `build ${bytes} bayt > ${LIMIT_BYTES}. Production o'zgarmadi.`);
  }
  const next = describeSource(built);
  log(`build: ${bytes} bayt (chegara ${LIMIT_BYTES}); manba sha256:${next.sha}`);

  // 2. Jonli — faqat o'qish.
  const release = await api('GET', RELEASE_URL);
  const liveName = release && release.rulesetName;
  if (!liveName) throw new DeployStop('RULES_DEPLOY_BAD_RELEASE', `${RELEASE_NAME}: rulesetName yo'q`);
  const live = describeSource(rulesetContent(await api('GET', `${BASE}/${liveName}`)));
  log(`jonli: ${liveName} (release updateTime ${release.updateTime || '?'}); manba sha256:${live.sha}` +
      (live.stamped ? '' : ' (stamp yo\'q — xom matn xeshi)'));

  // 3. Nasl: jonli shu shox tarixida bo'lishi shart.
  const found = git.findRulesVersion(live.sha);
  if (!found) {
    throw new DeployStop('RULES_DEPLOY_LINEAGE_MISMATCH',
        `jonli manba sha256:${live.sha} bu shox (${head.branch} ${short(head.commit)}) tarixidagi hech bir ` +
        `${RULES_FILE} versiyasiga teng emas: shox jonlidan boshqa naslda yoki orqada (masalan app shoxi). ` +
        'Jonlini o\'z ichiga olgan srv shoxidan ishga tushiring (shallow clone bo\'lsa: git fetch --unshallow). ' +
        'Production o\'zgarmadi.');
  }
  log(`nasl: jonli = ${short(found.commit)} dagi ${RULES_FILE} (${found.variant})`);

  // 4. Farq.
  if (live.body === next.body) {
    log('Jonli qoidalar build bilan bir xil — deploy kerak emas. Production o\'zgarmadi.');
    return {status: 'ALREADY_LIVE', live: liveName, liveSha: live.sha};
  }
  log(`Jonlidan keyingi ${RULES_FILE} commitlari:\n${git.rulesLog(found.commit) || '(yo\'q)'}`);
  const diff = lineDiff(live.body, next.body);
  log(`Farq (izohsiz, qatorlar to'plami bo'yicha, taxminiy): +${diff.added.length} / -${diff.removed.length}; ` +
      `to'liq: git diff ${short(found.commit)} HEAD -- ${RULES_FILE}`);
  for (const l of diff.removed.slice(0, DIFF_PREVIEW_LINES)) log(`- ${l}`);
  for (const l of diff.added.slice(0, DIFF_PREVIEW_LINES)) log(`+ ${l}`);
  if (diff.added.length > DIFF_PREVIEW_LINES || diff.removed.length > DIFF_PREVIEW_LINES) log('… (qisqartirildi)');

  if (!opts.apply) {
    log('DRY-RUN: hech narsa yozilmadi. Deploy (C bosqichi — egasining alohida ruxsati bilan):\n' +
        `  node functions/tools/deploy-firestore-rules.js --apply --expect-live-sha ${live.sha}`);
    return {status: 'DRY_RUN', live: liveName, liveSha: live.sha, nextSha: next.sha};
  }
  if (!opts.expectLiveSha) {
    throw new DeployStop('RULES_DEPLOY_EXPECT_REQUIRED',
        `--apply uchun --expect-live-sha ${live.sha} kerak (dry-run natijasini ko'rib). Production o'zgarmadi.`);
  }
  if (opts.expectLiveSha !== live.sha) {
    throw new DeployStop('RULES_DEPLOY_LIVE_CHANGED',
        `jonli sha256:${live.sha} ≠ --expect-live-sha ${opts.expectLiveSha}: jonli boshqa — dry-run'ni qayta ko'ring. ` +
        'Production o\'zgarmadi.');
  }

  // 5. Ruleset yaratish va tekshirish (release hali o'zgarmaydi).
  const created = await api('POST', RULESETS_URL, {source: {files: [{name: RULES_FILE, content: built}]}});
  if (!created || !created.name) throw new DeployStop('RULES_DEPLOY_BAD_RULESET', 'yaratilgan ruleset nomi yo\'q. Production o\'zgarmadi.');
  log(`ruleset yaratildi: ${created.name}`);
  const stored = rulesetContent(await api('GET', `${BASE}/${created.name}`));
  if (stored !== built) {
    throw new DeployStop('RULES_DEPLOY_CREATED_MISMATCH',
        `${created.name} matni build bilan bayt-bayt bir xil emas — release almashtirilmadi (ruleset ishlatilmay qoladi). ` +
        'Production o\'zgarmadi.');
  }
  const current = await api('GET', RELEASE_URL);
  if (!current || current.rulesetName !== liveName) {
    throw new DeployStop('RULES_DEPLOY_RELEASE_CHANGED',
        `release shu orada o'zgardi: ${liveName} → ${current && current.rulesetName}. Almashtirilmadi; dry-run'dan qayta boshlang.`);
  }

  // 6. Release'ni almashtirish.
  try {
    await api('PATCH', RELEASE_URL, {release: {name: RELEASE_NAME, rulesetName: created.name}, updateMask: 'rulesetName'});
  } catch (e) {
    log(`PATCH xatosi: ${e.message} — release qayta o'qilmoqda`);
    const after = await api('GET', RELEASE_URL);
    if (!after || after.rulesetName !== created.name) {
      throw new DeployStop('RULES_DEPLOY_PATCH_FAILED',
          `PATCH bajarilmadi: release hozir ${after && after.rulesetName}` +
          (after && after.rulesetName === liveName ? ' (oldingi — production o\'zgarmadi).' : ' — TEKSHIRING.'));
    }
    log('release baribir yangilangan (PATCH javobi yo\'qolgan).');
  }

  // 7. Jonlini isbotlash.
  const final = await api('GET', RELEASE_URL);
  const rollback = `Rollback: PATCH ${RELEASE_URL} {release: {name, rulesetName: "${liveName}"}, updateMask: "rulesetName"}`;
  if (!final || final.rulesetName !== created.name) {
    throw new DeployStop('RULES_DEPLOY_VERIFY_FAILED',
        `release ${final && final.rulesetName} ga ishora qilmoqda, kutilgan ${created.name} — TEKSHIRING. ${rollback}`);
  }
  if (rulesetContent(await api('GET', `${BASE}/${final.rulesetName}`)) !== built) {
    throw new DeployStop('RULES_DEPLOY_VERIFY_FAILED', `jonli ${final.rulesetName} matni build'dan farq qiladi — TEKSHIRING. ${rollback}`);
  }
  log(`DEPLOY OK: release → ${created.name} (updateTime ${final.updateTime || '?'}); manba sha256:${next.sha}`);
  log(rollback);
  return {status: 'APPLIED', previous: liveName, current: created.name, nextSha: next.sha};
}

async function getToken() {
  if (process.env.GCLOUD_ACCESS_TOKEN) return process.env.GCLOUD_ACCESS_TOKEN.trim();
  const keyPath = path.join(__dirname, '..', 'service-account.json');
  if (fs.existsSync(keyPath)) {
    const {GoogleAuth} = require('google-auth-library');
    const auth = new GoogleAuth({keyFile: keyPath, scopes: ['https://www.googleapis.com/auth/cloud-platform']});
    const res = await (await auth.getClient()).getAccessToken();
    if (res.token) return res.token;
  }
  return execSync('gcloud auth print-access-token', {encoding: 'utf8'}).trim();
}

/** Rules API chaqiruvi. Token xatoda ham chiqmaydi; `x-goog-user-project` — docs/vazifalar.md (403 SERVICE_DISABLED). */
function makeApi(token, fetchImpl = globalThis.fetch) {
  return async function api(method, url, body) {
    const res = await fetchImpl(url, {
      method,
      headers: {
        'Authorization': `Bearer ${token}`,
        'Content-Type': 'application/json',
        'x-goog-user-project': PROJECT,
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    const text = await res.text();
    if (!res.ok) {
      const e = new Error(`${method} ${url.replace(`${BASE}/`, '')} → ${res.status} ${String(text).slice(0, 500)}`);
      e.status = res.status;
      throw e;
    }
    return text ? JSON.parse(text) : {};
  };
}

async function main() {
  const argv = process.argv.slice(2);
  try {
    const opts = parseArgs(argv);
    const api = opts.help ? null : makeApi(await getToken());
    await run(argv, {
      api,
      git: makeGit(),
      readSource: () => fs.readFileSync(path.join(ROOT, RULES_FILE), 'utf8'),
      log: (line) => console.log(line),
    });
  } catch (e) {
    console.error(`TO'XTADI [${e.code || 'RULES_DEPLOY_ERROR'}]: ${e.message}`);
    process.exitCode = 1;
  }
}

if (require.main === module) main();

module.exports = {
  run, parseArgs, describeSource, rulesetContent, lineDiff, findRulesVersion, makeGit, makeApi, DeployStop,
  PROJECT, BASE, RELEASE_NAME, RELEASE_URL, RULESETS_URL, LIMIT_BYTES,
};
