#!/usr/bin/env node
/**
 * `require('./index.js')` (sovuq start modul yuklanishi) vaqtini o'lchaydi — эга 2026-12-15 (3-тўлқин, A).
 *
 *   node functions/tools/measure_module_load.js            # 1 ta jarayon: jami + eng og'ir 25 modul
 *   node functions/tools/measure_module_load.js --runs 5   # 5 ta TOZA jarayon (har biri sovuq), median
 *   node functions/tools/measure_module_load.js --json     # natija JSON
 *
 * Faqat o'qiydi: hech qanday funksiya chaqirilmaydi, Firestore'ga ulanmaydi (emulator manzili beriladi,
 * lekin modul yuklanishida so'rov ketmaydi). Prod'ga TEGMAYDI.
 *
 * Har modul uchun «inclusive» vaqt = shu modulni (va u birinchi marta yuklagan bolalarini) yuklash vaqti.
 * Bir modul ikkinchi marta require qilinsa kesh — vaqt hisoblanmaydi.
 */
'use strict';

const path = require('path');
const { spawnSync } = require('child_process');

const FUNCTIONS_DIR = path.resolve(__dirname, '..');
const args = process.argv.slice(2);
const asJson = args.includes('--json');
const runsIdx = args.indexOf('--runs');
const runs = runsIdx >= 0 ? Math.max(1, Number(args[runsIdx + 1]) || 1) : 1;
const CHILD = args.includes('--child');

function child() {
  process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-measure-load';
  process.env.FUNCTIONS_EMULATOR = 'true';
  process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';

  const Module = require('module');
  const origLoad = Module._load;
  const loaded = new Map(); // key → ms (inclusive, faqat birinchi yuklanish)
  const seen = new Set();
  let depth = 0;

  Module._load = function patched(request, parent, isMain) {
    let key;
    try {
      key = Module._resolveFilename(request, parent, isMain);
    } catch (_) {
      return origLoad.apply(this, arguments);
    }
    if (seen.has(key) || Module._cache[key] || !path.isAbsolute(key)) {
      return origLoad.apply(this, arguments);
    }
    seen.add(key);
    const t0 = process.hrtime.bigint();
    depth += 1;
    const myDepth = depth; // index.js = 1, uning bevosita bolalari = 2
    try {
      return origLoad.apply(this, arguments);
    } finally {
      depth -= 1;
      const ms = Number(process.hrtime.bigint() - t0) / 1e6;
      loaded.set(key, { ms, depth: myDepth });
    }
  };

  const t0 = process.hrtime.bigint();
  const fns = require(path.join(FUNCTIONS_DIR, 'index.js'));
  const totalMs = Number(process.hrtime.bigint() - t0) / 1e6;
  Module._load = origLoad;

  // Nom: functions/ ichidagi fayl → nisbiy yo'l; node_modules → paket nomi (eng yuqori darajasi).
  const label = (abs) => {
    const rel = path.relative(FUNCTIONS_DIR, abs).replace(/\\/g, '/');
    const m = rel.match(/node_modules\/((?:@[^/]+\/)?[^/]+)/);
    return m ? `pkg:${m[1]}` : rel;
  };
  // index.js to'g'ridan-to'g'ri yuklagan (depth 2) modullar — kimga qancha.
  const top = [];
  for (const [abs, v] of loaded) {
    if (v.depth === 2) top.push({ module: label(abs), ms: Math.round(v.ms * 10) / 10 });
  }
  // Paketlar bo'yicha: har paketning ENG TASHQI yuklanishi (birinchi marta kim chaqirgan bo'lsa ham).
  const pkgs = new Map();
  for (const [abs, v] of loaded) {
    const l = label(abs);
    if (!l.startsWith('pkg:')) continue;
    const prev = pkgs.get(l);
    if (!prev || v.depth < prev.depth) pkgs.set(l, { ms: v.ms, depth: v.depth });
  }
  const exportsCount = Object.keys(fns).length;
  const out = {
    totalMs: Math.round(totalMs),
    exportsCount,
    modulesLoaded: loaded.size,
    heaviestDirect: top.sort((a, b) => b.ms - a.ms).slice(0, 25),
    heaviestPackages: [...pkgs.entries()]
      .map(([k, v]) => ({ pkg: k, ms: Math.round(v.ms * 10) / 10 }))
      .sort((a, b) => b.ms - a.ms).slice(0, 15),
    exceljsLoaded: [...loaded.keys()].some((k) => /node_modules[\\/]exceljs[\\/]/.test(k)),
  };
  process.stdout.write(JSON.stringify(out));
  // index.js taymerlari jarayonni ushlab qolmasin.
  setTimeout(() => process.exit(0), 20);
}

function parent() {
  const results = [];
  for (let i = 0; i < runs; i += 1) {
    const r = spawnSync(process.execPath, [__filename, '--child'], {
      cwd: FUNCTIONS_DIR, encoding: 'utf8', maxBuffer: 16 * 1024 * 1024,
    });
    if (r.status !== 0) {
      process.stderr.write(r.stderr || `child exit ${r.status}\n`);
      process.exit(1);
    }
    const lastLine = (r.stdout || '').trim().split(/\r?\n/).pop();
    results.push(JSON.parse(lastLine));
  }
  // 1-jarayon ko'pincha disk keshi sovuq (Cloud Functions sovuq startiga yaqin); qolganlari — disk keshi issiq.
  const firstMs = results[0].totalMs;
  const totals = results.map((r) => r.totalMs).sort((a, b) => a - b);
  const median = totals[Math.floor(totals.length / 2)];
  const medianRun = results.find((r) => r.totalMs === median) || results[0];
  const summary = {
    runs, firstRunMs: firstMs, totalsMs: totals, medianMs: median,
    exportsCount: medianRun.exportsCount,
    modulesLoaded: medianRun.modulesLoaded,
    exceljsLoaded: medianRun.exceljsLoaded,
    heaviestDirect: medianRun.heaviestDirect,
    heaviestPackages: medianRun.heaviestPackages,
  };
  if (asJson) { process.stdout.write(`${JSON.stringify(summary, null, 2)}\n`); return; }
  console.log(`require('./index.js'): median ${median} ms over ${runs} process(es) [${totals.join(', ')}]; first run ${firstMs} ms`);
  console.log(`exports: ${summary.exportsCount}, modules loaded: ${summary.modulesLoaded}, exceljs loaded: ${summary.exceljsLoaded}`);
  console.log('\nheaviest modules required directly by index.js (inclusive ms, median run):');
  for (const x of summary.heaviestDirect) console.log(`  ${String(x.ms).padStart(8)}  ${x.module}`);
  console.log('\nheaviest npm packages (inclusive ms of first load, median run):');
  for (const x of summary.heaviestPackages) console.log(`  ${String(x.ms).padStart(8)}  ${x.pkg}`);
}

if (CHILD) child(); else parent();
